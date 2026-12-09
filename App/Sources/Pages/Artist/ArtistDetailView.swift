import SwiftUI
import YTMCore

/// The only presentation for `Route.artist`, including the immersive header, its controls, the featured release and
/// every section YouTube sends. Services, models and the artwork renderer stay shared with albums.
struct ArtistDetailView: View {
    let page: Page
    let header: PageHeader
    let route: Route
    let model: PageModel

    @Environment(AppModel.self) private var app
    @Environment(\.displayScale) private var scale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var prepared: AlbumArtworkStore.Prepared?
    @State private var loaded = false
    @State private var chrome = ArtistChrome()
    @State private var info = false
    @State private var retry = 0
    /// Songs the artist's own "Songs" playlist adds to Top Songs, past the five the page itself lists.
    @State private var moreSongs: [Track] = []

    private var palette: AlbumPalette { prepared?.palette ?? .placeholder }
    private var appearance: ArtistAppearance { ArtistAppearance(palette: palette) }

    var body: some View {
        GeometryReader { geometry in
            let width = max(1, geometry.size.width)
            let artHeight = width * (prepared?.aspect ?? 1)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    // The name sits on the photograph's lower diffusion, the controls just under it, as the
                    // references set them: about 0.84 of the photograph's height, then a small gap.
                    Color.clear.frame(height: header.thumbnail == nil ? 140 : artHeight * 0.84)
                        .accessibilityHidden(true)
                    ArtistName(header: header, appearance: appearance)
                        .padding(.horizontal, 24)
                    ArtistActions(page: page, header: header, model: model, appearance: appearance) {
                        info = true
                    }
                    // Centres the set at about 1.07 of the photograph's height, as the references do.
                    .padding(.top, 22)
                    if loaded, prepared == nil, header.thumbnail != nil {
                        Button("Retry artwork") { retry += 1 }
                            .scaledFont(13, weight: .semibold)
                            .foregroundStyle(appearance.secondary)
                            .frame(maxWidth: .infinity)
                            .padding(.top, 12)
                    }
                    if let featured = featured {
                        ArtistFeaturedRelease(card: featured, header: header, appearance: appearance)
                            .padding(.horizontal, ArtistSectionMetrics.inset)
                            .padding(.top, 24)
                    }
                    ForEach(page.sections.indices, id: \.self) { index in
                        section(page.sections[index], width: width)
                    }
                }
                .padding(.bottom, 32)
                .background(alignment: .top) { hero(width: width, artHeight: artHeight) }
                // Artwork and palette arrive together, so no ink flips on visible text.
                .opacity(loaded ? 1 : 0)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: loaded)
            }
            .refreshable { await model.refresh(in: app) }
            .contentMargins(.top, 0, for: .scrollContent)
            .scrollEdgeEffectStyle(.soft, for: .bottom)
            .scrollEdgeEffectHidden(true, for: .top)
            .ignoresSafeArea(.container, edges: .top)
            .onScrollGeometryChange(for: Int.self) { scroll in
                let offset = max(0, scroll.contentOffset.y + scroll.contentInsets.top)
                return min(24, max(0, Int((offset + 0.055 * width) / artHeight * 24)))
            } action: { _, value in
                chrome.band = value
            }
            .overlay {
                if !loaded { ProgressView().tint(.white).accessibilityLabel("Preparing artist") }
            }
            // The artist's own "Songs" playlist carries on past the page's five, so Top Songs' next pages fill once
            // the page is on screen; a failure leaves the page's own five, and the chevron the whole list.
            .task(id: songsPlaylist) { await loadSongs() }
            .task(id: ArtworkRequest(url: header.thumbnail, pixels: min(1440, Int((width * scale).rounded())), retry: retry)) {
                await prepare(width: width)
            }
        }
        .background(appearance.background.ignoresSafeArea())
        .environment(\.theme, Theme(album: palette))
        .environment(\.colorScheme, appearance.scheme)
        .modifier(ArtistNavigation(
            page: page, header: header, route: route, model: model,
            palette: palette, aspect: prepared?.aspect ?? 1, chrome: chrome
        ))
        .preference(key: AlbumSurfacePreference.self, value: [AlbumSurface(route: route, palette: palette)])
        .sheet(isPresented: $info) {
            ArtistInfoSheet(page: page, header: header, appearance: appearance)
        }
    }

    /// Its own view inside the page's lazy stack, so a further load rebuilds only the sections above it.
    private func hero(width: CGFloat, artHeight: CGFloat) -> some View {
        ZStack(alignment: .top) {
            if let prepared {
                Image(decorative: prepared.image, scale: 1)
                    .resizable()
                    .interpolation(.high)
                    .contentTransition(.opacity)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: prepared.image.width)
                    .frame(width: width, height: width * Double(prepared.image.height) / Double(prepared.image.width))
                    .accessibilityHidden(true)
            }
            // Readability over the photograph's foot, continuing into the page colour with no edge of its own.
            ArtistHeroScrim(appearance: appearance, artHeight: artHeight)
                .offset(y: artHeight * 0.55)
        }
        .frame(maxWidth: .infinity, alignment: .top)
        .allowsHitTesting(false)
    }

    /// The newest release the page itself lists; never labelled as chosen by the artist.
    private var featured: Card? {
        var first: Card?
        for section in page.sections {
            guard case .cards(let cards) = section, cards.layout == .carousel, !cards.cards.isEmpty else { continue }
            if let release = cards.cards.first(where: { $0.kind == .album }) { return release }
            first = first ?? cards.cards.first { $0.kind == .album || $0.kind == .playlist || $0.kind == .song }
        }
        return first
    }

    private func prepare(width: CGFloat) async {
        guard let url = header.thumbnail else {
            loaded = true
            return
        }
        let key = AlbumArtworkStore.Key(url: url, points: Int(width.rounded()), pixels: min(1440, Int((width * scale).rounded())))
        // A copy already decoded stands in at once, so the page never opens on a bare colour.
        if prepared == nil, let cached = ArtworkImage.cachedAnySize(url, preferring: key.pixels, scale: scale),
           let preview = await AlbumArtworkStore.shared.preview(key, image: cached), !Task.isCancelled {
            prepared = preview
            loaded = true
        }
        let result = await AlbumArtworkStore.shared.prepare(key)
        guard !Task.isCancelled else { return }
        // The old surface stays while a replacement renders; never a second palette mid-load.
        if let result { prepared = result }
        loaded = true
    }

    private struct ArtworkRequest: Hashable {
        let url: String?
        let pixels: Int
        let retry: Int
    }

    /// Every section the page has, each drawn as the references draw it, directly on the page's own colour.
    @ViewBuilder
    private func section(_ section: YTMCore.Section, width: CGFloat) -> some View {
        let kind = ArtistSectionKind(section.title)
        switch section {
        case .tracks(let songs):
            switch kind {
            case .topSongs:
                ArtistTopSongs(
                    section: songs, years: releaseYears, extra: moreSongs,
                    appearance: appearance, width: width
                )
            default:
                // A track list the references have no place for still shows rather than vanishing.
                ArtistTopSongs(section: songs, years: releaseYears, extra: [], appearance: appearance, width: width)
            }
        case .cards(let cards):
            switch kind {
            case .videos:
                ArtistMusicVideoSection(section: cards, appearance: appearance, width: width)
            case .similarArtists:
                ArtistSimilarSection(section: cards, appearance: appearance, width: width)
            case .appearsOn:
                ArtistReleaseSection(
                    section: cards, appearance: appearance, width: width, detail: .artists, showsSeeAll: false
                )
            case .playlists:
                ArtistReleaseSection(
                    section: cards, appearance: appearance, width: width, detail: .curator, showsSeeAll: false
                )
            case .topSongs, .albums, .singles, .liveAlbums, .compilations, .other:
                ArtistReleaseSection(
                    section: cards, appearance: appearance, width: width, showsSeeAll: kind.showsSeeAll
                )
            }
        }
    }

    /// The year each release gives the album it belongs to, from the page's own cards, so a song under Top Songs
    /// can say "album · year"; a release the page leaves out simply says its album.
    private var releaseYears: [String: String] {
        var years: [String: String] = [:]
        for section in page.sections {
            guard case .cards(let cards) = section else { continue }
            for card in cards.cards where card.kind == .album {
                let name = card.title.lowercased()
                if years[name] == nil, let year = ArtistReleaseDetail.year(of: card.subtitle) {
                    years[name] = year
                }
            }
        }
        return years
    }

    /// The playlist an artist's "Songs" shelf lists in full, whose songs Top Songs' next pages show; nil when the
    /// shelf has no such list.
    private var songsPlaylist: Route? {
        for section in page.sections {
            guard case .tracks(let songs) = section, case .playlist? = songs.more else { continue }
            return songs.more
        }
        return nil
    }

    /// The page's own five stay if the playlist can't be read, and its chevron still opens the whole list.
    private func loadSongs() async {
        guard moreSongs.isEmpty, let route = songsPlaylist else { return }
        // After the page's own art and shelves, so nothing visible waits on this.
        try? await Task.sleep(for: .milliseconds(400))
        guard !Task.isCancelled else { return }
        // Not from the pages' cache: Top Songs' list shouldn't push the artist's own page out of it.
        guard let playlist = try? await app.api.page(route) else { return }
        guard !Task.isCancelled else { return }
        let songs = playlist.sections
            .compactMap { section -> [Track]? in
                guard case .tracks(let list) = section else { return nil }
                return list.tracks
            }
            .flatMap { $0 }
            .filter { !$0.isVideo }
        guard !songs.isEmpty else { return }
        moreSongs = songs
    }
}

/// A soft wash of the page's own colour over the foot of the photograph, so its inks read and its colours hand over
/// to the page with no line or band.
private struct ArtistHeroScrim: View {
    let appearance: ArtistAppearance
    let artHeight: CGFloat

    var body: some View {
        LinearGradient(stops: (0...20).map { step in
            let t = Double(step) / 20
            return Gradient.Stop(color: appearance.background.opacity(0.46 * AlbumPalette.smooth(t)), location: t)
        }, startPoint: .top, endPoint: .bottom)
        .frame(height: artHeight * 0.46)
        .accessibilityHidden(true)
    }
}

struct ArtistName: View {
    let header: PageHeader
    let appearance: ArtistAppearance

    var body: some View {
        Text(header.title)
            .scaledFont(30, weight: .bold)
            .foregroundStyle(appearance.primary)
            .multilineTextAlignment(.center)
            .lineLimit(2)
            .minimumScaleFactor(0.7)
            .frame(maxWidth: .infinity)
            .accessibilityAddTraits(.isHeader)
    }
}

/// Info, Play and the star, held together around the page's centre: no spacers, so the set stays compact.
struct ArtistActions: View {
    let page: Page
    let header: PageHeader
    let model: PageModel
    let appearance: ArtistAppearance
    let info: () -> Void

    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 22) {
            Button(action: info) {
                Image(systemName: "info")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(appearance.buttonForeground)
                    .frame(width: 46, height: 46)
                    .background(appearance.buttonBackground, in: Circle())
            }
            .buttonStyle(PressScale(scale: 0.94))
            .accessibilityLabel("About \(header.title)")

            FeedbackButton(feedback: .play) { app.perform(.play, on: page) } label: {
                Image(systemName: "play.fill")
                    .font(.system(size: 28, weight: .semibold))
                    // SF Symbols' triangle sits left of centre; a point right balances it in the circle.
                    .offset(x: 1)
                    .foregroundStyle(appearance.playForeground)
                    .frame(width: 68, height: 68)
                    .background(appearance.playBackground, in: Circle())
            }
            .buttonStyle(PressScale(scale: 0.95))
            .disabled(page.headerTracks.isEmpty)
            .accessibilityLabel("Play \(header.title)")

            Button { favourite() } label: {
                Image(systemName: header.subscribed == true ? "star.fill" : "star")
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(appearance.buttonForeground)
                    .frame(width: 46, height: 46)
                    .background(appearance.buttonBackground, in: Circle())
                    .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
            }
            .buttonStyle(PressScale(scale: 0.94))
            .accessibilityLabel(header.subscribed == true ? "Remove \(header.title) from favourites" : "Add \(header.title) to favourites")
        }
        .frame(maxWidth: .infinity)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: header.subscribed)
    }

    /// The account's subscription to the artist, the real state the star shows.
    private func favourite() {
        if !app.isSignedIn {
            app.sheet = .signIn
        } else if header.subscribed != nil {
            app.toggleInLibrary(subscribe: true, in: model)
        } else {
            app.showToast("Library status unavailable. Try refreshing this artist.")
        }
    }
}

/// The release the page leads with: its art, what YouTube says about it, and the way into it.
struct ArtistFeaturedRelease: View {
    let card: Card
    let header: PageHeader
    let appearance: ArtistAppearance

    @Environment(AppModel.self) private var app
    @Environment(\.displayScale) private var scale

    var body: some View {
        let parts = card.subtitle.components(separatedBy: " • ").map { $0.trimmingCharacters(in: .whitespaces) }
        let year = parts.first { $0.count == 4 && $0.allSatisfy(\.isNumber) }
        let kind = parts.first { ["Album", "Single", "EP", "Playlist", "Video", "Music video"].contains($0) }
        let other = parts.first { $0 != year && $0 != kind && $0 != header.title }
        Button { app.activate(card, displayScale: scale) } label: {
            HStack(spacing: 12) {
                ArtworkView(url: card.thumbnail, size: 78, radius: 10)
                VStack(alignment: .leading, spacing: 2) {
                    if let first = year ?? kind ?? other {
                        Text(first)
                            .scaledFont(14)
                            .foregroundStyle(appearance.secondary)
                            .lineLimit(1)
                    }
                    Text(card.title)
                        .scaledFont(16, weight: .semibold)
                        .foregroundStyle(appearance.primary)
                        .lineLimit(2)
                    if year != nil, let kind {
                        Text(kind)
                            .scaledFont(14)
                            .foregroundStyle(appearance.secondary)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(appearance.secondary)
                    .padding(.trailing, 4)
            }
            .padding(12)
            .background(appearance.cardBackground, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .strokeBorder(appearance.cardBorder, lineWidth: 1 / scale)
            }
            .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        }
        .buttonStyle(PressScale(scale: 0.98))
        .contextMenu { CardMenu(card: card) }
        .accessibilityLabel("\(card.title). \(card.subtitle)")
        .accessibilityHint("Opens release")
    }
}

/// What YouTube itself says about the artist; nothing is added when it says nothing.
struct ArtistInfoSheet: View {
    let page: Page
    let header: PageHeader
    let appearance: ArtistAppearance

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(header.title)
                        .scaledFont(28, weight: .bold)
                        .foregroundStyle(appearance.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    if !header.subtitle.isEmpty {
                        Text(header.subtitle)
                            .scaledFont(15)
                            .foregroundStyle(appearance.secondary)
                    }
                    if let description = header.description?.trimmingCharacters(in: .whitespacesAndNewlines),
                       !description.isEmpty {
                        Text(description)
                            .scaledFont(15)
                            .foregroundStyle(appearance.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if header.radioId != nil {
                        PillButton(title: "Start radio", primary: true) {
                            app.perform(.radio, on: page)
                        }
                        .padding(.top, 4)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
            }
            .background(appearance.background.ignoresSafeArea())
            .navigationTitle("About")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
