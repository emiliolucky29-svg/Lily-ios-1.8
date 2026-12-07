import CoreGraphics
import Foundation
import YTMCore

/// What a playlist shows as its cover, and the colours its surface takes from it. One value per identity, so the page,
/// its background and anything else drawing the playlist agree.
nonisolated struct PlaylistArtworkRequest: Hashable, Sendable {
    /// The playlist's ID, so two playlists sharing songs keep their own artwork.
    let playlist: String
    /// One image is the playlist's own cover; two to four are the first songs' covers, in playlist order.
    let images: [String]

    var identity: String { "\(playlist)|\(images.joined(separator: " "))" }
}

nonisolated struct PlaylistArtwork: Sendable {
    let image: CGImage?
    let palette: AlbumPalette
    let identity: String

    var cost: Int { (image?.bytesPerRow ?? 0) * (image?.height ?? 0) }
}

/// Composes and caches a playlist's cover and its palette, off the main actor. The key is the ordered list of images,
/// so a song added after the fourth leaves the collage alone while one added before it makes a new one.
actor PlaylistArtworkStore {
    static let shared = PlaylistArtworkStore()

    private var entries: [String: PlaylistArtwork] = [:]
    private var order: [String] = []
    private let limit = 24 << 20

    func artwork(for request: PlaylistArtworkRequest, pixelSide: Int) async -> PlaylistArtwork? {
        if let kept = entries[request.identity] { return kept }
        guard let image = await cover(for: request, pixelSide: pixelSide), !Task.isCancelled,
              let palette = AlbumPaletteExtractor.extract(image) else { return nil }
        let made = PlaylistArtwork(image: image, palette: palette, identity: request.identity)
        remember(made)
        return made
    }

    private func cover(for request: PlaylistArtworkRequest, pixelSide: Int) async -> CGImage? {
        let side = max(320, pixelSide)
        guard let first = request.images.first else { return nil }
        if request.images.count == 1 {
            return await ImagePipeline.shared.image(for: first, pixelEdge: side)
        }
        let quadrants = PlaylistCollage.quadrants(request.images)
        var images: [CGImage] = []
        for url in quadrants {
            guard let image = await ImagePipeline.shared.image(for: url, pixelEdge: side / 2) else { continue }
            images.append(image)
        }
        guard images.count == quadrants.count else { return nil }
        return PlaylistCollage.render(images, side: side)
    }

    private func remember(_ made: PlaylistArtwork) {
        guard made.image != nil else { return }
        entries[made.identity] = made
        order.removeAll { $0 == made.identity }
        order.append(made.identity)
        var total = entries.values.reduce(0) { $0 + $1.cost }
        while total > limit, order.count > 1 {
            let oldest = order.removeFirst()
            total -= entries[oldest]?.cost ?? 0
            entries.removeValue(forKey: oldest)
        }
    }

    func purge() {
        entries.removeAll()
        order.removeAll()
    }
}
