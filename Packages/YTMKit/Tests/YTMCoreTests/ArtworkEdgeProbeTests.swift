import CoreGraphics
import CoreVideo
import Foundation
import Testing
@testable import YTMCore

@Suite struct ArtworkEdgeProbeTests {
    @Test func probe() throws {
        var bytes = [UInt8](repeating: 255, count: 60 * 40 * 4)
        for y in 0..<40 {
            for x in 0..<60 {
                let (r, g, b): (UInt8, UInt8, UInt8) = y < 34 ? (24, 24, 24) : x < 20 ? (230, 30, 30) : x < 40 ? (30, 220, 60) : (40, 60, 230)
                let i = (y * 60 + x) * 4
                bytes[i] = r
                bytes[i + 1] = g
                bytes[i + 2] = b
            }
        }
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let provider = try #require(CGDataProvider(data: Data(bytes) as CFData))
        let image = try #require(CGImage(
            width: 60, height: 40, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 240, space: space,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: provider,
            decode: nil, shouldInterpolate: false, intent: .defaultIntent
        ))
        guard let texture = ArtworkEdge.texture(of: image) else { return print("PROBE none") }
        let p = try pixels(of: texture)
        for y in [0, 16, 32, 48, 63] {
            print("PROBE row", y, "left", p.at(7, y), "mid", p.at(32, y), "right", p.at(56, y))
        }
    }

    private struct Pixel: CustomStringConvertible {
        let r, g, b, a: UInt8
        var description: String { "(\(r),\(g),\(b),\(a))" }
    }

    private struct Pixels {
        let width: Int
        let height: Int
        let bytes: [UInt8]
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
