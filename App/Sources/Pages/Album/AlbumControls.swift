
import SwiftUI
import YTMCore

struct AlbumNavigationControls: View {
    let page: Page
    let header: PageHeader
    let route: Route
    let model: PageModel

    @Environment(AppModel.self) private var app

    var body: some View {
        GlassEffectContainer {
            HStack(spacing: 0) {
                if let link = route.link, let url = URL(string: link) {
                    ShareLink(item: url, preview: SharePreview(header.title)) {
                        Image(systemName: "square.and.arrow.up")
                            .font(.system(size: 21))
                            .frame(width: 50, height: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Share album")
                }
                Menu {
                    if !page.headerTracks.isEmpty {
                        Button("Play") { app.perform(.play, on: page) }
                        Button("Shuffle") { app.perform(.shuffle, on: page) }
                    }
                    if header.radioId != nil {
                        Button("Start radio") { app.perform(.radio, on: page) }
                    }
                    if header.saved != nil, header.playlistId != nil {
                        Button(header.saved == true ? "Remove from library" : "Save to library") {
                            app.toggleInLibrary(subscribe: false, in: model)
                        }
                    }
                    if let card = Card(pinning: route, header) {
                        CardDownloadItem(card: card)
                        PinItem(card: card)
                    }
                    if let artist = page.headerTracks.first?.artists.first { BlockItem(artist: artist) }
                    if let link = route.link { LinkItems(link: link, title: header.title) }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 22, weight: .semibold))
                        .frame(width: 50, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("More album options")
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 1)
            .glassEffect(.regular.interactive(), in: Capsule())
        }
    }
}

struct AlbumPlaybackControls: View {
    let page: Page
    let header: PageHeader
    let model: PageModel
    let appearance: AlbumAppearance

    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .body) private var height: CGFloat = 48

    var body: some View {
        HStack(spacing: 14) {
            Button { app.perform(.shuffle, on: page) } label: {
                Image(systemName: "shuffle")
                    .font(.system(size: 22, weight: .medium))
                    .frame(width: 48, height: max(48, height))
                    .background(appearance.secondaryButtonBackground, in: Capsule())
            }
            .accessibilityLabel("Shuffle album")
            .disabled(page.headerTracks.isEmpty && header.shufflePlaylistId == nil)
            FeedbackButton(feedback: .play) { app.perform(.play, on: page) } label: {
                Label("Play", systemImage: "play.fill")
                    .scaledFont(17, weight: .semibold)
                    .frame(minHeight: max(48, height))
                    .frame(width: 160)
                    .foregroundStyle(appearance.primaryButtonForeground)
                    .background(appearance.primaryButtonBackground, in: Capsule())
            }
            .disabled(page.headerTracks.isEmpty)
            Button {
                if !app.isSignedIn { app.sheet = .signIn }
                else if header.saved != nil { app.toggleInLibrary(subscribe: false, in: model) }
                else { app.showToast("Library status unavailable. Try refreshing this album.") }
            } label: {
                Image(systemName: header.saved == true ? "checkmark" : "plus")
                    .font(.system(size: 23, weight: .medium))
                    .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                    .frame(width: 48, height: max(48, height))
                    .background(appearance.secondaryButtonBackground, in: Capsule())
            }
            .disabled(header.playlistId == nil)
            .accessibilityLabel(header.saved == true ? "Remove album from library" : "Add album to library")
        }
        .foregroundStyle(appearance.primary)
        .buttonStyle(.plain)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: header.saved)
        .frame(maxWidth: .infinity)
    }
}


/// Scroll invalidates only navigation chrome, not the track list or the hero's image processing.
@Observable
final class AlbumChrome {
    var band = 0
}

struct AlbumNavigation: ViewModifier {
    let page: Page
    let header: PageHeader
    let route: Route
    let model: PageModel
    let palette: AlbumPalette
    let aspect: Double
    let chrome: AlbumChrome

    private var scheme: ColorScheme {
        guard chrome.band < palette.bands.count else { return palette.isLight ? .light : .dark }
        let index = max(0, chrome.band)
        let depth = Double(index) / 24 * aspect - aspect + 1
        let colour = palette.bands[index].mixed(palette.field(x: 0.5, depth: depth), AlbumPalette.smooth((depth - 0.86) / 0.18))
        return colour.contrast(.black) >= colour.contrast(.white) ? .light : .dark
    }

    func body(content: Content) -> some View {
        content
            .tint(scheme == .light ? .black : .white)
            .navigationTitle("")
            .toolbarTitleDisplayMode(.inline)
            // Keep the native circular Back button and interactive pop gesture.
            .toolbarRole(.editor)
            .toolbarBackground(.hidden, for: .navigationBar)
            // The system status/navigation appearance follows the artwork's top, not the list's background.
            .toolbarColorScheme(scheme, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    AlbumNavigationControls(page: page, header: header, route: route, model: model)
                        .environment(\.colorScheme, scheme)
                        .foregroundStyle(.primary)
                }
                .sharedBackgroundVisibility(.hidden)
            }
    }
}
