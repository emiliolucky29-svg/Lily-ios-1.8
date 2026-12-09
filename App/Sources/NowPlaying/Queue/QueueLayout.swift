import CoreGraphics

/// The queue screen's geometry in one place, at the 393 pt reference width the two references were measured at.
nonisolated enum QueueLayout {
    /// The songs' margin, which the header above and the four mode buttons share.
    static let margin: CGFloat = 32
    /// The four buttons under the song's header.
    static let modesTop: CGFloat = 18
    static let mode: CGFloat = 38
    static let modeSpacing: CGFloat = 13
    /// From the buttons' foot to the queue's heading, then the heading's own line.
    static let headingTop: CGFloat = 24
    static let headingBottom: CGFloat = 8
    static let heading: CGFloat = 22
    /// A song's row: its cover, the song over its artist, and the handle that moves it.
    static let row: CGFloat = 56
    static let art: CGFloat = 48
    static let artRadius: CGFloat = 5
    static let artGap: CGFloat = 12
    static let title: CGFloat = 17
    static let subtitle: CGFloat = 13.5
    /// Where a finger takes a row to move it, wider than the three lines drawn in it.
    static let handleTarget: CGFloat = 44
    /// From the row that adds songs to AutoPlay's heading, then its songs.
    static let autoplayTop: CGFloat = 26
    static let autoplayGap: CGFloat = 3
    static let autoplaySongsTop: CGFloat = 8
    /// The last points of the list, which fade into the player's background before its bar.
    static let feather: CGFloat = 52
    /// Room under the last row, so it can be scrolled clear of the feather.
    static let contentBottom: CGFloat = 24
}
