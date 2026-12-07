import SwiftUI
import YTMCore

/// History and Downloads, drawn as a playlist is: the songs' collage on its own colour, the title under it, then
/// Shuffle and Play, and the same compact rows. A playlist adds its third control and its description; these pages
/// have neither, so their controls sit centred above the songs.
struct TrackCollectionScreen: View {
    let page: Page
    let header: PageHeader
    let route: Route
    /// Nil for a page the phone holds itself, as Downloads' is, so there is nothing more to fetch.
    var model: PageModel?

    @Environment(AppModel.self) private var app
    @Environment(\.displayScale) private var scale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var artwork: PlaylistArtwork?

    private var appearance: PlaylistAppearance {
        artwork.map { PlaylistAppearance(palette: $0.palette) } ?? .placeholder
    }

    var body: some View {
        GeometryReader { geometry in
            let width = max(1, geometry.size.width)
            let side = PlaylistMetrics.cover(width)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    hero(side: side)
                    controls
                        .padding(.top, PlaylistMetrics.creatorToControls)
                    sections(width: width)
                    footer
                }
                .padding(.bottom, Metrics.pageBottom)
            }
            .contentMargins(.top, 0, for: .scrollContent)
            .scrollEdgeEffectStyle(.soft, for: .top)
            .modifier(CollectionRefresh(model: model))
            .task(id: ArtworkTask(request: request, side: Int(side.rounded()))) { await resolve(side: side) }
        }
        .background { background }
        // The rows are the playlist's, capped as its page is: past .xxxLarge a row would grow taller than the
        // references' 71 pt and fewer songs would show.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .environment(\.theme, Theme(album: appearance.palette))
        .environment(\.colorScheme, appearance.scheme)
        .tint(appearance.isLight ? .black : .white)
        .navigationTitle("")
        .toolbarTitleDisplayMode(.inline)
        // Keeps the system's circular Back button and its interactive pop gesture, as the playlist page does.
        .toolbarRole(.editor)
        // The colour runs behind the bar, which shows only its Back button.
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbarColorScheme(appearance.scheme, for: .navigationBar)
        .task {
            for await _ in NotificationCenter.default.notifications(named: UIApplication.didReceiveMemoryWarningNotification) {
                await PlaylistArtworkStore.shared.purge()
            }
        }
    }

    // MARK: - The songs' cover and the page's name

    private func hero(side: CGFloat) -> some View {
        VStack(spacing: 0) {
            PlaylistCover(image: artwork?.image, side: side, appearance: appearance)
                .frame(maxWidth: .infinity)
            Text(header.title)
                .scaledFont(PlaylistMetrics.titleSize, weight: .heavy)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .foregroundStyle(appearance.primary)
                .accessibilityAddTraits(.isHeader)
                .padding(.top, PlaylistMetrics.coverToTitle)
                .padding(.horizontal, PlaylistMetrics.margin)
                .frame(maxWidth: .infinity)
        }
        .padding(.top, PlaylistMetrics.heroTop)
    }

    // MARK: - Shuffle and Play

    private var controls: some View {
        HStack(spacing: PlaylistMetrics.controlGap) {
            Button { app.perform(.shuffle, on: page) } label: {
                Image(systemName: "shuffle")
                    .font(.system(size: PlaylistMetrics.controlSymbol, weight: .semibold))
                    .frame(width: PlaylistMetrics.control, height: PlaylistMetrics.control)
                    .background(appearance.secondaryButtonFill, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Shuffle \(header.title)")
            .disabled(page.headerTracks.isEmpty)
            FeedbackButton(feedback: .play) { app.perform(.play, on: page) } label: {
                HStack(spacing: PlaylistMetrics.playTextGap) {
                    Image(systemName: "play.fill")
                        .font(.system(size: PlaylistMetrics.playSymbol, weight: .bold))
                    Text("Play").scaledFont(PlaylistMetrics.playSymbol, weight: .bold)
                }
                .foregroundStyle(appearance.primaryButtonForeground)
                .frame(width: PlaylistMetrics.playWidth, height: PlaylistMetrics.control)
                .background(appearance.primaryButtonFill, in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(page.headerTracks.isEmpty)
        }
        .foregroundStyle(appearance.primary)
        .frame(maxWidth: .infinity)
    }

    // MARK: - The songs

    @ViewBuilder private func sections(width: CGFloat) -> some View {
        ForEach(page.sections.indices, id: \.self) { index in
            let section = page.sections[index]
            if case .tracks(let list) = section {
                // The header's own songs lead straight into the first row; a list that isn't, as Downloads' songs
                // on their way when nothing has downloaded yet, keeps its heading.
                PlaylistTrackSection(
                    section: list, appearance: appearance, showsTitle: index > 0 || page.headerTracks.isEmpty
                )
                .padding(.top, index == 0 ? PlaylistMetrics.controlsToSongs : 0)
            } else {
                // Downloads' albums and playlists keep the app's own grid.
                SectionRows(section: section, width: width - 2 * PlaylistMetrics.margin)
            }
        }
        if page.more != nil, let model {
            ProgressView()
                .frame(maxWidth: .infinity)
                .padding()
                .task(id: model.step) { await model.loadMore(in: app) }
        }
    }

    /// What the page holds, as its source counts it, under its last song.
    @ViewBuilder private var footer: some View {
        let meta = header.meta.replacingOccurrences(of: " • ", with: " · ")
        if !meta.isEmpty {
            Text(meta)
                .scaledFont(12)
                .foregroundStyle(appearance.secondary)
                .padding(.horizontal, PlaylistMetrics.margin)
                .padding(.top, 16)
                .padding(.bottom, 24)
        }
    }

    // MARK: - Its colour, and its cover

    /// Two layers, so the colour fades in over the neutral surface rather than jumping.
    private var background: some View {
        ZStack {
            PlaylistSurface(appearance: .placeholder)
            PlaylistSurface(appearance: appearance)
                .opacity(artwork == nil ? 0 : 1)
        }
        .ignoresSafeArea()
    }

    /// History and Downloads never share a collage, as both can open on the same songs.
    private var identity: String {
        route == .downloads ? "downloads" : "history"
    }

    /// The page's own image when its source gives one, and otherwise a collage of its first four songs.
    private var request: PlaylistArtworkRequest {
        let images = header.thumbnail.map { [$0] } ?? page.headerTracks.compactMap(\.thumbnail).prefix(4).map { $0 }
        return PlaylistArtworkRequest(playlist: identity, images: images)
    }

    /// A cover asked for again only when its images or the size it is drawn at change.
    private struct ArtworkTask: Hashable {
        let request: PlaylistArtworkRequest
        let side: Int
    }

    private func resolve(side: CGFloat) async {
        let request = self.request
        guard !request.images.isEmpty else { return }
        let pixels = min(1024, max(320, Int((side * scale).rounded())))
        guard let found = await PlaylistArtworkStore.shared.artwork(for: request, pixelSide: pixels),
              !Task.isCancelled, found.identity != artwork?.identity else { return }
        if reduceMotion {
            artwork = found
        } else {
            withAnimation(.easeOut(duration: 0.35)) { artwork = found }
        }
    }
}

/// A page the phone holds has nothing to fetch, so it has nothing to pull to refresh either.
private struct CollectionRefresh: ViewModifier {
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
