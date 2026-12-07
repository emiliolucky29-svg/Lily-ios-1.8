import Accelerate
import Foundation
import os

/// Plans a blend over where the outgoing item winds down or the incoming one builds, on the beat where their
/// tempos agree (tempo is never stretched), and trades their bass partway so only one plays.
enum Automix {
    /// The outgoing item's end analysed: room for the longest blend and the music before it, which sets its loud
    /// level, fits its phrase and reads the pattern its drums play.
    static let tailSeconds = 26.0
    /// The end fetched early, so a song still streaming is analysed as one on disk is: past what the analysis window
    /// needs, with room for a slow link.
    static let prefetchTailSeconds = 45.0
    /// The incoming item's start analysed, for its build, its beats and where its first word is.
    static let introSeconds = maxSeconds
    static let minSeconds = 3.0
    static let maxSeconds = 12.0
    /// The furthest the incoming item's tempo is moved to hold the outgoing one's, as a share. Past 6 % a voice
    /// moves far enough to be heard as a different take, and a skin as a different drum.
    static let maxStretch = 0.06
    /// A relay's bounds: long enough not to click, short enough that two voices are never over each other for long.
    static let minRelaySeconds = 0.6
    static let maxRelaySeconds = 2.2
    /// 2.5 ms steps, so two items' beats, each placed to a step, line up within 5 ms, short of a flam.
    private static let hopsPerSecond = 400
    /// Loudness is judged over half a second, so a lone hit or gap isn't.
    private static let smoothHops = hopsPerSecond / 2
    /// An onset is the last 10 ms rising over the loudest 10 ms of the 80 ms before, so a kick stands out of the
    /// bass held under it, while a held note's ripple never tops its last peak.
    private static let recentHops = hopsPerSecond / 100
    private static let beforeHops = hopsPerSecond * 8 / 100
    /// The least rise that counts, in bels (3 dB), below which noise wavers.
    private static let minRise: Float = 0.3
    /// The most a rise counts for, in bels, so music entering out of a quiet stretch doesn't outweigh every beat.
    private static let maxRise: Float = 1
    /// How far under its loudest an intro is still building, in dB: half the amplitude.
    private static let quietDB: Float = 6
    /// The least a fade-out falls a second, in dB; a level that holds is the music, however soft.
    private static let fadeDBPerSecond: Float = 1
    /// How long a level must hold to count as held, so a slow fade's wavering doesn't.
    private static let heldSeconds = 5
    /// How much quieter than a later second a second may be within a fade, in dB; any more is the music's own bars.
    private static let swellDB: Float = 3
    /// How far under the loud level a held level is a noise floor a fade ends in, as tape hiss, in dB.
    private static let hissDB: Float = 30
    /// How far under the loud level a fade-out ends, at least, in dB; an item ending above it stops.
    private static let fadedDB: Float = 20
    /// The tempos searched, and the likeliest, which settles half or double time.
    private static let minBPM = 70.0
    private static let maxBPM = 180.0
    private static let likelyBPM = 120.0
    /// The onsets' correlation one beat apart needed to count as a beat, from 0 for noise to 1 for a metronome.
    private static let minPulse = 0.3
    /// Onsets are spread this many hops either side for the tempo, so hits drawn out or a little off still line up.
    private static let spreadHops = 4
    /// How far either side of the autocorrelation's peak the period is sought, as spread hits put it off the lag.
    private static let searchHops = 3
    /// How far either side of the whole-hop lag's anchor each finer period's anchor is sought.
    private static let anchorHops = 8
    /// The stretches, in seconds, each of which must keep to the grid found.
    private static let stretchSeconds = 4.0
    /// How far either side of a beat its onsets are its own, in hops.
    private static let centreHops = 6.0
    /// How far a stretch's beats may fall from the grid on average, in hops, before the period or tempo is off.
    private static let steadyHops = 4.0
    /// How many times more of a stretch's onset must lie near its beats than an even spread would leave there.
    private static let minClarity = 5.5
    /// The share of the onset the stretches keeping to the grid must carry.
    private static let keptShare = 2.0 / 3.0
    /// The fewest beats that must sound for a grid to count.
    private static let minBeats = 6
    /// The furthest the two items' beats may drift apart over a blend, in beats.
    static let maxDrift = 0.1
    /// Where the bass splits from the rest.
    private static let bassHz = 160.0
    /// The bass trade's length with no beat to time it.
    static let tradeSeconds = 0.5
    /// How far a side is stepped back where both items carry a voice, so neither masks the other: about 3 dB.
    static let duck: Float = 0.36
    /// Where the outgoing item's top is closed off by a blend, and where it stands open.
    static let sweepEndHz = 900.0
    private static let sweepOpenHz = 16_000.0
    /// The outgoing item's echo: how strong, how far into a blend it starts, how much it feeds back, and how dark
    /// each repeat is left.
    static let echoLevel: Float = 0.34
    static let echoStart = 0.72
    static let echoFeedback: Float = 0.34
    static let echoDampHz = 2_800.0
    /// The lead a voice has to carry before it counts as a word, and how long it is held.
    private static let wordCeiling: Float = 0.55
    private static let wordHoldSeconds = 0.15
    /// Where the middle a voice is heard in starts, and where it ends: over the bass, under the consonants' hiss.
    private static let voiceLowHz = 250.0
    private static let voiceHighHz = 3_500.0
    /// The middle's share of the energy at which it counts: none of it, then all of what masks a voice.
    private static let voiceFloor: Float = 0.45
    private static let voiceCeiling: Float = 0.8
    /// The notes the pitch classes are read from: two octaves of the bass, MIDI 28 to 52, where a key clash is
    /// loudest and a semitone still tells from its neighbour over half a second.
    private static let chromaNotes = (28...52).map { 440 * pow(2, Double($0 - 69) / 12) }
    /// The window a pitch class is read over, in seconds, and how far its Goertzel bank is decimated.
    private static let chromaSeconds = 0.5
    private static let chromaDecimation = 8
    /// The share of a bass profile that counts as a key rather than noise.
    static let tonalFloor: Float = 0.3
    /// The bars looked for, and the fewest beats that can show one.
    private static let barLengths = [4, 3, 2, 6, 8]
    private static let minBarBeats = 8
    /// How unevenly a bar's accents must fall for it to count, from an even spread.
    private static let minBarAccent = 0.25
    /// How much better a bar must suit than one that divides it before its downbeat is sure.
    private static let barAmbiguity = 0.15
    private static let barFloor: Float = 0.35
    /// The beats either side a pattern change is measured over.
    private static let seamSpan = 4
    /// How far a beat's summary must move, in each feature's own unit, to be a section boundary.
    private static let seamDistance: Float = 0.5
    /// -100 dB, which keeps the log of silence finite.
    private static let floor: Float = 1e-10

    /// A steady beat, in frames: between beats, and to the first.
    struct Beats {
        let period: Double
        let first: Double
        /// How clearly the onsets agree a beat apart, from 0 for noise to 1 for a metronome.
        var confidence: Float = 1
        /// How evenly those onsets sit on the grid themselves, from 0 for one that wanders to 1 for one that stays.
        /// A taken tempo is steadier than a drummer, so this is what a long blend is safe to be drawn from.
        var steadiness: Float = 1
    }

    /// The bar the accents agree on: the beats a bar it most looks like, the frame its first downbeat is on, and
    /// how sure. Nil where the accents fall evenly, which is no bar at all.
    struct Bars {
        let beats: Int
        /// Frames a bar.
        let period: Double
        /// The frame of the downbeat from which the bars count.
        let first: Double
        let confidence: Float

        /// How far `frame` lies from the nearest downbeat, in frames.
        func offDownbeat(_ frame: Double) -> Double {
            let phase = (frame - first).truncatingRemainder(dividingBy: period)
            let within = phase < 0 ? phase + period : phase
            return min(within, period - within)
        }
    }

    /// What a blend is planned on, from one item's frames.
    struct Analysis {
        let frames: Int
        let hop: Int
        /// Smoothed loudness at each hop, in dB.
        let level: [Float]
        let beats: Beats?
        /// At each hop, the share of the sound in the middle of the spectrum: the band a voice is heard in, and
        /// what masks one. Not a singer detector, which no measure this cheap is, but the band a blend keeps clear.
        let voice: [Float]
        /// The share of the energy under `bassHz`.
        let bass: Float
        /// Pitch classes read from the bass, C first, scaled to 1 at the strongest.
        let chroma: [Float]
        /// How far `chroma` stands out of an even spread: 0 for noise, 1 for one note alone.
        let tonal: Float
        /// The bar the accents agree on, where they do.
        let bars: Bars?
        /// Frames where the pattern of the music changes, as a section boundary does.
        let seams: [Double]
        /// The middle's and the top's share of what sounds over the bass, over the whole analysis: how dense the
        /// item is where a blend has to share the spectrum, and where it can afford not to.
        var middle: Float = 0
        var top: Float = 0
        /// The onset at each beat of a bar, scaled to 1 at the strongest: the pattern the drums play, which two
        /// items may share a tempo and not share.
        var accent: [Float] = []
        /// The frame the band a voice is heard in first carries for `wordHoldSeconds`, or -1 where it never does: a
        /// word, an "oh", where an intro has one before its first hit.
        var word: Double = -1

        /// The 90th percentile of the level: the item at its loud, not a peak.
        var loud: Float {
            level.isEmpty ? 0 : level.sorted()[level.count * 9 / 10]
        }

        /// Frames the item fades out over: from an end `fadedDB` under its loud level back to where its level last
        /// held, or last swelled; 0 for an ending that stops or holds a softer level to the end.
        var outro: Double {
            let second = hopsPerSecond
            // Each second's peak, the last first.
            let peaks = stride(from: level.count, through: second, by: -second).map { end in
                level[(end - second)..<end].reduce(-Float.greatestFiniteMagnitude, max)
            }
            guard peaks.count >= heldSeconds, let end = level.last else { return 0 }
            let loud = loud
            guard end <= loud - fadedDB else { return 0 }
            let floor = loud - hissDB
            func held(_ from: Int) -> Bool {
                let window = peaks[from..<(from + heldSeconds)]
                let (low, high) = window.reduce((Float.greatestFiniteMagnitude, -Float.greatestFiniteMagnitude)) {
                    (min($0.0, $1), max($0.1, $1))
                }
                return high >= floor && high - low <= Float(heldSeconds - 1) * fadeDBPerSecond
            }
            var seconds = (0...(peaks.count - heldSeconds)).first(where: held) ?? peaks.count - 1
            // A fade falls on to its end, so it starts after any second quieter than a later one by `swellDB`.
            var loudest = -Float.greatestFiniteMagnitude
            for (j, peak) in peaks.prefix(seconds).enumerated() {
                if peak < loudest - swellDB {
                    seconds = j
                    break
                }
                loudest = max(loudest, peak)
            }
            while seconds > 0, peaks[seconds] - peaks[0] < Float(seconds) * fadeDBPerSecond {
                seconds -= 1
            }
            return Double(seconds * second * hop)
        }

        /// Frames before the item first sounds near its loudest.
        var build: Double {
            let quiet = level.reduce(-Float.greatestFiniteMagnitude, max) - quietDB
            return level.firstIndex { $0 >= quiet }.map { Double($0 * hop) } ?? Double(frames)
        }

        /// How much of the middle sounds at `frame`, 0 to 1, and 0 past the analysis.
        func voice(at frame: Double) -> Float {
            let index = Int(frame / Double(hop))
            return index >= 0 && index < voice.count ? voice[index] : 0
        }

        /// Frames a second: the hop, and the four hundred there are of them.
        var framesPerSecond: Double { Double(hop * hopsPerSecond) }

        /// The level at `frame`, in dB, and the last there is past the analysis.
        func level(at frame: Double) -> Float {
            guard !level.isEmpty else { return -Float.greatestFiniteMagnitude }
            let index = min(max(Int(frame / Double(hop)), 0), level.count - 1)
            return level[index]
        }

        /// How near `frame` a section boundary lies within `within` frames: 1 on one, 0 away from them all.
        func seam(at frame: Double, within: Double) -> Float {
            guard let near = seams.map({ abs($0 - frame) }).min() else { return 0 }
            return Float(max(1 - near / max(within, 1), 0))
        }
    }

    /// Measures each hop's energy as frames are decoded, so no samples are kept.
    struct Meter {
        let rate: Double
        let hop: Int
        private(set) var frames = 0
        private var bands: Bands
        /// Running sums of each hop's energy, whole, bass, middle and top, so a stretch's mean is two lookups; in
        /// Double so a quiet stretch after a loud one keeps its precision.
        private var all: [Double] = [0]
        private var low: [Double] = [0]
        private var mid: [Double] = [0]
        private var high: [Double] = [0]
        private var sums: (all: Float, low: Float, mid: Float, high: Float) = (0, 0, 0, 0)
        private var inHop = 0
        private var chroma: Chroma

        init(rate: Double, frames capacity: Int) {
            self.rate = rate
            hop = max(Int(rate) / hopsPerSecond, 1)
            bands = Bands(rate: rate)
            chroma = Chroma(rate: rate)
            all.reserveCapacity(capacity / hop + 1)
            low.reserveCapacity(capacity / hop + 1)
            mid.reserveCapacity(capacity / hop + 1)
            high.reserveCapacity(capacity / hop + 1)
        }

        mutating func add(_ channels: Crossfade.Channels, count: Int) {
            var (bands, sums, inHop, chroma) = (self.bands, self.sums, self.inHop, self.chroma)
            for frame in 0..<count {
                let x = (channels.left[frame] + channels.right[frame]) / 2
                let band = bands.run(x)
                chroma.add(band.low)
                sums.all += x * x
                sums.low += band.low * band.low
                sums.mid += band.mid * band.mid
                sums.high += band.high * band.high
                inHop += 1
                if inHop == hop {
                    all.append(all[all.count - 1] + Double(sums.all / Float(hop)))
                    low.append(low[low.count - 1] + Double(sums.low / Float(hop)))
                    mid.append(mid[mid.count - 1] + Double(sums.mid / Float(hop)))
                    high.append(high[high.count - 1] + Double(sums.high / Float(hop)))
                    (sums, inHop) = ((0, 0, 0, 0), 0)
                }
            }
            (self.bands, self.sums, self.inHop, self.chroma) = (bands, sums, inHop, chroma)
            frames += count
        }

        func analysis(frames: Int) -> Analysis {
            let frames = min(frames, self.frames)
            let hops = min(frames / hop, all.count - 1)
            var chroma = self.chroma
            chroma.fold()
            let all = Array(all.prefix(hops + 1))
            let low = Array(low.prefix(hops + 1))
            let mid = Array(mid.prefix(hops + 1))
            let high = Array(high.prefix(hops + 1))
            let perSecond = rate / Double(hop)
            // The bass's rises for kicks, the whole's for the rest, taken where they step up, as a capped rise
            // stays flat while its hit is recent.
            var last: Float = 0
            var onsets = [Float](repeating: 0, count: max(hops, 0))
            for i in 0..<hops {
                let rise = Automix.rise(all, i) + Automix.rise(low, i)
                onsets[i] = max(rise - last, 0)
                last = rise
            }
            let level = smooth(all)
            let shares = Automix.shares(mid: mid, high: high, hops: hops)
            let voice = Automix.voice(from: shares, over: hopsPerSecond)
            let grid = beats(onsets, hopsPerSecond: perSecond)
            let bass = smooth(low)
            let bars = grid.flatMap {
                Automix.bars(period: $0.period, first: $0.first, bass: bass, framesPerBeat: Double(hop))
            }
            return Analysis(
                frames: frames, hop: hop, level: level,
                beats: grid.map {
                    Beats(
                        period: $0.period * Double(hop), first: $0.first * Double(hop),
                        confidence: $0.confidence, steadiness: $0.steadiness
                    )
                },
                voice: voice,
                bass: Automix.share(low, all, hops: hops),
                chroma: chroma.profile, tonal: chroma.tonal,
                bars: bars,
                seams: grid.map {
                    Automix.seams(
                        period: $0.period, first: $0.first, level: level, bass: bass,
                        voice: voice, onsets: onsets, framesPerBeat: Double(hop)
                    )
                } ?? [],
                middle: Automix.share(mid, all, hops: hops), top: Automix.share(high, all, hops: hops),
                accent: grid.map {
                    Automix.accent(bass, period: $0.period, first: $0.first, beats: bars?.beats ?? 4)
                } ?? [],
                word: Automix.word(Automix.tapered(shares, over: hopsPerSecond / 20), hop: hop)
            )
        }
    }

    /// The three parts a blend is weighed in: the bass, the middle a voice is heard in, and the top.
    private struct Bands {
        private var low: Lows
        private let middleCut: Float
        private let middleState: Float
        private let topCut: Float
        /// A high-pass's last output and its last input.
        private var middle: (Float, Float) = (0, 0)
        private var middleLow: Float = 0
        private var topLow: Float = 0

        init(rate: Double) {
            low = Lows(rate: rate)
            middleCut = Float(1 / (1 + 2 * Double.pi * voiceLowHz / rate))
            middleState = Float(2 * Double.pi * voiceHighHz / rate / (1 + 2 * Double.pi * voiceHighHz / rate))
            topCut = Float(2 * Double.pi * voiceHighHz / rate / (1 + 2 * Double.pi * voiceHighHz / rate))
        }

        /// A pole each way: a corner, not a brick wall, which is all a share of the sound needs.
        mutating func run(_ x: Float) -> (low: Float, mid: Float, high: Float) {
            let bass = low.run(x)
            let passed = middleCut * (middle.0 + x - middle.1)
            middle = (passed, x)
            middleLow += middleState * (passed - middleLow)
            topLow += topCut * (x - topLow)
            if abs(middleLow) < 1e-20 { (middleLow, middle.0, middle.1) = (0, 0, 0) }
            if abs(topLow) < 1e-20 { topLow = 0 }
            return (bass, middleLow, x - topLow)
        }
    }

    /// The bass's pitch classes, folded from a Goertzel bank as the frames come: a key clash is loudest down there,
    /// and half a second of window tells a semitone from its neighbour at 55 Hz.
    private struct Chroma {
        private let coefficients: [Float]
        private let window: Int
        private var first: [Float]
        private var second: [Float]
        private var subsampled = 0
        private var counted = 0
        private var folded = [Float](repeating: 0, count: 12)

        init(rate: Double) {
            let step = rate / Double(chromaDecimation)
            coefficients = chromaNotes.map { Float(2 * cos(2 * Double.pi * $0 / step)) }
            window = max(Int(chromaSeconds * step), 1)
            first = [Float](repeating: 0, count: chromaNotes.count)
            second = [Float](repeating: 0, count: chromaNotes.count)
        }

        mutating func add(_ x: Float) {
            subsampled += 1
            guard subsampled == chromaDecimation else { return }
            subsampled = 0
            for note in 0..<coefficients.count {
                let state = x + coefficients[note] * first[note] - second[note]
                second[note] = first[note]
                first[note] = state
            }
            counted += 1
            guard counted >= window else { return }
            fold()
        }

        /// Closed on what it has heard, however long that was.
        mutating func fold() {
            guard counted > 0 else { return }
            for note in 0..<coefficients.count {
                let (a, b, c) = (first[note], second[note], coefficients[note])
                // A Goertzel's magnitude from its last two states.
                let power = a * a + b * b - c * a * b
                guard power.isFinite, power > 0 else { continue }
                folded[(note + 28) % 12] += power
            }
            first = [Float](repeating: 0, count: coefficients.count)
            second = [Float](repeating: 0, count: coefficients.count)
            counted = 0
        }

        /// The profile, scaled to 1 at its strongest.
        var profile: [Float] {
            let peak = folded.max() ?? 0
            guard peak > 0 else { return [Float](repeating: 0, count: 12) }
            return folded.map { $0 / peak }
        }

        var tonal: Float {
            let peak = folded.max() ?? 0
            guard peak > 0 else { return 0 }
            let mean = folded.reduce(0, +) / 12 / peak
            return Float(min(max(1 - Double(mean), 0), 1))
        }
    }

    /// The middle's share of what sounds over the bass at each hop: 0 where it is under `voiceFloor`, 1 over
    /// `voiceCeiling`. A voice and its consonants sit there, where a percussion loop's energy is mostly above it.
    private static func shares(mid: [Double], high: [Double], hops: Int) -> [Float] {
        guard hops > 0 else { return [] }
        return (0..<hops).map { share(mid, high, $0) }
    }

    /// The shares smoothed, so a blend is weighed on where a voice is, not on one consonant.
    private static func voice(from shares: [Float], over perSecond: Int) -> [Float] {
        guard !shares.isEmpty else { return [] }
        return tapered(tapered(shares, over: perSecond / 5), over: perSecond / 4).map { share in
            min(max((share - voiceFloor) / (voiceCeiling - voiceFloor), 0), 1)
        }
    }

    /// One hop's share of `part` in the two above the bass, in energy.
    private static func share(_ part: [Double], _ rest: [Double], _ i: Int) -> Float {
        guard i + 1 < rest.count, i + 1 < part.count else { return 0 }
        let whole = mean(part, i, i + 1) + mean(rest, i, i + 1) + Double(floor)
        return Float(mean(part, i, i + 1) / whole)
    }

    /// The share of the window's energy under `bassHz`.
    private static func share(_ low: [Double], _ all: [Double], hops: Int) -> Float {
        guard hops > 0 else { return 0 }
        let bass = mean(low, 0, hops)
        let whole = mean(all, 0, hops) + Double(floor)
        return Float(min(bass / whole, 1))
    }

    /// `values` averaged over `over` hops either side, tapering, so a single hit doesn't carry.
    private static func tapered(_ values: [Float], over hops: Int) -> [Float] {
        guard hops > 0, !values.isEmpty else { return values }
        let n = values.count
        return (0..<n).map { i in
            var (sum, weight) = (Float(0), Float(0))
            for j in max(i - hops, 0)...min(i + hops, n - 1) {
                let taper = Float(hops + 1 - abs(i - j))
                sum += values[j] * taper
                weight += taper
            }
            return weight > 0 ? sum / weight : 0
        }
    }

    /// The bar the accents agree on: beats a bar, the frame of its first downbeat, and how sure. Nil where the
    /// accents fall evenly, which is no bar at all. An accent is the bass's level on the beat over the quietest
    /// beat there, in dB: a kick's thump, not the rise a cap flattens.
    private static func bars(period: Double, first: Double, bass: [Float], framesPerBeat: Double) -> Bars? {
        guard period > 1, bass.count > 1 else { return nil }
        let count = Int(((Double(bass.count - 1) - first) / period).rounded(.down)) + 1
        // A second either side is left out: the level is smoothed in from nothing there, which would make a beat
        // of its own look weak enough to be a downbeat.
        let margin = Double(hopsPerSecond)
        let beats = (0..<count).compactMap { k -> (frame: Double, level: Float)? in
            let centre = first + Double(k) * period
            guard centre >= margin, centre <= Double(bass.count) - margin else { return nil }
            let from = max(Int((centre - centreHops).rounded(.up)), 0)
            let to = min(Int((centre + centreHops).rounded(.down)), bass.count - 1)
            guard from <= to else { return nil }
            return (centre, (from...to).reduce(-Float.greatestFiniteMagnitude) { max($0, bass[$1]) })
        }
        guard beats.count >= minBarBeats else { return nil }
        let quietest = beats.map(\.level).sorted()[beats.count / 5]
        let accents = beats.map { max(Double($0.level - quietest), 0) }
        let total = accents.reduce(0, +)
        guard total > 0 else { return nil }
        var best: (beats: Int, score: Double, at: Int)?
        for bar in barLengths where bar * 2 <= beats.count {
            let scored = barScore(beats: bar, accents: accents, total: total)
            if best.map({ scored.score > $0.score }) ?? true { best = (bar, scored.score, scored.at) }
        }
        guard let best, best.score >= minBarAccent else { return nil }
        var sure = Float(min((best.score - minBarAccent) / (1 - minBarAccent), 1))
        // A bar of four whose first and third beats are as strong is no clearer than a bar of two, so where its
        // downbeats are is less sure.
        for smaller in barLengths where smaller < best.beats && best.beats.isMultiple(of: smaller) {
            let scored = barScore(beats: smaller, accents: accents, total: total)
            let margin = (best.score - scored.score) / max(best.score, 0.001)
            sure = min(sure, Float(max(min(margin / barAmbiguity, 1), Double(barFloor))))
        }
        return Bars(
            beats: best.beats, period: Double(best.beats) * period * framesPerBeat,
            first: beats[best.at].frame * framesPerBeat, confidence: sure
        )
    }

    /// How unevenly a bar's accents fall, from 0 for an even spread to 1 for every one on the same beat.
    private static func barScore(beats: Int, accents: [Double], total: Double) -> (score: Double, at: Int) {
        var sums = [Double](repeating: 0, count: beats)
        for (k, accent) in accents.enumerated() { sums[k % beats] += accent }
        let top = sums.max() ?? 0
        let score = (top * Double(beats) - total) / (total * Double(beats - 1))
        return (score, sums.firstIndex(of: top) ?? 0)
    }

    /// Frames where the music's pattern changes: each beat's summary against the beats a bar either side of it. A
    /// level that comes and goes is no boundary; a pattern that stays changed is.
    private static func seams(
        period: Double, first: Double, level: [Float], bass: [Float], voice: [Float], onsets: [Float], framesPerBeat: Double
    ) -> [Double] {
        guard period > 1, level.count > 2 * seamSpan else { return [] }
        let count = Int(((Double(level.count - 1) - first) / period).rounded(.down)) + 1
        guard count >= 2 * seamSpan + 1 else { return [] }
        // Each beat's own summary, in each feature's own unit.
        var summaries = [[Float]]()
        for k in 0..<count {
            let centre = first + Double(k) * period
            let from = max(Int((centre - period / 2).rounded()), 0)
            let to = min(Int((centre + period / 2).rounded()), level.count - 1)
            guard from < to else { summaries.append([0, 0, 0, 0]); continue }
            var sum: [Float] = [0, 0, 0, 0]
            for i in from..<to {
                sum[0] += level[i]
                sum[1] += bass[i]
                sum[2] += voice[i]
                sum[3] += onsets[i]
            }
            let span = Float(to - from)
            summaries.append(sum.map { $0 / span })
        }
        // Each feature scaled so a change of its own size counts the same.
        let hits = summaries.map { $0[3] }
        let typicalHits = max(hits.reduce(0, +) / Float(max(hits.count, 1)), 0.001)
        let scales: [Float] = [fadeDBPerSecond * 10, fadeDBPerSecond * 10, 0.5, typicalHits]
        var found = [Double]()
        var distance = [Float](repeating: 0, count: count)
        for k in seamSpan..<(count - seamSpan) {
            var moved: Float = 0
            for feature in 0..<4 {
                var (before, after) = (Float(0), Float(0))
                for j in (k - seamSpan)..<k { before += summaries[j][feature] }
                for j in k..<(k + seamSpan) { after += summaries[j][feature] }
                moved += abs(after - before) / Float(seamSpan) / max(scales[feature], 0.001)
            }
            distance[k] = moved / 4
        }
        for k in seamSpan..<(count - seamSpan) where distance[k] >= seamDistance {
            // A boundary is where the change is at its sharpest, not across a stretch of it.
            let around = max(distance[k - 1], distance[k + 1])
            guard distance[k] >= around else { continue }
            found.append((first + Double(k) * period) * framesPerBeat)
        }
        return found
    }

    /// The bass at each beat of a bar, scaled to 1 at the strongest: the pattern the drums play. Two items may share
    /// a tempo and play different ones, which a blend that lays them over each other makes plain.
    private static func accent(_ bass: [Float], period: Double, first: Double, beats: Int) -> [Float] {
        guard period > 1, beats > 1, bass.count > 2 else { return [] }
        let count = Int(((Double(bass.count - 1) - first) / period).rounded(.down)) + 1
        // Two bars at least, as one bar's pattern is a coincidence.
        guard count >= 2 * beats else { return [] }
        var levels = [Float]()
        for k in 0..<count {
            let centre = first + Double(k) * period
            let from = max(Int((centre - centreHops).rounded(.up)), 0)
            let to = min(Int((centre + centreHops).rounded(.down)), bass.count - 1)
            guard from <= to else { continue }
            levels.append((from...to).reduce(-Float.greatestFiniteMagnitude) { max($0, bass[$1]) })
        }
        guard levels.count >= 2 * beats else { return [] }
        // The quietest fifth of the beats is what a beat without a drum under it sounds like.
        let floor = levels.sorted()[levels.count / 5]
        var sums = [Double](repeating: 0, count: beats)
        for (k, level) in levels.enumerated() {
            sums[k % beats] += Double(max(level - floor, 0))
        }
        let peak = sums.max() ?? 0
        guard peak > 0 else { return [] }
        return sums.map { Float($0 / peak) }
    }

    /// The frame the presence of the band a voice is heard in first holds, or -1 where it never does: where an
    /// intro's first word, or its "oh", begins.
    private static func word(_ presence: [Float], hop: Int) -> Double {
        let hold = max(Int(wordHoldSeconds * Double(hopsPerSecond)), 1)
        guard presence.count > hold else { return -1 }
        for i in 0...(presence.count - hold) where presence[i] >= wordCeiling {
            let mean = presence[i..<(i + hold)].reduce(0, +) / Float(hold)
            if mean >= wordCeiling { return Double(i * hop) }
        }
        return -1
    }

    /// Two one-pole low-passes in series: the bass's loudness, for kicks.
    private struct Lows {
        let coefficient: Float
        var a: Float = 0
        var b: Float = 0

        init(rate: Double) {
            // `Float.pi` rounds down, so the turn is taken from Double, as Rust rounds its f32 TAU to nearest.
            coefficient = 1 - exp(-Float(2 * Double.pi) * Float(bassHz) / Float(rate))
        }

        mutating func run(_ x: Float) -> Float {
            a += coefficient * (x - a)
            b += coefficient * (a - b)
            if abs(b) < 1e-20 { (a, b) = (0, 0) }
            return b
        }
    }

    private static func mean(_ sums: [Double], _ from: Int, _ to: Int) -> Double {
        (sums[to] - sums[from]) / Double(to - from)
    }

    private static func bels(_ energy: Double) -> Float {
        log10(max(Float(energy), floor))
    }

    /// How far hop `i` and those just before rise over the loudest stretch as long before them, past `minRise` and
    /// up to `maxRise`; none this early in.
    private static func rise(_ sums: [Double], _ i: Int) -> Float {
        let before = i + 1 - recentHops - beforeHops
        guard before >= 0 else { return 0 }
        let recent = before + beforeHops
        var loudest = 0.0
        for from in before...(recent - recentHops) {
            loudest = max(loudest, mean(sums, from, from + recentHops))
        }
        let rise = bels(mean(sums, recent, i + 1)) - bels(loudest)
        return max(min(rise, maxRise) - minRise, 0)
    }

    /// Each hop's energy averaged over `smoothHops` around it, in dB.
    private static func smooth(_ sums: [Double]) -> [Float] {
        let hops = sums.count - 1
        return (0..<hops).map { i in
            10 * bels(mean(sums, max(i - smoothHops / 2, 0), min(i + smoothHops / 2, hops)))
        }
    }

    /// The beat in `onsets`, in hops: the likeliest tempo's lag, the comb grid near it gathering the most onset,
    /// then fitted through its beats' onsets. Nil unless the pulse is regular and every stretch keeps to the grid.
    private static func beats(
        _ onsets: [Float], hopsPerSecond: Double
    ) -> (period: Double, first: Double, confidence: Float, steadiness: Float)? {
        let n = onsets.count
        let minLag = Int((60 * hopsPerSecond / maxBPM).rounded(.down))
        let maxLag = Int((60 * hopsPerSecond / minBPM).rounded(.up))
        // Four of the slowest beats at least; and every period searched positive, so `comb` ends.
        guard minLag > searchHops, n >= 4 * maxLag else { return nil }
        let blurred = spread(onsets)
        let average = blurred.reduce(0.0) { $0 + Double($1) } / Double(n)
        let d = blurred.map { Double($0) - average }
        let power = vDSP.sumOfSquares(d)
        guard power > 0 else { return nil }
        var found: (lag: Int, pulse: Double, score: Double)?
        for lag in minLag...maxLag {
            // Scaled for the shrinking overlap, so long lags aren't penalised.
            let pulse = vDSP.dot(d[..<(n - lag)], d[lag...]) / power * Double(n) / Double(n - lag)
            let octaves = log2(60 * hopsPerSecond / Double(lag) / likelyBPM)
            let score = pulse * exp(-0.5 * octaves * octaves)
            // The last of equals, as Windows takes.
            if found.map({ score >= $0.score }) ?? true { found = (lag, pulse, score) }
        }
        guard let (lag, pulse, _) = found, pulse >= minPulse else { return nil }
        // A whole-hop lag drifts off the beat over the window, so the period is sought to a fiftieth of a hop.
        // Anchored mid-window, the best anchor barely moves with the period, so it is sought only near the lag's.
        let (mid, half) = (n / 2, lag / 2)
        guard let (_, rough) = best(blurred, periods: [Double(lag)], anchors: (mid - half)...(mid + half)) else { return nil }
        let periods = (-50 * searchHops...50 * searchHops).map { Double(lag) + Double($0) / 50 }
        guard let (period, anchor) = best(blurred, periods: periods, anchors: (rough - anchorHops)...(rough + anchorHops))
        else { return nil }
        // The blur that lets the comb find the beat also flattens it over small errors, so the grid is then fitted
        // through where each beat's onsets centre.
        var grid = (period: period, anchor: Double(anchor))
        for _ in 0..<2 {
            guard let fitted = fit(centres(onsets, grid)) else { return nil }
            grid = fitted
        }
        // A few hits alone space out a tempo of their own.
        let teeth = centres(onsets, grid)
        let typical = teeth.reduce(0) { $0 + $1.mass } / Double(teeth.count)
        guard teeth.count(where: { $0.mass >= typical / 2 }) >= minBeats else { return nil }
        // A period a little off, or a tempo that wanders, fits the whole window but leaves some stretch off the grid.
        // A stretch with little onset is skipped; one on the off-beats, as in a breakdown, passes while such
        // stretches carry at most `1 - keptShare` of the onset.
        let offBeats = centres(onsets, (grid.period, grid.anchor + grid.period / 2))
        let stretches = max(Int((Double(n) / (stretchSeconds * hopsPerSecond)).rounded()), 1)
        let share = onsets.reduce(0.0) { $0 + Double($1) } / Double(2 * stretches)
        var (kept, lost) = (0.0, 0.0)
        for stretch in 0..<stretches {
            let hops = stretch * n / stretches..<(stretch + 1) * n / stretches
            let mass = onsets[hops].reduce(0.0) { $0 + Double($1) }
            func keeps(_ teeth: [Tooth], _ anchor: Double) -> Bool {
                var (near, off) = (0.0, 0.0)
                for tooth in teeth where hops.contains(Int(tooth.at)) {
                    near += tooth.mass
                    off += tooth.mass * (tooth.at - (anchor + tooth.k * grid.period))
                }
                return near / mass * grid.period / (2 * centreHops + 1) >= minClarity && abs(off / near) <= steadyHops
            }
            if mass < share {
                continue
            } else if keeps(teeth, grid.anchor) {
                kept += mass
            } else if keeps(offBeats, grid.anchor + grid.period / 2) {
                lost += mass
            } else {
                return nil
            }
        }
        guard kept >= keptShare * (kept + lost) else { return nil }
        let first = grid.anchor.truncatingRemainder(dividingBy: grid.period)
        // How steadily the onsets sit on the grid found, as a drummer who drags is a drummer a long blend follows
        // worse; and how much of the pulse the grid carries, so a taken tempo is trusted more than a stray one.
        var (distance, mass) = (0.0, 0.0)
        for tooth in teeth {
            distance += tooth.mass * abs(tooth.at - (grid.anchor + tooth.k * grid.period))
            mass += tooth.mass
        }
        let deviation = mass > 0 ? distance / mass : Double(centreHops)
        let steadiness = Float(min(max(1 - deviation / (2 * centreHops), 0), 1))
        let clear = Float(min(max((pulse - minPulse) / (1 - minPulse), 0), 1))
        let carried = Float(kept / max(kept + lost, 0.001))
        return (
            period: grid.period, first: first < 0 ? first + grid.period : first,
            confidence: clear * (0.5 + 0.5 * carried), steadiness: steadiness
        )
    }

    /// The period and anchor whose grid gathers the most onset, the last of equals.
    private static func best(_ onsets: [Float], periods: [Double], anchors: ClosedRange<Int>) -> (Double, Int)? {
        var found: (score: Float, period: Double, anchor: Int)?
        for period in periods {
            for anchor in anchors {
                let score = comb(onsets, period, anchor)
                if found.map({ score >= $0.score }) ?? true { found = (score, period, anchor) }
            }
        }
        return found.map { ($0.period, $0.anchor) }
    }

    /// The onset gathered by a grid of beats `period` apart through `anchor`.
    private static func comb(_ onsets: [Float], _ period: Double, _ anchor: Int) -> Float {
        let anchor = Double(anchor)
        var k = (-anchor / period).rounded(.up)
        var sum: Float = 0
        while true {
            let at = (anchor + k * period).rounded()
            guard at < Double(onsets.count) else { return sum }
            if at >= 0 { sum += onsets[Int(at)] }
            k += 1
        }
    }

    /// A grid's beat: its number from the anchor, where its onset within `centreHops` centres, and how much.
    private struct Tooth {
        let k: Double
        let at: Double
        let mass: Double
    }

    /// The beats of a grid that have onset near them.
    private static func centres(_ onsets: [Float], _ grid: (period: Double, anchor: Double)) -> [Tooth] {
        let last = Double(onsets.count - 1)
        let (from, to) = ((-grid.anchor / grid.period).rounded(.up), ((last - grid.anchor) / grid.period).rounded(.down))
        // At most a beat a hop, which also keeps `Int(_:)` from trapping on a degenerate grid.
        guard from <= to, to - from <= last else { return [] }
        return (Int(from)...Int(to)).compactMap { k in
            let beat = grid.anchor + Double(k) * grid.period
            let first = max(Int((beat - centreHops).rounded(.up)), 0)
            let final = min(Int((beat + centreHops).rounded(.down)), onsets.count - 1)
            guard first <= final else { return nil }
            var (mass, moment) = (0.0, 0.0)
            for hop in first...final {
                mass += Double(onsets[hop])
                moment += Double(onsets[hop]) * Double(hop)
            }
            return mass > 0 ? Tooth(k: Double(k), at: moment / mass, mass: mass) : nil
        }
    }

    /// The grid through `teeth` by least squares, each weighted by its onset, should two beats or more have onset.
    private static func fit(_ teeth: [Tooth]) -> (period: Double, anchor: Double)? {
        var (w, x, y) = (0.0, 0.0, 0.0)
        for tooth in teeth {
            w += tooth.mass
            x += tooth.mass * tooth.k
            y += tooth.mass * tooth.at
        }
        (x, y) = (x / w, y / w)
        var (cov, variance) = (0.0, 0.0)
        for tooth in teeth {
            cov += tooth.mass * (tooth.k - x) * (tooth.at - y)
            variance += tooth.mass * (tooth.k - x) * (tooth.k - x)
        }
        let period = cov / variance
        return variance > 0 && period > 0 ? (period, y - period * x) : nil
    }

    /// Each onset spread over `spreadHops` either side, tapering.
    private static func spread(_ onsets: [Float]) -> [Float] {
        let n = onsets.count
        return (0..<n).map { i in
            var sum: Float = 0
            for j in max(i - spreadHops, 0)..<min(i + spreadHops + 1, n) {
                sum += onsets[j] * Float(spreadHops + 1 - abs(i - j))
            }
            return sum
        }
    }

    /// How a blend is shaped.
    enum Kind: String, CaseIterable, Sendable {
        /// The outgoing item winds down under the incoming one's build, both drums together.
        case instrumental
        /// The incoming item's intro comes in under the outgoing item's last phrase, which stays clear.
        case underVocal
        /// A short relay between phrases: for two voices, or tempos too far apart to hold.
        case relay
        /// The outgoing item's last chord rings on under a slow arrival of the incoming one.
        case ambient
    }

    /// A planned blend over the tail's last `frames`: the bass traded over `tradeLength` frames from `tradeAt`, the
    /// incoming item's tempo moved to the outgoing one's at `rate` and back to its own by `rateEnd`.
    struct Mix {
        let kind: Kind
        let frames: Int
        let tradeAt: Int
        let tradeLength: Int
        /// Source frames the incoming item gives for each frame of the blend, at its start and at its end: its tempo
        /// matched to the outgoing one's, held while both drums are heard, then its own again.
        let rate: Double
        let rateEnd: Double
        /// How the equal-power curves lean: 1 even, above 1 keeping the outgoing item loud the longer.
        let lean: Double
        /// 0 to 1, against the other plans that were possible; 0 alone.
        let score: Double
        /// What it was chosen over, for the log.
        let note: String
        /// How far the outgoing item's top is closed off by the end of the blend: 0 open, 1 down to `sweepEndHz`.
        let filter: Double
        /// Where the outgoing item's echo begins, in blend frames, how strong it is, and its repeat, in frames.
        let echoAt: Int
        let echoLevel: Float
        let echoFrames: Int
        /// Each side's gain through the blend, a step at a time: where both items carry a voice, the one that is
        /// not the focus steps back, so neither masks the other.
        let gainIn: [Float]
        let gainOut: [Float]

        init(
            frames: Int, tradeAt: Int, tradeLength: Int, kind: Kind = .instrumental,
            rate: Double = 1, rateEnd: Double = 1, lean: Double = 1, score: Double = 0, note: String = "",
            filter: Double = 0, echoAt: Int = 0, echoLevel: Float = 0, echoFrames: Int = 0,
            gainIn: [Float] = [], gainOut: [Float] = []
        ) {
            self.kind = kind
            self.frames = frames
            self.tradeAt = tradeAt
            self.tradeLength = tradeLength
            self.rate = rate
            self.rateEnd = rateEnd
            self.lean = lean
            self.score = score
            self.note = note
            self.filter = filter
            self.echoAt = echoAt
            self.echoLevel = echoLevel
            self.echoFrames = echoFrames
            self.gainIn = gainIn
            self.gainOut = gainOut
        }

        /// Where in the blend the tempo starts coming back to the incoming item's own: the outgoing one is well
        /// under by then, so its drums drifting is masked.
        static let hold = 0.6

        /// The incoming item's tempo `frame` frames into the blend.
        func rate(atFrame frame: Int64) -> Double {
            Automix.tempo(from: rate, to: rateEnd, through: Double(frame) / Double(max(frames, 1)))
        }
    }

    /// The incoming item's tempo `through` a blend, from `rate` to `rateEnd`: held while both drums are heard, then
    /// eased back to its own, so nothing jumps when the outgoing item leaves.
    static func tempo(from rate: Double, to rateEnd: Double, through: Double) -> Double {
        guard rate != 1 || rateEnd != 1 else { return 1 }
        let reached = min(max(through, 0), 1)
        guard reached > Mix.hold else { return rate }
        let eased = (reached - Mix.hold) / (1 - Mix.hold)
        return rate + (rateEnd - rate) * eased * eased * (3 - 2 * eased)
    }

    /// Chooses the blend: a set of plans drawn for the pair, the one that keeps the pulse and both items' words
    /// clearest. See `AutomixPlan`.
    static func plan(tail: Analysis, intro: Analysis, rate: Double, room: Int) -> Mix {
        AutomixPlan.choose(tail: tail, intro: intro, rate: rate, room: room)
    }

    /// Blends over a tail that couldn't be analysed, its file still streaming, from `end`: over the incoming item's
    /// build or the shortest blend, whichever is longer. Its beats aren't aligned, as neither item's are known.
    static func plan(end: Int64, intro: Analysis, rate: Double, room: Int) -> Mix {
        let tail = Analysis(
            frames: Int(max(end, 0)), hop: 1, level: [], beats: nil, voice: [], bass: 0, chroma: [], tonal: 0,
            bars: nil, seams: []
        )
        return plan(tail: tail, intro: intro, rate: rate, room: room)
    }

    /// `period` halved or doubled to within `to`'s range, as an item in double time still lands on every other beat.
    static func fold(_ period: Double, to: Double) -> Double {
        var period = period
        while period > to * 1.5 { period /= 2 }
        while period < to * 0.75 { period *= 2 }
        return period
    }

    /// Cuts the bass: two Butterworth high-passes (RBJ's cookbook) in series, 24 dB an octave, so a kick an octave
    /// down is 24 dB under. In Double, as so low a corner is unsteady in Float.
    private struct Cut {
        private let b0: Double
        private let a1: Double
        private let a2: Double
        /// Each stage's transposed direct form II memory.
        private var first = (0.0, 0.0)
        private var second = (0.0, 0.0)

        init(rate: Double) {
            let angle = 2 * .pi * bassHz / rate
            let alpha = sin(angle) * 0.5.squareRoot()
            let a0 = 1 + alpha
            b0 = (1 + cos(angle)) / 2 / a0
            a1 = -2 * cos(angle) / a0
            a2 = (1 - alpha) / a0
        }

        mutating func run(_ input: Float) -> Float {
            // A high-pass's b1 is -2 b0 and its b2 is b0.
            let (b0, a1, a2) = (b0, a1, a2)
            func stage(_ x: Double, _ z: inout (Double, Double)) -> Double {
                let y = b0 * x + z.0
                z = (-2 * b0 * x - a1 * y + z.1, b0 * x - a2 * y)
                return y
            }
            let output = stage(stage(Double(input), &first), &second)
            // On the memory, as a high-pass's output nears 0 under a steady input while its memory doesn't.
            if max(abs(first.0), abs(first.1), abs(second.0), abs(second.1)) < 1e-20 {
                (first, second) = ((0, 0), (0, 0))
            }
            return Float(output)
        }
    }

    /// What a blend does to the sound as it passes: the bass trade, the outgoing item's top closing off, each side
    /// stepped back where both carry a voice, and the outgoing item's echo. A class, so its filters and its ring
    /// carry on from one buffer to the next.
    final class Trade {
        private let at: Int64
        private let length: Int64
        private var cuts: (incoming: (Cut, Cut), outgoing: (Cut, Cut))
        /// The blend the gains are read over, which a plan made late may shorten.
        private let frames: Int64
        private let gainIn: [Float]
        private let gainOut: [Float]
        /// How far the outgoing item's top closes off, and the low-pass that does it.
        private let filter: Double
        private var sweep = Sweep()
        private var turned: Int64 = .min
        private let rate: Double
        private let echo: Echo?

        init(_ mix: Mix, rate: Double) {
            at = Int64(mix.tradeAt)
            length = Int64(mix.tradeLength)
            frames = Int64(max(mix.frames, 1))
            gainIn = mix.gainIn
            gainOut = mix.gainOut
            filter = mix.filter
            self.rate = rate
            let cut = Cut(rate: rate)
            cuts = ((cut, cut), (cut, cut))
            echo = mix.echoLevel > 0 && mix.echoFrames > 0
                ? Echo(
                    delay: mix.echoFrames, level: mix.echoLevel, from: Int64(mix.echoAt), until: frames, rate: rate
                )
                : nil
        }

        /// The bass's share passed to the incoming item, eased so it neither clicks nor lingers.
        private func progress(at frame: Int64) -> Float {
            let s = min(Float(max(frame - at, 0)) / Float(length), 1)
            return s * s * (3 - 2 * s)
        }

        func incoming(_ sample: (Float, Float), at frame: Int64) -> (Float, Float) {
            var sample = sample
            // Once traded, the cut is never heard again.
            if frame < at + length {
                let share = progress(at: frame)
                let cut = (cuts.incoming.0.run(sample.0), cuts.incoming.1.run(sample.1))
                sample = (cut.0 + (sample.0 - cut.0) * share, cut.1 + (sample.1 - cut.1) * share)
            }
            let gain = Self.gain(gainIn, at: frame, of: frames)
            return gain == 1 ? sample : (sample.0 * gain, sample.1 * gain)
        }

        func outgoing(_ sample: (Float, Float), at frame: Int64) -> (Float, Float) {
            let share = progress(at: frame)
            let cut = (cuts.outgoing.0.run(sample.0), cuts.outgoing.1.run(sample.1))
            var sample = (sample.0 + (cut.0 - sample.0) * share, sample.1 + (cut.1 - sample.1) * share)
            if filter > 0 {
                // A corner a sample cannot hear steps by is a corner it needn't be turned at.
                if turned == .min || frame - turned >= 32 {
                    sweep.turn(to: corner(at: frame), rate: rate)
                    turned = frame
                }
                sample = sweep.run(sample)
            }
            let gain = Self.gain(gainOut, at: frame, of: frames)
            return gain == 1 ? sample : (sample.0 * gain, sample.1 * gain)
        }

        /// The outgoing item's echo, on what of it is heard: its last phrase rings into the blend rather than
        /// stopping where its file does.
        func echoed(_ heard: (Float, Float), at frame: Int64) -> (Float, Float) {
            guard let echo else { return heard }
            return echo.run(heard, at: frame)
        }

        /// Where the outgoing item's top stands `frame` frames in, from open to `sweepEndHz`, eased so it falls by
        /// ear and not by a rule.
        private func corner(at frame: Int64) -> Double {
            let through = min(max(Double(frame) / Double(frames), 0), 1)
            let eased = through * through * (3 - 2 * through)
            return Automix.sweepOpenHz * pow(Automix.sweepEndHz / Automix.sweepOpenHz, eased * filter)
        }

        /// A curve's gain `frame` frames into a blend of `frames`, 1 where it has none.
        private static func gain(_ curve: [Float], at frame: Int64, of frames: Int64) -> Float {
            guard curve.count > 1, frames > 1 else { return 1 }
            let position = min(max(Double(frame) / Double(frames), 0), 1) * Double(curve.count - 1)
            let index = min(Int(position), curve.count - 2)
            let step = Float(position - Double(index))
            return curve[index] + (curve[index + 1] - curve[index]) * step
        }
    }

    /// A low-pass whose corner falls through a blend, so the outgoing item leaves darkened and the incoming item's
    /// top comes through clean. Two poles on each channel, their state carried from one buffer to the next.
    private struct Sweep {
        private var coefficient: Float = 1
        private var left: (Float, Float) = (0, 0)
        private var right: (Float, Float) = (0, 0)

        mutating func turn(to hz: Double, rate: Double) {
            coefficient = 1 - exp(-Float(2 * Double.pi) * Float(hz) / Float(rate))
        }

        mutating func run(_ sample: (Float, Float)) -> (Float, Float) {
            let c = coefficient
            left.0 += c * (sample.0 - left.0)
            left.1 += c * (left.0 - left.1)
            right.0 += c * (sample.1 - right.0)
            right.1 += c * (right.0 - right.1)
            if abs(left.1) < 1e-20 { left = (0, 0) }
            if abs(right.1) < 1e-20 { right = (0, 0) }
            return (left.1, right.1)
        }
    }

    /// The outgoing item's echo: a repeat a beat long, darker each time, on what of it is still heard. Its ring is
    /// indexed by the blend's frame, so a buffer of any size, or one made twice, reads and writes the same places.
    private final class Echo {
        private let delay: Int
        private let level: Float
        private let from: Int64
        private let until: Int64
        private let fade: Int64
        private let feedback = Automix.echoFeedback
        private let damp: Float
        private let capacity: Int
        private let left: UnsafeMutablePointer<Float>
        private let right: UnsafeMutablePointer<Float>
        private var damped: (Float, Float) = (0, 0)

        init(delay: Int, level: Float, from: Int64, until: Int64, rate: Double) {
            self.delay = max(delay, 1)
            self.level = level
            self.from = from
            self.until = max(until, from + 1)
            fade = Int64(max(0.06 * rate, 1))
            damp = min(Float(2 * Double.pi * Automix.echoDampHz / rate), 1)
            capacity = self.delay + 1
            left = .allocate(capacity: capacity)
            right = .allocate(capacity: capacity)
            left.initialize(repeating: 0, count: capacity)
            right.initialize(repeating: 0, count: capacity)
        }

        deinit {
            left.deallocate()
            right.deallocate()
        }

        func run(_ heard: (Float, Float), at frame: Int64) -> (Float, Float) {
            guard frame >= from else { return heard }
            let write = Int(frame % Int64(capacity))
            // Never before the ring's first write, which the guard above keeps it from.
            let read = (Int(frame) - delay % capacity + capacity) % capacity
            let delayed = (left[read], right[read])
            // What goes round is darkened, as a repeat off a wall is, so it never rings brighter than the phrase.
            damped.0 += damp * (delayed.0 - damped.0)
            damped.1 += damp * (delayed.1 - damped.1)
            left[write] = heard.0 + damped.0 * feedback
            right[write] = heard.1 + damped.1 * feedback
            let wet = strength(at: frame)
            return (heard.0 + delayed.0 * wet, heard.1 + delayed.1 * wet)
        }

        /// How much of the echo is heard `frame` frames in: it comes up over a repeat, and is gone before the blend
        /// ends, so it never stops with a click.
        private func strength(at frame: Int64) -> Float {
            let rise = Float(frame - from) / Float(delay)
            let fall = Float(max(until - frame, 0)) / Float(fade)
            return level * min(max(min(rise, fall), 0), 1)
        }
    }
}
