import Foundation

/// A scalar gain estimated by rendering a deterministic pink-noise pair through the real partitioned renderer, on the
/// control thread, never on the audio thread. The gain is `sqrt(P_in / P_out)`, where both powers are the K-weighted
/// mean square of the two channels, K applied once to the input and once to the output. It measures the level the
/// listener's two ears receive from a pink stereo programme, and is independent of the payload's storage scale because
/// both sides are measured from the same PCM.
enum MeasuredGain {
    /// Seeds whose gains are reported, so a result never rests on one realisation of the noise.
    static let seeds: [UInt64] = [0x5EED_0001, 0x5EED_0002, 0x5EED_0003]
    /// Seconds of pink programme, after the first `warmup` seconds, whose energy is measured.
    static let duration = 6.0
    static let warmup = 1.0
    /// What the stage measures at construction: one seed and three seconds, so building a stage stays quick. The
    /// three-seed measurement above is the test's, not the render path's.
    static let stageSeeds: [UInt64] = [0x5EED_0001]
    static let stageDuration = 3.0

    /// The gain the stage applies for a set: the median of its measured gains, or nil when the render gives none.
    /// Measured, not modelled, so every set leaves at the level the pink programme entered at.
    static func gain(pairs: [[Float]], taps: Int, rate: Double) -> Double? {
        let gains = measure(pairs: pairs, taps: taps, rate: rate, block: 256,
                            seeds: stageSeeds, duration: stageDuration)?.map(\.gain).sorted()
        guard let gains, !gains.isEmpty, gains.allSatisfy(\.isFinite) else { return nil }
        let middle = gains.count / 2
        return gains.count % 2 == 0 ? (gains[middle - 1] + gains[middle]) / 2 : gains[middle]
    }

    /// Per seed, the K-weighted mean-square powers of input and output and the gain they give.
    struct Result: Equatable {
        let seed: UInt64
        let input: Double
        let output: Double
        var gain: Double { (input / output).squareRoot() }
    }

    /// Filters pass through the real renderer's partitioned convolution. `pairs[source]` is `[left taps, right taps]`.
    /// Returns nil when the output has no energy or a non-finite value, so no gain is ever invented.
    static func measure(pairs: [[Float]], taps: Int, rate: Double, block: Int = 256,
                        seeds: [UInt64] = MeasuredGain.seeds,
                        duration: Double = MeasuredGain.duration) -> [Result]? {
        // Whole blocks only: the renderer writes `block` frames per call, so a ragged tail would leave zeros in the output.
        let count = Int(duration * rate) / block * block
        // The output lags the input by one block, and the renderer's own tail is not measured: skip the warm-up and
        // stop one full partition span before the end, so every measured frame has its full convolution behind it.
        let skip = Int(warmup * rate) / block * block
        let end = count - taps / block * block
        var results: [Result] = []
        for seed in seeds {
            let left = pink(count, seed: seed)
            let right = pink(count, seed: seed &+ 1)
            guard let renderer = PartitionedBRIRRenderer(filters: Array(pairs.prefix(2)), taps: taps, block: block) else {
                return nil
            }
            var outL = [Float](repeating: 0, count: count)
            var outR = [Float](repeating: 0, count: count)
            outL.withUnsafeMutableBufferPointer { l in
                outR.withUnsafeMutableBufferPointer { r in
                    guard let intoLeft = l.baseAddress, let intoRight = r.baseAddress else { return }
                    var offset = 0
                    while offset + block <= count {
                        var sources = Array(left[offset..<offset + block])
                        sources += right[offset..<offset + block]
                        sources.withUnsafeBufferPointer { s in
                            guard let source = s.baseAddress else { return }
                            renderer.process(sources: source, count: block,
                                             left: intoLeft + offset, right: intoRight + offset)
                        }
                        offset += block
                    }
                }
            }
            guard outL.allSatisfy(\.isFinite), outR.allSatisfy(\.isFinite) else {
                return nil
            }
            let pIn = kWeightedMeanSquare([left, right], from: skip, to: end, rate: rate)
            let pOut = kWeightedMeanSquare([outL, outR], from: skip, to: end, rate: rate)
            guard pIn > 0, pOut > 0, pIn.isFinite, pOut.isFinite else {
                return nil
            }
            results.append(Result(seed: seed, input: pIn, output: pOut))
        }
        return results
    }

    /// Mean over channels of the K-weighted mean square, measured once per channel: the two channels are summed, then
    /// averaged, so input and output are compared on the same basis.
    static func kWeightedMeanSquare(_ channels: [[Float]], from: Int, to: Int, rate: Double) -> Double {
        var total = 0.0
        for channel in channels {
            let weighted = KWeighting.filter(Array(channel), rate: rate)
            var sum = 0.0
            for index in from..<to { sum += Double(weighted[index]) * Double(weighted[index]) }
            total += sum / Double(to - from)
        }
        return total / Double(channels.count)
    }

    /// Paul Kellet's three one-pole filters, deterministic from `seed`: pink to within about 0.3 dB of −3 dB per octave.
    static func pink(_ count: Int, seed: UInt64) -> [Float] {
        var state = seed
        var low: Float = 0
        var mid: Float = 0
        var high: Float = 0
        return (0..<count).map { _ in
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            let white = Float(Double(state >> 11) / Double(1 << 53) * 2 - 1)
            low = 0.99765 * low + white * 0.0990460
            mid = 0.96300 * mid + white * 0.2965164
            high = 0.57000 * high + white * 1.0526913
            return (low + mid + high + white * 0.1848) * 0.02
        }
    }
}
