import CoreGraphics
import Foundation
import SwiftUI
import YTMCore

// Compiled inside the Lily app target, not in the package: it reads the app's own services and
// settings, which a package cannot import.
//
// This is the whole of what the design needs from the host beside the services it already calls, and
// each piece is here for a stated reason.

extension AppModel {
    /// The design's colours, from the app's own settings, artwork and the phone's appearance.
    ///
    /// Read per screen that asks, from the same settings the official theme reads, so the two can
    /// never disagree about the look, the accent or the artwork. The official `\.theme` is untouched
    /// and every official screen keeps reading it.
    var designTheme: DesignTheme {
        DesignTheme(settings: settings.value, artworkAccent: artwork?.vivid, system: appearance)
    }

    /// The design's own artwork colours: the host's `vivid` and its 4×4 `mesh`, plus the nine atmosphere
    /// regions the design's backdrop interpolates under the lyrics.
    ///
    /// The host's `ArtworkColours` carries the first two and not the third, so a design view reading
    /// `app.artwork?.atmosphere` was reading the host's type and would not compile. This is the design's own
    /// `DesignArtworkColours` — the checkpoint's type, unchanged but for its name — computed from the very image
    /// the host's colours come from.
    var designArtwork: DesignArtworkColours? { DesignArtworkStore.shared.colours }

    /// Follows the playing artwork, keeping the design's colours for it. Called from a `.task(id:)` on the screen
    /// that draws them, exactly as `followTheme` is called from RootView's.
    func followDesignArtwork() async {
        await DesignArtworkStore.shared.follow(player.current?.thumbnail)
    }
}

/// Follows the playing artwork and keeps the design's colours for it.
///
/// One computation per song, off the main actor, from the same decode the host's own colours come from:
/// `LyricCard.artwork(_:)` is the host's own lookup — any copy already in memory at the small edge, else a fetch at
/// `ImagePipeline.smallEdge`, which is the very key `AppModel.followArtwork(of:)` asks for — so this is a cache hit
/// rather than a second download. `DesignArtworkColours.of(_:)` then runs the host's own `ArtworkPalette.colours` and
/// `ArtworkPalette.atmosphere` over that same image. The vivid colour and the mesh are therefore the same values the
/// host's `ArtworkColours` holds for that song, from the same pixels at the same size, and the atmosphere is the
/// design's, computed by the same public API the design's own file calls.
///
/// What it is doing is a state, not a guess: an artwork is wanted, being fetched, computed, or known to be
/// unavailable, and only a completed one is remembered as done. A nil image is *not* recorded against its URL, so the
/// next request for the same artwork tries again; a cancelled load leaves the colours that were showing, so the
/// backdrop's crossfade still has both songs' colours to go between; and a result that lands after the song has
/// changed again is dropped rather than shown as the new song's.
@Observable
@MainActor
final class DesignArtworkStore {
    static let shared = DesignArtworkStore()

    /// Where the artwork for the design's colours has got to.
    enum Phase: Equatable {
        /// No artwork, so the design's backdrop falls back to the theme's panel, as the host's does when it has none.
        case idle
        /// Asked for, before the fetch begins.
        case wanted(String)
        /// The image is being fetched.
        case fetching(String)
        /// The image is had and the colours are being computed.
        case computing(String)
        /// The colours for this artwork, which are `colours`.
        case loaded(String)
        /// No image for it, which is not remembered as done: the same URL is tried again when next asked for.
        case unavailable(String)
        /// The image was had and the computation failed, which is not remembered either.
        case failed(String)
    }

    private(set) var colours: DesignArtworkColours?
    private(set) var phase = Phase.idle

    @ObservationIgnored private var load: Task<Void, Never>?

    /// Asks for `url`'s colours. The same artwork already had is not computed again, and one that is being
    /// fetched is waited on rather than fetched twice.
    func follow(_ url: String?) async {
        guard let url else {
            // No artwork at all: the host's own colours clear here too, so the design's backdrop shows its panel
            // rather than the last song's cover.
            load?.cancel()
            load = nil
            colours = nil
            phase = .idle
            return
        }
        switch phase {
        case .loaded(let done) where done == url && colours != nil:
            return
        case .wanted(let busy) where busy == url, .fetching(let busy) where busy == url,
             .computing(let busy) where busy == url:
            await load?.value
            return
        default:
            break
        }
        phase = .wanted(url)
        load?.cancel()
        let work = Task { [weak self] in
            guard let self else { return }
            phase = .fetching(url)
            guard let image = await LyricCard.artwork(url) else {
                // Not done: `unavailable` is not `loaded`, so the same thumbnail is tried again next time.
                guard !Task.isCancelled, case .fetching(let current) = phase, current == url else { return }
                phase = .unavailable(url)
                return
            }
            guard !Task.isCancelled else { return }
            phase = .computing(url)
            let made = await DesignArtworkColours.of(image)
            // Another song meanwhile: its request owns the store, and this result is dropped.
            guard !Task.isCancelled, case .computing(let current) = phase, current == url else { return }
            colours = made
            phase = .loaded(url)
        }
        load = work
        await work.value
    }
}

extension Route {
    /// Whether this route lists albums, for the design's page view to reorder them by artist.
    ///
    /// The design declared this beside its own `PageModel`, which is not installed: the host builds one `PageModel`
    /// per screen and the design's views read it, so the design's older copy is not in the build. The three members
    /// it declared that the host also has — `listsPlaylists`, `showsPinBadges` and `pagesOnScroll` — come from the
    /// host's own `PageModel.swift`, which this release also gives `sortsLibrary`, `listsUploads` and the rest. This
    /// one the host does not have: v1.0.8's `PageModel.swift` replaced it with `sortsLibrary` and `LibraryList`, and
    /// the design's `PageScreen` reads it, so it is declared here — the design's own definition, unchanged, in the
    /// adapter rather than in a second model. Declaring it here is not a redeclaration, which is why
    /// `scripts/lib/host_equivalence_audit.py` does not require it of the host and does not require it to be absent.
    var listsAlbums: Bool { self == .library || self == .libraryAlbums }
}

// The nine atmosphere regions the design's backdrop interpolates under its lyrics, from the artwork.
//
// `ArtworkPalette.atmosphere(_:)` was the host's own function for this, and the design's `ArtworkColours.of(_:)` called
// it. v1.0.8 removed it — its own `ArtworkColours` keeps `vivid` and `mesh` and nothing else — so the design's backdrop
// had nothing to compute the regions it exists for. This is that function, moved here unchanged: the same 16 × 16
// sRGB sample taken from the centre square, the same nine Gaussian-weighted regions on a 3 × 3 grid, the same
// `readable(rgb(h, min(s * 0.65, 0.32), 0.28 + l * 0.18), light: true)`, and the same `ArtworkPalette` helpers it
// called, all of which the host still has. The regions are therefore the design's own values, not an approximation
// of them. `Integration/profiles.json` points the design's one call at it.
nonisolated extension Continuation {
    /// Whether this is the Home feed's further shelves, which arrive a shelf at a time and fade in.
    ///
    /// The design declared this beside its own page content, as a private extension on `Continuation`; the adaptation
    /// removes extensions on host types, and the host's own copy of this test is private to its PageContent.swift, so
    /// the design's page could not reach it. This is the design's own test — `if case .shelves = self` — where both of
    /// its reads can see it.
    var designIsShelves: Bool {
        if case .shelves = self { true } else { false }
    }
}

nonisolated enum DesignAtmosphere {
    /// The nine regions, row by row from the top left.
    static func regions(of image: CGImage) -> [RGB] {
        let edge = 16
        let pixels = sample(image, edge: edge)
        return (0..<9).map { cell in
            let cx = Double(cell % 3) / 2
            let cy = Double(cell / 3) / 2
            var (r, g, b, weight) = (0.0, 0.0, 0.0, 0.0)
            for y in 0..<edge {
                for x in 0..<edge {
                    let dx = (Double(x) + 0.5) / Double(edge) - cx
                    let dy = (Double(y) + 0.5) / Double(edge) - cy
                    let w = exp(-(dx * dx + dy * dy) / (2 * 0.24 * 0.24))
                    let pixel = pixels[y * edge + x]
                    r += pixel.r * w
                    g += pixel.g * w
                    b += pixel.b * w
                    weight += w
                }
            }
            let (h, s, l) = hsl(RGB(r: r / weight, g: g / weight, b: b / weight))
            // `readable(_, light: true)` is `readable(_, look: .light)`, the host's own public entry point.
            return ArtworkPalette.readable(rgb(h, min(s * 0.65, 0.32), 0.28 + l * 0.18), look: .light)
        }
    }

    /// The host's `ArtworkPalette.hsl`, which is internal to YTMCore and so cannot be called from the app target.
    /// Copied character for character; the adapter imports the module but not its private helpers.
    private static func hsl(_ colour: RGB) -> (h: Double, s: Double, l: Double) {
        let (r, g, b) = (colour.r, colour.g, colour.b)
        let high = max(r, g, b)
        let low = min(r, g, b)
        let l = (high + low) / 2
        let d = high - low
        if d < 1e-6 { return (0, 0, l) }
        let s = d / (1 - abs(2 * l - 1))
        let h = if high == r {
            remainder((g - b) / d, 6)
        } else if high == g {
            (b - r) / d + 2
        } else {
            (r - g) / d + 4
        }
        return (h * 60, s, l)
    }

    /// The host's `ArtworkPalette.rgb`, and its `euclideanRemainder`, for the same reason.
    private static func rgb(_ h: Double, _ s: Double, _ l: Double) -> RGB {
        let c = (1 - abs(2 * l - 1)) * s
        let x = c * (1 - abs(remainder(h / 60, 2) - 1))
        let m = l - c / 2
        let (r, g, b): (Double, Double, Double) = switch Int(h / 60) {
        case 0: (c, x, 0)
        case 1: (x, c, 0)
        case 2: (0, c, x)
        case 3: (0, x, c)
        case 4: (x, 0, c)
        default: (c, 0, x)
        }
        return RGB(r: r + m, g: g + m, b: b + m)
    }

    private static func remainder(_ value: Double, _ divisor: Double) -> Double {
        let remainder = value.truncatingRemainder(dividingBy: divisor)
        return remainder < 0 ? remainder + divisor : remainder
    }

    /// The centre square scaled to `edge` × `edge` in sRGB, black where it can't be drawn — the host's own sample,
    /// whose `ArtworkPalette.sample` is private and so cannot be called from here.
    private static func sample(_ image: CGImage, edge: Int) -> [RGB] {
        var bytes = [UInt8](repeating: 0, count: edge * edge * 4)
        bytes.withUnsafeMutableBytes { buffer in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(
                      data: buffer.baseAddress, width: edge, height: edge, bitsPerComponent: 8,
                      bytesPerRow: edge * 4, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
                  )
            else { return }
            context.interpolationQuality = .high
            let scale = Double(edge) / Double(min(image.width, image.height))
            let width = Double(image.width) * scale
            let height = Double(image.height) * scale
            context.draw(image, in: CGRect(x: (Double(edge) - width) / 2, y: (Double(edge) - height) / 2, width: width, height: height))
        }
        return stride(from: 0, to: bytes.count, by: 4).map {
            RGB(r: Double(bytes[$0]) / 255, g: Double(bytes[$0 + 1]) / 255, b: Double(bytes[$0 + 2]) / 255)
        }
    }
}

// The official screens and controls the design's own pages do not draw, given a way in from the page nearest
// to them. Every one of them is the host's own implementation, called through the host's own route or its own
// view: nothing here reimplements a capability, and nothing here is a copy of one. The design's views are not
// edited to reach them — `Integration/profiles.json` inserts this one view into the design's Library lead, and
// that insertion is the whole of the connection.

struct DesignHostEntries: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        VStack(alignment: .leading, spacing: DesignLibraryMetrics.cardGap) {
            // The account's folders, each opening the host's own FolderScreen.
            if !app.folders.isEmpty {
                DesignLibraryCard {
                    ForEach(app.folders) { folder in
                        DesignLibraryRow(title: folder.name, route: .folder(folder.id))
                    }
                }
            }
            // Replay draws the host's own ReplayScreen, which carries its history import with it; Your files is
            // the host's file list and importer; Release Radar is its own screen. All three are routes the host
            // already declares and already builds.
            DesignLibraryCard {
                DesignLibraryRow(title: String(localized: "Replay"), route: .replay)
                DesignLibraryRow(title: String(localized: "Your files"), route: .yourFiles)
                DesignLibraryRow(title: String(localized: "Release Radar"), route: .releaseRadar)
            }
            // The host's own import button: a CSV from Files, or a Spotify playlist.
            ImportPlaylistButton()
        }
    }
}

// Every route the tab stack pushes, decided by the route and not by the file it lands in. The design draws the
// screens it was drawn for — the player's pages, albums, singles and EPs, playlists, artists, Library and its
// lists, Home, Explore, Search and History — and every other route keeps the host's own screen, exactly as the
// host's `TabRoot` would have built it. An official version that adds a route therefore keeps its own
// presentation unless somebody adds it here on purpose, which is the opposite of falling into a design page by
// being unknown.

struct DesignRouteScreen: View {
    let route: Route

    var body: some View {
        switch route {
        case .home, .explore, .library, .history, .search,
             .album, .playlist, .artist,
             .libraryPlaylists, .libraryAlbums, .libraryArtists, .librarySongs:
            DesignPageScreen(route: route)
        default:
            PageScreen(route: route)
        }
    }
}

// The host's own lyric sharing, given the selection its panel offers. The host's sheet is opened from its panel by
// picking a line, tapping the lines after it up to five, and pressing Share; that panel is the design's, so this is
// the same flow over the same lines, in a sheet of our own that draws none of the phrases and touches none of the
// animations. What it hands back is `app.shareLyrics(_:run:)` — the host's method — so the card, the video, the
// export and their errors are all still the host's.

@Observable
@MainActor
final class DesignLyricSharePickerState {
    static let shared = DesignLyricSharePickerState()
    var shown = false
}

struct DesignLyricSharePicker: View {
    @Environment(AppModel.self) private var app
    @Environment(\.designTheme) private var theme
    @Environment(\.dismiss) private var dismiss

    @State private var start: Int?
    @State private var end: Int?

    /// The host's own limit on a shared run, as its panel says: "Pick up to five lines".
    private static let limit = 5

    var body: some View {
        NavigationStack {
            Group {
                if case .loaded(let lyrics) = app.player.lyrics, !lyrics.lines.isEmpty {
                    lines(lyrics)
                } else {
                    Text("This song has no lines to share.")
                        .scaledFont(15)
                        .foregroundStyle(theme.textSecondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .background(theme.panel)
            .navigationTitle("Share lyrics")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Share") { share() }
                        .disabled(start == nil)
                }
            }
        }
        .tint(theme.accent)
        .preferredColorScheme(theme.colorScheme)
        .cappedTypeSize()
    }

    private func lines(_ lyrics: Lyrics) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 2) {
                ForEach(lyrics.lines.indices, id: \.self) { index in
                    let line = lyrics.lines[index]
                    if !line.isEmpty {
                        Button { pick(index) } label: {
                            Text(line)
                                .scaledFont(17)
                                .foregroundStyle(chosen(index) ? theme.onColour : theme.text)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background {
                                    if chosen(index) {
                                        RoundedRectangle(cornerRadius: 10, style: .continuous).fill(theme.accent)
                                    }
                                }
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(chosen(index) ? .isSelected : [])
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
    }

    /// The first tap starts the run; each tap after it moves the end, and past the limit the run starts again
    /// from the line just tapped, which is what the host's own picking does.
    private func pick(_ index: Int) {
        guard let start else {
            self.start = index
            end = index
            return
        }
        let low = min(start, index)
        let high = max(start, index)
        if high - low + 1 > Self.limit {
            self.start = index
            end = index
            return
        }
        self.start = low
        end = high
    }

    private func chosen(_ index: Int) -> Bool {
        guard let start, let end else { return false }
        return index >= min(start, end) && index <= max(start, end)
    }

    private func share() {
        guard case .loaded(let lyrics) = app.player.lyrics, let start, let end else { return }
        let run = min(start, end)...max(start, end)
        dismiss()
        // After this sheet is on its way out, so the host's own sheet has somewhere to open.
        Task { await app.shareLyrics(lyrics, run: run) }
    }
}


