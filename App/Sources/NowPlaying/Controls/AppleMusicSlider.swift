import SwiftUI

/// The player's own bar, as Apple Music draws it: a thin translucent capsule at rest that a finger thickens, widens
/// and brightens, with no thumb, no shadow and no accent colour at any point.
///
/// Built from what the rest of the app already draws with, so nothing here is novel: three capsules in a stack, each
/// given its own width and height, and one animation modifier on the touch. No mask, no scaled drawing and no second
/// animation scope, which is what a control pressed a hundred times a session must do without a crash.
///
/// The expansion is presentation only. The 44 pt area that takes the finger and the room the deck gives the bar never
/// change, so nothing around it moves; the value is read against the resting width for the whole gesture, so widening
/// the bar can never shift it under the finger, and both ends of the track are exactly none and all of it.
struct AppleMusicSlider: View {
    /// From 0 to 1.
    let value: Double
    /// From 0 to 1, drawn a shade under the track, as what is downloaded and not yet heard.
    var buffered = 0.0
    /// Read by VoiceOver in place of the percentage.
    var valueText: String?
    /// The capsule's thickness at rest. The area that takes the finger is 44 pt whatever it is.
    var barHeight: CGFloat = 6
    /// Told as a finger lands and leaves, so the volume's speakers follow the very same spring.
    var onTouch: ((Bool) -> Void)?

    let changed: (Double) -> Void
    let committed: (Double) -> Void

    @Environment(\.theme) private var theme
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var width: CGFloat = 0
    /// Whether a finger is on the bar. The one thing that opens and closes it: a touch that lands without moving
    /// still opens it, as `onChanged` comes at once and no long press is waited for.
    @State private var dragging = false
    /// A finger on the bar, cleared by SwiftUI when a scroll around it takes the touch over. It only ever ends a drag
    /// that would otherwise be left behind; it never draws anything.
    @GestureState private var touching = false

    private static let touchHeight: CGFloat = 44
    /// One swipe of VoiceOver's adjust.
    private static let step = 0.05

    var body: some View {
        // Every number is finite before it is drawn: one NaN reaching a path or a frame traps in CoreGraphics.
        let shown = PlayerSlider.clamp(value)
        let buffered = PlayerSlider.clamp(self.buffered)
        // The tallest the bar ever is, so the room it takes never moves with a touch: everything that opens on the
        // touch happens inside the paths below, and no layout is animated at all.
        let tallest = PlayerSlider.height(rest: barHeight, active: true)
        let open: CGFloat = dragging ? 1 : 0
        ZStack(alignment: .leading) {
            PlayerBarPart(kind: .track, open: open, rest: barHeight)
                .fill(theme.ink.opacity(PlayerSlider.track))
            PlayerBarPart(kind: .buffered(buffered), open: open, rest: barHeight)
                .fill(theme.ink.opacity(PlayerSlider.buffered))
            PlayerBarPart(kind: .played(shown), open: open, rest: barHeight)
                .fill(theme.text.opacity(PlayerSlider.fillOpacity(active: dragging)))
        }
        .frame(height: tallest)
        // The bar's own opening and closing, and nothing else: what has been played is drawn by its own path, so a
        // value that moves in the same breath as the opening is where the finger is, never animated towards it.
        .animation(reduceMotion ? nil : PlayerSlider.spring, value: dragging)
        .frame(maxWidth: .infinity, minHeight: Self.touchHeight)
        .contentShape(Rectangle())
        .onGeometryChange(for: CGFloat.self, of: \.size.width) { width = $0 }
        .gesture(drag, isEnabled: isEnabled)
        // A drag taken over by a scroll is let go where it was, so the bar and its owner never stay mid-drag.
        .onChange(of: touching) { _, touching in
            guard !touching, dragging else { return }
            finish(shown)
        }
        // So a bar that does nothing doesn't look as if it would.
        .opacity(isEnabled ? 1 : 0.4)
        .animation(Theme.fast, value: isEnabled)
        .accessibilityElement()
        .accessibilityValue(valueText.map { Text($0) } ?? Text(shown, format: .percent.precision(.fractionLength(0))))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: committed(min(shown + Self.step, 1))
            case .decrement: committed(max(shown - Self.step, 0))
            @unknown default: break
            }
        }
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 0)
            .updating($touching) { _, touching, _ in touching = true }
            .onChanged { gesture in
                if !dragging {
                    dragging = true
                    onTouch?(true)
                }
                changed(PlayerSlider.fraction(at: gesture.location.x, container: width))
            }
            .onEnded { gesture in
                finish(PlayerSlider.fraction(at: gesture.location.x, container: width))
            }
    }

    /// Reported once per touch: `onEnded` and the scroll hand-over can both arrive, and only the first one counts.
    /// The value goes before the release, so an owner drawing its own value while a finger is down has the last one.
    private func finish(_ fraction: Double) {
        guard dragging else { return }
        dragging = false
        committed(fraction)
        onTouch?(false)
    }
}
