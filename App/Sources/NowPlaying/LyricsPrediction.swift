import CoreGraphics
import Foundation

/// Pure playback-time arithmetic. No timers, text-height estimates, or changes to lyric timestamps.
nonisolated struct LyricsPrediction: Equatable {
    struct Word: Equatable {
        let text: String
        let start: Double
        let end: Double
    }

    struct Timing: Equatable {
        let first: Double
        let end: Double
    }

    struct Plan: Equatable {
        let target: Int
        let start: Double
        let end: Double
        let destination: CGFloat
    }

    /// Fill validity is independent of prediction eligibility and of neighbouring phrases.
    let wordTimings: [Timing?]
    let timings: [Timing?]
    let starts: [Double]

    var hasTiming: Bool { timings.contains { $0 != nil } }

    init(lines: [String], starts: [Double], words: [[Word]]) {
        self.starts = starts
        // The words' fill needs one timestamp per line and the line's own words, nothing more. Whether the phrases
        // play in order belongs to the move's deadline alone, and is asked for on its own below: a provider that
        // files a line out of order used to take the fill of every phrase in the song away with it.
        guard starts.count == lines.count, words.count == lines.count,
              starts.allSatisfy({ $0.isFinite && $0 >= 0 }) else {
            wordTimings = Array(repeating: nil, count: lines.count)
            timings = wordTimings
            return
        }
        // A deadline can only be shared out between phrases that play in order, so an unsorted list keeps its fill
        // and loses only the anticipation, which is the one thing it cannot place.
        let inOrder = zip(starts, starts.dropFirst()).allSatisfy { $0 <= $1 }
        let validated: [Timing?] = lines.indices.map { index in
            let row = words[index]
            guard let first = row.first, !lines[index].isEmpty,
                  Self.keys(row.map(\.text).joined()) == Self.keys(lines[index]),
                  row.allSatisfy({ !$0.text.isEmpty && $0.start.isFinite && $0.end.isFinite && $0.start >= 0 && $0.end > $0.start }),
                  zip(row, row.dropFirst()).allSatisfy({ $0.start <= $1.start }) else { return nil }
            return Timing(first: first.start, end: row.map(\.end).max() ?? first.end)
        }
        wordTimings = validated
        // Ambiguous line boundaries can prohibit anticipation, never the valid musical fill itself.
        timings = lines.indices.map { index in
            guard inOrder, let timing = validated[index], timing.first >= starts[index],
                  index + 1 == starts.count || timing.first < starts[index + 1],
                  index == 0 || starts[index] > starts[index - 1],
                  index + 1 == starts.count || starts[index + 1] > starts[index] else { return nil }
            return timing
        }
    }

    /// The most recent onset drives word-timed focus; line-only blocks keep their original timestamp.
    /// Provider line order is not assumed to be musical onset order.
    func musicalIndex(at time: Double) -> Int? {
        guard time.isFinite, starts.count == wordTimings.count else { return nil }
        let reached = starts.indices.compactMap { index -> (index: Int, onset: Double)? in
            let onset = wordTimings[index]?.first ?? starts[index]
            guard onset.isFinite, onset <= time else { return nil }
            return (index, onset)
        }
        return reached.max { lhs, rhs in
            lhs.onset == rhs.onset ? lhs.index < rhs.index : lhs.onset < rhs.onset
        }?.index
    }

    static func keys(_ text: String) -> String { text.filter { !$0.isWhitespace } }

    /// Measured frames and original word deadlines, with the original adaptive wall-time window.
    func plans(frames: [Int: CGRect], viewport: CGFloat, speed: Double) -> [Plan] {
        guard timings.count > 1 else { return [] }
        let rate = speed.isFinite && speed > 0 ? speed : 1
        return (1..<timings.count).compactMap { index in
            guard let next = timings[index], let from = frames[index - 1], let to = frames[index],
                  to.minY > from.minY else { return nil }
            let previous = timings[max(index - 1, 0)]?.first ?? starts[max(index - 1, 0)]
            guard next.first > previous else { return nil }
            let step = Double((to.minY - from.minY) / max(viewport, 1)) / LyricsLayout.predictionStep
            let seconds = min(LyricsLayout.predictionMaximum, max(LyricsLayout.predictionMinimum,
                LyricsLayout.predictionLead * sqrt(max(step, 0.25))))
            let available = (next.first - previous) * LyricsLayout.predictionAvailableShare
            let duration = min(seconds * rate, available)
            return Plan(target: index, start: next.first - duration, end: next.first, destination: to.minY)
        }
    }

    static func singing(time: Double, timing: Timing, active: Bool) -> Bool {
        guard time >= timing.first else { return false }
        return active || time < timing.end
    }

    static func anticipation(at time: Double, plans: [Plan], musical: Int?) -> Int? {
        let upcoming = (musical ?? 0) + 1
        guard let plan = plans.first(where: { $0.target == upcoming }) else { return nil }
        guard time >= plan.start, time < plan.end else { return nil }
        return plan.target
    }
}
