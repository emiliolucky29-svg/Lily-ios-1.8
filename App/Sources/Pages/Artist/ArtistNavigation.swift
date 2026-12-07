import SwiftUI
import YTMCore

/// The hero's glass capsule: Share on the left, More on the right, over the photograph. The system's own Back button
/// is kept at the other side.
struct ArtistNavigationControls: View {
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
                            .frame(width: 54, height: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Share artist")
                }
                Menu {
                    if !page.headerTracks.isEmpty {
                        Button("Play") { app.perform(.play, on: page) }
                        Button("Shuffle") { app.perform(.shuffle, on: page) }
                    }
                    if header.radioId != nil {
                        Button("Start radio") { app.perform(.radio, on: page) }
                    }
                    if header.subscribed != nil, header.channelId != nil {
                        Button(header.subscribed == true ? "Unsubscribe" : "Subscribe") {
                            app.toggleInLibrary(subscribe: true, in: model)
                        }
                    }
                    if let card = Card(pinning: route, header) {
                        PinItem(card: card)
                        if let artist = card.artist { BlockItem(artist: artist) }
                    }
                    if let link = route.link { LinkItems(link: link, title: header.title) }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 22, weight: .semibold))
                        .frame(width: 54, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("More artist options")
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 1)
            .glassEffect(.regular.interactive(), in: Capsule())
        }
    }
}

/// The status and navigation bar take their ink from the top of the photograph, not from the page colour below it.
@Observable
final class ArtistChrome {
    var band = 0
}

struct ArtistNavigation: ViewModifier {
    let page: Page
    let header: PageHeader
    let route: Route
    let model: PageModel
    let palette: AlbumPalette
    let aspect: Double
    let chrome: ArtistChrome

    private var scheme: ColorScheme {
        guard chrome.band < palette.bands.count else { return palette.isLight ? .light : .dark }
        let index = max(0, chrome.band)
        let depth = Double(index) / 24 * aspect - aspect + 1
        let colour = palette.bands[index].mixed(
            palette.field(x: 0.5, depth: depth), AlbumPalette.smooth((depth - 0.86) / 0.18)
        )
        return colour.contrast(.black) >= colour.contrast(.white) ? .light : .dark
    }

    func body(content: Content) -> some View {
        content
            .tint(scheme == .light ? .black : .white)
            .navigationTitle("")
            .toolbarTitleDisplayMode(.inline)
            // Keeps the system's circular Back button and its interactive pop gesture.
            .toolbarRole(.editor)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbarColorScheme(scheme, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    ArtistNavigationControls(page: page, header: header, route: route, model: model)
                        .environment(\.colorScheme, scheme)
                        .foregroundStyle(.primary)
                }
                .sharedBackgroundVisibility(.hidden)
            }
    }
}
