import Foundation
import Testing
@testable import YTMAudio

private let rate = 48_000.0
private let tau = Float(2 * Double.pi)

/// Interleaved stereo, as the Windows tests write their signals, measured in one go.
private func analysed(_ samples: [Float]) -> Automix.Analysis {
    let frames = samples.count / 2
    let left = (0..<frames).map { samples[2 * $0] }
    let right = (0..<frames).map { samples[2 * $0 + 1] }
    var meter = Automix.Meter(rate: rate, frames: frames)
    left.withUnsafeBufferPointer { left in
        right.withUnsafeBufferPointer { right in
            if let left = left.baseAddress, let right = right.baseAddress {
                meter.add((left, right), count: frames)
            }
        }
    }
    return meter.analysis(frames: meter.frames)
}

/// Rust's `rem_euclid`: never negative, as a phase before the first beat still lands within a period.
private func euclid(_ x: Double, _ period: Double) -> Double {
    let remainder = x.truncatingRemainder(dividingBy: period)
    return remainder < 0 ? remainder + period : remainder
}

/// How far `at` lies from the nearest beat at `bpm` from `offset`, in seconds.
private func offBeat(_ at: Double, _ offset: Double, _ bpm: Double) -> Double {
    let period = 60 / bpm
    let phase = euclid(at - offset, period)
    return min(phase, period - phase)
}

/// Stereo clicks at `bpm` from `offset` seconds: a burst of full-scale samples, as a drum's attack reads.
private func clicks(_ bpm: Double, from offset: Double, for length: Double, gain: Float = 0.8) -> [Float] {
    let frames = Int(length * rate)
    let period = 60 / bpm * rate
    var samples = [Float](repeating: 0, count: frames * 2)
    var at = offset * rate
    while Int(at) < frames {
        let start = Int(at)
        for frame in start..<min(start + 240, frames) {
            samples[frame * 2] = gain
            samples[frame * 2 + 1] = gain
        }
        at += period
    }
    return samples
}

/// Steady stereo noise at `gain(t)`, `t` in seconds, each channel drawn on its own.
private func noise(_ length: Double, _ gain: (Double) -> Float) -> [Float] {
    var seed: UInt32 = 1
    return (0..<Int(length * rate) * 2).map { i in
        seed = seed &* 1_664_525 &+ 1_013_904_223
        let x = Float(seed >> 8) / Float(1 << 24) - 0.5
        return x * gain(Double(i / 2) / rate)
    }
}

/// `samples` scaled by `gain(t)`, `t` in seconds.
private func shaped(_ samples: [Float], _ gain: (Double) -> Float) -> [Float] {
    samples.enumerated().map { i, sample in sample * gain(Double(i / 2) / rate) }
}

private func mixed(_ parts: [[Float]]) -> [Float] {
    parts[0].indices.map { i in parts.reduce(Float(0)) { $0 + $1[i] } }
}

/// A sine at `hz`, in both channels, from `from` seconds on.
private func sine(_ hz: Float, _ length: Double, _ gain: Float, from: Double = 0) -> [Float] {
    (0..<Int(length * rate) * 2).map { i in
        let t = Double(i / 2) / rate - from
        guard t >= 0 else { return 0 }
        return gain * sin(tau * hz * Float(t))
    }
}

/// 40 dB down over the last 10 s of 20.
private func fadeOut(_ t: Double) -> Float {
    let exponent = -2 * Float(max(t - 10, 0) / 10)
    return pow(10, exponent)
}

/// The incoming item heard at the tempo the plan gives it, through the same stretcher the player uses.
private func throughThePlan(_ samples: [Float], _ mix: Automix.Mix) -> [Float] {
    let frames = samples.count / 2
    let left = (0..<frames).map { samples[2 * $0] }
    let right = (0..<frames).map { samples[2 * $0 + 1] }
    let stretch = Stretch(rate: rate)
    left.withUnsafeBufferPointer { left in
        right.withUnsafeBufferPointer { right in
            if let left = left.baseAddress, let right = right.baseAddress {
                stretch.push((left, right), count: frames)
            }
        }
    }
    var out = [Float]()
    var heard = 0
    while heard < mix.frames {
        let wanted = min(4_800, mix.frames - heard)
        let made = stretch.fill(wanted, rate: mix.rate(atFrame: Int64(heard)))
        guard made > 0 else { break }
        let channels = stretch.channels
        out += Array(UnsafeBufferPointer(start: channels.left, count: made))
        stretch.consume(made)
        heard += made
    }
    return out
}

/// Where the sound rises past `threshold`.
private func onsets(_ samples: [Float], above threshold: Float) -> [Int] {
    var found = [Int]()
    for index in 1..<samples.count where abs(samples[index]) >= threshold && abs(samples[index - 1]) < threshold {
        found.append(index)
    }
    return found
}

struct AutomixRenderTests {
    /// Two drummers, 120 and 124, blended through the plan and the stretcher the player uses: while both are
    /// heard, every beat of the incoming item lands on one of the outgoing item's.
    @Test func holdsThePulseThroughABlendOfTwoTempos() throws {
        let outgoing = shaped(clicks(120, from: 0.13, for: 20), fadeOut)
        let incoming = clicks(124, from: 0.11, for: 14)
        let tail = analysed(outgoing)
        let intro = analysed(incoming)
        let mix = Automix.plan(tail: tail, intro: intro, rate: rate, room: .max)
        #expect(mix.kind == .instrumental, "\(mix.kind) \(mix.note)")
        #expect(abs(mix.rate - 120.0 / 124) < 0.002, "\(mix.rate)")
        let start = tail.frames - mix.frames
        let heard = onsets(throughThePlan(incoming, mix), above: 0.3)
        #expect(heard.count > 8, "\(heard.count) beats heard")
        // Through the hold, where the outgoing item's drums are still within 5 dB of the incoming one's.
        let until = start + Int(0.6 * Double(mix.frames))
        var worst = 0.0
        var counted = 0
        var detail = [String]()
        for at in heard where start + at < until {
            let seconds = Double(start + at) / rate
            let off = offBeat(seconds, 0.13, 120)
            worst = max(worst, off)
            counted += 1
            detail.append(String(format: "%.4f/%.0fms", seconds, off * 1000))
        }
        #expect(counted > 6, "\(counted) beats over the hold")
        #expect(
            worst < 0.020,
            "\(worst * 1000) ms off; rate \(mix.rate), \(Double(mix.frames) / rate) s: \(detail.joined(separator: " "))"
        )
    }

    /// The incoming item's own first sound, before its first beat, is kept and the beat still lands on one of the
    /// outgoing item's.
    @Test func keepsTheIncomingItemsPickupBeforeItsFirstBeat() throws {
        // Its "oh" from its first frame, its first kick 420 ms in.
        let incoming = mixed([sine(600, 14, 0.25), clicks(120, from: 0.42, for: 14)])
        let outgoing = shaped(clicks(120, from: 0.13, for: 20), fadeOut)
        let tail = analysed(outgoing)
        let intro = analysed(incoming)
        let mix = Automix.plan(tail: tail, intro: intro, rate: rate, room: .max)
        let start = tail.frames - mix.frames
        let heard = throughThePlan(incoming, mix)
        // Its held note is heard from the blend's first frame, not after the beat.
        let opening = heard.prefix(Int(0.3 * rate))
        #expect(opening.contains { abs($0) > 0.02 }, "the pickup is there")
        let beats = onsets(heard, above: 0.3)
        let first = try #require(beats.first)
        #expect(offBeat(Double(start + first) / rate, 0.13, 120) < 0.020, "\(Double(start + first) / rate) s")
    }

    /// Two tempos no stretch can bring together, over a blend long enough to hear them apart: a short relay, which
    /// leaves no two drums over each other at all.
    @Test func relaysRatherThanBlendBeatsThatWouldDriftApart() {
        let tail = analysed(clicks(120, from: 0.21, for: 20))
        let intro = analysed(clicks(128, from: 0.37, for: 12))
        let mix = Automix.plan(tail: tail, intro: intro, rate: rate, room: .max)
        #expect(mix.kind == .relay, "\(mix.kind) \(mix.note)")
        #expect(mix.rate == 1, "no stretch where the tempos are that far apart")
        #expect(mix.frames <= Int(Automix.maxRelaySeconds * rate), "\(mix.frames / Int(rate)) s")
    }

    /// An item that sings to its last second keeps the front of the blend, and the next one comes in under it.
    @Test func keepsTheOutgoingItemsLastPhraseClear() {
        let outgoing = shaped(mixed([sine(700, 20, 0.3), clicks(120, from: 0.13, for: 20)]), fadeOut)
        let incoming = mixed([sine(900, 14, 0.25), clicks(120, from: 0.11, for: 14)])
        let mix = Automix.plan(tail: analysed(outgoing), intro: analysed(incoming), rate: rate, room: .max)
        #expect(mix.kind == .underVocal, "\(mix.kind) \(mix.note)")
        #expect(mix.lean > 1.2, "the outgoing item held up longer, \(mix.lean)")
    }

    /// A hard end into a loud start, with nothing to protect: the blend the music asks for, as it always was.
    @Test func blendsHardEndsOverTheShortestBlend() {
        let mix = Automix.plan(
            tail: analysed(noise(20) { _ in 1 }), intro: analysed(noise(12) { _ in 1 }), rate: rate, room: .max
        )
        #expect(mix.frames == Int(Automix.minSeconds * rate))
        #expect(mix.kind == .instrumental)
        #expect(abs(mix.rate - 1) < 1e-9, "no tempo to move")
    }

    /// The bass is handed over once, whatever the plan: never both under each other.
    @Test func tradesTheBassRatherThanSummingIt() {
        let sine = { (phase: Float) in
            (0..<48_000).map { i -> Float in
                let angle: Float = tau * 50 * Float(i) / 48_000 + phase
                return sin(angle)
            }
        }
        let length = 48_000
        let trade = Automix.Trade(Automix.Mix(frames: length, tradeAt: length / 2, tradeLength: 4_800), rate: rate)
        var peak: Float = 0
        for (i, (new, old)) in zip(sine(0.3), sine(0)).enumerated() {
            let angle: Float = Float(i) / Float(length) * (tau / 4)
            let incoming = trade.incoming((new, new), at: Int64(i)).0 * sin(angle)
            let outgoing = trade.outgoing((old, old), at: Int64(i)).0 * cos(angle)
            peak = max(peak, abs(incoming + outgoing))
        }
        #expect(peak < 1.05, "peaked at \(peak)")
    }

    /// A vocal blend is shaped as it was weighed: both items' voices step back where they meet, the outgoing item's
    /// top closes off as it leaves, and its last phrase is echoed into the blend a beat long.
    @Test func shapesAVocalBlendWithItsCurvesAndEffects() throws {
        let outgoing = shaped(mixed([sine(700, 20, 0.3), clicks(120, from: 0.13, for: 20)]), fadeOut)
        let incoming = mixed([sine(900, 14, 0.25), clicks(120, from: 0.11, for: 14)])
        let tail = analysed(outgoing)
        let mix = Automix.plan(tail: tail, intro: analysed(incoming), rate: rate, room: .max)
        #expect(mix.frames >= Int(Automix.maxSeconds * rate) / 2, "long enough to shape: \(mix.frames / Int(rate)) s")
        #expect(!mix.gainIn.isEmpty && !mix.gainOut.isEmpty, "both voices met")
        let lowest = min(mix.gainIn.min() ?? 1, mix.gainOut.min() ?? 1)
        #expect(lowest >= 1 - Automix.duck - 0.001, "stepped back no further than \(Int(Automix.duck * 100)) %")
        #expect(lowest < 0.95, "stepped back at all: \(lowest)")
        #expect(mix.filter > 0, "the outgoing item's top closes off")
        let beat = try #require(tail.beats?.period)
        #expect(mix.echoLevel > 0, "its last phrase rings on")
        #expect(abs(Double(mix.echoFrames) - beat) < 2, "a repeat a beat long: \(mix.echoFrames) of \(beat)")
        #expect(mix.echoAt > 0 && mix.echoAt < mix.frames, "late in the blend")
    }

    /// The outgoing item's top falls through the blend, so its exit darkens while the incoming item's top comes
    /// through: what the plan's filter does to the sound it is given.
    @Test func closesTheOutgoingItemsTopAsItLeaves() {
        let length = 48_000
        let trade = Automix.Trade(Automix.Mix(frames: length, tradeAt: 0, tradeLength: 1, filter: 1), rate: rate)
        let top = (0..<length).map { Float(sin(tau * 6_000 * Float($0) / Float(rate))) }
        var heard = [Float]()
        for (i, sample) in top.enumerated() {
            heard.append(trade.outgoing((sample, sample), at: Int64(i)).0)
        }
        func level(_ range: Range<Int>) -> Float {
            let window = heard[range]
            return (window.reduce(0) { $0 + $1 * $1 } / Float(window.count)).squareRoot()
        }
        let open = level(2_400..<7_200)
        let closed = level(43_200..<48_000)
        #expect(open > 0.5, "open at the start: \(open)")
        #expect(closed < open / 8, "closed by the end: \(closed) of \(open)")
    }

    /// The echo repeats what the outgoing item said, a step at a time, each repeat darker and quieter than the last.
    @Test func echoesTheLastPhraseTheBeatAfter() {
        let length = 96_000
        let beat = 4_800
        let trade = Automix.Trade(
            Automix.Mix(frames: length, tradeAt: 0, tradeLength: 1, echoAt: 0, echoLevel: 0.5, echoFrames: beat),
            rate: rate
        )
        var heard = [Float](repeating: 0, count: length)
        for frame in 0..<length {
            let dry: Float = frame == 0 ? 1 : 0
            heard[frame] = trade.echoed((dry, dry), at: Int64(frame)).0
        }
        #expect(heard[0] == 1, "the item itself, unchanged")
        #expect(heard[beat - 1] == 0, "nothing before the repeat")
        #expect(heard[beat] > 0.4, "its first repeat: \(heard[beat])")
        #expect(heard[2 * beat] > 0.02 && heard[2 * beat] < heard[beat], "the next, darker: \(heard[2 * beat])")
        #expect(heard[3 * beat] < heard[2 * beat], "each darker than the last")
    }
}

struct AutomixAnalysisTests {
    /// A kick on the first beat and hats on the others: the bar is four beats, its downbeat where the kick is.
    @Test func hearsTheBarFromTheAccents() throws {
        var samples = clicks(120, from: 0.13, for: 20, gain: 0.25)
        let frames = samples.count / 2
        let period = 60 / 120 * rate
        var beat = 0
        var at = 0.13 * rate
        while Int(at) < frames {
            if beat.isMultiple(of: 4) {
                // A kick under the first of every four.
                for frame in 0..<12_000 where Int(at) + frame < frames {
                    let since = Float(frame) / Float(rate)
                    let thump = 0.9 * exp(-since / 0.05) * sin(tau * 55 * since)
                    samples[(Int(at) + frame) * 2] += thump
                    samples[(Int(at) + frame) * 2 + 1] += thump
                }
            }
            beat += 1
            at += period
        }
        let analysis = analysed(samples)
        let bars = try #require(analysis.bars, "no bar heard")
        #expect(bars.beats == 4, "\(bars.beats) beats a bar")
        #expect(bars.confidence > 0.3, "\(bars.confidence)")
        // On the kick, which is the first of every four beats.
        #expect(bars.offDownbeat(0.13 * rate) < 0.02 * rate, "\(bars.offDownbeat(0.13 * rate) / rate) s off")
    }

    /// Every beat the same: no bar to hear, and none claimed.
    @Test func leavesAnEvenClickTrackWithoutABar() {
        #expect(analysed(clicks(120, from: 0.13, for: 20)).bars == nil)
        #expect(analysed(noise(20) { _ in 1 }).bars == nil)
    }

    /// Where the music changes from a drum and a bass to a shimmer alone, there is a section boundary.
    @Test func hearsWhereTheMusicChanges() throws {
        let drums = mixed([clicks(124, from: 0.13, for: 20), sine(55, 20, 0.4)])
        let shimmer = mixed([sine(880, 20, 0.3), sine(1_320, 20, 0.2)])
        let samples = mixed([shaped(drums) { $0 < 10 ? 1 : 0 }, shaped(shimmer) { $0 < 10 ? 0 : 1 }])
        let analysis = analysed(samples)
        #expect(analysis.beats != nil, "the pulse is found either side")
        let seams = analysis.seams
        #expect(seams.contains { abs($0 - 10 * rate) < 0.35 * rate }, "\(seams.map { $0 / rate })")
    }

    /// The bass's pitch classes: a note is a key, and noise is not.
    @Test func readsTheKeyFromTheBass() throws {
        let a = analysed(sine(55, 12, 0.5))
        #expect(a.tonal > 0.5, "tonal \(a.tonal)")
        // A as a pitch class, C first.
        #expect((a.chroma.firstIndex(of: a.chroma.max() ?? 0) ?? 0) == 9, "\(a.chroma)")
        let b = analysed(sine(58.27, 12, 0.5))
        #expect((b.chroma.firstIndex(of: b.chroma.max() ?? 0) ?? 0) == 10, "\(b.chroma)")
        #expect(analysed(noise(12) { _ in 1 }).tonal < 0.3, "noise has no key")
    }

    /// The middle of the sound is followed apart from its top: an item singing in it reads as one, a drum loop and
    /// noise do not.
    @Test func hearsTheBandAVoiceIsIn() {
        let singing = analysed(mixed([sine(800, 12, 0.4), sine(1_600, 12, 0.2)]))
        #expect(singing.voice(at: 6 * rate) > 0.5, "\(singing.voice(at: 6 * rate))")
        #expect(analysed(clicks(120, from: 0.13, for: 12)).voice(at: 6 * rate) < 0.2)
        #expect(analysed(noise(12) { _ in 1 }).voice(at: 6 * rate) < 0.2)
    }

    /// The pattern the drums play, apart from the tempo they play it at: a kick on the first of every four beats and
    /// hats on the others read as four positions, the first the strongest.
    @Test func hearsThePatternTheDrumsPlay() throws {
        var samples = clicks(120, from: 0.13, for: 20, gain: 0.25)
        let frames = samples.count / 2
        let period = 60 / 120 * rate
        var beat = 0
        var at = 0.13 * rate
        while Int(at) < frames {
            if beat.isMultiple(of: 4) {
                for frame in 0..<12_000 where Int(at) + frame < frames {
                    let since = Float(frame) / Float(rate)
                    let thump = 0.9 * exp(-since / 0.05) * sin(tau * 55 * since)
                    samples[(Int(at) + frame) * 2] += thump
                    samples[(Int(at) + frame) * 2 + 1] += thump
                }
            }
            beat += 1
            at += period
        }
        let accent = analysed(samples).accent
        #expect(accent.count == 4, "\(accent)")
        let kick = try #require(accent.first)
        #expect(accent.allSatisfy { $0 <= kick + 0.001 }, "the kick is the strongest: \(accent)")
        #expect(accent[1] < kick * 0.6, "and the hats under it: \(accent)")    }

    /// A voice entering before the first hit is heard where it begins; a drum loop alone has no word at all.
    @Test func hearsTheWordBeforeTheFirstHit() throws {
        // Its "oh" from its first frame, its first kick 420 ms in.
        let sung = mixed([sine(800, 12, 0.6), clicks(120, from: 0.42, for: 12)])
        let word = analysed(sung).word
        #expect(word >= 0, "a word is heard")
        #expect(word < 0.3 * rate, "from where it begins: \(word / rate) s")
        #expect(analysed(clicks(120, from: 0.13, for: 12)).word < 0, "a drum loop says nothing")
    }

    /// A taken tempo is trusted more than a stray one: clicks carry their own confidence, and the grid they sit on.
    @Test func knowsHowSureItsPulseIs() throws {
        let beats = try #require(analysed(clicks(120, from: 0.13, for: 20)).beats)
        #expect(beats.confidence > 0.5, "\(beats.confidence)")
        #expect(beats.steadiness > 0.5, "\(beats.steadiness)")
    }
}
