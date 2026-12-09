import CoreGraphics

/// A playlist page's geometry, in points: the references' composition in one place, so the page, its rows and the
/// checks that hold them to it all read the same numbers.
nonisolated enum PlaylistMetrics {
    // MARK: The page

    static let margin: CGFloat = 20
    /// The cover's share of the screen's width: just under two thirds, as the references set it.
    static let coverRatio: CGFloat = 0.655
    static let coverRadius: CGFloat = 10
    static let coverShadowRadius: CGFloat = 14
    static let coverShadowY: CGFloat = 6
    static let coverShadowOpacity = 0.14
    static let heroTop: CGFloat = 24
    static let coverToTitle: CGFloat = 24
    static let titleSize: CGFloat = 22
    static let creatorSize: CGFloat = 19.5
    static let titleToCreator: CGFloat = 5
    static let creatorToControls: CGFloat = 15
    static let controlsToDescription: CGFloat = 17
    static let descriptionToSongs: CGFloat = 18
    /// From the controls to the first song, where a page has no description between them, as History's and Downloads'.
    static let controlsToSongs: CGFloat = 22
    static let descriptionSize: CGFloat = 15.5
    static let descriptionLines = 2
    /// The points of its second line the description fades over, before MORE's own space.
    static let descriptionFeather: CGFloat = 32
    static let moreSize: CGFloat = 12

    // MARK: Shuffle, Play, Add

    static let control: CGFloat = 48
    static let playWidth: CGFloat = 160
    static let controlGap: CGFloat = 14
    static let controlSymbol: CGFloat = 23
    static let playSymbol: CGFloat = 17
    static let playTextGap: CGFloat = 8
    /// 48 + 14 + 160 + 14 + 48.
    static var controlGroup: CGFloat { 2 * control + playWidth + 2 * controlGap }

    // MARK: A song

    /// The cover, and the row it sits in. Both references measure the same: 44 pt of cover in a 71 pt row, so about
    /// 13 pt of air above and below it, and seven songs on a screen.
    static let art: CGFloat = 44
    static let artRadius: CGFloat = 5
    static let artGap: CGFloat = 16
    static let rowHeight: CGFloat = 71
    static let rowTitle: CGFloat = 16
    static let rowArtist: CGFloat = 14
    /// Room the menu keeps at the row's trailing edge, so no title runs under it.
    static let menu: CGFloat = 52
    static let menuTarget: CGFloat = 44
    static let menuSymbol: CGFloat = 18

    /// Where a song's text starts, and so where the lines between songs do.
    static var textLeading: CGFloat { margin + art + artGap }

    static func cover(_ width: CGFloat) -> CGFloat { (max(0, width) * coverRatio).rounded() }
}
