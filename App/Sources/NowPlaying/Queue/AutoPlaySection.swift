import SwiftUI
import YTMCore
import YTMPlayback

/// AutoPlay's recommendations, under the heading that sets them apart from the queue's own songs: the same rows, so
/// the two lists read as one surface, and the origin of each song is what really tells them apart.
struct AutoPlaySection: View {
    let entries: [Queue<Track>.Entry]
    let base: Int

    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "infinity")
                    .font(.system(size: 20, weight: .semibold))
                Text("AutoPlay")
                    .scaledFont(QueueLayout.title, weight: .semibold)
            }
            .foregroundStyle(theme.text)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("AutoPlay")
            Text("Similar music will keep playing")
                .scaledFont(QueueLayout.subtitle)
                .foregroundStyle(theme.textSecondary)
                .padding(.top, QueueLayout.autoplayGap)
                .accessibilityHidden(true)
            if !entries.isEmpty {
                QueueTrackList(entries: entries, base: base)
                    .padding(.top, QueueLayout.autoplaySongsTop)
            }
        }
        .padding(.top, QueueLayout.autoplayTop)
    }
}
