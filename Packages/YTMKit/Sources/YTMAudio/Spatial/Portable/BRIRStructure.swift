import Foundation

/// Splits a measured response into its direct arrival, its early reflections and its late field with complementary
/// smooth windows, and combines them under one gain per part. `H = gD·HD + gE·HE + gL·HL` is prepared once as a single
/// filter per source and ear, so the renderer still runs one convolution per source and ear.
enum BRIRStructure {
    /// One common onset for the whole set, from both ears of the front pair: no ear is aligned on its own, so the
    /// measured interaural time differences are kept. Not the first non-zero sample, and not a per-ear threshold: a 1 ms
    /// envelope and a −25 dB crossing, walked back from the loudest frame.
    static func onset(pairs: [[Float]], taps: Int, rate: Double) -> Int {
        let frame = max(8, Int((rate * 0.001).rounded()))
        let frames = max(taps / frame, 1)
        var energy = [Double](repeating: 0, count: frames)
        for pair in pairs.prefix(2) {
            for index in 0..<frames {
                var sum = 0.0
                for offset in 0..<frame {
                    let tap = index * frame + offset
                    guard tap < taps else { break }
                    let left = Double(pair[tap])
                    let right = Double(pair[taps + tap])
                    sum += left * left + right * right
                }
                energy[index] += sum
            }
        }
        guard let peak = energy.max(), peak > 0 else { return 0 }
        guard let loudest = energy.firstIndex(of: peak) else { return 0 }
        let threshold = peak * pow(10, -25.0 / 10)
        var first = loudest
        while first > 0, energy[first - 1] >= threshold { first -= 1 }
        return max(0, (first - 1) * frame)
    }

    /// `wD + wE + wL = 1` at every tap, so the three parts restore the payload exactly. The direct arrival lasts 2 ms
    /// with 0.5 ms edges, the early reflections until 80 ms with a 10 ms fall, and the late field is what remains.
    static func windows(taps: Int, onset: Int, rate: Double) -> (direct: [Float], early: [Float], late: [Float]) {
        let directEnd = onset + Int((rate * 0.002).rounded())
        let rise = max(1, Int((rate * 0.0005).rounded()))
        let fall = rise
        let earlyEnd = onset + Int((rate * 0.080).rounded())
        let earlyFall = max(1, Int((rate * 0.010).rounded()))
        func smooth(_ value: Double) -> Double {
            value <= 0 ? 0 : value >= 1 ? 1 : 0.5 - 0.5 * cos(.pi * value)
        }
        var direct = [Float](repeating: 0, count: taps)
        var early = [Float](repeating: 0, count: taps)
        var late = [Float](repeating: 0, count: taps)
        for tap in 0..<taps {
            let riseAmount = smooth(Double(tap - onset) / Double(rise))
            let fallAmount = 1 - smooth(Double(tap - (directEnd - fall)) / Double(fall))
            let directAmount = max(0, min(riseAmount, fallAmount))
            let earlyAmount = (1 - directAmount)
                * (1 - smooth(Double(tap - (earlyEnd - earlyFall)) / Double(earlyFall)))
            direct[tap] = Float(directAmount)
            early[tap] = Float(max(0, earlyAmount))
            late[tap] = Float(max(0, 1 - directAmount - max(0, earlyAmount)))
        }
        return (direct, early, late)
    }

    /// One smooth tail, measured from the set's own onset: 1 until `seconds` minus a 20 ms fade, a raised-cosine down
    /// to 0 at `seconds`, and 0 after it. A late onset is not counted against the duration. Nil seconds keeps every tap.
    static func tail(taps: Int, onset: Int, rate: Double, seconds: Double?) -> [Float] {
        var tail = [Float](repeating: 1, count: taps)
        guard let seconds, seconds > 0 else { return tail }
        let length = min(taps, onset + Int((seconds * rate).rounded()))
        let fade = max(1, min(Int((rate * 0.020).rounded()), max((length - onset) / 5, 1)))
        for tap in 0..<taps {
            if tap >= length {
                tail[tap] = 0
            } else if tap > length - fade {
                let amount = Double(tap - (length - fade)) / Double(fade)
                tail[tap] = Float(0.5 + 0.5 * cos(.pi * amount))
            }
        }
        return tail
    }

    /// The combined filters for `configuration`: `[source][ear * taps + tap]`, the same layout as the payload. With
    /// unit gains and the full tail this is the payload itself, which the tests verify tap by tap.
    static func combine(pairs: [[Float]], taps: Int, gains: (direct: Float, early: Float, late: Float),
                        lateSeconds: Double?, rate: Double) -> [[Float]] {
        guard pairs.allSatisfy({ $0.count == taps * 2 }) else { return pairs }
        let onset = onset(pairs: pairs, taps: taps, rate: rate)
        let parts = windows(taps: taps, onset: onset, rate: rate)
        let tail = tail(taps: taps, onset: onset, rate: rate, seconds: lateSeconds)
        var combined: [[Float]] = []
        combined.reserveCapacity(pairs.count)
        for pair in pairs {
            var out = [Float](repeating: 0, count: taps * 2)
            for ear in 0..<2 {
                for tap in 0..<taps {
                    let direct = parts.direct[tap]
                    let early = parts.early[tap]
                    let late = parts.late[tap] * tail[tap]
                    let weight = gains.direct * direct + gains.early * early + gains.late * late
                    out[ear * taps + tap] = pair[ear * taps + tap] * weight
                }
            }
            combined.append(out)
        }
        return combined
    }

    static func combine(pairs: [[Float]], taps: Int, configuration: AcousticConfiguration, rate: Double) -> [[Float]] {
        guard !configuration.isMeasured else { return pairs }
        return combine(pairs: pairs, taps: taps, gains: configuration.depth.gains,
                       lateSeconds: configuration.late.seconds, rate: rate)
    }

    /// One common gain for both ears, from the measured front pair. The programme is pink above 20 Hz and rolls off past
    /// 9 kHz, weighed by BS.1770's K-weighting, the same definition the harness's meter uses. This is the model's gain: it
    /// makes the K-weighted power one ear receives from a pink programme equal the programme's own power, averaged over
    /// the two ears, and it cancels a set's storage scale because it takes a ratio of powers. Clamped to 0.0158...63.1,
    /// which is ±36 dB. A model is not a measurement of the room, so `measuredGain` checks it against the set's own PCM.
    static func musicGain(pairs: [[Float]], taps: Int, rate: Double) -> Float {
        guard !pairs.isEmpty, taps >= 256 else { return 1 }
        // The transform's own size: a resampled set is not a power of two, and the buffers must match the transform.
        let fft = ComplexFFT(size: max(taps, 256))
        let size = fft.size
        let bins = size / 2 + 1
        var weight = [Double](repeating: 0, count: bins)
        for bin in 0..<bins {
            let frequency = Double(bin) * rate / Double(size)
            let programme = 1 / max(frequency, 20) * 1 / (1 + pow(frequency / 9_000, 4))
            weight[bin] = programme * KWeighting.squared(frequency, rate: rate)
        }
        // Power one ear carries from the programme before the room: the weighted programme itself.
        let programmePower = weight.reduce(0, +)
        guard programmePower > 0 else { return 1 }
        var re = [Float](repeating: 0, count: size)
        var im = [Float](repeating: 0, count: size)
        var received = 0.0
        for pair in pairs.prefix(2) {
            for ear in 0..<2 {
                for index in 0..<size {
                    re[index] = index < taps ? pair[ear * taps + index] : 0
                    im[index] = 0
                }
                re.withUnsafeMutableBufferPointer { r in
                    im.withUnsafeMutableBufferPointer { i in
                        if let rb = r.baseAddress, let ib = i.baseAddress {
                            fft.transform(rb, ib, inverse: false)
                        }
                    }
                }
                for bin in 0..<bins {
                    let magnitude = Double(re[bin]) * Double(re[bin]) + Double(im[bin]) * Double(im[bin])
                    received += magnitude * weight[bin]
                }
            }
        }
        // Per ear: the two front sources both reach each ear, so the received power is averaged over the two ears.
        let perEar = received / 2
        guard perEar > 0 else { return 1 }
        return Float(min(max((programmePower / perEar).squareRoot(), 0.0158), 63.1))
    }
}

