import CoreGraphics
import Foundation

/// A playlist's cover built from its first songs: four equal quadrants, each filled and cropped, with nothing between
/// them. Pure geometry, so the result is the same every time the playlist opens.
nonisolated enum PlaylistCollage {
    /// Two or three covers fill the square by repeating in a fixed order, so the result never depends on timing.
    static func quadrants(_ images: [String]) -> [String] {
        let list = Array(images.prefix(4))
        switch list.count {
        case 0: return []
        case 1: return [list[0], list[0], list[0], list[0]]
        case 2: return [list[0], list[1], list[0], list[1]]
        case 3: return [list[0], list[1], list[2], list[0]]
        default: return list
        }
    }

    /// Top left, top right, bottom left, bottom right, as the songs are listed.
    static func render(_ images: [CGImage], side: Int) -> CGImage? {
        guard images.count == 4, side > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              )
        else { return nil }
        context.interpolationQuality = .high
        let half = CGFloat(side) / 2
        for (index, image) in images.enumerated() {
            // Core Graphics counts up from the bottom, so the first song is the top row.
            let cell = CGRect(x: CGFloat(index % 2) * half, y: CGFloat(1 - index / 2) * half, width: half, height: half)
            context.saveGState()
            context.clip(to: cell)
            let scale = max(half / CGFloat(image.width), half / CGFloat(image.height))
            let width = CGFloat(image.width) * scale
            let height = CGFloat(image.height) * scale
            context.draw(image, in: CGRect(x: cell.midX - width / 2, y: cell.midY - height / 2, width: width, height: height))
            context.restoreGState()
        }
        return context.makeImage()
    }
}
