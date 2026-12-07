import OSLog
import SwiftUI
import YTMCore

/// Opt-in diagnostics. The overlay moves with the block; values are model targets, not pixel measurements.
/// Log only discrete state changes, never frame samples or lyric text.
struct LyricsStateReadout: View {
    let index: Int
    let timing: LyricsPrediction.Timing
    let time: Double
    let current: Bool
    let visual: Bool
    let state: LyricsWordState
    let spatial: LyricsLayout.Emphasis
    let words: [Lyrics.Word]
    let movement: Int
    let destination: Int?
    let targetY: CGFloat?

    private static let log = Logger(subsystem: "local.lily.ios", category: "LyricsState")

    private var event: String { "\(index):\(current):\(visual):\(state.phase.rawValue):\(state.protected):\(movement)" }

    var body: some View {
        let word = words.firstIndex { time < $0.end } ?? max(0, words.count - 1)
        let fraction = words.indices.contains(word)
            ? LyricsSweep.fraction(time: time, start: words[word].start, end: words[word].end) : 0
        Text(verbatim: "#\(index) \(timing.first.formatted(.number.precision(.fractionLength(2))))–\(timing.end.formatted(.number.precision(.fractionLength(2)))) t=\(time.formatted(.number.precision(.fractionLength(2))))\ncurrent=\(current) visual=\(visual) singing=\(state.phase == .singing)\nword=\(word) fill=\(Int(fraction * 100))% blur=\(Double(state.appearance.blur).formatted(.number.precision(.fractionLength(2))))\nbase=\(spatial.opacity.formatted(.number.precision(.fractionLength(2)))) block=\(state.appearance.opacity.formatted(.number.precision(.fractionLength(2))))\ntarget=\(destination ?? -1) y=\(Int(targetY ?? 0)) move=\(movement) preparing=\(state.preparing) keyframe=none")
            .font(.system(size: 9, weight: .medium, design: .monospaced))
            .foregroundStyle(.yellow)
            .padding(3)
            .background(.black.opacity(0.85))
            .border(.yellow, width: 1)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .transaction { $0.animation = nil }
            .onChange(of: event, initial: true) { _, event in
                Self.log.debug("state=\(event, privacy: .public) time=\(time) blur=\(state.appearance.blur) alpha=\(state.appearance.opacity)")
            }
    }
}
