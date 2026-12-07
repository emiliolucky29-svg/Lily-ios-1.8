import Foundation

/// The state every custom surface reads, and the actions it sends. One object, held by the host, so the player, the
/// lyrics, the queue and the pages are one presentation of one set of services.
///
/// The position is deliberately absent: it is pulled from `position` on the display's tick, as the app's own views
/// do, so nothing here is published sixty times a second.
@MainActor @Observable public final class DesignModel {
    // MARK: Playback

    public private(set) var playback = PlaybackSnapshot()
    public private(set) var queue = QueueSnapshot()
    /// The playing song's lyrics, and the states the host really has for them.
    public private(set) var lyrics = LyricsSnapshot()
    public private(set) var artwork = ArtworkSnapshot()
    public private(set) var motion: MotionArtworkSnapshot?
    /// Bumped by each seek, so a view that pulls the position only while playing still catches one made while paused.
    public private(set) var seekCount = 0
    /// Whether the lyrics are on screen, which is what makes the host load them for each song.
    public var showsLyrics = false {
        didSet { if showsLyrics, !oldValue { lyricsActions?.requestLyrics() } }
    }
    public private(set) var hasHinge = false
    /// Whether the host may show the rating buttons, and whether the lyrics' translation and romanisation are on.
    public private(set) var preferences = DesignPreferences()

    // MARK: Library and pages

    public private(set) var library = LibrarySnapshot()
    /// What the playlist picker over Now Playing is open on.
    public var pickerTrack: DesignTrack?

    // MARK: Collaborators

    public let playbackActions: any PlaybackActions
    public let lyricsActions: (any LyricsActions)?
    public let queueActions: (any QueueActions)?
    public let catalogActions: (any CatalogActions)?
    public let libraryActions: (any LibraryActions)?
    public let navigation: any NavigationActions
    /// The host's own clock, read by the views that draw the position, and by nothing else.
    public let position: any PlaybackClock
    public let artworkImages: any ArtworkProvider
    /// The song's volume, 0 to 1, and the setter behind it, through the phone's own volume.
    public let volume: any VolumeControl

    public init(
        playbackActions: any PlaybackActions, navigation: any NavigationActions, position: any PlaybackClock,
        artworkImages: any ArtworkProvider, volume: any VolumeControl,
        lyricsActions: (any LyricsActions)? = nil, queueActions: (any QueueActions)? = nil,
        catalogActions: (any CatalogActions)? = nil, libraryActions: (any LibraryActions)? = nil
    ) {
        self.playbackActions = playbackActions
        self.navigation = navigation
        self.position = position
        self.artworkImages = artworkImages
        self.volume = volume
        self.lyricsActions = lyricsActions
        self.queueActions = queueActions
        self.catalogActions = catalogActions
        self.libraryActions = libraryActions
    }

    // MARK: Projection

    /// The host calls these as its services change. Each replaces one snapshot, so only the views reading it redraw.
    public func apply(playback: PlaybackSnapshot) {
        if self.playback != playback { self.playback = playback }
    }

    public func apply(queue: QueueSnapshot) {
        if self.queue != queue { self.queue = queue }
    }

    public func apply(lyrics: LyricsSnapshot) {
        if self.lyrics != lyrics { self.lyrics = lyrics }
    }

    public func apply(artwork: ArtworkSnapshot) {
        if self.artwork != artwork { self.artwork = artwork }
    }

    public func apply(motion: MotionArtworkSnapshot?) {
        if self.motion != motion { self.motion = motion }
    }

    public func apply(library: LibrarySnapshot) {
        if self.library != library { self.library = library }
    }

    public func apply(preferences: DesignPreferences) {
        if self.preferences != preferences { self.preferences = preferences }
    }

    public func setHasHinge(_ hasHinge: Bool) {
        if self.hasHinge != hasHinge { self.hasHinge = hasHinge }
    }

    /// A seek the host has carried out, or is carrying out: the views drawing the position look again.
    public func noteSeek() {
        seekCount += 1
    }

    /// What a page shows while its own model loads: the design's own empty state rather than a blank screen.
    public var playing: DesignTrack? { playback.track }

    /// The accent the player follows: the artwork's vivid colour, which the host derived from the cover.
    public var artworkAccent: RGB? { artwork.vivid }
}

/// The presentation preferences the design reads. The host writes them from its own settings.
public struct DesignPreferences: Equatable, Sendable {
    /// Whether the account's rating buttons are shown at all.
    public var ratingButtons: Bool
    /// Whether lyrics show a translation, and their romanisation.
    public var lyricsTranslation: Bool
    public var lyricsRomanisation: Bool
    /// The motion diagnostics the lyrics can be run in, which Settings ▸ Playback offers as a check.
    public var lyricsDiagnostics: Bool
    /// The player's speed, which the lyrics' fill is scaled by.
    public var speed: Double
    /// Whether moving art is wanted at all, as Settings' own preference says.
    public var animatedArt: Bool
    /// Whether a fold of the half-open hinge skips through the song.
    public var foldToScrub: Bool

    public init(
        ratingButtons: Bool = true, lyricsTranslation: Bool = false, lyricsRomanisation: Bool = false,
        lyricsDiagnostics: Bool = false, speed: Double = 1, animatedArt: Bool = true, foldToScrub: Bool = false
    ) {
        self.ratingButtons = ratingButtons
        self.lyricsTranslation = lyricsTranslation
        self.lyricsRomanisation = lyricsRomanisation
        self.lyricsDiagnostics = lyricsDiagnostics
        self.speed = speed
        self.animatedArt = animatedArt
        self.foldToScrub = foldToScrub
    }
}
