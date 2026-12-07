import CoreGraphics
import Foundation

// The design's view of the app, as plain values. The host adapter projects these from the real services on every
// change; nothing here stores state of its own, so there is never a second copy of the player, queue or library.

/// What Now Playing needs to know about the sound.
public struct PlaybackSnapshot: Equatable, Sendable {
    /// The song shown, also while it loads, once stopped and when restored.
    public var track: DesignTrack?
    /// The player means to play, through loading and stalls: the play button's own state.
    public var isPlaying: Bool
    /// Loading the song, or stalled waiting on the network while playing.
    public var isBuffering: Bool
    /// A blend between this song and the next is under way, which the progress bar says.
    public var isMixing: Bool
    /// The song's length in seconds; 0 until known.
    public var duration: Double
    /// How far the song has downloaded from where it plays, 0 to 1, for the bar's buffered fill.
    public var bufferedFraction: Double
    /// The account's rating of the song playing; `.none` signed out.
    public var rating: DesignRating
    /// The blend the engine really has, for the queue's transition capsule.
    public var transition: DesignTransition
    /// A timed sleep's remaining time, for the player's menu.
    public var sleepTimer: DesignSleepTimer?

    public init(
        track: DesignTrack? = nil, isPlaying: Bool = false, isBuffering: Bool = false, isMixing: Bool = false,
        duration: Double = 0, bufferedFraction: Double = 0, rating: DesignRating = .none,
        transition: DesignTransition = .off, sleepTimer: DesignSleepTimer? = nil
    ) {
        self.track = track
        self.isPlaying = isPlaying
        self.isBuffering = isBuffering
        self.isMixing = isMixing
        self.duration = duration
        self.bufferedFraction = bufferedFraction
        self.rating = rating
        self.transition = transition
        self.sleepTimer = sleepTimer
    }

    /// The song has nothing loaded: no lyrics, no stream, no progress to draw.
    public var isStopped: Bool { track == nil }
}

/// The position is deliberately not here. It is read from the host's own clock by the views that need it, on the
/// display's tick, so no observable value is published at 60 Hz.

public enum DesignRating: String, Equatable, Sendable {
    case none, like, dislike
}

/// The blend the engine has, as the queue's fourth capsule shows it: none, a crossfade, or Automix.
public enum DesignTransition: Equatable, Sendable {
    case off
    case crossfade(seconds: Double)
    case automix
}

/// Never kept between launches, as the host's own timer is not.
public struct DesignSleepTimer: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case minutes(Int)
        /// To the end of the song playing.
        case endOfTrack
    }

    public var kind: Kind
    /// Seconds left, for the countdown beside the menu item.
    public var remaining: Double

    public init(kind: Kind, remaining: Double) {
        self.kind = kind
        self.remaining = remaining
    }
}

/// A song, as every surface names it. The design never needs the host's whole model, only what it draws.
public struct DesignTrack: Identifiable, Hashable, Sendable {
    public var id: String
    public var title: String
    public var artists: [DesignArtist]
    public var album: DesignAlbum?
    /// Length in seconds, when the host said.
    public var duration: Int?
    public var thumbnail: String?
    public var trackNumber: Int?
    public var isVideo: Bool

    public init(
        id: String, title: String, artists: [DesignArtist] = [], album: DesignAlbum? = nil, duration: Int? = nil,
        thumbnail: String? = nil, trackNumber: Int? = nil, isVideo: Bool = false
    ) {
        self.id = id
        self.title = title
        self.artists = artists
        self.album = album
        self.duration = duration
        self.thumbnail = thumbnail
        self.trackNumber = trackNumber
        self.isVideo = isVideo
    }

    public var artistNames: String { artists.map(\.name).joined(separator: ", ") }
    public var firstArtistId: String? { artists.lazy.compactMap(\.id).first }
    public var seconds: Double { Double(duration ?? 0) }
}

public struct DesignArtist: Identifiable, Hashable, Sendable {
    public var id: String?
    public var name: String

    public init(id: String?, name: String) {
        self.id = id
        self.name = name
    }

    /// The identity the design uses in a row: the ID when the host has one, else the name.
    public var identity: String { id ?? name }
}

public struct DesignAlbum: Hashable, Sendable {
    public var id: String
    public var name: String

    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}

// MARK: - Lyrics

/// The playing song's lyrics, as the panel receives them. `availability` carries the states the host really has,
/// so an offline or failed load reads as the design's own message rather than as an empty panel.
public struct LyricsSnapshot: Equatable, Sendable {
    public enum Availability: Equatable, Sendable {
        case idle
        case loading
        case unavailable
        case loaded(LyricsDocument)
        /// The sentence to show, such as "Couldn't load lyrics: You're offline."
        case failed(String)
    }

    public var availability: Availability
    /// The host's own speed for the song, which the fill and the anticipation are scaled by.
    public var speed: Double
    /// Whether the host offers a translation for this song, which the menu's switch follows.
    public var hasTranslations: Bool
    /// Likewise its romanisation.
    public var isRomanised: Bool

    public init(
        availability: Availability = .idle, speed: Double = 1, hasTranslations: Bool = false, isRomanised: Bool = false
    ) {
        self.availability = availability
        self.speed = speed
        self.hasTranslations = hasTranslations
        self.isRomanised = isRomanised
    }

    public var document: LyricsDocument? {
        if case .loaded(let document) = availability { document } else { nil }
    }

    /// The sentence a panel shows when it has no lines to draw.
    public var message: String? {
        switch availability {
        case .idle: "Play something to see its lyrics."
        case .unavailable: "Lyrics aren't available for this song."
        case .failed(let message): message
        case .loading, .loaded: nil
        }
    }
}

/// One line and everything timed for it. Times are seconds from the song's start, as the host gives them, never
/// rescaled: the panel divides by `speed` itself where the wall clock needs it.
public struct LyricsDocument: Equatable, Sendable {
    public struct Word: Equatable, Sendable {
        /// As sung, keeping any space after it.
        public var text: String
        public var start: Double
        public var end: Double

        public init(text: String, start: Double, end: Double) {
            self.text = text
            self.start = start
            self.end = end
        }
    }

    public struct Line: Equatable, Sendable {
        public var text: String
        public var start: Double
        /// Empty when the line is not sung word by word; a line may still have none among others that do.
        public var words: [Word]
        /// "" where the line has none.
        public var translation: String
        public var romanised: String

        public init(text: String, start: Double, words: [Word] = [], translation: String = "", romanised: String = "") {
            self.text = text
            self.start = start
            self.words = words
            self.translation = translation
            self.romanised = romanised
        }
    }

    public var lines: [Line]
    /// False for unsynced lyrics, which the panel draws whole.
    public var isSynced: Bool
    /// Where they come from, such as "Source: Musixmatch".
    public var source: String

    public init(lines: [Line], isSynced: Bool = true, source: String = "") {
        self.lines = lines
        self.isSynced = isSynced
        self.source = source
    }

    public var isWordSynced: Bool { isSynced && lines.contains { !$0.words.isEmpty } }
    public var hasTranslations: Bool { lines.contains { !$0.translation.isEmpty } }
    public var isRomanised: Bool { lines.contains { !$0.romanised.isEmpty } }

    /// The line playing at `time`, the last one starting at or before it. Nil before the first, and for unsynced
    /// lyrics. Binary search, as the panel asks on every frame.
    public func lineIndex(at time: Double) -> Int? {
        guard isSynced else { return nil }
        var low = 0
        var high = lines.count
        while low < high {
            let middle = (low + high) / 2
            if lines[middle].start <= time { low = middle + 1 } else { high = middle }
        }
        return low == 0 ? nil : low - 1
    }

    /// The word at `time` within `line`, for the fill: the last word starting at or before it.
    public func wordIndex(in line: Int, at time: Double) -> Int? {
        guard lines.indices.contains(line) else { return nil }
        let words = lines[line].words
        var low = 0
        var high = words.count
        while low < high {
            let middle = (low + high) / 2
            if words[middle].start <= time { low = middle + 1 } else { high = middle }
        }
        return low == 0 ? nil : low - 1
    }
}

// MARK: - Artwork

/// The player's colours, which the host derives from the cover and the design only draws. Nil for artwork that
/// can't be had, so the backdrop falls back to its own floor rather than the last song's colours.
public struct ArtworkSnapshot: Equatable, Sendable {
    /// The vivid colour the accent follows; nil for greyish artwork, whose hue means nothing.
    public var vivid: RGB?
    /// `edge * edge` colours, row by row from the top, for the backdrop's mesh.
    public var mesh: [RGB]
    /// Nine broad regions for the lyrics' atmosphere.
    public var atmosphere: [RGB]
    /// The cover's URL, for the artwork view and the moving cover's fallback frame.
    public var thumbnail: String?

    public init(vivid: RGB? = nil, mesh: [RGB] = [], atmosphere: [RGB] = [], thumbnail: String? = nil) {
        self.vivid = vivid
        self.mesh = mesh
        self.atmosphere = atmosphere
        self.thumbnail = thumbnail
    }

    public var isEmpty: Bool { mesh.isEmpty && atmosphere.isEmpty && vivid == nil }
}

/// A colour as sRGB components from 0 to 1. Same shape as the host's own, so a projection is a copy of three numbers
/// and the design's colour maths (`Theme`, the palette's readable range) runs unchanged.
public struct RGB: Codable, Hashable, Sendable {
    public var r, g, b: Double

    public init(r: Double, g: Double, b: Double) {
        self.r = r
        self.g = g
        self.b = b
    }

    /// From `0xRRGGBB`.
    public init(hex: UInt32) {
        self.init(
            r: Double(hex >> 16 & 0xFF) / 255, g: Double(hex >> 8 & 0xFF) / 255, b: Double(hex & 0xFF) / 255
        )
    }
}

/// A moving cover the host has, which the design draws in its own geometry. The host owns resolution, permissions
/// and the preference that turns it off; this only says what there is.
public struct MotionArtworkSnapshot: Equatable, Sendable {
    /// Named as its source, which another song may share.
    public var id: String
    /// The file to play, nil while only the still frame is known.
    public var file: URL?
    /// The still frame shown until the clip draws, and instead of it when moving art is off.
    public var hasFrame: Bool

    public init(id: String, file: URL? = nil, hasFrame: Bool = true) {
        self.id = id
        self.file = file
        self.hasFrame = hasFrame
    }
}

// MARK: - Queue

/// The queue as it will really play. Entries carry the host's own entry identity, not a song's, so the same song
/// twice is two rows and an edit lands on the right one.
public struct QueueSnapshot: Equatable, Sendable {
    public struct Entry: Identifiable, Hashable, Sendable {
        public enum Origin: String, Hashable, Sendable {
            /// The album, playlist or radio the user started, or the rest of it still arriving.
            case context
            /// A song the user added, or chose to play next.
            case manual
            /// A Smart Shuffle pick.
            case recommended
            /// A song AutoPlay queued, to play once the queue's own have.
            case autoplay
        }

        /// Unique within the queue: a row's identity across edits.
        public var id: Int
        public var track: DesignTrack
        public var origin: Origin

        public init(id: Int, track: DesignTrack, origin: Origin) {
            self.id = id
            self.track = track
            self.origin = origin
        }

        public var isAutoplay: Bool { origin == .autoplay }
        public var isExplicit: Bool { origin == .context || origin == .manual }
    }

    public var entries: [Entry]
    public var currentIndex: Int?
    /// Bumped by the host whenever entries change, so a view knows when to look again.
    public var revision: Int
    public var shuffle: DesignShuffle
    public var repeatMode: DesignRepeat
    public var autoplay: Bool

    public init(
        entries: [Entry] = [], currentIndex: Int? = nil, revision: Int = 0, shuffle: DesignShuffle = .off,
        repeatMode: DesignRepeat = .off, autoplay: Bool = false
    ) {
        self.entries = entries
        self.currentIndex = currentIndex
        self.revision = revision
        self.shuffle = shuffle
        self.repeatMode = repeatMode
        self.autoplay = autoplay
    }

    public var count: Int { entries.count }

    /// The songs after the one playing, split where AutoPlay's recommendations begin: the panel's two lists, and the
    /// queue offsets every edit is addressed by. `base` is where the first waiting entry sits in the host's queue.
    public var sections: Sections {
        guard let currentIndex, entries.indices.contains(currentIndex) else {
            return Sections(base: 0, waiting: [], autoplay: [])
        }
        let upcoming = Array(entries[(currentIndex + 1)...])
        let split = upcoming.firstIndex { $0.isAutoplay } ?? upcoming.count
        return Sections(base: currentIndex + 1, waiting: Array(upcoming[..<split]), autoplay: Array(upcoming[split...]))
    }

    public struct Sections: Equatable, Sendable {
        public var base: Int
        public var waiting: [Entry]
        public var autoplay: [Entry]

        public init(base: Int, waiting: [Entry], autoplay: [Entry]) {
            self.base = base
            self.waiting = waiting
            self.autoplay = autoplay
        }
    }

    /// Where an entry sits in the host's queue, for an action addressed by offset.
    public func offset(of id: Entry.ID) -> Int? {
        entries.firstIndex { $0.id == id }
    }
}

public enum DesignShuffle: String, Equatable, Sendable {
    case off, on, smart
}

public enum DesignRepeat: String, Equatable, Sendable {
    case off, all, one
}

// MARK: - Catalogue and Library

/// A page of songs, albums, playlists or an artist, as the shared page views draw it: a header, the sections the
/// host really returned, and where more of it comes from.
public struct CatalogSnapshot: Equatable, Sendable {
    public var kind: Kind
    /// The host's own ID for the page: the album's, the playlist's, the artist's. Nil for a page that has none.
    public var id: String?
    public var header: PageHeaderSnapshot
    public var sections: [PageSectionSnapshot]
    /// Whether the host has more of this page to fetch.
    public var hasMore: Bool
    /// Nil when the page loaded; the sentence to show otherwise.
    public var failure: String?

    public init(
        kind: Kind = .album, id: String? = nil, header: PageHeaderSnapshot = PageHeaderSnapshot(),
        sections: [PageSectionSnapshot] = [], hasMore: Bool = false, failure: String? = nil
    ) {
        self.kind = kind
        self.id = id
        self.header = header
        self.sections = sections
        self.hasMore = hasMore
        self.failure = failure
    }

    public enum Kind: String, Equatable, Sendable {
        case album, ep, single, playlist, artist, library, collection, downloads, history
    }
}

public struct PageHeaderSnapshot: Equatable, Sendable {
    public var title: String
    public var subtitle: String
    public var thumbnail: String?
    /// The artist's page, for the header's own link; nil when the page has none.
    public var artistId: String?
    public var artistName: String?
    /// A wide banner, drawn in its own shape rather than cropped to a card.
    public var banner: Bool
    /// Whether the account has it saved; nil signed out, or when the host doesn't say.
    public var saved: Bool?
    /// Whether the account follows the artist; nil when the page isn't an artist's.
    public var following: Bool?
    public var privacy: PlaylistPrivacy?
    /// "Album · 2025", or the playlist's owner and song count, as the host words it.
    public var meta: String

    public init(
        title: String = "", subtitle: String = "", thumbnail: String? = nil, artistId: String? = nil,
        artistName: String? = nil, banner: Bool = false, saved: Bool? = nil, following: Bool? = nil,
        privacy: PlaylistPrivacy? = nil, meta: String = ""
    ) {
        self.title = title
        self.subtitle = subtitle
        self.thumbnail = thumbnail
        self.artistId = artistId
        self.artistName = artistName
        self.banner = banner
        self.saved = saved
        self.following = following
        self.privacy = privacy
        self.meta = meta
    }
}

public enum PlaylistPrivacy: String, Equatable, Sendable {
    case `public`, `private`, unlisted
}

public struct PageSectionSnapshot: Equatable, Sendable {
    public var title: String
    public var kind: Kind
    /// The page "More" opens, when the section has one.
    public var more: DesignRoute?
    public var items: [Item]

    public init(title: String = "", kind: Kind = .tracks, more: DesignRoute? = nil, items: [Item] = []) {
        self.title = title
        self.kind = kind
        self.more = more
        self.items = items
    }

    public enum Kind: String, Equatable, Sendable {
        case tracks, cards, rows, topSongs, albums, singles, live, compilations, videos, about
    }

    public enum Item: Equatable, Sendable {
        case track(DesignTrack)
        case card(DesignCard)
        case line(title: String, detail: String?)
    }
}

/// A card on a shelf: an album, playlist, artist, genre, or a song played with a radio after it.
public struct DesignCard: Identifiable, Hashable, Sendable {
    public enum Kind: String, Hashable, Sendable {
        case album, playlist, artist, genre, song
    }

    public var kind: Kind
    public var id: String
    public var title: String
    public var subtitle: String
    public var thumbnail: String?
    /// A genre's own colour, as 0xRRGGBB.
    public var color: UInt32?
    /// The song a song card plays.
    public var track: DesignTrack?

    public init(
        kind: Kind, id: String, title: String, subtitle: String = "", thumbnail: String? = nil, color: UInt32? = nil,
        track: DesignTrack? = nil
    ) {
        self.kind = kind
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.thumbnail = thumbnail
        self.color = color
        self.track = track
    }

    /// The page the card opens, if it opens one rather than playing.
    public var route: DesignRoute? {
        switch kind {
        case .album: .album(id)
        case .playlist: .playlist(id)
        case .artist: .artist(id)
        case .genre: .genre(id)
        case .song: nil
        }
    }
}

/// A destination, as the design asks the host to open it. The host maps it to its own route type; the design
/// never pushes a stack of its own.
public enum DesignRoute: Hashable, Sendable {
    case home
    case library
    case libraryPlaylists
    case downloads
    case history
    case explore
    case album(String)
    case playlist(String)
    case artist(String)
    case genre(String)
}

/// Library's own state: whether there is an account, which categories the host has, and what is pinned.
public struct LibrarySnapshot: Equatable, Sendable {
    public struct Category: Identifiable, Hashable, Sendable {
        public var id: String
        public var title: String
        public var symbol: String
        public var route: DesignRoute
        /// How many items the host reports, when it reports one.
        public var count: Int?

        public init(id: String, title: String, symbol: String, route: DesignRoute, count: Int? = nil) {
            self.id = id
            self.title = title
            self.symbol = symbol
            self.route = route
            self.count = count
        }
    }

    public var isSignedIn: Bool
    public var categories: [Category]
    public var pinned: [DesignCard]
    /// Whether Library lists albums by artist rather than as the host sorts them.
    public var albumsByArtist: Bool
    /// The account's name and picture, when there is one.
    public var accountName: String?
    public var accountPhoto: String?

    public init(
        isSignedIn: Bool = false, categories: [Category] = [], pinned: [DesignCard] = [], albumsByArtist: Bool = false,
        accountName: String? = nil, accountPhoto: String? = nil
    ) {
        self.isSignedIn = isSignedIn
        self.categories = categories
        self.pinned = pinned
        self.albumsByArtist = albumsByArtist
        self.accountName = accountName
        self.accountPhoto = accountPhoto
    }
}

// MARK: - Geometry

/// A size the design lays out for, so a check can be run without a screen.
public struct DesignSize: Equatable, Sendable {
    public var width: CGFloat
    public var height: CGFloat
    public var safeTop: CGFloat
    public var safeBottom: CGFloat

    public init(width: CGFloat, height: CGFloat, safeTop: CGFloat = 0, safeBottom: CGFloat = 0) {
        self.width = width
        self.height = height
        self.safeTop = safeTop
        self.safeBottom = safeBottom
    }

    /// A 430 pt iPhone, the references' own size.
    public static let phone = DesignSize(width: 430, height: 932, safeTop: 59, safeBottom: 34)
}
