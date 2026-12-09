import SwiftUI
import YTMCore

struct RootView: View {
    @Environment(AppModel.self) private var app
    @Namespace private var transition

    var body: some View {
        @Bindable var app = app
        TabView(selection: $app.tab) {
            Tab(value: AppTab.home) {
                TabRoot(tab: .home, transition: transition) { PageScreen(route: .home) }
            } label: {
                TabLabel(title: "Home", symbol: app.tab == .home ? "house.fill" : "house")
            }
            Tab(value: AppTab.library) {
                TabRoot(tab: .library, transition: transition) { LibraryScreen() }
            } label: {
                TabLabel(title: "Library", symbol: "music.note.list")
            }
            // History lives inside Library, and behind Home's header, so its old tab's page keeps that route.
            Tab(value: AppTab.search, role: .search) {
                TabRoot(tab: .search, transition: transition) { SearchScreen() }
            }
        }
        // Asked for when it is wanted: a magnifier in the bar until then, as iOS 26 keeps search back.
        .searchable(text: $app.searchQuery, isPresented: $app.isSearching, prompt: "Artists, songs, albums")
        .searchToolbarBehavior(.minimize)
        .tabViewSearchActivation(.searchTabSelection)
        .sheet(item: presented { $0 != .nowPlaying }) { sheet in
            SheetContent(sheet: sheet, transition: transition)
        }
        // Full screen rather than a sheet, so a swipe down is the zoom's own close, not a slide away then a zoom.
        .fullScreenCover(item: presented { $0 == .nowPlaying }) { sheet in
            SheetContent(sheet: sheet, transition: transition)
        }
        .environment(\.theme, app.theme)
        .preferredColorScheme(app.theme.preferredScheme)
        .tint(app.theme.accent)
        .task { await app.followTheme() }
        .task { await app.followMirroredSettings() }
        // NSCache needn't let go of anything when memory runs short, so the artwork Back or a scroll would reuse goes.
        .task {
            for await _ in NotificationCenter.default.notifications(named: UIApplication.didReceiveMemoryWarningNotification) {
                ImagePipeline.shared.purge(keeping: app.player.current?.thumbnail)
            }
        }
        .modifier(FollowPlayer())
        .modifier(FollowAppearance())
        .modifier(HingeCheck())
    }

    private func presented(_ shows: @escaping (AppSheet) -> Bool) -> Binding<AppSheet?> {
        Binding {
            app.sheet.flatMap { shows($0) ? $0 : nil }
        } set: { sheet in
            if sheet == nil, let current = app.sheet, shows(current) { app.sheet = nil }
        }
    }
}

/// Apart from RootView, so a song change re-runs this rather than the whole tab tree.
private struct FollowPlayer: ViewModifier {
    @Environment(AppModel.self) private var app

    func body(content: Content) -> some View {
        content
            .task(id: app.player.current?.thumbnail) { await app.followArtwork(of: app.player.current?.thumbnail) }
            .onChange(of: app.player.libraryRevision) { app.libraryChanged() }
            .onChange(of: app.player.downloads.isActive) { _, active in app.keepDownloading(active) }
    }
}

/// Apart from RootView, so an appearance change re-runs this rather than the whole tab tree.
private struct FollowAppearance: ViewModifier {
    @Environment(AppModel.self) private var app
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content.onChange(of: colorScheme, initial: true) { app.appearance = colorScheme }
    }
}

/// The tab bar's own glyphs, drawn from SF Symbols rather than the app's Material paths, so they take the bar's
/// tint and weight as the system's tabs do.
private struct TabLabel: View {
    let title: String
    let symbol: String

    var body: some View {
        Label(title, systemImage: symbol)
    }
}

/// Each with the toast over it, since a sheet covers the tabs' own.
private struct SheetContent: View {
    let sheet: AppSheet
    let transition: Namespace.ID

    @Environment(AppModel.self) private var app

    var body: some View {
        Group {
            switch sheet {
            case .nowPlaying:
                NowPlayingScreen()
                    .navigationTransition(.zoom(sourceID: app.tab, in: transition))
            case .settings:
                SettingsScreen()
            case .signIn:
                SignInScreen(site: .google) { cookies in
                    try await GoogleAuth.shared.signIn(cookies: cookies)
                    Task { await app.accountChanged() }
                }
            case .spotifySignIn:
                SignInScreen(site: .spotify) { cookie in
                    try await MotionArtwork.shared.signInToSpotify(cookie: cookie)
                    app.player.refreshMotion()
                }
            case .addToPlaylist(let track):
                PlaylistPickerSheet(track: track)
            }
        }
        .overlay(alignment: .bottom) { ToastView() }
        .cappedTypeSize()
    }
}
