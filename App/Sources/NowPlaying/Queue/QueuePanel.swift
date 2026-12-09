import SwiftUI
import YTMCore
import YTMPlayback

/// The queue as Apple Music's Playing Next lays it out: the four modes, the queue's heading, then the songs the
/// queue holds and AutoPlay's under their own heading, scrolling together into the player's fixed controls.
struct QueuePanel: View {
    /// A pull down past the top of the list, which the panel has always taken as closing it.
    let close: () -> Void
    /// Points from the list's foot up to where its fade ends: the deck keeps this just above the progress bar, so the
    /// songs read down to the bar rather than stopping short of it.
    var fadeEnd: CGFloat = QueueLayout.feather

    @Environment(AppModel.self) private var app

    var body: some View {
        let sections = QueueSections(app.player.queue)
        VStack(spacing: 0) {
            QueueModes()
                .padding(.horizontal, QueueLayout.margin)
                .padding(.top, QueueLayout.modesTop)
            QueueHeading(showsClear: !sections.waiting.isEmpty)
                .padding(.horizontal, QueueLayout.margin)
                .padding(.top, QueueLayout.headingTop)
                .padding(.bottom, QueueLayout.headingBottom)
            QueueScroll(sections: sections, close: close, fadeEnd: fadeEnd)
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

/// The songs after the one playing, split where AutoPlay's recommendations begin. Read from the player's queue, so
/// what the two lists show is what will really play, and in which order.
struct QueueSections {
    /// Where `waiting`'s first entry sits in the player's queue, which every edit is addressed by.
    let base: Int
    let waiting: [Queue<Track>.Entry]
    let autoplay: [Queue<Track>.Entry]

    init(_ queue: Queue<Track>) {
        guard let current = queue.currentIndex else {
            base = 0
            waiting = []
            autoplay = []
            return
        }
        let upcoming = Array(queue.entries[(current + 1)...])
        let split = upcoming.firstIndex { $0.isAutoplay } ?? upcoming.count
        base = current + 1
        waiting = Array(upcoming[..<split])
        autoplay = Array(upcoming[split...])
    }
}

/// The lists themselves, scrolling together under the panel's fixed rows, and fading out before the progress bar.
private struct QueueScroll: View {
    let sections: QueueSections
    let close: () -> Void
    let fadeEnd: CGFloat

    @Environment(AppModel.self) private var app
    /// Whether there is more to read below, as the feather is only for content the player's bar is covering.
    @State private var moreBelow = false
    /// Held here rather than on the row, which the list may let go of while the sheet is open.
    @State private var adding = false

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                QueueTrackList(entries: sections.waiting, base: sections.base)
                QueueAddSongsRow { adding = true }
                    .padding(.top, sections.waiting.isEmpty ? 0 : 8)
                if app.settings.value.autoplay {
                    AutoPlaySection(entries: sections.autoplay, base: sections.base + sections.waiting.count)
                }
            }
            .padding(.horizontal, QueueLayout.margin)
            // The list runs on under the deck, so the last row can be read clear of the fade that stops at the bar.
            .padding(.bottom, QueueLayout.contentBottom + fadeEnd)
        }
        .scrollIndicators(.hidden)
        .mask { QueueBottomFeather(fades: moreBelow, endInset: fadeEnd) }
        .onScrollGeometryChange(for: Bool.self) { geometry in
            geometry.contentOffset.y + geometry.containerSize.height < geometry.contentSize.height - 1
        } action: { _, more in
            moreBelow = more
        }
        .onScrollPhaseChange { old, new, context in
            if pulledPastTop(old, new, context.geometry) { close() }
        }
        .sheet(isPresented: $adding) { AddToQueueSheet() }
    }
}

/// Shuffle, Repeat, AutoPlay and the blend, in that order, each a capsule as wide as the four share and each
/// showing the player's real state: nothing here is drawn on when the engine has it off.
struct QueueModes: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let settings = app.settings.value
        let transition = Self.transition(settings)
        HStack(spacing: QueueLayout.modeSpacing) {
            QueueModeButton(
                symbol: "shuffle", isOn: settings.shuffle != .off,
                // One song has nothing to shuffle.
                enabled: app.player.queue.count > 1,
                label: "Shuffle", value: Self.shuffleName(settings.shuffle)
            ) { app.player.setShuffle(settings.shuffle == .off) }
            QueueModeButton(
                symbol: settings.repeatMode == .one ? "repeat.1" : "repeat",
                isOn: settings.repeatMode != .off,
                label: "Repeat", value: Self.repeatName(settings.repeatMode)
            ) { app.player.cycleRepeat() }
            QueueModeButton(
                symbol: "infinity", isOn: settings.autoplay,
                label: "AutoPlay", value: settings.autoplay ? "On" : "Off"
            ) { app.player.toggleAutoplay() }
            QueueModeButton(
                symbol: transition.symbol, isOn: transition.isOn,
                label: "Transition", value: transition.name
            ) { app.player.cycleTransition() }
        }
    }

    /// The blend the engine really has: none, a crossfade, or Automix, which it plans from both songs' sound.
    static func transition(_ settings: Settings) -> (symbol: String, isOn: Bool, name: String) {
        if settings.automix { return ("waveform.path", true, "Automix") }
        if settings.crossfade {
            return ("circle.lefthalf.filled", true, "Crossfade, \(Int(settings.crossfadeSeconds)) seconds")
        }
        return ("circle.dashed", false, "Off")
    }

    private static func shuffleName(_ mode: ShuffleMode) -> String {
        switch mode {
        case .off: "Off"
        case .on: "On"
        case .smart: "Smart shuffle"
        }
    }

    private static func repeatName(_ mode: RepeatMode) -> String {
        switch mode {
        case .off: "Off"
        case .all: "All"
        case .one: "One"
        }
    }
}

/// One of the four: a capsule lit from the background's own colour, its glyph turned to the panel's dark, so the
/// selected state is read at a glance without a fixed accent.
struct QueueModeButton: View {
    let symbol: String
    let isOn: Bool
    var enabled = true
    let label: String
    let value: String
    let action: () -> Void

    @Environment(\.theme) private var theme

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(isOn ? theme.panel : theme.text)
                .frame(maxWidth: .infinity)
                .frame(height: QueueLayout.mode)
                .background(Capsule().fill(theme.ink.opacity(isOn ? 0.85 : 0.15)))
                .contentShape(Capsule())
        }
        .buttonStyle(PressScale(scale: 0.95))
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
        .animation(Theme.fast, value: isOn)
        .animation(Theme.fast, value: enabled)
        .accessibilityLabel(label)
        .accessibilityValue(value)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// "Queue" and, at the far edge, the button that clears the songs it lists.
struct QueueHeading: View {
    let showsClear: Bool

    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 12) {
            Text("Queue")
                .scaledFont(QueueLayout.title, weight: .semibold)
                .foregroundStyle(theme.text)
                .frame(maxWidth: .infinity, alignment: .leading)
            if showsClear {
                Button {
                    app.player.clearQueue()
                } label: {
                    Text("Clear")
                        .scaledFont(16)
                        .foregroundStyle(theme.textSecondary)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressScale(scale: 0.94))
                .accessibilityHint("Clears the queue's songs, keeping AutoPlay's")
            }
        }
        .frame(height: QueueLayout.heading)
    }
}

/// The list's last points, faded along a smootherstep so the songs reach the background with no edge at either end.
/// The band ends `endInset` points above the list's foot, where the deck puts it just over the progress bar; the
/// inset is animatable so the band follows the deck's own transition.
struct QueueBottomFeather: View, Animatable {
    /// False once the list has been read to its end, so its last row is never dimmed by a fade with nothing under it.
    let fades: Bool
    var endInset: CGFloat

    nonisolated var animatableData: CGFloat {
        get { endInset }
        set { endInset = newValue }
    }

    private static let stops: [Gradient.Stop] = [
        .init(color: .black, location: 0),
        .init(color: .black.opacity(0.984), location: 0.125),
        .init(color: .black.opacity(0.896), location: 0.25),
        .init(color: .black.opacity(0.725), location: 0.375),
        .init(color: .black.opacity(0.5), location: 0.5),
        .init(color: .black.opacity(0.275), location: 0.625),
        .init(color: .black.opacity(0.104), location: 0.75),
        .init(color: .black.opacity(0.016), location: 0.875),
        .init(color: .clear, location: 1),
    ]

    var body: some View {
        VStack(spacing: 0) {
            Color.black
            Group {
                if fades {
                    LinearGradient(stops: Self.stops, startPoint: .top, endPoint: .bottom)
                } else {
                    Color.black
                }
            }
            .frame(height: QueueLayout.feather)
            // Below the band nothing is drawn: that strip belongs to the deck, which the list runs under.
            Color.clear.frame(height: max(endInset, 0))
        }
    }
}
