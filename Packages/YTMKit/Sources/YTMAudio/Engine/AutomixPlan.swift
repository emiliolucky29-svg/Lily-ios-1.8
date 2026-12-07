import Foundation
import os

/// Draws the blends a pair of items could have, weighs them against each other, and keeps the one that holds the
/// pulse while leaving both items' words clear. Feasibility comes first, from the bytes and the room there is; then
/// the music, term by term, each in its own unit, so a term can be read on its own.
///
/// The curves a blend is heard with are drawn here too, from the two analyses, and weighed with the rest: what is
/// scored is what the player will play, not what a pair of items looks like on paper.
enum AutomixPlan {
    /// What each term is worth against the others, out of one.
    private enum Weight {
        static let words = 0.32
        static let pulse = 0.25
        static let keep = 0.10
        static let energy = 0.13
        static let bass = 0.08
        static let harmony = 0.07
        static let stretch = 0.05
    }

    /// What the plainest plan is given over one that scores the same.
    private static let simplest = 0.01
    /// The least a tempo must be off before it is moved rather than paired as it is; under it the two drift less
    /// than the blend can hide.
    private static let minStretch = 0.003
    /// The pace the overlap is weighed at: fine enough to catch half a second of two voices.
    private static let steps = 240
    /// How much of a blend's vocal clash its worst half second counts for against its average, so two voices that
    /// meet in the middle of a long blend are not diluted by the rest of it.
    private static let worstShare = 0.2
    /// The middle's presence at which an item is taken to have a part in the band a voice is heard in.
    private static let vocal: Float = 0.35
    /// How far under its loud level an ending, or a beginning, counts as quiet enough to ring under.
    private static let quietDB: Float = 12
    /// How dense in the middle an item must be for its top to be worth closing off over a blend.
    private static let dense: Float = 0.3
    /// The shortest blend worth closing a top off over, or echoing a last phrase into.
    private static let effectSeconds = 4.0
    /// Whether every blend drawn for a pair is written out as it is weighed, with what it scored and what it was
    /// drawn from: for whoever is looking into why a pair was mixed the way it was, and nothing otherwise.
    private static let tracing = ProcessInfo.processInfo.environment["LILY_AUTOMIX_TRACE"] != nil

    /// A blend as drawn, before it is weighed.
    private struct Drawn {
        let kind: Automix.Kind
        /// Frames of the outgoing item the blend runs over.
        let length: Double
        /// How the equal-power curves lean: above 1 keeps the outgoing item loud the longer.
        let lean: Double
        /// The incoming item's tempo held through the blend, and returned to its own by the end.
        let rate: Double
        let rateEnd: Double
        let aligned: Bool
        /// Whether this is the plainest plan there is, which a tie goes to.
        let simple: Bool
        let note: String

        init(
            kind: Automix.Kind, length: Double, lean: Double, rate: Double, rateEnd: Double, aligned: Bool,
            simple: Bool = false, note: String
        ) {
            self.kind = kind
            self.length = length
            self.lean = lean
            self.rate = rate
            self.rateEnd = rateEnd
            self.aligned = aligned
            self.simple = simple
            self.note = note
        }
    }

    /// The gains a drawn blend is heard at where both items carry a voice at once.
    private struct Curves {
        let gainIn: [Float]
        let gainOut: [Float]
    }

    /// A blend weighed, and what it was weighed by.
    private struct Weighed {
        let drawn: Drawn
        let curves: Curves
        var score = 0.0
        var terms = ""
    }

    static func choose(tail: Automix.Analysis, intro: Automix.Analysis, rate: Double, room: Int) -> Automix.Mix {
        let end = Double(tail.frames)
        var longest = min(Automix.maxSeconds * rate, end, Double(room))
        if Double(intro.frames) < Automix.introSeconds * rate {
            longest = min(longest, Double(intro.frames) / 2)
        }
        let nothing = Drawn(
            kind: .instrumental, length: 0, lean: 1, rate: 1, rateEnd: 1, aligned: false, simple: true, note: "no room"
        )
        guard longest >= 1 else {
            return shape(
                nothing, curves: Curves(gainIn: [], gainOut: []), tail: tail, intro: intro, rate: rate, score: 0,
                terms: ""
            )
        }
        let shortest = min(Automix.minSeconds * rate, longest)
        let wanted = min(max(tail.outro, intro.build, shortest), longest)

        // Both items' pulse, once: how far the incoming item's tempo can be moved to the outgoing one's, and how
        // far apart the two would drift if it is not.
        var stretch = 1.0
        var drift = 0.0
        if let out = tail.beats, let next = intro.beats, out.period >= 2 {
            let folded = Automix.fold(next.period, to: out.period)
            drift = abs(1 / out.period - 1 / folded)
            let ratio = folded / out.period
            if abs(ratio - 1) > minStretch, abs(ratio - 1) <= Automix.maxStretch { stretch = ratio }
        }

        // Two tempos that no stretch can bring together, over a blend long enough to hear them apart.
        let clashing = stretch == 1 && drift * wanted > Automix.maxDrift
        let candidates = drawn(
            tail: tail, intro: intro, wanted: wanted, shortest: shortest, longest: longest,
            rate: rate, stretch: stretch, drift: drift, clashing: clashing
        )
        let tone = harmony(tail: tail, intro: intro)
        // Each candidate as the player will hear it: its curves are drawn before it is weighed, never after.
        let weighed = candidates.map { candidate -> Weighed in
            let curves = gains(candidate, tail: tail, intro: intro, rate: rate)
            return weigh(
                candidate, curves: curves, tail: tail, intro: intro, wanted: wanted, rate: rate, stretch: stretch,
                harmony: tone, clashing: clashing
            )
        }
        // The first of equals, so the plainest plan draws are offered first and keep a tie.
        var best = 0
        for index in weighed.indices where weighed[index].score > weighed[best].score { best = index }
        if tracing {
            let lines = weighed.map {
                String(format: "%@ %.2f  %@  [%@]\n", $0.drawn.kind.rawValue, $0.score, $0.drawn.note, $0.terms)
            }
            FileHandle.standardError.write(Data(lines.joined().utf8))
        }
        let runnerUp = weighed.indices.filter { $0 != best }.map { weighed[$0] }.max { $0.score < $1.score }
        let mix = shape(
            weighed[best].drawn, curves: weighed[best].curves, tail: tail, intro: intro, rate: rate,
            score: weighed[best].score, terms: weighed[best].terms
        )
        report(mix, tail: tail, intro: intro, rate: rate, runnerUp: runnerUp, drawn: weighed.count)
        return mix
    }

    // MARK: Drawing

    private static func drawn(
        tail: Automix.Analysis, intro: Automix.Analysis, wanted: Double, shortest: Double, longest: Double,
        rate: Double, stretch: Double, drift: Double, clashing: Bool
    ) -> [Drawn] {
        var drawn = [Drawn]()
        // The music's own answer: over the outgoing item's fade-out, or under the incoming one's build.
        let plain = snapped(wanted, in: shortest...longest, tail: tail, intro: intro, stretch: stretch, drift: drift)
        drawn.append(
            Drawn(
                kind: .instrumental, length: plain.length, lean: 1, rate: stretch, rateEnd: 1, aligned: plain.aligned,
                simple: true, note: plain.note
            )
        )
        // The same handover, made sooner: where a long blend would only share the spectrum, a short one leaves each
        // item as it was recorded.
        if shortest < plain.length - 0.5 * (tail.beats?.period ?? (0.5 * rate)) {
            let short = snapped(
                shortest, in: shortest...plain.length, tail: tail, intro: intro, stretch: stretch, drift: drift
            )
            drawn.append(
                Drawn(
                    kind: .instrumental, length: short.length, lean: 1, rate: stretch, rateEnd: 1,
                    aligned: short.aligned, note: short.aligned ? "a short blend, on the beat" : "a short clean blend"
                )
            )
        }
        // The outgoing item's last phrase: it stays loud the longer, and the incoming one comes in under it.
        if lastPhrase(tail) >= vocal {
            let under = snapped(wanted, in: shortest...longest, tail: tail, intro: intro, stretch: stretch, drift: drift)
            drawn.append(
                Drawn(
                    kind: .underVocal, length: under.length, lean: 1.9, rate: stretch, rateEnd: 1,
                    aligned: under.aligned, note: "under the last phrase"
                )
            )
        }
        // The incoming item's first word, or its "oh" before its first hit: it is already there, so it is brought in
        // early rather than late, and what precedes its first beat is heard.
        if opening(intro) >= vocal || intro.word >= 0 {
            let early = snapped(wanted, in: shortest...longest, tail: tail, intro: intro, stretch: stretch, drift: drift)
            drawn.append(
                Drawn(
                    kind: .underVocal, length: early.length, lean: 0.65, rate: stretch, rateEnd: 1,
                    aligned: early.aligned, note: "the incoming's first word"
                )
            )
        }
        // A short relay, where two voices or two tempos cannot share the same seconds.
        let clashingVoices = lastPhrase(tail) >= vocal && (opening(intro) >= vocal || intro.word >= 0)
        if clashing || clashingVoices {
            let beat = tail.beats.map(\.period) ?? (0.5 * rate)
            let length = min(max(2 * beat, Automix.minRelaySeconds * rate), Automix.maxRelaySeconds * rate)
            if longest >= Automix.minRelaySeconds * rate {
                drawn.append(
                    Drawn(
                        kind: .relay, length: min(length, longest), lean: 1, rate: 1, rateEnd: 1, aligned: false,
                        note: clashingVoices ? "a relay between phrases" : "a relay, the tempos apart"
                    )
                )
            }
        }
        // The outgoing item's last chord, ringing on under a slow arrival.
        let ringing = tail.level(at: end(tail) - 1) <= tail.loud - quietDB
        let soft = intro.level(at: 0) <= intro.loud - quietDB
        if ringing, soft, longest > wanted * 1.15 {
            drawn.append(
                Drawn(
                    kind: .ambient, length: longest, lean: 2.4, rate: stretch, rateEnd: 1, aligned: false,
                    note: "the last chord ringing on"
                )
            )
        }
        return drawn
    }

    private static func end(_ analysis: Automix.Analysis) -> Double {
        Double(analysis.frames)
    }

    /// How much of the band a voice is heard in sounds over the outgoing item's last second and a half.
    private static func lastPhrase(_ tail: Automix.Analysis) -> Float {
        let end = Double(tail.frames)
        return mean(tail, over: (end - 1.5 * tail.framesPerSecond)...end) { $0.voice(at: $1) }
    }

    /// The same over the incoming item's first.
    private static func opening(_ intro: Automix.Analysis) -> Float {
        mean(intro, over: 0...(1.5 * intro.framesPerSecond)) { $0.voice(at: $1) }
    }

    private static func mean(
        _ analysis: Automix.Analysis, over range: ClosedRange<Double>, _ measure: (Automix.Analysis, Double) -> Float
    ) -> Float {
        var total: Float = 0
        var count = 0
        let step = max((range.upperBound - range.lowerBound) / 24, 1)
        var at = range.lowerBound
        while at <= range.upperBound {
            total += measure(analysis, at)
            count += 1
            at += step
        }
        return count > 0 ? total / Float(count) : 0
    }

    // MARK: Alignment

    /// The blend nearest `wanted`, within `bounds`, whose start lands the incoming item's first downbeat on one of
    /// the outgoing item's: at a section boundary first, then the nearest to what the music asked for.
    private static func snapped(
        _ wanted: Double, in bounds: ClosedRange<Double>, tail: Automix.Analysis, intro: Automix.Analysis,
        stretch: Double, drift: Double
    ) -> (length: Double, aligned: Bool, note: String) {
        let plain = (length: min(max(wanted, bounds.lowerBound), bounds.upperBound), aligned: false, note: "not aligned")
        guard let out = tail.beats, let next = intro.beats, out.period >= 2, stretch > 0 else { return plain }
        // Each item's anchor: its first downbeat where the accents agree, else its first beat.
        let anchor = intro.bars.map(\.first) ?? next.first
        let outAnchor = tail.bars.map(\.first) ?? out.first
        // The anchor is heard `anchor / stretch` frames into the blend, so a length of `base - k * period` of the
        // outgoing item lands it on one of its beats.
        let base = Double(tail.frames) - outAnchor + anchor / stretch
        var found = [(length: Double, rank: Double, seam: Bool)]()
        let centre = (base - wanted) / out.period
        for step in -3...3 {
            let length = base - (centre.rounded() + Double(step)) * out.period
            guard length >= bounds.lowerBound, length <= bounds.upperBound else { continue }
            // Without a stretch the two beats part over the blend, and past a tenth of a beat they are heard apart.
            guard stretch != 1 || drift * length <= Automix.maxDrift else { continue }
            let seam = tail.seam(at: Double(tail.frames) - length, within: 2 * out.period)
            found.append((length, 1.5 * Double(seam) - abs(length - wanted) / out.period * 0.5, seam > 0))
        }
        guard let best = found.max(by: { $0.rank < $1.rank }) else { return plain }
        return (best.length, true, best.seam ? "at a section" : "on the beat")
    }

    // MARK: Weighing

    private static func weigh(
        _ drawn: Drawn, curves: Curves, tail: Automix.Analysis, intro: Automix.Analysis, wanted: Double,
        rate: Double, stretch: Double, harmony: Double, clashing: Bool
    ) -> Weighed {
        let overlap = overlap(drawn, curves: curves, tail: tail, intro: intro, rate: rate)
        // What is left of both items' words: the average of the clash, and its worst moment, which a long blend
        // would otherwise average away.
        let clash = worstShare * overlap.worst + (1 - worstShare) * overlap.words
        let words = 1 - min(clash, 1)
        // A relay has no two drums over each other at all, so its pulse is as clear as a blend's; an unaligned blend
        // of two tempos known to clash is the one that flams. An aligned one keeps the pulse only as well as the
        // two rhythms agree, which a shared tempo does not promise.
        let pulse = drawn.kind == .relay
            ? 1.0
            : (drawn.aligned ? 0.65 + 0.35 * accentMatch(tail: tail, intro: intro) : (clashing ? 0.3 : 0.5))
        let keep = min(drawn.length / max(wanted, 1), 1)
        let energy = 1 - min(max(overlap.dip / 6, 0), 1)
        let bass = 1 - min(overlap.bass + 0.6 * overlap.middle, 1)
        let keys = 1 - (1 - harmony) * min(overlap.harmony, 1)
        let moved = abs(log(max(drawn.rate, 0.5))) / log(1 + Automix.maxStretch)
        let stretchCost = 1 - min(moved, 1) * 0.5
        var score = Weight.words * words + Weight.pulse * pulse + Weight.keep * keep + Weight.energy * energy
            + Weight.bass * bass + Weight.harmony * keys + Weight.stretch * stretchCost
        if drawn.simple { score += simplest }
        var weighed = Weighed(drawn: drawn, curves: curves)
        weighed.score = score
        weighed.terms = String(
            format: "words %.2f, worst %.2f, pulse %.2f, keep %.2f, energy %.2f, bass %.2f, keys %.2f, stretch %.2f",
            words, overlap.worst, pulse, keep, energy, bass, keys, stretchCost
        )
        return weighed
    }

    /// How the two items sit over each other through the blend, each measured at the gain it is played at: the two
    /// items' words against each other, how far the sum falls from the louder of the two, their bass and their middle
    /// together, and how much both keys are heard at once.
    private static func overlap(
        _ drawn: Drawn, curves: Curves, tail: Automix.Analysis, intro: Automix.Analysis, rate: Double
    ) -> (words: Double, worst: Double, dip: Double, bass: Double, middle: Double, harmony: Double) {
        let length = max(drawn.length, 1)
        let start = Double(tail.frames) - length
        // The incoming item is heard from its first frame, at the tempo the blend gives it.
        var source = 0.0
        var (dip, bass, middle, harmony) = (0.0, 0.0, 0.0, 0.0)
        var clashes = [Double](repeating: 0, count: steps)
        for step in 0..<steps {
            let through = (Double(step) + 0.5) / Double(steps)
            let angle = pow(through, drawn.lean) * Double.pi / 2
            let incoming = sin(angle) * Double(curve(curves.gainIn, through: through))
            let outgoing = cos(angle) * Double(curve(curves.gainOut, through: through))
            let at = start + through * length
            let other = source
            source += length / Double(steps) * tempo(drawn, through: through)
            // The words as the two items meet, before either is stepped back: what is left of them is what tells one
            // plan from another, and the curves mitigate it for all of them alike.
            clashes[step] = Double(tail.voice(at: at) * intro.voice(at: other)) * sin(angle) * cos(angle) * 2
            let out = Double(tail.level(at: at)) + 20 * log10(max(outgoing, 1e-6))
            let into = Double(intro.level(at: other)) + 20 * log10(max(incoming, 1e-6))
            let sum = 10 * log10(pow(10, out / 10) + pow(10, into / 10))
            dip += abs(sum - max(out, into))
            bass += Double(min(tail.bass * Float(outgoing * outgoing), intro.bass * Float(incoming * incoming)))
            middle += Double(tail.middle * intro.middle) * min(incoming * incoming, outgoing * outgoing)
            harmony += 2 * min(incoming * incoming, outgoing * outgoing)
        }
        let count = Double(steps)
        // The worst half second of both items' words, which a long blend must not average away.
        let seconds = length / rate
        let span = min(max(Int((0.5 * Double(steps) / max(seconds, 0.001)).rounded(.up)), 1), steps)
        var worst = 0.0
        for from in 0...(steps - span) {
            let window = clashes[from..<(from + span)].reduce(0, +) / Double(span)
            worst = max(worst, window)
        }
        return (
            clashes.reduce(0, +) / count, worst, dip / count, bass / count, middle / count, harmony / count
        )
    }

    /// How closely the two items' drums agree beat for beat, from 0 for a pattern that never lines up to 1 for the
    /// same one: a shared tempo is no shared rhythm.
    private static func accentMatch(tail: Automix.Analysis, intro: Automix.Analysis) -> Double {
        let count = min(tail.accent.count, intro.accent.count)
        guard count > 1 else { return 0 }
        var (dot, here, there) = (0.0, 0.0, 0.0)
        for index in 0..<count {
            let (x, y) = (Double(tail.accent[index]), Double(intro.accent[index]))
            dot += x * y
            here += x * x
            there += y * y
        }
        guard here > 0, there > 0 else { return 0 }
        return max(dot / (here * there).squareRoot(), 0)
    }

    /// The incoming item's tempo `through` the blend, in source frames for each frame of it.
    private static func tempo(_ drawn: Drawn, through: Double) -> Double {
        Automix.tempo(from: drawn.rate, to: drawn.rateEnd, through: through)
    }

    /// How far the two items' keys agree, from 0 for a clash to 1 for the same key, and 1 where either is only
    /// percussion or too unclear to say.
    private static func harmony(tail: Automix.Analysis, intro: Automix.Analysis) -> Double {
        let tonal = min(tail.tonal, intro.tonal)
        guard tonal >= Automix.tonalFloor else { return 1 }
        let (a, b) = (tail.chroma, intro.chroma)
        let dot = zip(a, b).reduce(0) { $0 + Double($1.0 * $1.1) }
        let norm = (a.reduce(0) { $0 + Double($1 * $1) } * b.reduce(0) { $0 + Double($1 * $1) }).squareRoot()
        guard norm > 0 else { return 1 }
        let similarity = min(dot / norm, 1)
        // A third or a fifth apart shares most of its notes; a tritone apart shares almost none.
        let agree = min(max((similarity - 0.35) / 0.45, 0), 1)
        return 1 - (1 - agree) * min(Double(tonal) / 0.6, 1)
    }

    // MARK: Curves

    /// Each side's gain through a blend, where both items carry a voice: the item that is not the focus steps back,
    /// so the one that is keeps the band it is heard in. None where no two voices meet, which is no curve at all.
    private static func gains(
        _ drawn: Drawn, tail: Automix.Analysis, intro: Automix.Analysis, rate: Double
    ) -> Curves {
        let length = drawn.length
        guard length >= 1, !tail.voice.isEmpty, !intro.voice.isEmpty else { return Curves(gainIn: [], gainOut: []) }
        let start = Double(tail.frames) - length
        var gainIn = [Float](repeating: 1, count: steps)
        var gainOut = [Float](repeating: 1, count: steps)
        var source = 0.0
        var met: Float = 0
        for step in 0..<steps {
            let through = (Double(step) + 0.5) / Double(steps)
            let at = start + through * length
            let other = source
            source += length / Double(steps) * tempo(drawn, through: through)
            let clash = min(tail.voice(at: at), intro.voice(at: other))
            met = max(met, clash)
            gainIn[step] = 1 - Automix.duck * clash * Float(1 - through)
            gainOut[step] = 1 - Automix.duck * clash * Float(through)
        }
        // Nothing to step back from where no two voices meet: the blend plays both as they are.
        guard met > 0.05 else { return Curves(gainIn: [], gainOut: []) }
        return Curves(gainIn: gainIn, gainOut: gainOut)
    }

    /// A curve's value `through` the blend.
    private static func curve(_ values: [Float], through: Double) -> Float {
        guard values.count > 1 else { return 1 }
        let position = min(max(through, 0), 1) * Double(values.count - 1)
        let index = min(Int(position), values.count - 2)
        return values[index] + (values[index + 1] - values[index]) * Float(position - Double(index))
    }

    // MARK: Shaping

    /// The trade, the curves and the effects a drawn blend is heard with.
    private static func shape(
        _ drawn: Drawn, curves: Curves, tail: Automix.Analysis, intro: Automix.Analysis, rate: Double,
        score: Double, terms: String
    ) -> Automix.Mix {
        let length = drawn.length
        // Over half a beat, ending on the incoming item's beat nearest midway, at the tempo it is heard at.
        var (tradeLength, tradeEnd) = (Automix.tradeSeconds * rate, (length + Automix.tradeSeconds * rate) / 2)
        if let beats = intro.beats {
            let heard = max(drawn.rate, 0.5)
            let period = beats.period / heard
            let first = beats.first / heard
            let k = max(((length / 2 - first) / period).rounded(), 0)
            (tradeLength, tradeEnd) = (period / 2, first + k * period)
        }
        tradeLength = min(tradeLength, length)
        // The outgoing item's top closes off over a long blend, so its exit darkens as the incoming item's top comes
        // through: far where it is only playing, gently where it is still saying something.
        let gentle = lastPhrase(tail) >= vocal
        let filter = length >= effectSeconds * rate && tail.middle >= dense ? (gentle ? 0.5 : 1) : 0
        let echo = echo(drawn, tail: tail, rate: rate)
        return Automix.Mix(
            frames: Int(length), tradeAt: Int(min(max(tradeEnd - tradeLength, 0), max(length - tradeLength, 0))),
            tradeLength: max(Int(tradeLength), 1), kind: drawn.kind, rate: drawn.rate, rateEnd: drawn.rateEnd,
            lean: drawn.lean, score: score, note: terms.isEmpty ? drawn.note : "\(drawn.note), \(terms)",
            filter: filter, echoAt: echo?.at ?? 0, echoLevel: echo?.level ?? 0, echoFrames: echo?.frames ?? 0,
            gainIn: curves.gainIn, gainOut: curves.gainOut
        )
    }

    /// Where the outgoing item's last phrase is echoed into the blend, its repeat a beat long: nil where it says
    /// nothing there, where there is no beat to time it by, or where the blend is too short to hear it.
    private static func echo(
        _ drawn: Drawn, tail: Automix.Analysis, rate: Double
    ) -> (at: Int, level: Float, frames: Int)? {
        guard drawn.length >= effectSeconds * rate, drawn.kind != .ambient, let beats = tail.beats,
              lastPhrase(tail) >= vocal
        else { return nil }
        let repeatFrames = Int(min(max(beats.period, 0.2 * rate), 1.2 * rate))
        return (at: Int(drawn.length * Automix.echoStart), level: Automix.echoLevel, frames: repeatFrames)
    }

    private static func report(
        _ mix: Automix.Mix, tail: Automix.Analysis, intro: Automix.Analysis, rate: Double, runnerUp: Weighed?,
        drawn: Int
    ) {
        let bpm = { (beats: Automix.Beats?) in
            beats.map { (60 * rate / $0.period).formatted(.number.precision(.fractionLength(1))) } ?? "no"
        }
        let sure = { (beats: Automix.Beats?) in
            beats.map { "\(Int($0.confidence * 100)) %" } ?? "-"
        }
        let stretch = mix.rate == 1 ? "as it is"
            : "stretched \((abs(mix.rate - 1) * 100).formatted(.number.precision(.fractionLength(1)))) %"
        let start = (Double(tail.frames) - Double(mix.frames)) / rate
        let runner = runnerUp.map { " over \($0.drawn.kind.rawValue) \(($0.score).formatted(.number.precision(.fractionLength(2))))" } ?? ""
        let effects = [
            mix.filter > 0 ? "top closed \(Int(mix.filter * 100)) %" : nil,
            mix.echoLevel > 0
                ? "echo \(Int((Double(mix.echoFrames) / rate * 1_000).rounded())) ms" : nil,
            mix.gainIn.contains(where: { $0 < 1 }) ? "voices stepped back" : nil,
        ].compactMap { $0 }
        Logger.audio.debug(
            """
            Automix: \(mix.kind.rawValue, privacy: .public) \
            \(Double(mix.frames) / rate, format: .fixed(precision: 1)) s from \
            \(start, format: .fixed(precision: 1)) s, \(bpm(tail.beats), privacy: .public) into \
            \(bpm(intro.beats), privacy: .public) BPM, \(stretch, privacy: .public), \
            sure \(sure(tail.beats), privacy: .public)/\(sure(intro.beats), privacy: .public), \
            \(mix.note, privacy: .public), score \(mix.score.formatted(.number.precision(.fractionLength(2))))\
            , \(drawn) drawn, a runner-up\(runner, privacy: .public)\
            \(effects.isEmpty ? "" : ", " + effects.joined(separator: ", "), privacy: .public)
            """
        )
    }
}
