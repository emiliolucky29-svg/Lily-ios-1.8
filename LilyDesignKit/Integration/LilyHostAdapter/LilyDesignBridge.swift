import LilyDesign
import LilyDesignContracts
import SwiftUI
import YTMCore
import YTMPlayback

// Compiled inside the Lily app target, not in the package: it reads the app's own internal services, which a package
// cannot import, and projects them into the design's contracts.
//
// Status: written against the app's API as it stands in the design checkpoint (0d9bbf8), and NOT YET COMPILED. The
// projections and the transport, queue and navigation actions are taken from calls the app really makes; the page and
// library actions marked `TODO(host)` name a call that must be checked against the host's own model before this
// builds. See docs/integration-points.md.

/// The composition point the installer puts in RootView in place of `NowPlayingScreen()`.
///
/// The app's own environment already carries `AppModel`, so the design's views reach the same services the official
/// screens do, and `DesignModel` is here as well for anything that draws from the contracts instead.
struct LilyDesignNowPlaying: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        NowPlayingScreen()
            .environment(app.designModel)
    }
}

extension AppModel {
    /// Made once, on first use, so it holds no copy of anything and outlives nothing.
    var designModel: DesignModel {
        if let kept = designBridge.model { return kept }
        let made = DesignModel(
            playbackActions: designBridge, navigation: designBridge, position: designBridge,
            artworkImages: designBridge, volume: designBridge,
            lyricsActions: designBridge, queueActions: designBridge, catalogActions: designBridge,
            libraryActions: designBridge
        )
        designBridge.model = made
        designBridge.project()
        return made
    }

    private var designBridge: LilyDesignBridge {
        if let kept = LilyDesignBridge.shared { return kept }
        let made = LilyDesignBridge(app: self)
        LilyDesignBridge.shared = made
        return made
    }
}

/// Projects the app's services into the design's contracts, and sends the design's actions back to them.
///
/// Nothing here stores state: every projection reads the one player, queue and library the app already has, and every
/// action calls the same method the official screen calls.
@MainActor final class LilyDesignBridge: PlaybackActions, LyricsActions, QueueActions, CatalogActions, LibraryActions,
    NavigationActions, PlaybackClock, VolumeControl, ArtworkProvider
{
    static var shared: LilyDesignBridge?

    let app: AppModel
    var model: DesignModel?

    private let systemVolume = SystemVolume()

    init(app: AppModel) {
        self.app = app
    }

    // MARK: Projection

    /// Everything the design draws, read from the app as it stands. The host calls this when its services change.
    func project() {
        guard let model else { return }
        model.apply(playback: playback)
        model.apply(queue: queue)
        model.apply(lyrics: lyrics)
        model.apply(artwork: artwork)
        model.apply(motion: motion)
        model.apply(library: library)
        model.apply(preferences: preferences)
        model.setHasHinge(app.hasHinge)
    }

    var playback: PlaybackSnapshot {
        let player = app.player
        return PlaybackSnapshot(
            track: player.current.map(Self.track), isPlaying: player.isPlaying, isBuffering: player.isBuffering,
            isMixing: player.isMixing, duration: player.duration, bufferedFraction: player.bufferedFraction,
            rating: Self.rating(player.rating), transition: Self.transition(app.settings.value),
            sleepTimer: Self.sleepTimer(player.sleepTimer)
        )
    }

    var queue: QueueSnapshot {
        let queue = app.player.queue
        let settings = app.settings.value
        return QueueSnapshot(
            entries: queue.entries.map {
                QueueSnapshot.Entry(id: $0.id, track: Self.track($0.item), origin: Self.origin($0.origin))
            },
            currentIndex: queue.currentIndex, revision: queue.revision,
            shuffle: Self.shuffle(settings.shuffle), repeatMode: Self.repeatMode(settings.repeatMode),
            autoplay: settings.autoplay
        )
    }

    var lyrics: LyricsSnapshot {
        let state = app.player.lyrics
        let availability: LyricsSnapshot.Availability = switch state {
        case .idle: .idle
        case .loading: .loading
        case .unavailable: .unavailable
        case .failed(let message): .failed(message)
        case .loaded(let lyrics): .loaded(Self.document(lyrics))
        }
        let loaded = state.document
        return LyricsSnapshot(
            availability: availability, speed: app.settings.value.speed,
            hasTranslations: loaded?.hasTranslations ?? false, isRomanised: loaded?.isRomanised ?? false
        )
    }

    var artwork: ArtworkSnapshot {
        guard let colours = app.artwork else { return ArtworkSnapshot(thumbnail: app.player.current?.thumbnail) }
        return ArtworkSnapshot(
            vivid: colours.vivid, mesh: colours.mesh, atmosphere: colours.atmosphere,
            thumbnail: app.player.current?.thumbnail
        )
    }

    var motion: MotionArtworkSnapshot? {
        app.player.motionClip.map { MotionArtworkSnapshot(id: $0.id, file: $0.file, hasFrame: true) }
    }

    var library: LibrarySnapshot {
        LibrarySnapshot(
            isSignedIn: app.isSignedIn, categories: Self.categories(app.isSignedIn),
            pinned: app.pinned.compactMap(Self.card), albumsByArtist: app.albumsByArtist,
            accountName: app.account?.name, accountPhoto: app.account?.photo
        )
    }

    var preferences: DesignPreferences {
        let settings = app.settings.value
        return DesignPreferences(
            ratingButtons: settings.ratingButtons, lyricsTranslation: settings.lyricsTranslation,
            lyricsRomanisation: settings.lyricsRomanisation, lyricsDiagnostics: settings.lyricsDiagnostics,
            speed: settings.speed, animatedArt: settings.animatedArt != .off, foldToScrub: settings.foldToScrub
        )
    }

    // MARK: The clock

    /// The app's own clock, not a copy: a pause, a seek or a change of speed is the player's answer on the next frame.
    var time: Double { app.player.currentTime }
    var buffered: Double { app.player.bufferedFraction }

    // MARK: Volume

    var level: Double { systemVolume.level }
    func set(_ level: Double) { systemVolume.set(Float(min(max(level, 0), 1))) }

    // MARK: Artwork

    var smallEdge: Int { ImagePipeline.smallEdge }
    var playerEdge: Int { ImagePipeline.playerEdge }

    func cachedImage(for url: String, pixelEdge: Int, maxWidth: Int?) -> CGImage? {
        ImagePipeline.shared.cachedImage(for: url, pixelEdge: pixelEdge, maxWidth: maxWidth)
    }

    func image(for url: String, pixelEdge: Int, maxWidth: Int?) async -> CGImage? {
        await ImagePipeline.shared.image(for: url, pixelEdge: pixelEdge, maxWidth: maxWidth)
    }

    // MARK: PlaybackActions

    func play() { app.player.togglePlayPause() }
    func pause() { app.player.togglePlayPause() }
    func togglePlayPause() { app.player.togglePlayPause() }
    func next() { app.player.next() }
    func previous() { app.player.previous() }
    func jump(to index: Int) { app.player.jump(to: index) }
    func seek(to seconds: Double) { app.player.seek(to: seconds) }
    func setShuffle(_ on: Bool) { app.player.setShuffle(on) }
    func cycleRepeat() { app.player.cycleRepeat() }
    func toggleAutoplay() { app.player.toggleAutoplay() }
    func cycleTransition() { app.player.cycleTransition() }

    func setRating(_ rating: DesignRating) {
        guard let track = app.player.current else { return }
        app.rate(track, Self.rating(rating))
    }

    func toggleLike() {
        guard let track = app.player.current else { return }
        app.rate(track, app.rating(of: track) == .like ? .none : .like)
    }

    func toggleDislike() {
        guard let track = app.player.current else { return }
        app.rate(track, app.rating(of: track) == .dislike ? .none : .dislike)
    }

    /// Moving the bar unmutes, as it would on a muted phone.
    func setVolume(_ volume: Double) {
        if app.settings.value.muted { app.player.toggleMute() }
        set(volume)
    }

    func toggleMute() { app.player.toggleMute() }

    func startRadio() {
        guard let track = app.player.current else { return }
        app.player.startRadio(from: track)
    }

    func setSleepTimer(_ timer: DesignSleepTimer.Kind?) {
        switch timer {
        case .minutes(let minutes): app.player.setSleepTimer(.at(.now.addingTimeInterval(Double(minutes) * 60)))
        case .endOfTrack: app.player.setSleepTimer(.endOfSong)
        case nil: app.player.setSleepTimer(nil)
        }
    }

    /// The app's own speeds, cycled in the order Settings offers them.
    func cycleSpeed() {
        let speeds = Settings.speeds
        var settings = app.settings.value
        let index = speeds.firstIndex(of: settings.speed) ?? 2
        settings.speed = speeds[(index + 1) % speeds.count]
        app.settings.value = settings
    }

    /// The song is already playing, so its library row is the picker the player's menu opens.
    func toggleInLibrary() {
        guard let track = app.player.current else { return }
        app.addToPlaylist(track)
    }

    // MARK: LyricsActions

    func seek(toLine index: Int) {
        guard let lyrics = app.player.lyrics.document, lyrics.isSynced, lyrics.starts.indices.contains(index) else { return }
        app.player.seek(to: lyrics.starts[index])
    }

    func setTranslation(_ on: Bool) {
        var settings = app.settings.value
        settings.lyricsTranslation = on
        app.settings.value = settings
    }

    func setRomanisation(_ on: Bool) {
        var settings = app.settings.value
        settings.lyricsRomanisation = on
        app.settings.value = settings
    }

    /// The app copies the song's link and confirms it with a toast, which is its own share path.
    func share() {
        guard let track = app.player.current else { return }
        app.copyLink(track.link)
    }

    func requestLyrics() {
        app.player.showsLyrics = model?.showsLyrics ?? true
    }

    // MARK: QueueActions

    func playNext(queueOffsets offsets: IndexSet) { app.player.playNext(queueOffsets: offsets) }
    func removeFromQueue(atOffsets offsets: IndexSet) { app.player.removeFromQueue(atOffsets: offsets) }
    func removeQueue(entryID: Int) { app.player.removeQueue(entryID: entryID) }
    func moveQueue(fromOffsets source: IndexSet, toOffset destination: Int) {
        app.player.moveQueue(fromOffsets: source, toOffset: destination)
    }

    func moveQueue(entryID: Int, to offset: Int) { app.player.moveQueue(entryID: entryID, to: offset) }
    func clearQueue() { app.player.clearQueue() }
    func clearUpcoming() { app.player.clearUpcoming() }
    func addToQueue(_ tracks: [DesignTrack]) { app.player.addToQueue(tracks.map(Self.track)) }
    func saveQueueAsPlaylist() { app.saveQueueAsPlaylist() }

    // MARK: CatalogActions

    // TODO(host): the page actions below need the app's own page model for a route. The app builds one per screen in
    // PageScreen; it is not reachable from AppModel as it stands, so the composition point must hand it over (a
    // `pageModels: [Route: PageModel]` on AppModel is the smallest change) before these compile.

    func play(_ page: CatalogSnapshot) { perform(.play, on: page) }
    func shuffle(_ page: CatalogSnapshot) { perform(.shuffle, on: page) }
    func startRadio(_ page: CatalogSnapshot) { perform(.radio, on: page) }

    func toggleInLibrary(_ page: CatalogSnapshot) {
        guard let kept = keptPage(page), let model = pageModel(for: page) else { return }
        app.toggleInLibrary(subscribe: kept.header?.following != nil, in: model)
    }

    func setPrivacy(_ privacy: PlaylistPrivacy, _ page: CatalogSnapshot) {
        // TODO(host): the app's own privacy type, mapped here once its name is checked.
        _ = (privacy, page)
    }

    func play(_ track: DesignTrack, in page: CatalogSnapshot, at index: Int) {
        guard let route = Self.route(page) else { return }
        app.player.play(route, at: index)
    }

    func toggleLike(_ track: DesignTrack) {
        let song = Self.track(track)
        app.rate(song, app.rating(of: song) == .like ? .none : .like)
    }

    func download(_ page: CatalogSnapshot) {
        // TODO(host): downloads are started from a page's own model; wire it with `pageModel(for:)`.
        _ = page
    }

    func share(_ page: CatalogSnapshot) {
        // TODO(host): a page's own link; wire it with `keptPage(_:)`.
        _ = page
    }

    func rename(_ page: CatalogSnapshot, to title: String) {
        guard let model = pageModel(for: page) else { return }
        app.renamePlaylist(in: model, to: title)
    }

    func delete(_ page: CatalogSnapshot) {
        guard let model = pageModel(for: page) else { return }
        app.deletePlaylist(in: model)
    }

    func move(_ tracks: IndexSet, to index: Int, in page: CatalogSnapshot) {
        guard let model = pageModel(for: page) else { return }
        app.moveInPlaylist(tracks, to: index, in: model)
    }

    func remove(_ tracks: IndexSet, in page: CatalogSnapshot) {
        // TODO(host): removal lives in PlaylistEdits; wire it with `pageModel(for:)`.
        _ = (tracks, page)
    }

    func addTracks(to page: CatalogSnapshot) {
        // TODO(host): the playlist picker is presented from the page; wire it with `pageModel(for:)`.
        _ = page
    }

    func loadMore(_ page: CatalogSnapshot) {
        guard let model = pageModel(for: page) else { return }
        model.loadMore(in: app)
    }

    // MARK: LibraryActions

    func setAlbumsByArtist(_ on: Bool) {
        var settings = app.settings.value
        settings.albumsByArtist = on
        app.settings.value = settings
    }

    func togglePin(_ card: DesignCard) {
        guard let route = card.route, let kept = app.pageCache[route]?.page,
              let pinned = Card(pinning: route, kept.header ?? PageHeader())
        else {
            app.showToast("That can only be pinned once its page has loaded")
            return
        }
        // TODO(host): pinning is written through the settings; the call is on AppModel+Library.
        _ = pinned
    }

    func signIn() { app.sheet = .signIn }
    func openAccount() { app.sheet = .settings }

    // MARK: NavigationActions

    func open(_ route: DesignRoute) { app.open(Self.route(route)) }
    func openAlbum(of track: DesignTrack) { app.openAlbum(of: Self.track(track)) }
    func openArtist(of track: DesignTrack) { app.openArtist(of: Self.track(track)) }
    func closeNowPlaying() { app.sheet = nil }
    func presentPlaylistPicker(for track: DesignTrack) { app.nowPlayingPicker = Self.track(track) }
    func toast(_ message: String) { app.showToast(message) }
    func presentSignIn() { app.sheet = .signIn }

    // MARK: Mapping

    /// The app's own route for a page, from the ID the host put in the snapshot.
    static func route(_ page: CatalogSnapshot) -> Route? {
        guard let id = page.id else { return nil }
        return switch page.kind {
        case .album, .ep, .single: .album(id)
        case .playlist: .playlist(id)
        case .artist: .artist(id)
        case .library: .library
        case .collection, .downloads, .history: nil
        }
    }

    private func keptPage(_ page: CatalogSnapshot) -> Page? {
        guard let route = Self.route(page) else { return nil }
        return app.pageCache[route]?.page
    }

    private func pageModel(for page: CatalogSnapshot) -> PageModel? {
        // TODO(host): see the note above; the composition point hands its page models to AppModel.
        _ = page
        return nil
    }

    private func perform(_ action: HeaderAction, on page: CatalogSnapshot) {
        guard let kept = keptPage(page) else { return }
        app.perform(action, on: kept)
    }

    static func track(_ track: Track) -> DesignTrack {
        DesignTrack(
            id: track.id, title: track.title,
            artists: track.artists.map { DesignArtist(id: $0.id, name: $0.name) },
            album: track.album.map { DesignAlbum(id: $0.id, name: $0.name) },
            duration: track.duration, thumbnail: track.thumbnail, trackNumber: track.trackNumber, isVideo: track.isVideo
        )
    }

    /// The design's songs are the app's songs: every field the design keeps is one the app's own model has.
    static func track(_ track: DesignTrack) -> Track {
        Track(
            id: track.id, title: track.title,
            artists: track.artists.map { ArtistRef(id: $0.id, name: $0.name) },
            album: track.album.map { AlbumRef(id: $0.id, name: $0.name) },
            duration: track.duration, thumbnail: track.thumbnail, trackNumber: track.trackNumber, isVideo: track.isVideo
        )
    }

    static func document(_ lyrics: Lyrics) -> LyricsDocument {
        let lines = lyrics.lines.indices.map { index in
            LyricsDocument.Line(
                text: lyrics.lines[index],
                start: lyrics.starts.indices.contains(index) ? lyrics.starts[index] : 0,
                words: lyrics.words.indices.contains(index)
                    ? lyrics.words[index].map { .init(text: $0.text, start: $0.start, end: $0.end) }
                    : [],
                translation: lyrics.translations.indices.contains(index) ? lyrics.translations[index] : "",
                romanised: lyrics.romanised.indices.contains(index) ? lyrics.romanised[index] : ""
            )
        }
        return LyricsDocument(lines: lines, isSynced: lyrics.isSynced, source: lyrics.source)
    }

    static func card(_ card: Card) -> DesignCard? {
        guard let kind = DesignCard.Kind(rawValue: card.kind.rawValue) else { return nil }
        return DesignCard(
            kind: kind, id: card.id, title: card.title, subtitle: card.subtitle, thumbnail: card.thumbnail,
            color: card.color, track: card.track.map(track)
        )
    }

    static func rating(_ rating: Rating) -> DesignRating {
        switch rating {
        case .none: .none
        case .like: .like
        case .dislike: .dislike
        }
    }

    static func rating(_ rating: DesignRating) -> Rating {
        switch rating {
        case .none: .none
        case .like: .like
        case .dislike: .dislike
        }
    }

    static func origin(_ origin: Queue<Track>.Entry.Origin) -> QueueSnapshot.Entry.Origin {
        switch origin {
        case .context: .context
        case .manual: .manual
        case .recommended: .recommended
        case .autoplay: .autoplay
        }
    }

    static func shuffle(_ mode: ShuffleMode) -> DesignShuffle {
        switch mode {
        case .off: .off
        case .on: .on
        case .smart: .smart
        }
    }

    static func repeatMode(_ mode: RepeatMode) -> DesignRepeat {
        switch mode {
        case .off: .off
        case .all: .all
        case .one: .one
        }
    }

    /// The blend the engine really has, which the queue's fourth capsule shows.
    static func transition(_ settings: Settings) -> DesignTransition {
        if settings.automix { return .automix }
        if settings.crossfade { return .crossfade(seconds: settings.crossfadeSeconds) }
        return .off
    }

    static func sleepTimer(_ timer: SleepTimer?) -> DesignSleepTimer? {
        switch timer {
        case .endOfSong: DesignSleepTimer(kind: .endOfTrack, remaining: 0)
        case .at(let date): DesignSleepTimer(kind: .minutes(0), remaining: max(0, date.timeIntervalSinceNow))
        case nil: nil
        }
    }

    static func route(_ route: DesignRoute) -> Route {
        switch route {
        case .home: .home
        case .library: .library
        case .libraryPlaylists: .libraryPlaylists
        case .downloads: .downloads
        case .history: .history
        case .explore: .explore
        case .album(let id): .album(id)
        case .playlist(let id): .playlist(id)
        case .artist(let id): .artist(id)
        case .genre(let id): .genre(id)
        }
    }

    /// Library's categories, as the app's Library offers them. Signed out it offers the charts and downloads only.
    static func categories(_ signedIn: Bool) -> [LibrarySnapshot.Category] {
        var categories: [LibrarySnapshot.Category] = [
            .init(id: "songs", title: "Songs", symbol: "music.note", route: .library),
            .init(id: "albums", title: "Albums", symbol: "square.stack", route: .library),
            .init(id: "artists", title: "Artists", symbol: "music.mic", route: .library),
            .init(id: "playlists", title: "Playlists", symbol: "music.note.list", route: .libraryPlaylists),
            .init(id: "downloads", title: "Downloads", symbol: "arrow.down.circle", route: .downloads),
        ]
        if signedIn { categories.append(.init(id: "history", title: "History", symbol: "clock", route: .history)) }
        return categories
    }
}
