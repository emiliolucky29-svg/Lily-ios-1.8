import CoreGraphics
import CoreVideo
import Foundation

/// The surface a cover carries on into below its own last row: a small texture of the art's own lower edge, run up and
/// down, so the picture and the room beneath it — where the player's title and every control sit — read as one surface
/// rather than a photograph set on a background.
///
/// Made with Core Graphics rather than Core Image's clamped blur: a texture this small costs the same, and the one
/// path then runs the same here, in the tests, and on a phone with no GPU context to spare.
public enum ArtworkEdge {
    /// The share of the visible art sampled: its lower edge, narrow enough that a frame's border never dominates it.
    static let band = 0.12
    /// The texture's side in pixels: soft enough to stretch over a phone, small enough to rebuild for every frame.
    public static let edge = 64
    /// How far the wash is carried across, in texture pixels, and how many passes of it.
    private static let radius = 6
    private static let passes = 2

    /// From a still cover, whose whole face is the visible one.
    public static func texture(of image: CGImage) -> CGImage? {
        texture(of: image, visible: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    }

    /// From a frame of a moving cover, `visible` being the part of it the player shows, in the frame's own pixels.
    public static func texture(of buffer: CVPixelBuffer, visible: CGRect? = nil) -> CGImage? {
        guard let picture = picture(of: buffer) else { return nil }
        return texture(of: picture, visible: visible)
    }

    /// `visible` is in the picture's pixels with the y axis running up, as Core Image and Core Video give it, so the
    /// band is taken at its *minimum* y: the lower edge of the part the player shows. A frame is cropped by
    /// `resizeAspectFill` before it is drawn, and the same crop is what makes the surface below belong to it.
    static func texture(of image: CGImage, visible: CGRect?) -> CGImage? {
        let side = edge
        let shown = visible ?? CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let height = max((shown.height * band).rounded(), 1)
        // The picture's rows run the other way from `visible`'s y axis, so the band's top becomes its first row.
        let top = CGFloat(image.height) - (shown.minY + height)
        let strip = CGRect(x: shown.minX, y: top, width: shown.width, height: height).integral
        guard strip.width >= 1, strip.height >= 1, let bottom = image.cropping(to: strip) else { return nil }
        // Stretched over the whole texture: left to right kept, the band's own rows carried up and down, then
        // smoothed across, so its columns are a gradual wash rather than stripes.
        guard let stretched = drawn(bottom, side: side) else { return nil }
        return softened(stretched, side: side)
    }

    /// The band filling a square canvas.
    private static func drawn(_ image: CGImage, side: Int) -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              )
        else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        return context.makeImage()
    }

    /// The wash: each pass takes in the pixels either side of one, holding the edge's own where there are none, so no
    /// transparency or streak shows at the texture's sides.
    private static func softened(_ image: CGImage, side: Int) -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let drew = pixels.withUnsafeMutableBytes { raw -> Bool in
            guard let context = CGContext(
                data: raw.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drew else { return nil }
        let span = 2 * radius + 1
        for _ in 0..<passes {
            var next = pixels
            for row in 0..<side {
                for column in 0..<side {
                    var sum = [Int](repeating: 0, count: 4)
                    for step in -radius...radius {
                        let at = (row * side + min(max(column + step, 0), side - 1)) * 4
                        for channel in 0..<4 { sum[channel] += Int(pixels[at + channel]) }
                    }
                    let out = (row * side + column) * 4
                    for channel in 0..<4 { next[out + channel] = UInt8(sum[channel] / span) }
                }
            }
            pixels = next
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(
            width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: side * 4, space: space,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: provider,
            decode: nil, shouldInterpolate: true, intent: .defaultIntent
        )
    }

    /// A frame as the video output hands it over, in the BGRA it was asked for.
    private static func picture(of buffer: CVPixelBuffer) -> CGImage? {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let width = CVPixelBufferGetWidth(buffer)
        let height = CVPixelBufferGetHeight(buffer)
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        guard width > 0, height > 0, let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        bytes.withUnsafeMutableBytes { out in
            guard let to = out.baseAddress else { return }
            let from = base.assumingMemoryBound(to: UInt8.self)
            // Row by row, as the buffer's own rows may be padded.
            for row in 0..<height { memcpy(to + row * width * 4, from + row * stride, width * 4) }
        }
        guard let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            // BGRA in memory is ARGB as a little-endian word: the first component is blue's neighbour, alpha.
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue).union(.byteOrder32Little),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
        )
    }
}
