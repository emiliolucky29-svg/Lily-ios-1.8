import SwiftUI
import YTMCore

struct AlbumTrackSection: View {
    let section: TrackSection
    let appearance: AlbumAppearance
    @Environment(\.displayScale) private var scale

    var body: some View {
        if !section.title.isEmpty {
            Text(section.title)
                .scaledFont(18, weight: .bold)
                .foregroundStyle(appearance.primary)
                .padding(.horizontal, 20).padding(.vertical, 12)
                .accessibilityAddTraits(.isHeader)
        }
        appearance.separator.frame(height: 1 / scale).padding(.horizontal, 20)
        ForEach(section.tracks.indices, id: \.self) { index in
            AlbumTrackRow(section: section, index: index, appearance: appearance)
            appearance.separator.frame(height: 1 / scale).padding(.leading, 50).padding(.trailing, 20)
        }
    }
}

/// Player state is observed in each visible row, never the hero or its preparation task.
private struct AlbumTrackRow: View {
    let section: TrackSection
    let index: Int
    let appearance: AlbumAppearance

    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var height: CGFloat = 52
    @ScaledMetric(relativeTo: .body) private var numberWidth: CGFloat = 20

    private var track: Track { section.tracks[index] }

    var body: some View {
        let playing = app.isPlaying(track)
        Button { app.player.play(section, at: index) } label: {
            HStack(spacing: 10) {
                Group {
                    if playing {
                        PlayingEqualizer(colour: appearance.primary)
                    } else {
                        Text(track.trackNumber ?? index + 1, format: .number.grouping(.never))
                            .scaledFont(15)
                            .monospacedDigit()
                            .foregroundStyle(appearance.tertiary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                }
                .frame(width: numberWidth)
                Text(track.title)
                    .scaledFont(16)
                    .foregroundStyle(appearance.primary)
                    .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                DownloadBadge(videoId: track.id)
            }
            .padding(.leading, 20)
            .padding(.trailing, 52)
            .frame(minHeight: max(52, height))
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
                    .frame(width: 44, height: max(52, height))
                    .contentShape(Rectangle())
            }
            .padding(.trailing, 4)
            .accessibilityLabel("More options for \(track.title)")
        }
        .overlay(alignment: .leading) {
            if app.rating(of: track) == .like {
                Image(systemName: "star.fill")
                    .font(.system(size: 8))
                    .foregroundStyle(appearance.secondary)
                    .frame(width: 18)
                    .accessibilityLabel("Liked")
                    .allowsHitTesting(false)
            }
        }
        .contextMenu { TrackMenu(track: track) }
        .accessibilityValue(playing ? "Current song" : "")
    }
}
