import SwiftUI
import YTMCore
import YTMPlayback

struct PageContent: View {
    let page: Page
    let route: Route
    /// Nil for a page held on the device, as the songs played are.
    var model: PageModel?
    /// Drawn above everything the page itself has, as Library's title, filters and shortcuts.
    var lead: AnyView?

    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @Environment(\.displayScale) private var displayScale
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var frame = Frame()
    @State private var position = ScrollPosition(edge: .top)
    @State private var sticky = StickyTitleState()
    @State private var backdrop: PageBackdrop?
    @State private var isWide = false
    @State private var dialog: PlaylistDialog?
    @State private var newName = ""
    /// Past its own fade in.
    @State private var arrived = false
    /// The page awaits a further step; set after each change, so the change still reads the page before it.
    @State private var stepDue = false

    /// How long a loaded page takes to fade in over its skeleton (`PageScreen`).
    static let arrival = 0.45

    /// So a page opened again starts in its colour. Keyed by URL and a banner's width, which its frost is cut to; the
    /// height isn't known until the header is measured, and doesn't change it.
    private static var backdrops: [String: PageBackdrop] = [:]

    /// The scroll view's width, the bar's height over it, and the column iPhone Duo keeps its tabs in down one side.
    private nonisolated struct Frame: Equatable {
        var width: CGFloat = 0
        var top: CGFloat = 0
        var side: CGFloat = 0
    }

    private nonisolated struct TintSource: Hashable {
        let url: String
        let pixels: Int
        let width: Int?

        var key: String { width.map { "\(url):w\($0)" } ?? url }
    }

    var body: some View {
        // Not a Group, so a change of layout doesn't restart the tasks below.
        ZStack {
            if #available(iOS 27.1, *), let header = splitHeader {
                ArrangementView {
                    // At the foot of its half, under the thumb, unless it is too tall to fit.
                    ViewThatFits(in: .vertical) {
                        headerView(header).frame(maxHeight: .infinity, alignment: .bottom)
                        ScrollView { headerView(header) }
                    }
                } secondary: {
                    scroller
                }
                .arrangementViewStyle(.split)
                .background(alignment: .top) { tint.modifier(PastEdges()) }
            } else {
                scroller
            }
        }
        .onGeometryChange(for: Bool.self) { $0.size.width > $0.size.height } action: { isWide = $0 }
        // The scroll view is a new one, at the top, either side of the change.
        .onChange(of: splitHeader == nil) { sticky.shown = false }
        .background { (route == .home ? theme.home : theme.panel).modifier(PastEdges()).ignoresSafeArea() }
        .modifier(PageTitle(title: page.header?.title))
        .toolbar {
            if let header = page.header {
                ToolbarItem(placement: .principal) {
                    StickyTitle(title: header.title, canPlay: canPlay, isSplit: splitHeader != nil, state: sticky) {
                        app.perform(.play, on: page)
                    }
                }
            }
        }
        .modifier(Refresh(model: model))
        .task(id: tintSource) {
            guard let tintSource else { return }
            // Held in the view too, as another page may empty the cache while this one stays in a stack.
            if let cached = Self.backdrops[tintSource.key] {
                backdrop = cached
                return
            }
            if let found = await ArtworkColours.backdrop(url: tintSource.url, pixelEdge: tintSource.pixels, maxWidth: tintSource.width) {
                backdrop = found
                // Emptied once full rather than evicted one by one: past 64 pages, a revisit only fades in again.
                if Self.backdrops.count >= 64 { Self.backdrops.removeAll() }
                Self.backdrops[tintSource.key] = found
            }
        }
        // The cards' art is fetched as the page is built, rather than as each scrolls in, and stops once it is left.
        .task(id: [cardCount, model?.replacements ?? 0, Int(frame.width.rounded())]) { await prefetchArt() }
        .task {
            try? await Task.sleep(for: .seconds(Self.arrival))
            arrived = true
        }
        .environment(\.showsPinBadges, route.showsPinBadges)
        .modifier(PlaylistDialogs(dialog: $dialog, name: $newName, title: page.header?.title ?? "", model: model))
    }

    /// An album's or playlist's header, beside its tracks rather than over them.
    private var splitHeader: PageHeader? {
        guard !compactHeader, Fold.isSplit(sizeClass, isWide: isWide), let header = page.header, !header.banner,
              header.thumbnail != nil
        else { return nil }
        return header
    }

    /// History and Downloads list their songs from under a header one line tall, so the first row is soon in reach.
    private var compactHeader: Bool {
        route == .history || route == .downloads
    }

    private var tint: PageTint {
        let shown = shownBackdrop
        // Tinted, not frosted, under a banner on a wide screen, where more glass would read as a band of blur.
        let frosted = isWide && page.header?.banner == true ? nil : shown?.frosted
        return PageTint(colour: shown?.tint ?? Theme.routeTint(route), frosted: frosted, top: frame.top)
    }

    private var shownBackdrop: PageBackdrop? {
        backdrop ?? tintSource.flatMap { Self.backdrops[$0.key] }
    }

    private func headerView(_ header: PageHeader) -> PageHeaderView {
        PageHeaderView(
            header: header,
            route: route,
            compact: compactHeader,
            canPlay: canPlay,
            canShuffle: canPlay || header.shufflePlaylistId != nil,
            canRadio: header.radioId != nil,
            backdrop: shownBackdrop,
            topInset: frame.top,
            bannerPixelWidth: bannerPixelWidth,
            extendsBanner: frame.side > 0,
            isWide: isWide,
            download: canPlay && Downloads.isDownloadable(route) ? DownloadButton(route: route, page: page) : nil,
            link: route.link,
            model: model,
            edit: app.ownPlaylist(model) == nil ? nil : { which in
                newName = header.title
                dialog = which
            }
        ) { app.perform($0, on: page) }
    }

    private var scroller: some View {
        let isSplit = splitHeader != nil
        let width = frame.width - 2 * Metrics.pagePadding
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if route == .home {
                    // Only the references' two shelves, from the account's own feed and this phone's history.
                    HomeTitle()
                    if let picks = topPicks {
                        SectionRows(section: .cards(picks), width: width, posters: true)
                    }
                    HomeRecentlyPlayed(tracks: app.history.history.tracks)
                } else {
                    if let lead {
                        lead
                    }
                    if route == .library, let model {
                        PinnedRow(model: model, width: width)
                    }
                    if !isSplit, let header = page.header {
                        headerView(header)
                    }
                    let ownPlaylist = app.ownPlaylist(model) == nil ? nil : model
                    ForEach(page.sections.indices, id: \.self) { index in
                        SectionRows(section: page.sections[index], width: width)
                            // Its own songs are the first section's; any after are YouTube's suggestions.
                            .environment(\.ownPlaylist, index == 0 ? ownPlaylist : nil)
                    }
                    // The rest loads while the page is on screen (`PageScreen`), or as these scroll in.
                    if let more = page.more {
                        VStack(alignment: .leading, spacing: 0) {
                            if more.isShelves {
                                SectionBones(layouts: model?.shelvesToCome ?? [])
                            } else if case .cards? = page.sections.first {
                                GridBones()
                            } else {
                                TrackBones(count: 3, art: true)
                            }
                        }
                        .skeleton()
                        .task(id: model?.step) {
                            guard route.pagesOnScroll else { return }
                            // A step that pushes these off screen cancels this before it asks for the next.
                            await Task.yield()
                            guard !Task.isCancelled else { return }
                            await model?.loadMore(in: app)
                        }
                        // Gone before the shelves fading in over them show; songs pop in, so theirs go at once.
                        .transition(more.isShelves ? .opacity.animation(.linear(duration: 0.18)) : .identity)
                    }
                }
            }
            // A step's shelves fade in once the page's own fade is over, so the two don't compound.
            .animation(arrived && stepDue ? .easeOut(duration: 0.4) : nil, value: page.sections.count)
            .onChange(of: page.more != nil, initial: true) { stepDue = $1 }
            .padding(.bottom, Metrics.pageBottom)
            .background(alignment: .top) {
                // Home keeps its flat background, so nothing tints the artwork it leads with.
                if !isSplit, route != .home {
                    tint.modifier(PastEdges())
                }
            }
        }
        // The mask stands in for the scroll view's clip so it can run past the sides (`PastEdges`). It overhangs top
        // and bottom as the safe area eases in on a tab's first page, briefly clipping the tint, bar while Now
        // Playing shrinks the screen, whose edges still clip.
        .scrollClipDisabled()
        .mask { PastEdgesMask() }
        .scrollPosition($position)
        .onChange(of: model?.replacements) { position.scrollTo(edge: .top) }
        .modifier(StickyEdge(state: sticky, isSplit: isSplit))
        // Beside the header, the tracks' half alone.
        .onGeometryChange(for: Frame.self) { proxy in
            Frame(
                width: proxy.size.width, top: proxy.safeAreaInsets.top,
                side: max(proxy.safeAreaInsets.leading, proxy.safeAreaInsets.trailing)
            )
        } action: { frame = $0 }
        .onScrollGeometryChange(for: Bool.self) { geometry in
            geometry.contentOffset.y + geometry.contentInsets.top > Metrics.stickyTitleAfter
        } action: { _, shown in
            sticky.shown = shown
        }
    }

    private var canPlay: Bool {
        !page.headerTracks.isEmpty
    }

    /// Home's recommendations: the feed's first carousel, under the references' title, with the feed's other shelves
    /// left out, so Home shows nothing else.
    private var topPicks: CardSection? {
        guard route == .home else { return nil }
        let shelves = page.sections.compactMap { section -> CardSection? in
            guard case .cards(let cards) = section, cards.layout == .carousel, !cards.cards.isEmpty else { return nil }
            return cards
        }
        guard var picks = shelves.first else { return nil }
        picks.title = "Top Picks for You"
        picks.more = nil
        return picks
    }

    /// So a further step that adds cards fetches their art too, and one that only adds songs fetches nothing.
    private var cardCount: Int {
        page.sections.reduce(0) { count, section in
            if case .cards(let s) = section { count + s.cards.count } else { count }
        }
    }

    /// Song rows load their own art as they come on screen, so a long playlist's isn't all downloaded at once. The
    /// chips and the top result draw none of this art, or their own, so they are left out.
    private func prefetchArt() async {
        // Each step would ask again for every card so far; these cards load their own as they scroll in.
        guard !route.pagesOnScroll else { return }
        // The first screen's own loads go first, so none is asked for twice.
        try? await Task.sleep(for: .milliseconds(250))
        guard !Task.isCancelled else { return }
        var cards: [String] = []
        for case .cards(let s) in page.sections where [.carousel, .grid, .speedDial].contains(s.layout) {
            // Home's carousel is the posters below, which are asked for at their own size.
            if route == .home, s.layout == .carousel { continue }
            cards += s.cards.compactMap(\.thumbnail)
        }
        await ImagePipeline.shared.prefetch(cards, pixelEdge: CardView.artPixels(scale: displayScale))
        // Home's posters are cut taller than its other cards, so they are asked for at their own size.
        guard let picks = topPicks else { return }
        let posterWidth = Metrics.posterWidth(in: max(0, frame.width - 2 * Metrics.pagePadding))
        let posters = picks.cards.compactMap(\.thumbnail)
        await ImagePipeline.shared.prefetch(
            posters, pixelEdge: PosterCard.artPixels(width: posterWidth, scale: displayScale)
        )
    }

    private var tintSource: TintSource? {
        guard let header = page.header, let url = header.thumbnail, !header.banner || bannerPixelWidth != nil else { return nil }
        let edge = PageHeaderView.artEdge(header, topInset: frame.top)
        return TintSource(url: url, pixels: ArtworkImage.pixels(edge: edge, scale: displayScale), width: bannerPixelWidth)
    }

    /// A banner's width in pixels, which its decode and the tint's are cut to so they share it; none until measured.
    private var bannerPixelWidth: Int? {
        guard page.header?.banner == true, frame.width > 0 else { return nil }
        return Int((frame.width * displayScale).rounded(.up))
    }
}

/// Its own view, so a pin or unpin redraws only this row, not the whole page.
private struct PinnedRow: View {
    let model: PageModel
    let width: CGFloat

    var body: some View {
        if let pinned = model.pinned {
            SectionRows(section: pinned, width: width)
                .environment(\.showsPinBadges, false)
        }
    }
}

/// Home's large heading and account action sit together above its personalized shelves.
private struct HomeTitle: View {
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(alignment: .center) {
            Text("Home")
                .scaledFont(34, weight: .bold)
                .foregroundStyle(theme.text)
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 12)
            AccountButton(edge: 44, size: 32)
        }
        .padding(.horizontal, Metrics.pagePadding)
        .frame(height: Metrics.greetingHeight)
    }
}

/// A page with a header names itself in the bar; one without, as Library, leaves the bar to its own screen.
private struct PageTitle: ViewModifier {
    let title: String?

    func body(content: Content) -> some View {
        if let title, !title.isEmpty {
            content
                .navigationTitle(title)
                .toolbarTitleDisplayMode(.inline)
        } else {
            content
        }
    }
}

/// While Now Playing's zoom shrinks the screen, the page runs past its sides to hide the black behind; only then, or
/// a sliding page would overlap the one beside it.
private struct PastEdges: ViewModifier {
    static let width: CGFloat = 16

    @Environment(AppModel.self) private var app

    static func shown(in app: AppModel) -> Bool {
        app.sheet == .nowPlaying || app.nowPlayingShown
    }

    func body(content: Content) -> some View {
        content.padding(.horizontal, Self.shown(in: app) ? -Self.width : 0)
    }
}

/// A view of its own so Now Playing opening or closing redraws only the clip.
private struct PastEdgesMask: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        Rectangle()
            .padding(.vertical, PastEdges.shown(in: app) ? 0 : -PageTint.overscroll)
            .modifier(PastEdges())
            .ignoresSafeArea()
    }
}

/// Whether the page has scrolled past its header, apart from the page so crossing it redraws only the bar.
@Observable private final class StickyTitleState {
    var shown = false

    /// Beside the tracks the header never scrolls away, so neither is it repeated in the bar.
    func isShown(split: Bool) -> Bool {
        shown && !split
    }
}

private struct StickyTitle: View {
    let title: String
    let canPlay: Bool
    let isSplit: Bool
    let state: StickyTitleState
    let play: () -> Void

    @Environment(\.theme) private var theme

    var body: some View {
        let shown = state.isShown(split: isSplit)
        HStack(spacing: 10) {
            if canPlay {
                PlayButton(size: 30, action: play)
            }
            Text(title)
                .scaledFont(17, weight: .heavy)
                .foregroundStyle(theme.text)
                .lineLimit(1)
        }
        .opacity(shown ? 1 : 0)
        .animation(Theme.normal, value: shown)
    }
}

/// The tint runs unbroken under the bar, whose edge shows only with the sticky title.
private struct StickyEdge: ViewModifier {
    let state: StickyTitleState
    let isSplit: Bool

    func body(content: Content) -> some View {
        content.scrollEdgeEffectHidden(!state.isShown(split: isSplit), for: .top)
    }
}

private struct Refresh: ViewModifier {
    let model: PageModel?

    @Environment(AppModel.self) private var app

    func body(content: Content) -> some View {
        if let model {
            content.refreshable { await model.refresh(in: app) }
        } else {
            content
        }
    }
}

private extension Continuation {
    var isShelves: Bool {
        if case .shelves = self { true } else { false }
    }
}

private extension YTMCore.Section {
    var isCards: Bool {
        if case .cards = self { true } else { false }
    }
}
