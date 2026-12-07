import SwiftUI
import YTMCore

/// The floating capsule over a playlist's cover: Share, then More. The system's Back button keeps the other side.
struct PlaylistNavigationControls: View {
    let page: Page
    let header: PageHeader
    let route: Route
    let model: PageModel
    /// Opens the rename or delete dialog of the account's own playlist.
    var edit: ((PlaylistDialog) -> Void)?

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
                    .accessibilityLabel("Share playlist")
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
                    // Renaming and deleting wait until the page is loaded whole, as they move its entries.
                    if let edit, app.ownPlaylist(model) != nil {
                        Divider()
                        PlaylistEditItems(header: header, model: model, edit: edit)
                    }
                    if let link = route.link { LinkItems(link: link, title: header.title) }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 22, weight: .semibold))
                        .frame(width: 50, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("More playlist options")
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 1)
            .glassEffect(.regular.interactive(), in: Capsule())
        }
    }
}

/// Renaming, privacy and deleting, which only the account's own playlists have.
struct PlaylistEditItems: View {
    let header: PageHeader
    let model: PageModel
    let edit: (PlaylistDialog) -> Void

    @Environment(AppModel.self) private var app

    var body: some View {
        Button("Rename") { edit(.rename) }
        Picker("Who can see it", selection: privacy) {
            ForEach(PlaylistPrivacy.allCases, id: \.self) { Text($0.title).tag($0) }
        }
        .pickerStyle(.inline)
        Button("Delete playlist", role: .destructive) { edit(.delete) }
    }

    /// Unknown shows as Private, as YouTube makes playlists.
    private var privacy: Binding<PlaylistPrivacy> {
        Binding(get: { header.privacy ?? .private }, set: { app.setPrivacy($0, in: model) })
    }
}

/// A playlist of the account's own has nothing to add to the library, so its third control offers what it really has:
/// playing, downloading, pinning, renaming and deleting once its entries are known, and its link.
struct PlaylistOwnMenu: View {
    let page: Page
    let header: PageHeader
    let route: Route
    let model: PageModel
    let edit: (PlaylistDialog) -> Void

    @Environment(AppModel.self) private var app

    var body: some View {
        if !page.headerTracks.isEmpty {
            Button("Play") { app.perform(.play, on: page) }
            Button("Shuffle") { app.perform(.shuffle, on: page) }
        }
        if let card = Card(pinning: route, header) {
            CardDownloadItem(card: card)
            PinItem(card: card)
        }
        if app.ownPlaylist(model) != nil {
            Divider()
            PlaylistEditItems(header: header, model: model, edit: edit)
        }
        if let link = route.link { LinkItems(link: link, title: header.title) }
    }
}

/// The bar takes its ink from the cover's colour, which the whole page sits on.
struct PlaylistNavigation: ViewModifier {
    let page: Page
    let header: PageHeader
    let route: Route
    let model: PageModel
    let appearance: PlaylistAppearance
    var edit: ((PlaylistDialog) -> Void)?

    func body(content: Content) -> some View {
        content
            .tint(appearance.isLight ? .black : .white)
            .navigationTitle("")
            .toolbarTitleDisplayMode(.inline)
            // Keeps the system's circular Back button and its interactive pop gesture.
            .toolbarRole(.editor)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbarColorScheme(appearance.scheme, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    PlaylistNavigationControls(page: page, header: header, route: route, model: model, edit: edit)
                        .environment(\.colorScheme, appearance.scheme)
                        .foregroundStyle(.primary)
                }
                .sharedBackgroundVisibility(.hidden)
            }
    }
}
