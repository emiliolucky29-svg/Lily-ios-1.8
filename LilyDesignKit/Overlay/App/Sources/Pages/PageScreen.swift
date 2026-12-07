import SwiftUI
import YTMCore

/// Builds its model in its own body, not the parent's, so what building it reads (the account, and
/// the history for Home) never re-runs the tab tree or Search.
struct PageScreen: View {
    let route: Route
    /// Drawn at the top of the page's own scroll, as Library's title, filters and shortcuts.
    var lead: AnyView?

    @Environment(AppModel.self) private var app

    var body: some View {
        // Home's title and account button are its own, at the top of its page, so no bar sits above them; Search's
        // field is in the tab bar, and its results follow the scopes with no bar over them.
        PageBody(route: route, lead: lead, app: app)
            .toolbar(hidesBar ? .hidden : .automatic, for: .navigationBar)
    }

    private var hidesBar: Bool {
        if route == .home { return true }
        if case .search = route { return true }
        return false
    }
}

private struct PageBody: View {
    let route: Route
    let lead: AnyView?

    @State private var model: PageModel
    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The app went to the background with the page on screen, so the next visit is a return to the app, not the page.
    @State private var backgrounded = false

    /// A new account or a return from the background, as Home may have aged; Control Centre and the like leave the app
    /// in the foreground.
    private struct Visit: Hashable {
        let account: Int
        let foreground: Bool
    }

    init(route: Route, lead: AnyView? = nil, app: AppModel) {
        self.route = route
        self.lead = lead
        _model = State(initialValue: PageModel(route: route, app: app))
    }

    /// Album, playlist and artist pages lead with their own artwork, so they neither rise nor drop as a list does.
    private var isArtworkPage: Bool {
        switch route {
        case .album, .artist, .playlist: true
        default: false
        }
    }

    /// Said while an artwork page prepares its cover, so the wait explains itself.
    private var loadingLabel: String {
        switch route {
        case .album: "Loading album"
        case .playlist: "Loading playlist"
        default: "Loading artist"
        }
    }

    var body: some View {
        ZStack {
            switch model.phase {
            case .loading:
                if isArtworkPage {
                    ProgressView().tint(.white)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .accessibilityLabel(loadingLabel)
                } else {
                    PageStatus(phase: .loading(route), tint: Theme.routeTint(route))
                        // Gone before the page is clear enough for the two to show through each other.
                        .transition(.asymmetric(insertion: .opacity, removal: .opacity.animation(.linear(duration: 0.18))))
                }
            case .failed(let message):
                PageStatus(phase: .failed(message: message) {
                    Task { await model.retry(in: app) }
                }, tint: Theme.routeTint(route))
                .environment(\.theme, isArtworkPage ? Theme(album: .placeholder) : theme)
            case .loaded(let page):
                Group {
                    if case .search = route {
                        // Search's results are one list of rows, as Apple Music sets them.
                        SearchResults(page: page, model: model)
                    } else if case .artist = route, let header = page.header {
                        ArtistDetailView(page: page, header: header, route: route, model: model)
                    } else if case .album = route, let header = page.header {
                        AlbumDetailView(page: page, header: header, route: route, model: model)
                    } else if case .playlist = route, let header = page.header {
                        PlaylistDetailView(page: page, header: header, route: route, model: model)
                    } else if route == .history, let header = page.header {
                        // The account's own history opens as a playlist does, from its first songs.
                        TrackCollectionScreen(page: page, header: header, route: route, model: model)
                    } else {
                        PageContent(page: page, route: route, model: model, lead: lead)
                    }
                }
                // Rising, it reads as arriving rather than switched on.
                .transition(isArtworkPage ? .identity : .asymmetric(
                    insertion: (reduceMotion ? AnyTransition.opacity : .opacity.combined(with: .offset(y: 16)))
                        .animation(.easeOut(duration: PageContent.arrival)),
                    removal: .opacity.animation(.easeOut(duration: 0.16))
                ))
            }
        }
        // Still behind the rising page, so nothing shows through the gap it leaves.
        .background { ((isArtworkPage ? AlbumPalette.placeholder.background.color : route == .home ? theme.home : theme.panel)).ignoresSafeArea() }
        .animation(isArtworkPage ? nil : .easeOut(duration: 0.3), value: model.page != nil)
        .task(id: Visit(account: app.accountGeneration, foreground: scenePhase != .background)) {
            guard scenePhase != .background else {
                backgrounded = true
                return
            }
            let returning = backgrounded
            backgrounded = false
            await model.appear(in: app, returning: returning)
        }
        // Completes the page while it is on screen, so Home is saved whole.
        .task(id: model.step) {
            if !route.pagesOnScroll { await model.loadMore(in: app) }
        }
        // Read only where used: pins lead Library, albums may go by artist, and a saved queue joins its playlists.
        .onChange(of: route == .library ? app.pinned : []) { model.rearrange(in: app) }
        .onChange(of: route.listsAlbums && app.albumsByArtist) { model.rearrange(in: app) }
        .onChange(of: route.listsPlaylists ? app.playlistsAdded : 0) { model.adoptCached(in: app) }
    }
}
