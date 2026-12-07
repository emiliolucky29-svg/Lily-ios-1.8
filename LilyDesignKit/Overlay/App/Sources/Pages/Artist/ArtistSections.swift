import SwiftUI
import YTMCore

/// Apple Music's artist page measures each section from a 390-point phone and scales it with the screen, so a wider
/// one keeps the same proportions rather than showing larger cards.
nonisolated enum ArtistSectionMetrics {
    /// 36–37 pixels of the reference's 709: the page's own margin, 20 points of 390.
    static let inset: CGFloat = 20
    /// The space from the last text of a section to the next section's heading.
    static let sectionSpacing: CGFloat = 38
    /// The heading to what it names.
    static let headerSpacing: CGFloat = 14
    static let heading: CGFloat = 22
    static let chevron: CGFloat = 17
    static let carouselSpacing: CGFloat = 12

    /// 55–56 points for a song's row, whose artwork is 47–48 across and whose text starts at its right.
    static let songRow: CGFloat = 56
    static let songArt: CGFloat = 48
    static let songArtRadius: CGFloat = 5
    static let songTextGap: CGFloat = 12
    static let songTitle: CGFloat = 16
    static let songSubtitle: CGFloat = 13.5

    static let artworkRadius: CGFloat = 8
    static let cardTitle: CGFloat = 14
    static let cardSubtitle: CGFloat = 13.5
    static let artToTitle: CGFloat = 7

    static let relatedName: CGFloat = 15
    static let relatedNameGap: CGFloat = 8

    /// 283 pixels of the reference's 709: two whole covers and a glimpse of the third.
    static func artwork(in width: CGFloat) -> CGFloat { (width * 0.40).rounded() }

    /// 586 pixels of 709: one whole wide music video and a glimpse of the next.
    static func videoWidth(in width: CGFloat) -> CGFloat { (width * 0.827).rounded() }

    static func videoHeight(in width: CGFloat) -> CGFloat { (videoWidth(in: width) * 9 / 16).rounded() }

    /// 181 pixels of 709: three whole related artists and a glimpse of a fourth.
    static func relatedDiameter(in width: CGFloat) -> CGFloat { (width * 0.255).rounded() }
}

/// What a section of the page is drawn as, from the name YouTube gives its shelf.
enum ArtistSectionKind {
    case topSongs, albums, singles, videos, playlists, liveAlbums, compilations, appearsOn, similarArtists, other

    init(_ title: String) {
        let title = title.lowercased()
        if title.contains("top song") || title == "songs" {
            self = .topSongs
        } else if title.contains("single") {
            self = .singles
        } else if title.contains("video") {
            self = .videos
        } else if title.contains("live") {
            self = .liveAlbums
        } else if title.contains("compilation") {
            self = .compilations
        } else if title.contains("appear") || title.contains("featured on") {
            self = .appearsOn
        } else if title.contains("playlist") {
            self = .playlists
        } else if title.contains("similar") || title.contains("fans might") {
            self = .similarArtists
        } else if title.contains("album") {
            self = .albums
        } else {
            self = .other
        }
    }

    /// The references keep their chevron on these, where the page holds more than the carousel shows.
    var showsSeeAll: Bool {
        switch self {
        case .topSongs, .albums, .singles, .videos: true
        default: false
        }
    }
}

/// What a release's card says under its title: its year, who it is by, or who made the playlist.
enum ArtistReleaseDetail {
    case year, artists, curator

    static func subtitle(of card: Card, detail: ArtistReleaseDetail) -> String? {
        switch detail {
        case .year:
            year(of: card.subtitle)
        case .artists:
            artists(of: card.subtitle)
        case .curator:
            parts(card.subtitle).first { $0 != "Playlist" }
        }
    }

    /// The labels YouTube puts before a release's own details.
    private static let types: Set<String> = [
        "Album", "Single", "EP", "Live album", "Compilation", "Soundtrack", "Playlist", "Audiobook", "Podcast",
    ]

    /// YouTube's " • " separates a tile's details: "Album • Artist • 2024".
    private static func parts(_ subtitle: String) -> [String] {
        subtitle.components(separatedBy: " • ").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// "2013" of "Single • Ariana Grande • 2013".
    static func year(of subtitle: String) -> String? {
        parts(subtitle).first { $0.count == 4 && $0.allSatisfy(\.isNumber) }
    }

    /// "Ariana Grande", as "Appears On" and a playlist's owner name the artist rather than the year.
    static func artists(of subtitle: String) -> String? {
        let names = parts(subtitle).filter { !types.contains($0) && year(of: $0) == nil }
        return names.isEmpty ? nil : names.joined(separator: ", ")
    }
}

/// A section's name in the references' own size, with the chevron beside it, not at the far edge.
struct ArtistSectionHeading: View {
    let title: String
    let more: Route?
    let appearance: ArtistAppearance

    @Environment(AppModel.self) private var app

    var body: some View {
        Group {
            if let more {
                Button { app.open(more) } label: { line(chevron: true) }
                    .buttonStyle(PressScale(scale: 0.98))
                    .accessibilityLabel("See all \(title)")
            } else {
                line(chevron: false)
            }
        }
        .padding(.horizontal, ArtistSectionMetrics.inset)
        .padding(.top, ArtistSectionMetrics.sectionSpacing)
        .padding(.bottom, ArtistSectionMetrics.headerSpacing)
    }

    private func line(chevron: Bool) -> some View {
        HStack(spacing: 7) {
            Text(title)
                .scaledFont(ArtistSectionMetrics.heading, weight: .bold)
                .foregroundStyle(appearance.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .accessibilityAddTraits(.isHeader)
            if chevron {
                Image(systemName: "chevron.right")
                    .font(.system(size: ArtistSectionMetrics.chevron, weight: .semibold))
                    .foregroundStyle(appearance.secondary)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}

/// Top Songs: five songs a page, the next five as the carousel is swiped, as the references lay them out.
struct ArtistTopSongs: View {
    let section: TrackSection
    /// The years the page's releases give their albums, so a song says "album · year".
    let years: [String: String]
    /// Songs the artist's own "Songs" playlist adds, so the carousel runs past the five the page lists.
    let extra: [Track]
    let appearance: ArtistAppearance
    /// The page's width, its margins included.
    let width: CGFloat

    @Environment(\.displayScale) private var scale
    @ScaledMetric(relativeTo: .body) private var rowHeight: CGFloat = 56

    /// The page's own five first, then the playlist's, never a song twice.
    private var tracks: [Track] {
        guard !extra.isEmpty else { return section.tracks }
        var seen = Set(section.tracks.map(\.id))
        return section.tracks + extra.filter { seen.insert($0.id).inserted }
    }

    /// What a row plays: the whole carousel from the song tapped.
    private var playback: TrackSection {
        TrackSection(title: section.title, tracks: tracks, mode: section.mode, more: section.more)
    }

    private var pages: [[Int]] {
        stride(from: 0, to: tracks.count, by: 5).map { start in
            Array(start..<min(start + 5, tracks.count))
        }
    }

    /// A short last page keeps the height of five rows, so swiping to it moves nothing below it.
    private var height: CGFloat { rowHeight * CGFloat(min(5, max(1, tracks.count))) }

    private var contentWidth: CGFloat { max(1, width - 2 * ArtistSectionMetrics.inset) }

    var body: some View {
        ArtistSectionHeading(title: section.title, more: section.more, appearance: appearance)
        if pages.count > 1 {
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 0) {
                    ForEach(pages.indices, id: \.self) { page in
                        self.page(page)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.viewAligned)
            .scrollIndicators(.hidden)
            .contentMargins(.horizontal, ArtistSectionMetrics.inset, for: .scrollContent)
            .scrollClipDisabled()
        } else {
            page(0)
                .padding(.horizontal, ArtistSectionMetrics.inset)
        }
    }

    private func page(_ index: Int) -> some View {
        VStack(spacing: 0) {
            ForEach(pages[index], id: \.self) { at in
                ArtistTopSongRow(
                    section: playback, index: at, years: years, height: rowHeight, appearance: appearance
                )
                if at != pages[index].last {
                    appearance.separator
                        .frame(height: 1 / scale)
                        .padding(.leading, ArtistSectionMetrics.songArt + ArtistSectionMetrics.songTextGap)
                }
            }
        }
        .frame(width: contentWidth, alignment: .top)
        .frame(height: height, alignment: .top)
    }
}

private struct ArtistTopSongRow: View {
    let section: TrackSection
    let index: Int
    let years: [String: String]
    let height: CGFloat
    let appearance: ArtistAppearance

    @Environment(AppModel.self) private var app
    @Environment(\.displayScale) private var scale

    private var track: Track { section.tracks[index] }

    /// "album · year", as the references put it under a song's name, with the year the page gives its album.
    private var subtitle: String? {
        guard let album = track.album?.name, !album.isEmpty else { return nil }
        return years[album.lowercased()].map { "\(album) · \($0)" } ?? album
    }

    var body: some View {
        let playing = app.isPlaying(track)
        Button { app.player.play(section, at: index) } label: {
            HStack(spacing: ArtistSectionMetrics.songTextGap) {
                ArtworkView(
                    url: track.thumbnail, size: ArtistSectionMetrics.songArt,
                    radius: ArtistSectionMetrics.songArtRadius,
                    pixelEdge: ArtworkImage.pixels(edge: ArtistSectionMetrics.songArt, scale: scale)
                )
                VStack(alignment: .leading, spacing: 1) {
                    Text(track.title)
                        .scaledFont(ArtistSectionMetrics.songTitle, weight: .medium)
                        .foregroundStyle(playing ? appearance.accent : appearance.primary)
                        .lineLimit(1)
                    if let subtitle {
                        Text(subtitle)
                            .scaledFont(ArtistSectionMetrics.songSubtitle)
                            .foregroundStyle(appearance.secondary)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            // The menu keeps its own room, so a long title never runs under it.
            .padding(.trailing, 52)
            .frame(height: height)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .trailing) {
            Menu {
                TrackMenu(track: track)
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(appearance.secondary)
                    .frame(width: 44, height: height)
                    .contentShape(Rectangle())
            }
            .padding(.trailing, 2)
            .accessibilityLabel("More options for \(track.title)")
        }
        .contextMenu { TrackMenu(track: track) }
        .accessibilityValue(playing ? "Current song" : "")
    }
}

/// Albums, Singles & EPs, Playlists, Live Albums, Compilations and Appears On: square covers two to a screen.
struct ArtistReleaseSection: View {
    let section: CardSection
    let appearance: ArtistAppearance
    /// The page's width, its margins included.
    let width: CGFloat
    var detail: ArtistReleaseDetail = .year
    var showsSeeAll = true

    var body: some View {
        let art = ArtistSectionMetrics.artwork(in: width)
        ArtistSectionHeading(
            title: section.title,
            more: showsSeeAll ? section.more : nil,
            appearance: appearance
        )
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: ArtistSectionMetrics.carouselSpacing) {
                ForEach(section.cards.indices, id: \.self) { index in
                    ArtistReleaseTile(
                        card: section.cards[index], size: art, detail: detail, appearance: appearance
                    )
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.viewAligned)
        .scrollIndicators(.hidden)
        .contentMargins(.horizontal, ArtistSectionMetrics.inset, for: .scrollContent)
        .scrollClipDisabled()
    }
}

private struct ArtistReleaseTile: View {
    let card: Card
    let size: CGFloat
    let detail: ArtistReleaseDetail
    let appearance: ArtistAppearance

    @Environment(AppModel.self) private var app
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        let subtitle = ArtistReleaseDetail.subtitle(of: card, detail: detail)
        Button { app.activate(card, displayScale: displayScale) } label: {
            VStack(alignment: .leading, spacing: ArtistSectionMetrics.artToTitle) {
                ArtworkView(
                    url: card.thumbnail, size: size, radius: ArtistSectionMetrics.artworkRadius,
                    pixelEdge: ArtworkImage.pixels(edge: size, scale: displayScale)
                )
                VStack(alignment: .leading, spacing: 1) {
                    Text(card.title)
                        .scaledFont(ArtistSectionMetrics.cardTitle, weight: .semibold)
                        .foregroundStyle(appearance.primary)
                        .lineLimit(1)
                    if let subtitle {
                        Text(subtitle)
                            .scaledFont(ArtistSectionMetrics.cardSubtitle)
                            .foregroundStyle(appearance.secondary)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(width: size, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScale(scale: 0.97))
        .contextMenu { CardMenu(card: card) }
        .accessibilityLabel(subtitle.map { "\(card.title). \($0)" } ?? card.title)
    }
}

/// Music Videos: one wide clip to a screen, its frame whole rather than cropped square.
struct ArtistMusicVideoSection: View {
    let section: CardSection
    let appearance: ArtistAppearance
    let width: CGFloat

    var body: some View {
        let itemWidth = ArtistSectionMetrics.videoWidth(in: width)
        let itemHeight = ArtistSectionMetrics.videoHeight(in: width)
        ArtistSectionHeading(title: section.title, more: section.more, appearance: appearance)
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: ArtistSectionMetrics.carouselSpacing) {
                ForEach(section.cards.indices, id: \.self) { index in
                    ArtistMusicVideoTile(
                        card: section.cards[index], width: itemWidth, height: itemHeight, appearance: appearance
                    )
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.viewAligned)
        .scrollIndicators(.hidden)
        .contentMargins(.horizontal, ArtistSectionMetrics.inset, for: .scrollContent)
        .scrollClipDisabled()
    }
}

private struct ArtistMusicVideoTile: View {
    let card: Card
    let width: CGFloat
    let height: CGFloat
    let appearance: ArtistAppearance

    @Environment(AppModel.self) private var app
    @Environment(\.displayScale) private var displayScale

    /// The year the page gives the clip, else what YouTube says under it.
    private var subtitle: String? {
        if let year = ArtistReleaseDetail.year(of: card.subtitle) { return year }
        let subtitle = card.subtitle.trimmingCharacters(in: .whitespacesAndNewlines)
        return subtitle.isEmpty ? nil : subtitle
    }

    var body: some View {
        Button { app.activate(card, displayScale: displayScale) } label: {
            VStack(alignment: .leading, spacing: ArtistSectionMetrics.artToTitle) {
                ArtworkImage(
                    url: card.thumbnail, edge: height,
                    pixelEdge: Int((height * displayScale).rounded(.up)),
                    pixelWidth: Int((width * displayScale).rounded(.up))
                )
                .frame(width: width, height: height)
                .background(appearance.cardBackground)
                .clipShape(RoundedRectangle(cornerRadius: ArtistSectionMetrics.artworkRadius, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text(card.title)
                        .scaledFont(ArtistSectionMetrics.cardTitle, weight: .semibold)
                        .foregroundStyle(appearance.primary)
                        .lineLimit(1)
                    if let subtitle {
                        Text(subtitle)
                            .scaledFont(ArtistSectionMetrics.cardSubtitle)
                            .foregroundStyle(appearance.secondary)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(width: width, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScale(scale: 0.98))
        .contextMenu { CardMenu(card: card) }
        .accessibilityLabel(subtitle.map { "\(card.title). \($0)" } ?? card.title)
    }
}

/// Similar Artists: round portraits a quarter of the screen wide, three to a screen.
struct ArtistSimilarSection: View {
    let section: CardSection
    let appearance: ArtistAppearance
    let width: CGFloat

    var body: some View {
        let diameter = ArtistSectionMetrics.relatedDiameter(in: width)
        ArtistSectionHeading(title: section.title, more: nil, appearance: appearance)
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: ArtistSectionMetrics.carouselSpacing) {
                ForEach(section.cards.indices, id: \.self) { index in
                    ArtistSimilarTile(card: section.cards[index], diameter: diameter, appearance: appearance)
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.viewAligned)
        .scrollIndicators(.hidden)
        .contentMargins(.horizontal, ArtistSectionMetrics.inset, for: .scrollContent)
        .scrollClipDisabled()
    }
}

private struct ArtistSimilarTile: View {
    let card: Card
    let diameter: CGFloat
    let appearance: ArtistAppearance

    @Environment(AppModel.self) private var app
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        Button { app.activate(card, displayScale: displayScale) } label: {
            VStack(spacing: ArtistSectionMetrics.relatedNameGap) {
                ArtworkView(
                    url: card.thumbnail, size: diameter, round: true, radius: diameter / 2,
                    pixelEdge: ArtworkImage.pixels(edge: diameter, scale: displayScale)
                )
                Text(card.title)
                    .scaledFont(ArtistSectionMetrics.relatedName, weight: .medium)
                    .foregroundStyle(appearance.primary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .frame(width: diameter)
            }
            .frame(width: diameter)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScale(scale: 0.97))
        .contextMenu { CardMenu(card: card) }
        .accessibilityLabel(card.title)
    }
}
