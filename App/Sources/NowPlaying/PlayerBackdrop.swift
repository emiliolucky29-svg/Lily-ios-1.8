import SwiftUI
import YTMCore

/// The colour behind the player, taken from the art on screen: its fields in service of the cover, and under the
/// lyrics reduced to a few broad ones that drift slowly with the music.
struct PlayerBackdrop: View {
    /// The lyrics' calm version, quiet enough to read over.
    let calmed: Bool
    var lyrics = false

    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The far end of the drift, which playback starts and stopping settles.
    @State private var drifted = false

    private static let edge = ArtworkPalette.meshEdge
    private static let points = (0..<edge * edge).map { cell in
        SIMD2(Float(cell % edge), Float(cell / edge)) / Float(edge - 1)
    }

    var body: some View {
        PlayerBackdropBlend(showsLyrics: lyrics) {
            if let mesh = app.artwork?.mesh, mesh.count == Self.edge * Self.edge {
                if calmed { broad(mesh) } else { fields(mesh) }
            } else {
                theme.panel
            }
        } lyrics: {
            atmosphere
                .overlay {
                    LinearGradient(
                        stops: LyricsLayout.backdropShade.map {
                            Gradient.Stop(color: .black.opacity($0.opacity), location: $0.location)
                        },
                        startPoint: .top, endPoint: .bottom
                    )
                }
        }
        // The slow drift, a few points either way, and a longer crossfade from one song's colours to the next.
        // Always larger than the screen: at 1.04 the overhang is ~8 pt a side, more than the 6 pt the drift moves by,
        // so no edge of the window can show through whatever the drift's position.
        .scaleEffect(reduceMotion ? 1.04 : drifted ? 1.07 : 1.04)
        .offset(x: reduceMotion ? 0 : drifted ? 6 : -6, y: reduceMotion ? 0 : drifted ? -4 : 4)
        .animation(drift, value: drifted)
        .animation(reduceMotion ? nil : .easeInOut(duration: lyrics ? LyricsLayout.backdropCrossfade : 0.9), value: app.artwork)
        .onChange(of: app.player.isPlaying, initial: true) { _, playing in
            drifted = playing
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }

    private var drift: Animation? {
        if reduceMotion { return nil }
        return !app.player.isPlaying
            ? .easeOut(duration: 1.6)
            : .easeInOut(duration: LyricsLayout.backdropCycle).repeatForever(autoreverses: true)
    }

    /// The artwork's interior as well as its edges. Broad overlapping samples already discard recognisable detail;
    /// interpolation supplies the continuous wash without blurring a full-resolution image each frame.
    @ViewBuilder private var atmosphere: some View {
        if let colours = app.artwork?.atmosphere, colours.count == 9 {
            MeshGradient(
                width: 3, height: 3,
                points: [
                    SIMD2(0, 0), SIMD2(0.48, 0), SIMD2(1, 0),
                    SIMD2(0, 0.52), SIMD2(0.54, 0.47), SIMD2(1, 0.51),
                    SIMD2(0, 1), SIMD2(0.51, 1), SIMD2(1, 1),
                ],
                colors: colours.map { Color(rgb: $0) }
            )
        } else {
            // Neutral rather than the last song's colour, or a black void, while artwork is absent.
            Color(white: 0.30)
        }
    }

    /// Under the cover, the art's own colours, darkened only from where the controls begin, so the surface the title
    /// sits on is still the cover's and no band shows where its foot fades out.
    private func fields(_ mesh: [RGB]) -> some View {
        let colours = mesh.enumerated().map { cell, colour in
            let row = Double(cell / Self.edge) / Double(Self.edge - 1)
            return theme.tint(colour.darker(max(0, row - 0.4) * 0.85))
        }
        return MeshGradient(width: Self.edge, height: Self.edge, points: Self.points, colors: colours)
    }

    /// Under the lyrics, the art's four corners kept as fields of their own, so the song's colours are felt without its
    /// detail being read.
    private func broad(_ mesh: [RGB]) -> some View {
        let last = Self.edge - 1
        let corners = [0, last, last * Self.edge, last * Self.edge + last].map { theme.tint(mesh[$0]) }
        return MeshGradient(
            width: 2, height: 2,
            points: [SIMD2(0, 0), SIMD2(1, 0), SIMD2(0, 1), SIMD2(1, 1)],
            colors: corners
        )
        // Steadies the contrast the lyrics and controls are read on.
        .overlay(theme.panel.opacity(theme.isLight ? 0.22 : 0.16))
    }
}
