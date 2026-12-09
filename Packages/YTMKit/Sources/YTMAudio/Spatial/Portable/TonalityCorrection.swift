import CryptoKit
import Foundation

/// Conservative tonal regularisation of narrow peaks and notches, common to both ears so interaural level
/// differences are kept. Built offline from the measured D1 set; it is not a calibrated AirPods response.
final class TonalityCorrection {
    static let maxCorrectionDB: Float = 3
    private let filters: [Float]
    let delayFrames: Int
    private let history: UnsafeMutablePointer<Float>
    private let ring: UnsafeMutablePointer<Float>
    private let length: Int
    private let ringLength: Int
    private var head = 0
    private var cursor = 0

    static func make(rate: Double) -> TonalityCorrection? {
        guard let url = Bundle.module.url(forResource: "tonality", withExtension: "bin"),
              let data = try? Data(contentsOf: url, options: .mappedIfSafe),
              data.count == 129 * 2 else { return nil }
        let values = data.withUnsafeBytes { raw in
            (0..<129).map { Float(Int16(littleEndian: raw.loadUnaligned(fromByteOffset: $0 * 2, as: Int16.self))) / 32767 }
        }
        if rate == 48_000 { return TonalityCorrection(filters: values, rate: rate) }
        let converted = HRIRResampler.convert([HRIRPair(left: values, right: values)], to: rate)
        guard let pair = converted.first else { return nil }
        return TonalityCorrection(filters: pair.left, rate: rate)
    }

    /// Each set's own correction, generated on the control thread from its own measured payload. A 129-tap filter at
    /// 48 kHz resolves about 375 Hz, so its target is held at 0 dB below 400 Hz rather than claiming a correction the
    /// length cannot deliver, and the same rule is applied to every set.
    static func make(for profile: BRIRProfile, rate: Double) -> TonalityCorrection? {
        guard let filters = profile.filters else { return nil }
        guard let values = values(filters: filters, sources: profile.sourceNames.count, taps: profile.taps,
                                  rate: profile.rate) else { return nil }
        if rate == profile.rate { return TonalityCorrection(filters: values, rate: rate) }
        let converted = HRIRResampler.convert([HRIRPair(left: values, right: values)], to: rate)
        guard let pair = converted.first else { return nil }
        return TonalityCorrection(filters: pair.left, rate: rate)
    }

    /// The linear-phase 129-tap FIR of a measured set: its whole average power spectrum against its own 1/3-octave
    /// trend, clamped to ±3 dB, held at 0 dB below 120 Hz and above 16 kHz. Common to both ears.
    private static func values(filters: [Float], sources: Int, taps: Int, rate: Double) -> [Float]? {
        guard sources > 0, taps >= 512 else { return nil }
        let fft = ComplexFFT(size: max(taps, 512))
        let size = fft.size
        let bins = size / 2 + 1
        var power = [Double](repeating: 0, count: bins)
        var re = [Float](repeating: 0, count: size)
        var im = [Float](repeating: 0, count: size)
        for source in 0..<sources {
            for ear in 0..<2 {
                let base = source * 2 * taps + ear * taps
                for index in 0..<size { re[index] = index < taps ? filters[base + index] : 0; im[index] = 0 }
                re.withUnsafeMutableBufferPointer { r in
                    im.withUnsafeMutableBufferPointer { i in
                        if let rb = r.baseAddress, let ib = i.baseAddress { fft.transform(rb, ib, inverse: false) }
                    }
                }
                for bin in 0..<bins {
                    power[bin] += Double(re[bin]) * Double(re[bin]) + Double(im[bin]) * Double(im[bin])
                }
            }
        }
        let measured = Double(sources * 2)
        for bin in 0..<bins { power[bin] /= measured }

        let highest = min(16_000.0, rate / 2 * 0.9)
        var centres = [Double]()
        var deviations = [Double]()
        func average(_ centre: Double, _ octaves: Double) -> Double {
            let low = centre * pow(2, -octaves / 2)
            let high = centre * pow(2, octaves / 2)
            let first = max(1, Int((low / rate * Double(size)).rounded()))
            let last = min(bins - 1, Int((high / rate * Double(size)).rounded()))
            guard last >= first else {
                let bin = min(max(Int((centre / rate * Double(size)).rounded()), 1), bins - 1)
                return power[bin]
            }
            var sum = 0.0
            for bin in first...last { sum += power[bin] }
            return sum / Double(last - first + 1)
        }
        var centre = 40.0
        while centre <= highest {
            let fine = average(centre, 1.0 / 12)
            let coarse = average(centre, 1.0 / 3)
            var gain = 10 * log10(max(fine, 1e-30) / max(coarse, 1e-30))
            gain = min(max(gain, -Double(maxCorrectionDB)), Double(maxCorrectionDB))
            // About 375 Hz is what 129 taps resolve at 48 kHz: nothing narrower than that is claimed.
            if centre < 400 { gain = 0 }
            centres.append(centre)
            deviations.append(gain)
            centre *= pow(2, 1.0 / 24)
        }
        guard centres.count > 2 else { return nil }

        let length = 129
        let half = (length - 1) / 2
        var amplitude = [Double](repeating: 1, count: half + 1)
        for index in 0...half {
            let frequency = Double(index) * rate / Double(length)
            var gain = 0.0
            if frequency >= 400, frequency <= highest {
                // Linear in log-frequency between the two nearest centres.
                var lower = 0
                while lower + 1 < centres.count, centres[lower + 1] < frequency { lower += 1 }
                if lower + 1 < centres.count {
                    let span = log(centres[lower + 1] / centres[lower])
                    let position = span > 0 ? log(frequency / centres[lower]) / span : 0
                    gain = deviations[lower] + (deviations[lower + 1] - deviations[lower]) * position
                } else {
                    gain = deviations[lower]
                }
            }
            amplitude[index] = pow(10, gain / 20)
        }
        var values = [Double](repeating: 0, count: length)
        for index in 0..<length {
            var sum = amplitude[0]
            for k in 1...half {
                sum += 2 * amplitude[k] * cos(2 * .pi * Double(k) * Double(index - half) / Double(length))
            }
            values[index] = sum / Double(length)
        }
        for index in 0..<length {
            values[index] *= 0.5 - 0.5 * cos(2 * .pi * Double(index) / Double(length - 1))
        }
        // Normalise at 1 kHz only, then scale the peak to 0.9: never per ear.
        var real = 0.0
        var imaginary = 0.0
        for index in 0..<length {
            let phase = 2 * Double.pi * 1_000 * Double(index) / rate
            real += values[index] * cos(phase)
            imaginary -= values[index] * sin(phase)
        }
        let response = max((real * real + imaginary * imaginary).squareRoot(), 1e-6)
        var normalised = values.map { $0 / response }
        // Only a filter that would clip its own samples is scaled down: normalising at 1 kHz must never amplify a
        // narrow correction by the inverse of its sample peak, which is what made a small filter a huge one.
        let peak = normalised.reduce(0.0) { max($0, abs($1)) }
        if peak > 0.95 { normalised = normalised.map { $0 * 0.95 / peak } }
        return normalised.map { Float(min(max($0, -1), 1)) }
    }

    private init(filters: [Float], rate: Double) {
        self.filters = filters
        length = filters.count
        delayFrames = (length - 1) / 2
        history = .allocate(capacity: max(length, 1) * 2)
        history.initialize(repeating: 0, count: max(length, 1) * 2)
        ringLength = delayFrames + 1
        ring = .allocate(capacity: ringLength * 2)
        ring.initialize(repeating: 0, count: ringLength * 2)
        _ = rate
    }

    deinit { history.deallocate(); ring.deallocate() }

    func reset() {
        history.update(repeating: 0, count: max(length, 1) * 2)
        ring.update(repeating: 0, count: ringLength * 2)
        head = 0; cursor = 0
    }

    func process(_ left: UnsafeMutablePointer<Float>, _ right: UnsafeMutablePointer<Float>, count: Int) {
        for frame in 0..<count {
            let l = left[frame].isFinite ? left[frame] : 0
            let r = right[frame].isFinite ? right[frame] : 0
            let half = length
            history[head] = l
            history[half + head] = r
            var outputL: Float = 0
            var outputR: Float = 0
            for k in 0..<length {
                let index = (head + length - k) % length
                outputL += filters[k] * history[index]
                outputR += filters[k] * history[half + index]
            }
            head = head + 1 == length ? 0 : head + 1
            // The centred FIR already carries delayFrames of group delay. Do not delay it twice.
            left[frame] = outputL
            right[frame] = outputR
        }
    }
}
