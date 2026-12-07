import SwiftUI

/// A debug-only comparison entry on the hero. Release has neither a gesture nor a diagnostic sheet.
struct AlbumArtworkComparison: ViewModifier {
    let url: String?
    let palette: AlbumPalette
    let width: CGFloat
    let scale: CGFloat

    #if DEBUG
    @State private var showing = false
    #endif

    func body(content: Content) -> some View {
        #if DEBUG
        content.contextMenu {
            Button("Compare artwork pipeline (Debug)") { showing = true }
        }
        .sheet(isPresented: $showing) {
            AlbumArtworkComparisonSheet(url: url, palette: palette, width: width, scale: scale)
        }
        #else
        content
        #endif
    }
}

#if DEBUG
import ImageIO
import UniformTypeIdentifiers
import YTMCore

private struct AlbumArtworkComparisonSheet: View {
    let url: String?
    let palette: AlbumPalette
    let width: CGFloat
    let scale: CGFloat
    @Environment(\.dismiss) private var dismiss
    @State private var entries: [AlbumComparisonEntry] = []
    @State private var finished = false

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 24) {
                    Text("Same input, palette, dimensions and 45-point radius. Compare 4 (extension off) with 5 (extension at full strength) and 7 (production) to judge the tint behind the title. 2 and 3 isolate the artwork from the filter. These are actual Core Image renders on this device.")
                        .font(.caption).padding()
                    if !finished { ProgressView("Rendering comparisons…") }
                    if finished && entries.isEmpty { Text("Core Image could not render these comparisons.") }
                    ForEach(entries) { entry in
                        VStack(alignment: .leading) {
                            Text(entry.id).font(.headline)
                            Image(decorative: entry.image, scale: 1).resizable().scaledToFit()
                            Text(entry.detail).font(.caption2).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            ShareLink(item: entry.file) { Label("Export PNG", systemImage: "square.and.arrow.up") }
                        }
                    }
                }
                .padding(.horizontal, 16)
            }
            .navigationTitle("Artwork diagnostics")
            .toolbar { Button("Done") { dismiss() } }
            .task {
                entries = await AlbumComparisonEntry.render(url: url, palette: palette, width: Double(width), scale: Double(scale))
                finished = true
            }
        }
    }
}

private nonisolated struct AlbumComparisonEntry: Identifiable, Sendable {
    let id: String
    let detail: String
    let image: CGImage
    let file: URL

    /// Largest channel difference from the palette's own solid colour, sampled at three heights below the
    /// photograph. Objective and reproducible on the device, where Core Image does render.
    static func deviation(_ image: CGImage, palette: AlbumPalette, width: Double) -> String {
        guard let data = image.dataProvider?.data, let bytes = CFDataGetBytePtr(data) else { return "" }
        var parts: [String] = []
        for fraction in [0.95, 1.02, 1.10] {
            let y = min(image.height - 1, max(0, Int(fraction * width)))
            var difference = 0.0
            var count = 0
            for x in stride(from: 0.15, through: 0.85, by: 0.1) {
                let i = y * image.bytesPerRow + min(image.width - 1, Int(x * width)) * 4
                difference = max(difference, abs(Double(bytes[i]) / 255 - palette.background.r),
                                 abs(Double(bytes[i + 1]) / 255 - palette.background.g),
                                 abs(Double(bytes[i + 2]) / 255 - palette.background.b))
                count += 1
            }
            if count > 0 { parts.append(String(format: "%.2fW %.3f", fraction, difference)) }
        }
        return parts.isEmpty ? "No samples" : "Distance from the page colour: " + parts.joined(separator: " · ")
    }

    @concurrent
    static func render(url: String?, palette: AlbumPalette, width: Double, scale: Double) async -> [Self] {
        guard let url, let input = await ImagePipeline.shared.image(for: url, pixelEdge: min(1440, Int(width * scale))) else { return [] }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        do { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) } catch { return [] }
        let modes: [(String, AlbumArtworkRenderer.Composition)] = [
            ("1 — chromatic extension alone (unchanged colours)", .fieldOnly),
            ("2 — artwork with alpha, no blur", .alphaOnly),
            ("3 — blur without opacity masks", .blurOnly),
            ("4 — complete, extension disabled", .noField),
            ("5 — complete, extension at full strength", .unreducedField),
            ("6 — previous pipeline", .original),
            ("7 — production: extension as a tint", .alphaAware),
        ]
        var entries: [Self] = []
        for (name, mode) in modes {
            guard !Task.isCancelled else { return [] }
            guard let image = AlbumArtworkRenderer.render(input, palette: palette, pointWidth: width,
                                                          pixelWidth: min(1440, Int(width * scale)), composition: mode) else { continue }
            let file = folder.appendingPathComponent("\(entries.count).png")
            guard let destination = CGImageDestinationCreateWithURL(file as CFURL, UTType.png.identifier as CFString, 1, nil) else { continue }
            CGImageDestinationAddImage(destination, image, nil)
            guard CGImageDestinationFinalize(destination) else { continue }
            entries.append(Self(id: name, detail: deviation(image, palette: palette, width: width), image: image, file: file))
        }
        return entries
    }
}
#endif
