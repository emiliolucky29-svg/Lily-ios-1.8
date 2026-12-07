import SwiftUI
import YTMCore

/// The only presentation for Route.playlist: a square cover on its own colour, centred metadata, the references' three
/// controls, the description fading into MORE, and compact rows. Services and models remain shared with every page.
struct PlaylistDetailView: View {
    let page: Page
    let header: PageHeader
    let route: Route
    let model: PageModel

    @Environment(AppModel.self) private var app
    @Environment(\.displayScale) private var scale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var artwork: PlaylistArtwork?
    @State private var dialog: PlaylistDialog?
    @State private var newName = ""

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
                    if let description = header.description?.trimmingCharacters(in: .whitespacesAndNewlines),
                       !description.isEmpty {
                        PlaylistDescriptionView(text: description, appearance: appearance)
                            .padding(.horizontal, PlaylistMetrics.margin)
                            .padding(.top, PlaylistMetrics.controlsToDescription)
                    }
                    sections(width: width)
                    footer
                }
                .padding(.bottom, Metrics.pageBottom)
            }
            .contentMargins(.top, 0, for: .scrollContent)
            .scrollEdgeEffectStyle(.soft, for: .top)
            .refreshable { await model.refresh(in: app) }
            .task(id: ArtworkTask(request: request, side: Int(side.rounded()))) { await resolve(side: side) }
        }
        .background { background }
        // The page's own text is capped where the rest of the app's controls are: past .xxxLarge a song's row would
        // grow taller than the references' 71 pt and the page would show four songs instead of seven.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .environment(\.theme, Theme(album: appearance.palette))
        .environment(\.colorScheme, appearance.scheme)
        .modifier(PlaylistNavigation(
            page: page, header: header, route: route, model: model, appearance: appearance
        ) { which in
            newName = header.title
            dialog = which
        })
        .modifier(PlaylistDialogs(dialog: $dialog, name: $newName, title: header.title, model: model))
        .task {
            for await _ in NotificationCenter.default.notifications(named: UIApplication.didReceiveMemoryWarningNotification) {
                await PlaylistArtworkStore.shared.purge()
            }
        }
    }

    // MARK: - The cover, its name and its maker

    private func hero(side: CGFloat) -> some View {
        VStack(spacing: 0) {
            PlaylistCover(image: artwork?.image, side: side, appearance: appearance)
                .frame(maxWidth: .infinity)
            VStack(spacing: PlaylistMetrics.titleToCreator) {
                Text(header.title)
                    .scaledFont(PlaylistMetrics.titleSize, weight: .heavy)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                creator
            }
            .foregroundStyle(appearance.primary)
            .padding(.top, PlaylistMetrics.coverToTitle)
            .padding(.horizontal, PlaylistMetrics.margin)
            .frame(maxWidth: .infinity)
        }
        .padding(.top, PlaylistMetrics.heroTop)
    }

    @ViewBuilder private var creator: some View {
        let name = header.subtitle
        if !name.isEmpty {
            if let artist = page.headerTracks.first?.artists.first(where: { $0.id != nil && $0.name == name }),
               let id = artist.id {
                Button { app.open(.artist(id)) } label: {
                    Text(name).scaledFont(PlaylistMetrics.creatorSize, weight: .medium)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Opens artist")
            } else {
                Text(name).scaledFont(PlaylistMetrics.creatorSize, weight: .medium)
            }
        }
    }

    // MARK: - Shuffle, Play, and the playlist's own action

    private var controls: some View {
        HStack(spacing: PlaylistMetrics.controlGap) {
            Button { app.perform(.shuffle, on: page) } label: {
                circle("shuffle", size: PlaylistMetrics.controlSymbol)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Shuffle playlist")
            .disabled(page.headerTracks.isEmpty && header.shufflePlaylistId == nil)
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
            library
        }
        .foregroundStyle(appearance.primary)
        .frame(maxWidth: .infinity)
    }

    /// A playlist of the account's own has nothing to add, so the third control is its own menu: the same place, and
    /// every action it really has.
    @ViewBuilder private var library: some View {
        if header.editable == true {
            Menu {
                PlaylistOwnMenu(page: page, header: header, route: route, model: model) { which in
                    newName = header.title
                    dialog = which
                }
            } label: {
                circle("ellipsis", size: PlaylistMetrics.controlSymbol)
            }
            .accessibilityLabel("More playlist options")
        } else {
            Button {
                app.toggleInLibrary(subscribe: false, in: model)
            } label: {
                circle(header.saved == true ? "checkmark" : "plus", size: PlaylistMetrics.controlSymbol)
            }
            .buttonStyle(.plain)
            .disabled(header.playlistId == nil)
            .accessibilityLabel(header.saved == true ? "Remove playlist from library" : "Add playlist to library")
        }
    }

    private func circle(_ symbol: String, size: CGFloat) -> some View {
        Image(systemName: symbol)
            .font(.system(size: size, weight: .semibold))
            .frame(width: PlaylistMetrics.control, height: PlaylistMetrics.control)
            .background(appearance.secondaryButtonFill, in: Circle())
            .contentShape(Circle())
    }

    // MARK: - The songs

    @ViewBuilder private func sections(width: CGFloat) -> some View {
        let own = app.ownPlaylist(model) == nil ? nil : model
        if page.headerTracks.isEmpty, case .tracks? = page.sections.first {
            Text("This playlist has no songs yet.")
                .scaledFont(15)
                .foregroundStyle(appearance.secondary)
                .padding(.horizontal, PlaylistMetrics.margin)
                .padding(.top, 20)
        }
        ForEach(page.sections.indices, id: \.self) { index in
            if index == 0, case .tracks(let section) = page.sections[index] {
                PlaylistTrackSection(section: section, appearance: appearance)
                    .environment(\.ownPlaylist, own)
                    .padding(.top, PlaylistMetrics.descriptionToSongs)
            } else {
                SectionRows(section: page.sections[index], width: width - 2 * PlaylistMetrics.margin)
                    .environment(\.ownPlaylist, nil)
            }
        }
        if page.more != nil {
            ProgressView()
                .frame(maxWidth: .infinity)
                .padding()
                .task(id: model.step) { await model.loadMore(in: app) }
        }
    }

    /// What the playlist holds, as YouTube counts it, under its last song.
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

    /// Two layers, so the colour fades in over the neutral surface rather than jumping, and neither is a duplicate of
    /// a renderer the page doesn't own.
    private var background: some View {
        ZStack {
            PlaylistSurface(appearance: .placeholder)
            PlaylistSurface(appearance: appearance)
                .opacity(artwork == nil ? 0 : 1)
        }
        .ignoresSafeArea()
    }

    /// The cover is the playlist's own when YouTube gives one, and otherwise a collage of its first four songs.
    private var playlistID: String {
        if case .playlist(let id) = route { return id }
        return header.playlistId ?? header.title
    }

    private var request: PlaylistArtworkRequest {
        let images = header.thumbnail.map { [$0] } ?? page.headerTracks.compactMap(\.thumbnail).prefix(4).map { $0 }
        return PlaylistArtworkRequest(playlist: playlistID, images: images)
    }

    /// A cover asked for again only when the playlist, its images or the size it is drawn at change.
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

/// The page's one surface: the cover's colour, a shade deeper at the foot. Fixed to the screen, so a long playlist
/// doesn't stretch it.
struct PlaylistSurface: View {
    let appearance: PlaylistAppearance

    var body: some View {
        appearance.gradient
    }
}

/// The playlist's own cover, or the collage of its first songs. History and Downloads draw theirs alike.
struct PlaylistCover: View {
    let image: CGImage?
    let side: CGFloat
    let appearance: PlaylistAppearance

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: PlaylistMetrics.coverRadius, style: .continuous)
        Group {
            if let image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
                    .transition(.opacity)
            } else {
                IconView(icon: .note, size: side * 0.26, colour: appearance.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(appearance.secondaryButtonFill)
            }
        }
        .frame(width: side, height: side)
        .clipShape(shape)
        .background {
            shape
                .fill(appearance.background)
                .shadow(
                    color: .black.opacity(PlaylistMetrics.coverShadowOpacity),
                    radius: PlaylistMetrics.coverShadowRadius,
                    y: PlaylistMetrics.coverShadowY
                )
        }
        .accessibilityHidden(true)
    }
}
