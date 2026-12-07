import SwiftUI
import YTMCore

/// The player at the foot of a tab, drawn as the reference's capsule: flatter than the tab bar, the cover and its
/// song at the left, the two bare transport glyphs at the right, and nothing else inside it.
struct MiniPlayer: View {
    /// 0.13 of its own width, as the reference's capsule measures on a 393 pt phone.
    private static let height: CGFloat = 46
    /// 0.56 of the capsule.
    private static let art: CGFloat = 26
    private static let artRadius: CGFloat = 3
    /// The tab bar's own margins, so the two line up.
    private static let margin: CGFloat = 20
    private static let bottomGap: CGFloat = 8
    /// The cover's inset, the gap to the song, and the room past the transport.
    private static let leading: CGFloat = 16
    private static let gap: CGFloat = 9
    private static let trailing: CGFloat = 18
    /// The height it takes from the page, gap below included.
    static let room = height + bottomGap

    /// Names it as the source Now Playing's zoom grows out of.
    let tab: AppTab
    let transition: Namespace.ID

    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    var body: some View {
        if let track = app.player.current, Self.shown(on: tab, in: app) {
            HStack(spacing: 0) {
                // The song's own part opens Now Playing; the transport beside it does one thing per tap.
                Button { app.sheet = .nowPlaying } label: {
                    HStack(spacing: Self.gap) {
                        ArtworkView(url: track.thumbnail, size: Self.art, radius: Self.artRadius)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(track.title)
                                .scaledFont(13, weight: .bold)
                                .foregroundStyle(theme.text)
                            Text(track.artistNames)
                                .scaledFont(12)
                                .foregroundStyle(theme.textSecondary)
                        }
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Open Now Playing")
                .accessibilityValue(Text(verbatim: "\(track.title), \(track.artistNames)"))
                transport
            }
            .padding(.leading, Self.leading)
            .padding(.trailing, Self.trailing)
            .frame(height: Self.height)
            .glassEffect(.regular.interactive(), in: Capsule())
            // Shaped as the capsule, so Now Playing shrinks into its rounded ends rather than a rectangle they replace
            // on the last frame.
            .matchedTransitionSource(id: tab, in: transition) { $0.clipShape(.rect(cornerRadius: Self.height / 2)) }
            .accessibilityElement(children: .contain)
            .accessibilityAction(named: "Open Now Playing") { app.sheet = .nowPlaying }
            .padding(.horizontal, Self.margin)
            .padding(.bottom, Self.bottomGap)
        }
    }

    /// Pause and next as bare symbols: the pause white, the next the same grey as the artist, no disc behind either.
    private var transport: some View {
        let player = app.player
        return HStack(spacing: 8) {
            Button { player.togglePlayPause() } label: {
                Group {
                    if player.isBuffering {
                        Spinner(size: 14)
                    } else {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 17, weight: .semibold))
                    }
                }
                .foregroundStyle(theme.text)
                .frame(width: 34, height: Self.height)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressScale(scale: 0.9, animation: .easeOut(duration: 0.09)))
            .accessibilityLabel(player.isPlaying ? "Pause" : "Play")
            Button { player.next() } label: {
                Image(systemName: "forward.fill")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(theme.textSecondary)
                    .frame(width: 34, height: Self.height)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressScale(scale: 0.9, animation: .easeOut(duration: 0.09)))
            .accessibilityLabel("Next")
        }
    }

    static func shown(on tab: AppTab, in app: AppModel) -> Bool {
        app.player.current != nil && !(tab == .search && app.isSearching)
    }
}

/// The playing position, pulled every `interval` while playing and never while paused or `held`.
struct Playhead<Content: View>: View {
    let interval: Double
    var held = false
    @ViewBuilder let content: (Double) -> Content

    @Environment(AppModel.self) private var app
    /// The place last sought, shown while paused as the engine's clock may not have reached it and a paused playhead
    /// is never pulled again.
    @State private var sought: Double?

    var body: some View {
        let player = app.player
        TimelineView(.animation(minimumInterval: interval, paused: !player.isPlaying || held)) { _ in
            content((player.isPlaying ? nil : sought) ?? player.currentTime)
        }
        .onChange(of: player.lastSeek) { _, seek in sought = seek.to }
        .onChange(of: player.isPlaying) { sought = nil }
        .onChange(of: player.current?.id) { sought = nil }
    }
}
