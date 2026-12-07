import CoreGraphics
import Foundation

/// Run alongside LyricsPrediction.swift, LyricsLayout.swift and LyricsSweep.swift on the build Mac.
/// Deterministic engine-time samples and the spring's own arithmetic, not a claim about UIKit presentation timing or
/// device frame pacing. Presentation on an iPhone still has to be looked at.
@main struct CheckLyricsPrediction {
    static func main() {
        let words: [[LyricsPrediction.Word]] = [
            [.init(text: "A", start: 40, end: 42.2)],
            [.init(text: "B", start: 42, end: 44.1)],
            [.init(text: "C", start: 44, end: 45)],
        ]
        let model = LyricsPrediction(lines: ["A", "B", "C"], starts: [40, 42, 44], words: words)
        checkPlans(model)
        checkSpring()
        checkStagger()
        checkSequence()
        checkFrameRate()
        checkStartOrder()
        checkLineByLine()
        checkAnticipation(model)
        checkSinging(model)
        checkFallback(words)
        checkTimingTolerance()
        checkEntrance()
        print("Predictive lyrics: window and deadline, spring settle, staggered blocks, one move per phrase, clock read back at any rate, fill on the word clock and fallback checks passed")
    }

    static func frames(_ heights: [CGFloat]) -> [Int: CGRect] {
        var y: CGFloat = 0
        var frames: [Int: CGRect] = [:]
        for (index, height) in heights.enumerated() {
            frames[index] = CGRect(x: 0, y: y, width: 329, height: height)
            y += height + LyricsLayout.blockSpacing
        }
        return frames
    }

    /// A window that still feels like the panel's own scroll: long enough to carry a wrapped phrase, never so long
    /// that it runs through the phrase before it, and always ending on the phrase's own first word.
    static func checkPlans(_ model: LyricsPrediction) {
        // Measured-block fixtures: one word, single-line, four wrapped lines, explicit newlines and mixed sizes.
        for heights: [CGFloat] in [[41, 41, 41], [41, 164, 82], [240, 41, 360], [510, 380, 41]] {
            let geometry = frames(heights)
            for viewport: CGFloat in [320, 600, 900] {
                for speed in [0.5, 1.0, 1.5, 2.0] {
                    let plans = model.plans(frames: geometry, viewport: viewport, speed: speed)
                    precondition(plans.count == 2)
                    for plan in plans {
                        // The deadline is the first word, not the earlier line timestamp and not the block centre.
                        precondition(plan.end == model.timings[plan.target]?.first)
                        precondition(plan.destination == geometry[plan.target]?.minY, "the anchor is the phrase's top")
                        let window = (plan.end - plan.start) / speed
                        precondition(window >= LyricsLayout.predictionMinimum - 1e-9, "never compressed below the floor")
                        precondition(window <= LyricsLayout.predictionMaximum + 1e-9, "never dragged out beyond the cap")
                        for framesPerSecond in [60.0, 120.0] {
                            for phase in [0.0, 0.3, 0.95] {
                                let time = plan.start + phase / framesPerSecond * speed
                                precondition(time < plan.end)
                                precondition(LyricsPrediction.anticipation(at: time, plans: plans, musical: plan.target - 1)
                                    == plan.target, "a move starts inside its own window")
                            }
                        }
                    }
                    // Consecutive phrases never queue: each keeps a share of its interval to itself.
                    precondition(plans[1].start > plans[0].end, "no overlaps and no queued moves")
                }
            }
        }
        // A longer move takes a longer window, but never with the steepness of its distance.
        let flat = frames([41, 41, 41])
        let tall = frames([360, 41, 41])
        let shortPlan = model.plans(frames: flat, viewport: 687, speed: 1).first
        let tallPlan = model.plans(frames: tall, viewport: 687, speed: 1).first
        guard let shortPlan, let tallPlan else { preconditionFailure("missing plan") }
        precondition(tallPlan.end - tallPlan.start > shortPlan.end - shortPlan.start)
        precondition(tallPlan.end - tallPlan.start <= (shortPlan.end - shortPlan.start) * 1.6, "the window grows with neither the distance nor the phrase count")
        // No measured geometry, no plan: a phrase is never placed from an estimated height.
        precondition(model.plans(frames: [:], viewport: 687, speed: 1).isEmpty)
        precondition(model.plans(frames: flat, viewport: 687, speed: 0).count == 2, "a stalled rate still plans")
    }

    /// The move is a critically damped spring sized to its window, so it has arrived as the fill starts and it
    /// never overshoots. SwiftUI maps a spring's response to ω = 2π / response.
    static func checkSpring() {
        for window in stride(from: 0.08, through: 0.9, by: 0.01) {
            let response = LyricsLayout.transitionResponse(window: window)
            precondition(response <= window, "the spring outruns the window it is given")
            let omega = 2 * Double.pi / response
            var previous = 0.0
            for step in 0...200 {
                let t = window * Double(step) / 200
                let x = omega * t
                let position = 1 - (1 + x) * exp(-x)
                precondition(position >= previous - 1e-12, "the spring never reverses")
                precondition(position <= 1 + 1e-12, "a critically damped spring does not overshoot")
                previous = position
            }
            let x = omega * window
            precondition(1 - (1 + x) * exp(-x) >= 0.995, "in place when the incoming phrase starts filling")
            // The slope left at the deadline is a few per cent of the average speed: no visible jerk on settling.
            precondition(x * x * exp(-x) < 0.1, "the tail is flat rather than a crawl")
        }
        precondition(LyricsLayout.transitionResponse(window: 0) > 0, "a degenerate window still has a spring")
    }

    /// Every block of a move travels on its own trajectory. The arriving phrase waits not at all, so it is in place on
    /// the panel's own spring when its first word lights up; each block further out waits a little, never past the room
    /// the move has, and every one of them is back in its own place before the next move begins.
    static func checkStagger() {
        precondition(LyricsLayout.staggerEnabled, "the wave is the motion this checks")
        let style = self.style
        for window: Double in [0.2, 0.26, 0.42, 0.52] {
            let room = window * style.roomShare
            precondition(LyricsLayout.stagger(rows: 0, window: window, room: room, wave: style) == 0,
                "the arriving phrase starts its move at once")
            for ahead in [false, true] {
                var previous = 0.0
                for rows in 1...24 {
                    let delay = LyricsLayout.stagger(rows: ahead ? -rows : rows, window: window, room: room, wave: style)
                    precondition(delay >= 0)
                    precondition(delay <= style.accumulated + 1e-9, "no unbounded queue")
                    precondition(delay <= room + 1e-9, "never waits past the room its move has")
                    precondition(delay >= previous - 1e-9, "a block further out never starts sooner")
                    previous = delay
                }
            }
            // A move with no room left arrives punctually, just without a wave.
            precondition(LyricsLayout.stagger(rows: 6, window: window, room: 0, wave: style) == 0)
            // The wave widens with distance, and it is capped rather than compounded over a whole song.
            let near = LyricsLayout.stagger(rows: 1, window: window, room: room, wave: style)
            let far = LyricsLayout.stagger(rows: style.steps, window: window, room: room, wave: style)
            precondition(far > near)
            precondition(far <= style.accumulated + 1e-9)
            precondition(far <= window * style.windowShare + 1e-9)
        }
        // A block is drawn at the lag its own, later trajectory has on the panel's: it therefore only ever trails, the
        // further out the more, and it is back on its own place when both trajectories have arrived — so the resting
        // places are the same before and after a move, and no block is displaced while nothing is moving.
        for window: Double in [0.26, 0.42, 0.52] {
            let room = window * style.roomShare
            let response = LyricsLayout.transitionResponse(window: window)
            let step = LyricsLayout.baselineStep + LyricsLayout.blockSpacing
            let maximum = LyricsLayout.blockSpacing * style.gapShare
            var previous = 0.0
            for rows in 1...6 {
                let trail = peak(rows: rows, window: window, room: room, step: step, maximum: maximum)
                precondition(trail >= previous - 1e-9, "a block further out never trails less")
                precondition(trail >= 0, "a block only ever trails the panel")
                precondition(trail <= maximum + 1e-9, "two blocks never close on each other")
                previous = trail
            }
            // Landing: once the wait and the panel's spring are over, both trajectories are in the same place, so what
            // is left of the wave is under half a point and no block keeps a residual displacement.
            let far = LyricsLayout.stagger(rows: style.steps, window: window, room: room, wave: style)
            let left = LyricsLayout.lag(time: far + response, delay: far, response: response)
            precondition(left * step * style.depth < 0.5, "a block is on its own place when the move is over")
        }
        // The wave is graded, and it is not a token displacement: the near rows trail a little, the far ones more, and
        // the widest of them is worth a visible share of the gap between blocks.
        let window = 0.42
        let room = window * style.roomShare
        let step = LyricsLayout.baselineStep + LyricsLayout.blockSpacing
        let maximum = LyricsLayout.blockSpacing * style.gapShare
        let near = peak(rows: 1, window: window, room: room, step: step, maximum: maximum)
        let middle = peak(rows: 2, window: window, room: room, step: step, maximum: maximum)
        let far = peak(rows: 4, window: window, room: room, step: step, maximum: maximum)
        precondition(near > 3, "the nearest row's wave is visible")
        precondition(middle > near + 1, "the wave grades with distance")
        precondition(far > middle, "the far rows trail the most")
        precondition(far <= maximum + 1e-9)
        precondition(peak(rows: 0, window: window, room: room, step: step, maximum: maximum) < 0.01,
            "the arriving phrase does not lag: it is in place when its own words light up")
        // The diagnostic tokens are a check, and must be plainly bigger than the look: ten times the wait, the whole
        // gap of travel. If the exaggerated wave cannot be told apart by eye, the look cannot be either.
        let check = LyricsLayout.Wave.diagnostic
        precondition(check.base > style.base * 2.5 && check.accumulated > style.accumulated * 2)
        precondition(check.depth > style.depth * 3 && check.gapShare > style.gapShare * 2)
        let loud = LyricsLayout.stagger(rows: 3, window: window, room: window * check.roomShare, wave: check)
        precondition(loud > LyricsLayout.stagger(rows: 3, window: window, room: room, wave: style) * 1.5)
    }

    /// One move after another, at the intervals a song really has. The panel's spring, its waits and the blocks' clock
    /// are all sized from one plan's window, and a plan may take at most 45 % of the interval between two phrases, so
    /// the clock of a move is over before the next move restarts it, whatever the distance travelled. That is what
    /// keeps the cascade continuous: nothing of the move before is still owed when the next one begins, so a block is
    /// never displaced at the restart, and no wait outlives the phrase it belonged to.
    static func checkSequence() {
        let style = self.style
        let distance = LyricsLayout.baselineStep + LyricsLayout.blockSpacing
        for interval in [0.12, 0.2, 0.3, 0.5, 0.8, 1.4, 3.0] {
            let letters = ["a", "b", "c", "d", "e"]
            let onsets = (0..<letters.count).map { 20 + Double($0) * interval }
            let model = LyricsPrediction(
                lines: letters, starts: onsets,
                words: letters.indices.map { index in
                    [.init(text: letters[index], start: onsets[index], end: onsets[index] + min(interval, 0.9))]
                }
            )
            let geometry = frames(Array(repeating: CGFloat(41), count: letters.count))
            let plans = model.plans(frames: geometry, viewport: 687, speed: 1)
            precondition(plans.count == 4, "every phrase is planned at a \(interval) s interval")
            for index in 1..<plans.count {
                let before = plans[index - 1]
                let window = before.end - before.start
                let room = min(plans[index].start - before.end, window * style.roomShare)
                let waits = (0...style.steps).map {
                    LyricsLayout.stagger(rows: $0, window: window, room: room, wave: style)
                }
                let response = LyricsLayout.transitionResponse(window: window)
                let span = max((waits.max() ?? 0) + response, 0.12)
                let elapsed = plans[index].start - before.start
                if interval >= 0.2 {
                    precondition(elapsed >= span - 1e-9, "at \(interval) s the move before is over before the next")
                }
                // What is left of the move before, in points, at the instant the next one restarts the clock.
                for wait in waits {
                    let left = distance * style.depth
                        * CGFloat(LyricsLayout.lag(time: elapsed, delay: wait, response: response))
                    precondition(left < 0.5, "at \(interval) s a block is on its own place when the next move begins")
                }
            }
        }
    }

    /// A block's place is a function of its move's clock, and the clock reads back as the time it has run: the same
    /// figure at 120, 60, 30 and 15 Hz, with frames dropped, and with nothing carried between samples, so an uneven
    /// display cannot drift the wave forwards or back. This is `BlockMotion`'s own arithmetic.
    static func checkFrameRate() {
        for span in [0.12, 0.2, 0.34, 0.523, 0.9] {
            for rate in [120.0, 60.0, 30.0, 15.0] {
                var clock = 3.0
                var elapsed = 0.0
                var frame = 0
                while true {
                    // Every fourth frame is dropped, as a hitch drops them; the next one carries only its own step.
                    frame += 1
                    let step = frame % 4 == 0 ? 2 / rate : 1 / rate
                    if elapsed + step >= span - 1e-12 { break }
                    elapsed += step
                    // The clock's whole step is worth one window: a linear animation from a whole value to the next.
                    clock += step / span
                    let fraction = Double(clock - clock.rounded(.down))
                    precondition(abs(fraction * span - elapsed) < 1e-9,
                        "the clock reads back the time it has run: \(rate) Hz, \(span) s")
                }
            }
        }
        // And the drawn offset over a real move: worth seeing, never past the gap, zero at both ends.
        let window = 0.42
        let style = self.style
        let room = window * style.roomShare
        let response = LyricsLayout.transitionResponse(window: window)
        let wait = LyricsLayout.stagger(rows: 2, window: window, room: room, wave: style)
        let span = max(LyricsLayout.stagger(rows: style.steps, window: window, room: room, wave: style) + response, 0.12)
        let distance = LyricsLayout.baselineStep + LyricsLayout.blockSpacing
        let limit = LyricsLayout.blockSpacing * style.gapShare
        func drawn(_ time: Double) -> CGFloat {
            let raw = distance * style.depth * CGFloat(LyricsLayout.lag(time: time, delay: wait, response: response))
            return limit * CGFloat(tanh(Double(raw / limit)))
        }
        let fine = (0...600).map { drawn(span * Double($0) / 600) }
        precondition(drawn(0) == 0, "a block waits on its own place, never somewhere else")
        precondition(abs(drawn(span)) < 0.5, "and it is over when the move is")
        precondition((fine.max() ?? 0) > 6, "the wave is worth more than a token displacement")
        precondition(fine.allSatisfy { $0 <= limit + 1e-9 }, "and it never closes the gap to the block below it")
        // One hump, and only one: the block trails away from its place and comes back, so what the eye reads is a
        // trajectory and not a ramp in and a ramp out.
        let peak = fine.firstIndex(of: fine.max() ?? 0) ?? 0
        for index in 1..<fine.count {
            if index <= peak {
                precondition(fine[index] >= fine[index - 1] - 1e-9, "the trail only grows to its peak")
            } else {
                precondition(fine[index] <= fine[index - 1] + 1e-9, "and only settles after it")
            }
        }
    }

    /// The words' fill needs one timestamp per line and the line's own words. The move's deadline needs the phrases to
    /// play in order, and that is asked for on its own: a provider that files one line out of order used to take the
    /// fill of every phrase in the song away with it.
    static func checkStartOrder() {
        // Line timestamps filed out of order: the fill is each line's own business, so it survives; sharing a
        // deadline out between phrases needs them to play in order, so only the move is withheld.
        let words: [[LyricsPrediction.Word]] = [
            [.init(text: "A", start: 0, end: 1)],
            [.init(text: "B", start: 2, end: 3)],
            [.init(text: "C", start: 1, end: 2)],
        ]
        let unsorted = LyricsPrediction(lines: ["A", "B", "C"], starts: [0, 2, 1], words: words)
        precondition(unsorted.wordTimings[0] != nil, "an unsorted provider still fills the words it timed")
        precondition(!unsorted.hasTiming, "and it is never moved to a deadline it cannot place")
        precondition(unsorted.plans(frames: frames([41, 41, 41]), viewport: 600, speed: 1).isEmpty)
        // A list that is not one entry per line has nothing to index: neither a fill nor a move.
        let short = LyricsPrediction(lines: ["A", "B"], starts: [0], words: words)
        precondition(short.wordTimings.allSatisfy { $0 == nil })
        precondition(!short.hasTiming)
        // The onset decides which phrase fills, never the provider's order: the latest still wins.
        let reordered = LyricsPrediction(lines: ["A", "B", "C"], starts: [0, 1, 2], words: words)
        precondition(reordered.wordTimings.allSatisfy { $0 != nil }, "every line is timed on its own words")
        precondition(reordered.musicalIndex(at: 2.5) == 1, "the latest onset is the phrase filling")
    }

    /// Line-timed lyrics: the same move, begun by the line clock at the phrase's own timestamp and never before it.
    /// The example asked for is A at 40 s, B at 42 s, C at 43.5 s.
    static func checkLineByLine() {
        let starts = [40.0, 42.0, 43.5]
        let model = LyricsPrediction(lines: ["a", "b", "c"], starts: starts, words: [])
        precondition(!model.hasTiming, "a line-timed song has no onset to anticipate from")
        precondition(model.wordTimings.allSatisfy { $0 == nil }, "and no words to fill, so no word renderer")
        let geometry = frames([41, 160, 41])
        // Nothing can start a move early: at no viewport and no speed is there a plan.
        for viewport: CGFloat in [320, 687, 900] {
            for speed in [0.5, 1.0, 1.5, 2.0] {
                precondition(model.plans(frames: geometry, viewport: viewport, speed: speed).isEmpty,
                    "line-timed lyrics have no anticipation at all")
            }
        }
        // The line clock decides, and only at its own timestamp.
        precondition(model.musicalIndex(at: 41.5) == 0 && model.musicalIndex(at: 41.999) == 0)
        precondition(model.musicalIndex(at: 42.0) == 1)
        precondition(model.musicalIndex(at: 43.499) == 1 && model.musicalIndex(at: 43.5) == 2)
        let plans = model.plans(frames: geometry, viewport: 687, speed: 1)
        for time in stride(from: 39.0, through: 44.0, by: 0.01) {
            precondition(
                LyricsPrediction.anticipation(at: time, plans: plans, musical: model.musicalIndex(at: time)) == nil,
                "no move may begin before the phrase's own timestamp")
        }
        // The reactive window comes from the gap to the next phrase, and at any interval the blocks' own clocks are
        // over before that phrase is due, so nothing is displaced when the next move restarts them.
        let distance = LyricsLayout.baselineStep + LyricsLayout.blockSpacing
        let limit = LyricsLayout.blockSpacing * style.gapShare
        for gap in [0.1, 0.2, 0.3, 0.6, 1.5, 4.0] {
            let window = LyricsLayout.reactiveWindow(gap: gap)
            precondition(window <= LyricsLayout.predictionLead + 1e-12, "never longer than the reference window")
            let room = window * style.roomShare
            let response = LyricsLayout.transitionResponse(window: window)
            let waits = (0...style.steps).map { LyricsLayout.stagger(rows: $0, window: window, room: room, wave: style) }
            let span = max((waits.max() ?? 0) + response, 0.12)
            for wait in waits {
                let left = distance * style.depth * CGFloat(LyricsLayout.lag(time: gap, delay: wait, response: response))
                precondition(left < 0.5, "at a \(gap) s gap the move before rests when the next one begins")
            }
            if gap >= 0.2 { precondition(span <= gap + 1e-9, "and it is over before it is due, at \(gap) s") }
        }
        // The cascade grades with distance and is gone when the move is over: the same arithmetic as the word-timed
        // one, handed a window from the gap instead of from a plan.
        let wide = LyricsLayout.reactiveWindow(gap: 3.0)
        let tight = LyricsLayout.reactiveWindow(gap: 0.6)
        func trail(_ rows: Int, _ window: Double) -> CGFloat {
            peak(rows: rows, window: window, room: window * style.roomShare, step: distance, maximum: limit)
        }
        precondition(trail(0, wide) < 0.01, "the arriving phrase does not lag")
        precondition(trail(1, wide) > 3 && trail(2, wide) > trail(1, wide) && trail(4, wide) > trail(2, wide))
        precondition(trail(4, wide) <= limit + 1e-9, "the cascade never closes the gap")
        precondition(trail(3, tight) > 3, "a fast line-timed move keeps its cascade")
        precondition(
            LyricsLayout.stagger(rows: 4, window: tight, room: tight * style.roomShare, wave: style)
                < LyricsLayout.stagger(rows: 4, window: wide, room: wide * style.roomShare, wave: style),
            "and compresses its waits instead of breaking its sync")
        // Static lyrics have neither a move nor a fill.
        let plain = LyricsPrediction(lines: ["a", "b"], starts: [], words: [])
        precondition(!plain.hasTiming && plain.plans(frames: geometry, viewport: 687, speed: 1).isEmpty)
        precondition(plain.musicalIndex(at: 100) == nil)
    }

    /// The phrase arriving in the field sheds its blur and picks up its brightness along its own travel, on the curve
    /// the look asks for: nothing at the start, a fifth at a quarter, over half at the middle, five sixths at three
    /// quarters, all of it at the end. A continuous curve, never a step, and the end leaves nothing blurred.
    static func checkEntrance() {
        let sharp = LyricsLayout.sharpness(progress: 0)
        precondition(sharp == 0, "the arriving phrase keeps the look it had when the move begins")
        let quarter = LyricsLayout.sharpness(progress: 0.25)
        let middle = LyricsLayout.sharpness(progress: 0.5)
        let three = LyricsLayout.sharpness(progress: 0.75)
        precondition(abs(quarter - 0.20) < 0.02, "a fifth of the blur is gone at a quarter of the move")
        precondition(abs(middle - 0.55) < 0.03, "over half is gone at the middle")
        precondition(abs(three - 0.85) < 0.02, "five sixths are gone at three quarters")
        precondition(LyricsLayout.sharpness(progress: 1) == 1, "the phrase is sharp when its own words begin")
        precondition(LyricsLayout.sharpness(progress: 1.4) == 1, "an overshoot never sharpens past sharp")
        precondition(LyricsLayout.sharpness(progress: -0.3) == 0, "nothing sharpens before the move")
        var previous = -1.0
        for step in 0...200 {
            let value = LyricsLayout.sharpness(progress: CGFloat(step) / 200)
            precondition(value >= previous - 1e-9, "the recovery never goes backwards")
            precondition(value <= 1 + 1e-9)
            previous = value
        }
        // A wrapped phrase comes in from a bigger blur than a short one, and ends sharp either way.
        for blur: CGFloat in [LyricsLayout.minimumBlur, LyricsLayout.maximumBlur, 0] {
            let start = LyricsLayout.entrance(progress: 0, blur: blur, opacity: LyricsLayout.nearOpacity)
            precondition(abs(start.blur - blur) < 1e-9, "it starts on the blur it had as an inactive row")
            precondition(abs(start.opacity - LyricsLayout.nearOpacity) < 1e-9)
            let end = LyricsLayout.entrance(progress: 1, blur: blur, opacity: LyricsLayout.nearOpacity)
            precondition(end.blur == 0, "no blur is left at the end")
            precondition(end.opacity == 1, "it holds the brightness of the active phrase at the end")
            for step in 0...40 {
                let at = LyricsLayout.entrance(
                    progress: CGFloat(step) / 40, blur: blur, opacity: LyricsLayout.nearOpacity
                )
                precondition(at.blur >= 0 && at.blur <= blur + 1e-9)
                precondition(at.opacity >= LyricsLayout.nearOpacity - 1e-9 && at.opacity <= 1 + 1e-9)
            }
        }
        // The far rows keep some depth: the maximum easing from 4.5 to 4.0 leaves the near ones where they were.
        precondition(LyricsLayout.maximumBlur == 4.0 && LyricsLayout.minimumBlur == 1.5)
    }

    /// The tokens the panel uses for a song as played.
    static var style: LyricsLayout.Wave { .standard }

    /// The largest displacement a row is drawn at during a move, in points, with the smooth limit the panel applies.
    static func peak(rows: Int, window: Double, room: Double, step: CGFloat, maximum: CGFloat) -> CGFloat {
        let style = self.style
        let wait = LyricsLayout.stagger(rows: rows, window: window, room: room, wave: style)
        let response = LyricsLayout.transitionResponse(window: window)
        let span = max(wait + response, 0.1)
        let raw = (1...12).map { parts in
            step * style.depth * CGFloat(
                LyricsLayout.lag(time: Double(parts) * span / 12, delay: wait, response: response)
            )
        }
        let widest = raw.max() ?? 0
        return maximum * CGFloat(tanh(Double(widest / maximum)))
    }

    /// The word timing a whole move rests on. It used to be refused unless a provider's words joined back to the line
    /// byte for byte and unless the phrase before had word timing too; songs that were plainly word-synced then had
    /// no plan at all, so nothing ever anticipated and nothing ever staggered.
    static func checkTimingTolerance() {
        let plain = LyricsPrediction(
            lines: ["one two three", "four five"],
            starts: [0, 2],
            words: [
                [.init(text: "one ", start: 0.1, end: 0.4), .init(text: "two ", start: 0.4, end: 0.7),
                 .init(text: "three", start: 0.7, end: 1.0)],
                [.init(text: "four ", start: 2.1, end: 2.4), .init(text: "five", start: 2.4, end: 2.7)],
            ]
        )
        precondition(plain.hasTiming, "the words are the line")
        // A provider's own spacing is not the sung line: extra spaces, a trailing space, a non-breaking space.
        let spaced = LyricsPrediction(
            lines: ["one two three", "four five"],
            starts: [0, 2],
            words: [
                [.init(text: "one  ", start: 0.1, end: 0.4), .init(text: "two\\u{00A0}", start: 0.4, end: 0.7),
                 .init(text: "three ", start: 0.7, end: 1.0)],
                [.init(text: "four", start: 2.1, end: 2.4), .init(text: "five", start: 2.4, end: 2.7)],
            ]
        )
        precondition(spaced.hasTiming, "spacing alone never takes a phrase out of the move")
        // The phrase before has line timing only: the move for the phrase after it still has a plan.
        let partial = LyricsPrediction(
            lines: ["spoken", "four five", "six seven"],
            starts: [0, 2, 4],
            words: [[], [.init(text: "four ", start: 2.1, end: 2.4), .init(text: "five", start: 2.4, end: 2.7)],
                    [.init(text: "six ", start: 4.1, end: 4.4), .init(text: "seven", start: 4.4, end: 4.7)]]
        )
        let plans = partial.plans(frames: frames([100, 160, 220]), viewport: 600, speed: 1)
        precondition(partial.timings[0] == nil, "a phrase with no words of its own has no word timing")
        precondition(plans.contains { $0.target == 1 }, "a phrase is timed on its own, whatever came before it")
        precondition(plans.contains { $0.target == 2 }, "a neighbour without word timing never blocks the move")
    }

    /// Only the phrase after the musically active one, only inside its own window, and never twice.
    static func checkAnticipation(_ model: LyricsPrediction) {
        let plans = model.plans(frames: frames([122, 41, 200]), viewport: 600, speed: 1)
        guard plans.count == 2 else { preconditionFailure("missing plan") }
        let plan = plans[0]
        precondition(LyricsPrediction.anticipation(at: plan.start - 0.001, plans: plans, musical: 0) == nil)
        precondition(LyricsPrediction.anticipation(at: plan.start, plans: plans, musical: 0) == plan.target)
        precondition(LyricsPrediction.anticipation(at: (plan.start + plan.end) / 2, plans: plans, musical: 0) == plan.target)
        precondition(LyricsPrediction.anticipation(at: plan.end - 0.001, plans: plans, musical: 0) == plan.target)
        precondition(LyricsPrediction.anticipation(at: plan.end, plans: plans, musical: 0) == nil, "nothing at or after onset")
        // Reached: the next phrase is the one that may start, never this one again.
        precondition(LyricsPrediction.anticipation(at: plans[1].start, plans: plans, musical: plan.target) == plans[1].target)
        precondition(LyricsPrediction.anticipation(at: plan.start, plans: plans, musical: plan.target) == nil)
        // A seek past a phrase leaves it behind: it never starts a move the music is no longer waiting for.
        precondition(LyricsPrediction.anticipation(at: plans[1].start + 0.01, plans: plans, musical: 2) == nil)
        // Paused: a frozen clock keeps whatever was under way and starts nothing new.
        let frozen = (plan.start + plan.end) / 2
        precondition(LyricsPrediction.anticipation(at: frozen, plans: plans, musical: 0) == plan.target)
        // Before the first phrase's own words nothing moves.
        precondition(LyricsPrediction.anticipation(at: 39, plans: plans, musical: nil) == nil)
        precondition(LyricsPrediction.anticipation(at: 39, plans: [], musical: 0) == nil)
    }

    /// The fill is the only thing the word clock owns: it starts on the phrase's first word and outlives the line
    /// change while a word is still sounding. The visual move never moves it.
    static func checkSinging(_ model: LyricsPrediction) {
        guard let a = model.timings[0], let b = model.timings[1] else { preconditionFailure("invalid fixture") }
        precondition(!LyricsPrediction.singing(time: 39.999, timing: a, active: true), "no negative word offset")
        precondition(LyricsPrediction.singing(time: 40, timing: a, active: true))
        precondition(LyricsPrediction.singing(time: 42.1, timing: a, active: false), "a tail survives the line change")
        precondition(!LyricsPrediction.singing(time: 42.2, timing: a, active: false))
        precondition(!LyricsPrediction.singing(time: 41.999, timing: b, active: false), "never ahead of its own words")
        precondition(LyricsPrediction.singing(time: 42, timing: b, active: false))
        // Whatever the visual move is doing, the word clock alone answers this.
        for step in 0...200 {
            let time = 41.0 + Double(step) / 100
            let expected = time >= b.first && time < b.end
            precondition(LyricsPrediction.singing(time: time, timing: b, active: false) == expected)
        }
    }

    static func checkFallback(_ words: [[LyricsPrediction.Word]]) {
        let geometry = frames([41, 41, 41])
        let lineOnly = LyricsPrediction(lines: ["A", "B", "C"], starts: [40, 42, 44], words: [])
        let plain = LyricsPrediction(lines: ["A", "B", "C"], starts: [], words: [])
        for fallback in [lineOnly, plain] {
            precondition(fallback.plans(frames: geometry, viewport: 600, speed: 1).isEmpty)
            precondition(!fallback.hasTiming, "line-only lyrics keep the line clock and its original transitions")
        }
        for bad in [[], [.init(text: "B", start: 42, end: 42)], [.init(text: "B", start: .nan, end: 43)],
                    [.init(text: "Incomplete", start: 42, end: 43)]] as [[LyricsPrediction.Word]] {
            let mixed = LyricsPrediction(lines: ["A", "B", "C"], starts: [40, 42, 44], words: [words[0], bad, words[2]])
            let plans = mixed.plans(frames: geometry, viewport: 600, speed: 1)
            // A block the provider timed badly keeps the line clock: it is never moved early, and its own phrase is
            // never brought in as a word-timed move. The phrase after it is timed on its own and still moves.
            precondition(!plans.contains { $0.target == 1 }, "an invalid block stays on the line clock")
            precondition(plans.contains { $0.target == 2 }, "a neighbour's bad timing never holds the next move back")
        }
        let duplicated = LyricsPrediction(lines: ["A", "B", "C"], starts: [40, 40, 44], words: words)
        let duplicatePlans = duplicated.plans(frames: geometry, viewport: 600, speed: 1)
        precondition(!duplicatePlans.contains { $0.target == 1 }, "a phrase sharing its start keeps the line clock")
        precondition(duplicatePlans.contains { $0.target == 2 })
        // An instrumental gap is never crossed early: the move starts just before the next words, not before them.
        let longGap = LyricsPrediction(lines: ["A", "B"], starts: [0, 30], words: [
            [.init(text: "A", start: 0, end: 1)], [.init(text: "B", start: 30, end: 31)],
        ])
        let gapPlans = longGap.plans(frames: geometry, viewport: 600, speed: 1)
        precondition((gapPlans.first?.start ?? 0) >= 30 - LyricsLayout.predictionMaximum - 1e-9)
        // Very fast syllables get a short move, not a compressed version of a long one, and never overlap.
        let fast = LyricsPrediction(lines: ["A", "B", "C"], starts: [0, 0.1, 0.2], words: [
            [.init(text: "A", start: 0, end: 0.15)], [.init(text: "B", start: 0.1, end: 0.25)],
            [.init(text: "C", start: 0.2, end: 0.3)],
        ])
        let fastPlans = fast.plans(frames: geometry, viewport: 600, speed: 1)
        precondition(fastPlans.count == 2)
        precondition(fastPlans[0].end - fastPlans[0].start < LyricsLayout.predictionMinimum, "a 0.1 s interval cannot hold a full window")
        precondition(fastPlans[1].start > fastPlans[0].end, "short phrases get dwell time and never queue moves")
        let earlyLine = LyricsPrediction(lines: ["A", "B"], starts: [40, 41.8], words: Array(words.prefix(2)))
        precondition(earlyLine.plans(frames: geometry, viewport: 600, speed: 1).first?.end == 42,
            "the deadline is the word timestamp, not the earlier line timestamp")
    }
}
