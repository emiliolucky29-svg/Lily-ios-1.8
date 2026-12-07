import Foundation

/// Where the song has got to. The host's own clock, not a copy: the design reads it on the display's tick, so a pause,
/// a seek, a change of speed or a change of song is the host's answer on the very next frame.
@MainActor public protocol PlaybackClock: AnyObject {
    /// In seconds from the song's start.
    var time: Double { get }
    /// How far the song has downloaded from where it plays, 0 to 1.
    var buffered: Double { get }
}

/// The phone's own volume, which iOS keeps in sixteenths. The host writes and reads it; the design only draws it.
@MainActor public protocol VolumeControl: AnyObject {
    /// 0 to 1.
    var level: Double { get }
    func set(_ level: Double)
}

/// The lyrics' own loading, which the panel asks for by being on screen. Kept apart from the other actions as it is
/// the one thing the design triggers rather than sends.
@MainActor public protocol LyricsLoading: AnyObject {
    /// The lyrics are on screen, so the host loads them for each song.
    func requestLyrics()
}

extension LyricsActions {
    /// The default for a host that loads lyrics as soon as the song changes.
    public func requestLyrics() {}
}
