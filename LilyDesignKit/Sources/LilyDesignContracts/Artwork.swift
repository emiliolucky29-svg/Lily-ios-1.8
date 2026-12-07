import CoreGraphics
import Foundation

/// Artwork, as the design asks the host for it. The host owns the network, the disk cache and the decode budget; the
/// design only draws what it is handed, so no second image pipeline exists.
public protocol ArtworkProvider: AnyObject, Sendable {
    /// A copy already decoded at this size, for a first frame that never flickers.
    func cachedImage(for url: String, pixelEdge: Int, maxWidth: Int?) -> CGImage?
    /// Decoded at `pixelEdge` pixels on the shorter side, or `maxWidth` pixels across for a banner.
    func image(for url: String, pixelEdge: Int, maxWidth: Int?) async -> CGImage?
    /// The size every small row shares, so a song's rows and the queue reuse one decode.
    var smallEdge: Int { get }
    /// The size the player's own cover is decoded at.
    var playerEdge: Int { get }
}

extension ArtworkProvider {
    public func cachedImage(for url: String, pixelEdge: Int) -> CGImage? {
        cachedImage(for: url, pixelEdge: pixelEdge, maxWidth: nil)
    }

    public func image(for url: String, pixelEdge: Int) async -> CGImage? {
        await image(for: url, pixelEdge: pixelEdge, maxWidth: nil)
    }
}
