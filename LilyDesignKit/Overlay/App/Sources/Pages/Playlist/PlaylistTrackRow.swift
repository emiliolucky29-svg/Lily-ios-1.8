import SwiftUI
import YTMCore

/// A playlist's rows: the cover, the song, the artist, and the discreet menu, at the references' 56 points.
struct PlaylistTrackSection: View {
    let section: TrackSection
    let appearance: PlaylistAppearance
    /// A page's own list leads straight into its first song; a later section keeps its heading.
    var showsTitle = false

    @Environment(\.displayScale) private var scale

    var body: some View {
        VStack(spacing: 0) {
            if showsTitle, !section.title.isEmpty {
                Text(section.title)
                    .scaledFont(18, weight: .bold)
                    .foregroundStyle(appearance.primary)
                    .padding(.horizontal, PlaylistMetrics.margin)
                    .padding(.vertical, 12)
                    .accessibilityAddTraits(.isHeader)
            }
            hairline.padding(.horizontal, PlaylistMetrics.margin)
            // Its own stack, with no spacing: the rows and the lines between them are the only things here, so the
            // 71 pt row is the whole pitch between two songs.
            ForEach(section.tracks.indices, id: \.self) { index in
                VStack(spacing: 0) {
                    PlaylistTrackRow(section: section, index: index, appearance: appearance)
                        .modifier(EntryDrag(track: section.tracks[index], index: index))
                    if index < section.tracks.count - 1 {
                        hairline
                            .padding(.leading, PlaylistMetrics.textLeading)
                            .padding(.trailing, PlaylistMetrics.margin)
                    }
                }
            }
        }
    }

    private var hairline: some View {
        appearance.separator.frame(height: 1 / scale)
    }
}

/// Player state is observed here, never by the page's hero, so a song starting redraws only its row.
private struct PlaylistTrackRow: View {
    let section: TrackSection
    let index: Int
    let appearance: PlaylistAppearance

    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var typeSize

    private var track: Track { section.tracks[index] }

    var body: some View {
        let playing = app.isPlaying(track)
        Button { app.player.play(section, at: index) } label: {
            HStack(spacing: PlaylistMetrics.artGap) {
                ArtworkView(url: track.thumbnail, size: PlaylistMetrics.art, radius: PlaylistMetrics.artRadius)
                VStack(alignment: .leading, spacing: 2) {
                    Text(track.title)
                        .scaledFont(PlaylistMetrics.rowTitle, weight: .semibold)
                        .foregroundStyle(appearance.primary)
                        .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
                    HStack(spacing: 4) {
                        if playing { PlayingEqualizer(colour: appearance.secondary) }
                        DownloadBadge(videoId: track.id)
                        Text(track.artistNames)
                            .scaledFont(PlaylistMetrics.rowArtist)
                            .foregroundStyle(appearance.secondary)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.leading, PlaylistMetrics.margin)
            .padding(.trailing, PlaylistMetrics.menu)
            // The references' own row, and exactly it: no text, badge or text size may push it taller, so the gap
            // between two songs is the same 71 pt whatever the reader has chosen.
            .frame(height: PlaylistMetrics.rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .trailing) {
            Menu {
                TrackMenu(track: track)
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: PlaylistMetrics.menuSymbol, weight: .semibold))
                    .foregroundStyle(appearance.secondary)
                    .frame(width: PlaylistMetrics.menuTarget, height: PlaylistMetrics.rowHeight)
                    .contentShape(Rectangle())
            }
            // Its target ends on the row's own trailing margin, so the symbol sits inside it with air either side and
            // is never drawn into the screen's edge.
            .accessibilityLabel("More options for \(track.title)")
            .accessibilityLabel("More options for \(track.title)")
        }
        .contextMenu { TrackMenu(track: track) }
        .accessibilityValue(playing ? "Current song" : "")
    }
}
