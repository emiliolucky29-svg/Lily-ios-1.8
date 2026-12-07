import Foundation

/// Musical state and the one appearance applied to a word-timed block. No scroll state can complete a word.
/// Used by the actual row and regression checks, not a parallel implementation of the renderer.
nonisolated struct LyricsWordState {
    enum Phase: String, Equatable { case waiting, singing, finished }

    let phase: Phase
    let protected: Bool
    let preparing: Bool
    let fillTime: Double
    let appearance: LyricsLayout.Emphasis

    init(
        time: Double, timing: LyricsPrediction.Timing, current: Bool, visual: Bool,
        spatial: LyricsLayout.Emphasis, entrance: LyricsLayout.Emphasis,
        plan: LyricsPrediction.Plan?, speed: Double, reading: Bool, reduceMotion: Bool
    ) {
        phase = time < timing.first ? .waiting : time < timing.end ? .singing : .finished
        // A completed current phrase can hold focus through an instrumental gap, but never steals a tail's focus.
        protected = phase == .singing || (phase == .finished && current && visual)
        fillTime = min(time, timing.end)
        preparing = phase == .waiting && visual && !reading && !reduceMotion && plan != nil
        if protected {
            appearance = .init(opacity: 1, blur: 0)
        } else if reading {
            appearance = .init(opacity: phase == .waiting ? 1 : LyricsLayout.readingOpacity, blur: 0)
        } else if preparing, let plan {
            let rate = speed.isFinite && speed > 0 ? speed : 1
            let window = max((plan.end - plan.start) / rate, 0.001)
            let elapsed = max(0, (time - plan.start) / rate)
            let progress = time >= plan.end ? 1 : LyricsLayout.progress(elapsed, response: LyricsLayout.transitionResponse(window: window))
            let base = Self.pending(entrance)
            appearance = LyricsLayout.entrance(progress: progress, blur: base.blur, opacity: base.opacity)
        } else if visual {
            appearance = .init(opacity: 1, blur: 0)
        } else {
            appearance = phase == .waiting ? Self.pending(spatial) : spatial
        }
    }

    /// The renderer already dims future words. Avoid multiplying that by another inactive alpha, while keeping
    /// the existing spatial brightness where possible. A future word can never exceed the renderer's pending alpha.
    private static func pending(_ emphasis: LyricsLayout.Emphasis) -> LyricsLayout.Emphasis {
        .init(opacity: min(1, emphasis.opacity / LyricsLayout.pendingOpacity), blur: emphasis.blur)
    }
}
