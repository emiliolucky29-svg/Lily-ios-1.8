import CoreGraphics
import CoreVideo
import Foundation
import Testing
@testable import YTMCore

@Suite struct ArtworkEdgeTests {
    /// A cover with three colours along its lower edge, so the texture's left, middle and right can be told apart.
    private func threeAtTheFoot() throws -> CGImage {
        try still(60, 40) { x, y in
            // The last rows are the foot; the rest is flat, and never sampled.
            guard y >= 36 else { return (24, 24, 24) }
            return x < 20 ? (230, 30, 30) : x < 40 ? (30, 220, 60) : (40, 60, 230)
        }
    }

    @Test func carriesTheLowerEdgeAcrossAndDown() throws {
        let texture = try #require(ArtworkEdge.texture(of: try threeAtTheFoot()))
        let pixels = try pixels(of: texture)
        #expect(texture.width == ArtworkEdge.edge && texture.height == ArtworkEdge.edge)

        // Left, middle and right keep the band's own red, green and blue: a colour average would have made them one.
        let left = pixels.at(7, pixels.height / 2)
        let middle = pixels.at(pixels.width / 2, pixels.height / 2)
        let right = pixels.at(pixels.width - 8, pixels.height / 2)
        #expect(left.r > left.g && left.r > left.b, "red at the left")
        #expect(middle.g > middle.r && middle.g > middle.b, "green in the middle")
        #expect(right.b > right.r && right.b > right.g, "blue at the right")

        // Every row is that same wash, so the row drawn under the art is the one at the texture's other end.
        let top = pixels.at(7, pixels.height - 3)
        #expect(abs(Int(top.r) - Int(left.r)) < 24, "no stripe down the texture")
        #expect(abs(Int(top.g) - Int(left.g)) < 24)
    }

    @Test func leavesNoTransparentEdge() throws {
        let texture = try #require(ArtworkEdge.texture(of: try threeAtTheFoot()))
        let pixels = try pixels(of: texture)
        for x in 0..<pixels.width {
            for y in [0, pixels.height - 1] {
                #expect(pixels.at(x, y).a == 255, "a clamped blur must not leave a halo at the edge")
            }
        }
    }

    @Test func aVideoFrameIsReadWhereThePlayerShowsIt() throws {
        // Four bands down the frame: only the one at the visible crop's lower edge is the art's own foot.
        let buffer = try frame(40, 80) { _, y in
            y < 20 ? (250, 30, 30) : y < 60 ? (30, 220, 60) : (40, 60, 250)
        }
        // The layer shows the middle 40 rows, so its lower edge is the frame's green band, not the frame's own foot.
        let texture = try #require(ArtworkEdge.texture(of: buffer, visible: CGRect(x: 0, y: 20, width: 40, height: 40)))
        let pixels = try pixels(of: texture)
        let middle = pixels.at(pixels.width / 2, pixels.height / 2)
        #expect(middle.g > middle.r && middle.g > middle.b, "the visible crop's band, not the buffer's last row")
    }

    // MARK: - Pixels in, pixels out

    private func still(_ width: Int, _ height: Int, _ colour: (Int, Int) -> (UInt8, UInt8, UInt8)) throws -> CGImage {
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let (r, g, b) = colour(x, y)
                bytes.replaceSubrange((y * width + x) * 4..<(y * width + x) * 4 + 3, with: [r, g, b])
            }
        }
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let provider = try #require(CGDataProvider(data: Data(bytes) as CFData))
        return try #require(CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: space,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: provider,
            decode: nil, shouldInterpolate: false, intent: .defaultIntent
        ))
    }

    /// A frame as the video output hands it over, the first row at the top.
    private func frame(_ width: Int, _ height: Int, _ colour: (Int, Int) -> (UInt8, UInt8, UInt8)) throws -> CVPixelBuffer {
        var created: CVPixelBuffer?
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA,
            [kCVPixelBufferCGImageCompatibilityKey: true] as CFDictionary, &created
        )
        let buffer = try #require(status == kCVReturnSuccess ? created : nil)
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let base = try #require(CVPixelBufferGetBaseAddress(buffer))
        let row = CVPixelBufferGetBytesPerRow(buffer)
        for y in 0..<height {
            for x in 0..<width {
                let (r, g, b) = colour(x, y)
                // BGRA, as the output is asked for.
                base.storeBytes(of: UInt32(b) << 24 | UInt32(g) << 16 | UInt32(r) << 8 | 0xFF, toByteOffset: y * row + x * 4, as: UInt32.self)
            }
        }
        return buffer
    }

    private struct Pixel {
        let r, g, b, a: UInt8
    }

    private struct Pixels {
        let width: Int
        let height: Int
        let bytes: [UInt8]

        /// `x` from the left, `y` from the top.
        func at(_ x: Int, _ y: Int) -> Pixel {
            let i = ((height - 1 - y) * width + x) * 4
            return Pixel(r: bytes[i], g: bytes[i + 1], b: bytes[i + 2], a: bytes[i + 3])
        }
    }

    private func pixels(of image: CGImage) throws -> Pixels {
        let width = image.width
        let height = image.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        try bytes.withUnsafeMutableBytes { buffer in
            let context = try #require(CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: width * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ))
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        return Pixels(width: width, height: height, bytes: bytes)
    }
}
