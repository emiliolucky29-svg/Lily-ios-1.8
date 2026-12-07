import Foundation

/// Compile with the production LyricsLayout, LyricsPrediction, LyricsWordState and LyricsSweep sources.
@main struct CheckLyricsWordState {
    static func main() {
        // Reproduce the old endpoint bug explicitly: the animation's terminal counter means START to the old ramp.
        let journey: CGFloat = 1
        let oldTravel = LyricsLayout.progress(Double(journey - journey.rounded(.down)) * 0.6, response: 0.4)
        let old = LyricsLayout.entrance(progress: oldTravel, blur: 1.5, opacity: 0.46)
        precondition(old.blur == 1.5 && old.opacity == 0.46)
        print("Reproduced old terminal-counter regression: active block returned to blur 1.5 / opacity 0.46")

        let timing = LyricsPrediction.Timing(first: 10, end: 12.5)
        let plan = LyricsPrediction.Plan(target: 1, start: 9.58, end: 10, destination: 120)
        for visual in [false, true] {
            for current in [false, true] {
                for reading in [false, true] {
                    for reduced in [false, true] {
                        for blur: CGFloat in [1.5, 2.7, 4] {
                            let spatial = LyricsLayout.Emphasis(opacity: 0.33, blur: blur)
                            var previousFill = 0.0
                            for tick in 0...600 {
                                let time = 8 + Double(tick) / 100
                                let state = LyricsWordState(
                                    time: time, timing: timing, current: current, visual: visual,
                                    spatial: spatial, entrance: spatial, plan: plan, speed: 1,
                                    reading: reading, reduceMotion: reduced
                                )
                                let fill = LyricsSweep.fraction(time: state.fillTime, start: 10, end: 12.5)
                                precondition(fill >= previousFill, "continuous playback never rewinds fill")
                                previousFill = fill
                                if time < 10 {
                                    precondition(fill == 0, "anticipation never completes future words")
                                    precondition(state.appearance.opacity * LyricsLayout.pendingOpacity <= 0.45 + 1e-9)
                                }
                                if time >= 10 && time < 12.5 {
                                    precondition(state.phase == .singing)
                                    precondition(state.appearance == .init(opacity: 1, blur: 0), "all musical tails stay sharp")
                                }
                            }
                        }
                    }
                }
            }
        }
        let words: [[LyricsPrediction.Word]] = [
            [.init(text: "A", start: 10, end: 13)],
            [.init(text: "B", start: 11, end: 12)],
            [.init(text: "C", start: 11, end: 11.5)],
        ]
        let overlap = LyricsPrediction(lines: ["A", "B", "C"], starts: [9.8, 10.8, 10.8], words: words)
        precondition(overlap.wordTimings.allSatisfy { $0 != nil }, "equal line times cannot discard valid word fill")
        precondition(overlap.musicalIndex(at: 9.9) == nil, "line onset must not light a future word")
        precondition(overlap.musicalIndex(at: 10) == 0)
        precondition(overlap.musicalIndex(at: 11.1) == 2, "equal onsets deterministically prefer the later phrase")
        let reordered = LyricsPrediction(lines: ["A", "B", "C"], starts: [0, 1, 2], words: [
            [.init(text: "A", start: 0, end: 1)], [.init(text: "B", start: 10, end: 11)],
            [.init(text: "C", start: 5, end: 6)],
        ])
        precondition(reordered.musicalIndex(at: -1) == nil, "do not fall back to line timestamps before a word onset")
        precondition(reordered.musicalIndex(at: 4) == 0)
        precondition(reordered.musicalIndex(at: 9) == 2, "select the latest onset, not the greatest line index")
        precondition(reordered.musicalIndex(at: 10) == 1)
        let only = LyricsPrediction(lines: ["A"], starts: [0], words: [[.init(text: "A", start: 0.2, end: 3)]])
        precondition(only.wordTimings[0] != nil, "an isolated block still fills")
        for starts: [Double] in [[0, 2, 5], [0, 0, 1], []] {
            let lines = starts.isEmpty ? ["static"] : ["A", "B", "C"]
            let model = LyricsPrediction(lines: lines, starts: starts, words: [])
            precondition(!model.hasTiming && model.wordTimings.allSatisfy { $0 == nil })
            precondition(model.plans(frames: [:], viewport: 600, speed: 1).isEmpty)
            for time in stride(from: -1.0, through: 8, by: 0.1) {
                precondition(model.musicalIndex(at: time) == starts.indices.last(where: { starts[$0] <= time }))
            }
        }
        // Pause and seek are just engine-time samples; they never consult a spatial animation's counter.
        for time in [11.2, 11.2, 8, 13, 10.1] {
            let state = LyricsWordState(time: time, timing: timing, current: false, visual: false,
                spatial: .init(opacity: 0.33, blur: 4), entrance: .init(opacity: 0.46, blur: 1.5),
                plan: nil, speed: 2, reading: false, reduceMotion: false)
            precondition(state.fillTime == min(time, timing.end))
        }
        // A phrase the prediction cannot place a deadline for still fills, and its appearance is handed to the row's
        // own curve rather than snapped: `preparing` is false, so the view animates it over the fallback duration
        // instead of cutting it sharp at its first word.
        let unplanned = LyricsWordState(
            time: 9.0, timing: timing, current: false, visual: true,
            spatial: .init(opacity: 0.33, blur: 4), entrance: .init(opacity: 0.46, blur: 1.5),
            plan: nil, speed: 1, reading: false, reduceMotion: false
        )
        precondition(unplanned.phase == .waiting && !unplanned.protected)
        precondition(!unplanned.preparing, "no plan, no entrance curve: the view's own curve carries it")
        precondition(unplanned.appearance == .init(opacity: 1, blur: 0), "and it is the field's phrase at once")
        // The fill is the word clock's alone: a phrase waiting in the field, or one the field has not reached and the
        // prediction has no plan for, still reads the clock and nothing else.
        for visual in [false, true] {
            for current in [false, true] {
                let at = LyricsWordState(
                    time: 10.5, timing: timing, current: current, visual: visual,
                    spatial: .init(opacity: 0.33, blur: 4), entrance: .init(opacity: 0.46, blur: 1.5),
                    plan: nil, speed: 1, reading: false, reduceMotion: false
                )
                precondition(at.fillTime == 10.5, "the fill reads the clock, whatever the field is doing")
            }
        }
        // A theme's words run out in order, never backwards, at any sample rate.
        for timing in [LyricsPrediction.Timing(first: 10, end: 12.5), .init(first: 10.004, end: 10.9)] {
            for rate in [120.0, 60.0, 30.0, 15.0] {
                var previous = 0.0
                var time = 9.9
                while time < timing.end + 0.2 {
                    let state = LyricsWordState(
                        time: time, timing: timing, current: true, visual: true,
                        spatial: .init(opacity: 0.33, blur: 4), entrance: .init(opacity: 0.46, blur: 1.5),
                        plan: nil, speed: 1, reading: false, reduceMotion: false
                    )
                    let fill = LyricsSweep.fraction(time: state.fillTime, start: timing.first, end: timing.end)
                    precondition(fill >= previous, "the fill never rewinds at \(rate) Hz")
                    previous = fill
                    time += 1 / rate
                }
            }
        }
        print("Word-state invariants passed: future fill, overlap, active contrast, pause, seeks, accessibility, isolated timing and line-only fallback")
    }
}
