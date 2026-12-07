import SwiftUI
import YTMCore

/// Search's results as one list, as Apple Music sets them: the artwork, the song or page, and what it is under it.
struct SearchResults: View {
    let page: Page
    let model: PageModel?

    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    var body: some View {
        let entries = SearchEntry.list(page)
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(entries.indices, id: \.self) { index in
                    SearchResultRow(entry: entries[index])
                    if index < entries.count - 1 || page.more != nil {
                        separator
                    }
                }
                if page.more != nil {
                    more
                }
            }
            .padding(.bottom, Metrics.pageBottom)
        }
        .scrollDismissesKeyboard(.immediately)
    }

    /// Begun where the row's text is, as iOS begins its own.
    private var separator: some View {
        theme.divider
            .frame(height: 1)
            .padding(.leading, SearchResultRow.textInset)
    }

    /// The rest of a kind's list, which arrives as this comes on screen.
    private var more: some View {
        HStack(spacing: 10) {
            Spinner(size: 16)
            Text("Loading…")
                .scaledFont(13)
                .foregroundStyle(theme.textDim)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Metrics.pagePadding)
        .frame(height: 56)
        .task(id: model?.step) {
            // A step that pushes this off screen cancels this before it asks for the next.
            await Task.yield()
            guard !Task.isCancelled else { return }
            await model?.loadMore(in: app)
        }
    }
}

/// One row of the results: a song that plays, or a page that opens.
enum SearchEntry {
    case track(Track, section: TrackSection, index: Int)
    case card(Card)

    /// Every song and card the page holds, in its order, each song once.
    static func list(_ page: Page) -> [SearchEntry] {
        var entries: [SearchEntry] = []
        var seen: Set<String> = []
        for section in page.sections {
            switch section {
            case .tracks(let tracks):
                for (index, track) in tracks.tracks.enumerated() where seen.insert(track.id).inserted {
                    entries.append(.track(track, section: tracks, index: index))
                }
            case .cards(let cards):
                // A song's card, as a top result may be, plays from the shelf it came in.
                let songs = cards.cards.compactMap(\.track)
                let shelf = TrackSection(title: cards.title, tracks: songs, mode: .radio)
                for card in cards.cards {
                    guard let track = card.track else {
                        entries.append(.card(card))
                        continue
                    }
                    guard seen.insert(track.id).inserted else { continue }
                    entries.append(.track(track, section: shelf, index: songs.firstIndex(of: track) ?? 0))
                }
            }
        }
        return entries
    }
}

private struct SearchResultRow: View {
    let entry: SearchEntry

    /// The artwork's side, and where the row's text begins past it.
    static let art: CGFloat = 52
    static let textInset: CGFloat = 16 + art + 14

    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        switch entry {
        case .track(let track, let section, let index):
            HStack(spacing: 0) {
                Button {
                    // The row plays, so the field gives the screen back to what is playing.
                    app.isSearching = false
                    app.player.play(section, at: index)
                } label: {
                    label(
                        title: track.title, subtitle: Self.subtitle(track), art: track.thumbnail,
                        accent: app.isPlaying(track)
                    )
                }
                .buttonStyle(RowPress())
                Menu {
                    TrackMenu(track: track)
                } label: {
                    IconView(icon: .more, size: 20, colour: theme.textSecondary)
                        .frame(width: 52, height: 64)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("More")
            }
            .contextMenu { TrackMenu(track: track) }
        case .card(let card):
            Button {
                app.isSearching = false
                app.activate(card, displayScale: displayScale)
            } label: {
                HStack(spacing: 0) {
                    label(
                        title: card.title, subtitle: Self.subtitle(card), art: card.thumbnail,
                        round: card.kind == .artist
                    )
                    IconView(icon: .chevron, size: 14, colour: theme.textDim)
                        .padding(.trailing, Metrics.pagePadding)
                }
            }
            .buttonStyle(RowPress())
            .contextMenu { CardMenu(card: card) }
        }
    }

    private func label(
        title: String, subtitle: String, art: String?, round: Bool = false, accent: Bool = false
    ) -> some View {
        HStack(spacing: 14) {
            ArtworkView(url: art, size: Self.art, round: round, radius: 6)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .scaledFont(17, weight: .semibold)
                    .foregroundStyle(accent ? theme.accent : theme.text)
                Text(subtitle)
                    .scaledFont(13)
                    .foregroundStyle(theme.textSecondary)
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.leading, Metrics.pagePadding)
        .padding(.vertical, 10)
        .frame(minHeight: 72)
        .contentShape(Rectangle())
    }

    private static func subtitle(_ track: Track) -> String {
        let kind = track.isVideo ? "Video" : "Song"
        let artists = track.artistNames
        return artists.isEmpty ? kind : "\(kind) · \(artists)"
    }

    /// The card's own subtitle, which YouTube writes with its own separator.
    private static func subtitle(_ card: Card) -> String {
        switch card.kind {
        case .artist:
            return "Artist"
        case .song:
            return card.track.map(subtitle) ?? "Song"
        case .album, .playlist, .genre:
            let text = card.subtitle.replacingOccurrences(of: " • ", with: " · ")
            return text.isEmpty ? Self.kindName(card.kind) : text
        }
    }

    private static func kindName(_ kind: CardKind) -> String {
        switch kind {
        case .album: "Album"
        case .artist: "Artist"
        case .playlist: "Playlist"
        case .genre: "Genre"
        case .song: "Song"
        }
    }
}
