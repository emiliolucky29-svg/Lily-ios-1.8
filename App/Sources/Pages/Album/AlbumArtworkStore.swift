import Foundation
import CoreGraphics
import YTMCore

/// Serial, bounded preparation, separate from the main actor. No frame-time filters or player observations.
actor AlbumArtworkStore {
    static let shared = AlbumArtworkStore()

    struct Key: Hashable, Sendable {
        let url: String
        let points: Int
        let pixels: Int
        /// A prepared surface is only reusable by the pipeline that produced it.
        let revision: Int

        init(url: String, points: Int, pixels: Int, revision: Int = AlbumArtworkRenderer.revision) {
            self.url = url
            self.points = points
            self.pixels = pixels
            self.revision = revision
        }
    }

    final class Prepared: Sendable {
        let image: CGImage
        let palette: AlbumPalette
        let aspect: Double

        init(image: CGImage, palette: AlbumPalette, aspect: Double) {
            self.image = image
            self.palette = palette
            self.aspect = aspect
        }

        var cost: Int { image.bytesPerRow * image.height }
    }

    private var entries: [Key: Prepared] = [:]
    private var recent: [Key] = []
    private var palettes: [String: AlbumPalette] = [:]
    private var paletteOrder: [String] = []
    private let limit = 40 << 20

    /// An already-decoded thumbnail arrives with its own diffusion, not a square placeholder. Its palette is
    /// frozen for the subsequent full-resolution image, so neither the ink nor the background flashes.
    func preview(_ key: Key, image: CGImage) -> Prepared? {
        guard !Task.isCancelled else { return nil }
        if let prepared = entries[key] { return prepared }
        guard let palette = palettes[key.url] ?? AlbumPaletteExtractor.extract(image),
              let surface = AlbumArtworkRenderer.render(image, palette: palette, pointWidth: Double(key.points),
                                                        pixelWidth: min(key.pixels, max(320, image.width))),
              !Task.isCancelled else { return nil }
        remember(palette, for: key.url)
        return Prepared(image: surface, palette: palette, aspect: Double(image.height) / Double(image.width))
    }

    func prepare(_ key: Key) async -> Prepared? {
        guard !Task.isCancelled else { return nil }
        if let cached = entries[key] {
            recent.removeAll { $0 == key }
            recent.append(key)
            return cached
        }
        guard let image = await ImagePipeline.shared.image(for: key.url, pixelEdge: key.pixels),
              !Task.isCancelled else { return nil }
        // Another waiter may have prepared the same image while this request was suspended.
        if let cached = entries[key] { return cached }
        // A palette is stable across screen rotation and image resolutions.
        guard let palette = palettes[key.url] ?? AlbumPaletteExtractor.extract(image) else { return nil }
        guard let surface = AlbumArtworkRenderer.render(image, palette: palette, pointWidth: Double(key.points), pixelWidth: key.pixels),
              !Task.isCancelled else { return nil }
        let prepared = Prepared(image: surface, palette: palette, aspect: Double(image.height) / Double(image.width))
        remember(palette, for: key.url)
        guard prepared.cost <= limit else { return prepared }
        entries[key] = prepared
        recent.removeAll { $0 == key }
        recent.append(key)
        while entries.values.reduce(0, { $0 + $1.cost }) > limit, recent.count > 1 {
            entries.removeValue(forKey: recent.removeFirst())
        }
        return prepared
    }

    private func remember(_ palette: AlbumPalette, for url: String) {
        guard palettes[url] == nil else { return }
        palettes[url] = palette
        paletteOrder.append(url)
        if paletteOrder.count > 128 { palettes.removeValue(forKey: paletteOrder.removeFirst()) }
    }

    func purge() {
        entries.removeAll()
        recent.removeAll()
        AlbumArtworkRenderer.context.clearCaches()
    }
}
