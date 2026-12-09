import Foundation

/// The broad bands shared by the new mechanisms, in Hz: below 120, 120-300, 300-800, 800-1500, 1500-4000, 4000-8000 and
/// above 8000, clipped to Nyquist. The split is a cascade of causal one-pole low-passes: band 0 is the first low-pass,
/// band k is the difference of two neighbouring low-passes, and the last band is the input minus the last low-pass. Their sum
/// is the input exactly, so unit gains reconstruct the signal: no FFT, no extra latency and no pre-ringing.
enum HybridEnhancedBands {
    static let edges: [Float] = [120, 300, 800, 1_500, 4_000, 8_000]
    static var count: Int { edges.count + 1 }
    static var filterCount: Int { edges.count }

    /// One-pole coefficient for an edge, `1 - exp(-2 pi f / fs)`, clipped to a stable range.
    static func coefficient(edge: Float, rate: Double) -> Float {
        let value = 1 - exp(-2 * Double.pi * Double(edge) / rate)
        return Float(min(max(value, 1e-5), 0.999))
    }

    /// Bass and the vocal body are protected bands: the first three.
    static func isProtected(_ band: Int) -> Bool { band <= 2 }
}

/// Analysis-only band energies of one stereo plane. Base, late correction and diffuse field use the same bank with
/// identical filters and history, so their bands are comparable. Allocation happens in `init` only.
final class HybridEnhancedBandAnalyzer {
    static let bandCount = HybridEnhancedBands.count

    private let coefficient: UnsafeMutablePointer<Float>
    /// One-pole state, `filterCount` per ear.
    private let state: UnsafeMutablePointer<Float>
    /// Per-sample low-pass scratch, `filterCount`.
    private let low: UnsafeMutablePointer<Float>
    /// Accumulated energy, `bandCount` per ear.
    private let energy: UnsafeMutablePointer<Float>

    init?(rate: Double) {
        guard rate >= 8_000, rate <= 192_000 else { return nil }
        let filters = HybridEnhancedBands.filterCount
        coefficient = .allocate(capacity: filters)
        coefficient.initialize(repeating: 0, count: filters)
        for index in 0..<filters {
            coefficient[index] = HybridEnhancedBands.coefficient(edge: HybridEnhancedBands.edges[index], rate: rate)
        }
        state = .allocate(capacity: filters * 2)
        state.initialize(repeating: 0, count: filters * 2)
        low = .allocate(capacity: filters)
        low.initialize(repeating: 0, count: filters)
        energy = .allocate(capacity: Self.bandCount * 2)
        energy.initialize(repeating: 0, count: Self.bandCount * 2)
    }

    deinit {
        coefficient.deallocate()
        state.deallocate()
        low.deallocate()
        energy.deallocate()
    }

    func reset() {
        state.update(repeating: 0, count: HybridEnhancedBands.filterCount * 2)
        energy.update(repeating: 0, count: Self.bandCount * 2)
    }

    func clear() { energy.update(repeating: 0, count: Self.bandCount * 2) }

    /// Adds one block of any count. A sample that is not finite contributes zero and does not contaminate the state.
    func accumulate(left: UnsafePointer<Float>, right: UnsafePointer<Float>, count: Int) {
        let filters = HybridEnhancedBands.filterCount
        for ear in 0..<2 {
            let input = ear == 0 ? left : right
            let stateBase = ear * filters
            let bandBase = ear * Self.bandCount
            for index in 0..<count {
                let sample = input[index]
                let x = sample.isFinite ? sample : 0
                var previous = x
                for filter in 0..<filters {
                    let slot = stateBase + filter
                    state[slot] += coefficient[filter] * (previous - state[slot])
                    // A non-finite state is restarted instead of being carried for ever.
                    if !state[slot].isFinite { state[slot] = 0 }
                    low[filter] = state[slot]
                    previous = low[filter]
                }
                energy[bandBase] += low[0] * low[0]
                for band in 1..<filters {
                    let difference = low[band - 1] - low[band]
                    energy[bandBase + band] += difference * difference
                }
                let high = x - low[filters - 1]
                energy[bandBase + filters] += high * high
            }
        }
    }

    func power(_ band: Int, _ ear: Int) -> Float { energy[ear * Self.bandCount + band] }

    /// Both ears together, the definition the budget uses for every band.
    func power(_ band: Int) -> Float {
        energy[band] + energy[Self.bandCount + band]
    }

    var isSilent: Bool {
        for index in 0..<(Self.bandCount * 2) where energy[index] > 1e-20 { return false }
        return true
    }
}

/// Path A's per-band matching, applied to the derived late kernels in preparation, off the render thread.
///
/// The old and the candidate late tail are split with the same bank, in the same scale, origin and length. Per band the
/// amplitude ratio `sqrt((Eold + eps) / (Ecand + eps))` is clamped to the configured limit, so a band without reliable
/// energy is not boosted, and the bands are re-synthesised with the gains. Only the late tail is modified: the early part is
/// not touched, and because the split is causal there is no pre-ringing into the direct or early field. The gains are a
/// magnitude-domain operation, so they do not claim to preserve phase: the tail's own timing is kept and a final broadband
/// scale, bounded, restores the energy of the late support.
enum HybridEnhancedTailMatcher {
    /// `old` and `candidate` are `[left taps, right taps]`; the result has the same layout.
    static func match(old: [Float], candidate: [Float], taps: Int, rate: Double,
                      bandLimitDb: Float, broadbandLimitDb: Float) -> [Float] {
        guard taps > 0, old.count >= 2 * taps, candidate.count >= 2 * taps else { return candidate }
        let filters = HybridEnhancedBands.filterCount
        let bands = HybridEnhancedBands.count
        let width = 2 * taps
        var coefficient = [Float](repeating: 0, count: filters)
        for index in 0..<filters {
            coefficient[index] = HybridEnhancedBands.coefficient(edge: HybridEnhancedBands.edges[index], rate: rate)
        }
        var oldBands = [[Float]](repeating: [Float](repeating: 0, count: width), count: bands)
        var newBands = [[Float]](repeating: [Float](repeating: 0, count: width), count: bands)
        split(old, taps: taps, coefficient: coefficient, into: &oldBands)
        split(candidate, taps: taps, coefficient: coefficient, into: &newBands)

        let bandLimit = Float(pow(10, Double(max(bandLimitDb, 0)) / 20))
        var gain = [Float](repeating: 1, count: bands)
        for band in 0..<bands {
            var oldEnergy: Double = 0
            var newEnergy: Double = 0
            for index in 0..<width {
                oldEnergy += Double(oldBands[band][index]) * Double(oldBands[band][index])
                newEnergy += Double(newBands[band][index]) * Double(newBands[band][index])
            }
            guard newEnergy > 1e-24, oldEnergy > 1e-24 else { continue }
            let ratio = Float((oldEnergy / newEnergy).squareRoot())
            gain[band] = min(max(ratio, 1 / bandLimit), bandLimit)
        }

        var result = [Float](repeating: 0, count: width)
        for band in 0..<bands {
            let scale = gain[band]
            for index in 0..<width {
                result[index] += scale * newBands[band][index]
            }
        }

        // The band gains change the broadband energy: one bounded scale restores the late support's own energy.
        var oldTotal: Double = 0
        var newTotal: Double = 0
        for index in 0..<width {
            oldTotal += Double(old[index]) * Double(old[index])
            newTotal += Double(result[index]) * Double(result[index])
        }
        if newTotal > 1e-24, oldTotal > 1e-24 {
            let limit = Float(pow(10, Double(max(broadbandLimitDb, 0)) / 20))
            let total = Float((oldTotal / newTotal).squareRoot())
            let bounded = min(max(total, 1 / limit), limit)
            for index in 0..<width { result[index] *= bounded }
        }
        return result
    }

    /// Splits one two-ear plane into the same bands, with a fresh cascade per call, so nothing is carried between kernels.
    private static func split(_ values: [Float], taps: Int, coefficient: [Float], into bands: inout [[Float]]) {
        let filters = coefficient.count
        var state = [Float](repeating: 0, count: filters)
        var low = [Float](repeating: 0, count: filters)
        for ear in 0..<2 {
            for index in 0..<filters { state[index] = 0 }
            for index in 0..<taps {
                let sample = values[ear * taps + index]
                let x = sample.isFinite ? sample : 0
                var previous = x
                for filter in 0..<filters {
                    state[filter] += coefficient[filter] * (previous - state[filter])
                    low[filter] = state[filter]
                    previous = low[filter]
                }
                bands[0][ear * taps + index] = low[0]
                for band in 1..<filters {
                    bands[band][ear * taps + index] = low[band - 1] - low[band]
                }
                bands[filters][ear * taps + index] = x - low[filters - 1]
            }
        }
    }
}

/// Path B's residual decorrelator: causal, deterministic all-pass sections on the diffuse field only.
///
/// It never touches Hybrid Externalization, the raw input or the base. Each ear has two first-order all-passes with their own
/// delay, `y[n] = a x[n] + x[n-D] - a y[n-D]`, stable for |a| < 1, with delays of a few tens of samples so the effective
/// dispersion stays short and no echo is created. The blend with the undecorrelated field is normalised by the measured
/// powers of the block, because a crossfade between correlated signals does not preserve energy: the factor is one common
/// gain for both ears, so interaural level differences are kept, and it is bounded.
final class HybridEnhancedDecorrelator {
    private struct Stage {
        var coefficient: Float
        var delay: Int
    }

    private let stages: [Stage]
    private let xRing: UnsafeMutablePointer<Float>
    private let yRing: UnsafeMutablePointer<Float>
    private let ringCapacity: Int
    private let rate: Double
    private let smoothing: Float
    private let gainFloor: Float
    private let gainCeiling: Float
    private var mix: Float = 0
    private var gain: Float = 1
    private var sumIn: Float = 0
    private var sumOut: Float = 0
    private var sumCross: Float = 0
    private var powerIn: Float = 0
    private var powerOut: Float = 0
    private var powerCross: Float = 0
    private(set) var appliedMix: Float = 0
    private(set) var appliedGain: Float = 1

    /// `channels` is two ears; the rings hold every stage of both ears.
    init?(rate: Double, configuration: HybridEnhancedConfiguration) {
        guard rate >= 8_000, rate <= 192_000 else { return nil }
        let stages = [
            Stage(coefficient: configuration.decorrelationLeftA, delay: configuration.decorrelationLeftDelay),
            Stage(coefficient: configuration.decorrelationRightA, delay: configuration.decorrelationRightDelay),
            Stage(coefficient: configuration.decorrelationLeftB, delay: configuration.decorrelationLeftDelay2),
            Stage(coefficient: configuration.decorrelationRightB, delay: configuration.decorrelationRightDelay2)
        ]
        guard stages.allSatisfy({ abs($0.coefficient) < 0.98 && $0.delay >= 1 && $0.delay <= 4_096 }) else { return nil }
        self.stages = stages
        self.rate = rate
        ringCapacity = (stages.map(\.delay).max() ?? 1) * 2
        // One region per ear and stage, each holding `ringCapacity` samples.
        xRing = .allocate(capacity: ringCapacity * 4)
        xRing.initialize(repeating: 0, count: ringCapacity * 4)
        yRing = .allocate(capacity: ringCapacity * 4)
        yRing.initialize(repeating: 0, count: ringCapacity * 4)
        smoothing = Float(1 - exp(-512 / (rate * 0.150)))
        gainFloor = 1 / max(configuration.decorrelationGainCeiling, 1)
        gainCeiling = max(configuration.decorrelationGainCeiling, 1)
        mix = 0
    }

    deinit {
        xRing.deallocate()
        yRing.deallocate()
    }

    private var cursor = 0

    func reset() {
        xRing.update(repeating: 0, count: ringCapacity * 2)
        yRing.update(repeating: 0, count: ringCapacity * 2)
        cursor = 0
        mix = 0
        gain = 1
        sumIn = 0; sumOut = 0; sumCross = 0
        powerIn = 0; powerOut = 0; powerCross = 0
        appliedMix = 0
        appliedGain = 1
    }

    /// One frame of the residual field, both ears. `confidence` is the diffuse field's own guard, so a protected or silent
    /// passage receives no decorrelation at all.
    func process(_ left: Float, _ right: Float, confidence: Float, maximumMix: Float) -> (Float, Float) {
        let target = min(max(confidence, 0), 1) * min(max(maximumMix, 0), 0.5)
        mix += min(max(target - mix, -0.02), 0.02)
        var outL = left
        var outR = right
        for stage in 0..<2 {
            let definition = stages[stage * 2]
            outL = allpass(outL, ear: 0, stage: stage, definition: definition)
            let rightDefinition = stages[stage * 2 + 1]
            outR = allpass(outR, ear: 1, stage: stage, definition: rightDefinition)
        }
        // Measured powers of the block: a crossfade between two correlated signals does not preserve energy.
        sumIn += left * left + right * right
        sumOut += outL * outL + outR * outR
        sumCross += left * outL + right * outR
        let m = min(max(mix, 0), 1)
        let blendedL = (1 - m) * left + m * outL
        let blendedR = (1 - m) * right + m * outR
        appliedMix = m
        appliedGain = gain
        cursor = (cursor + 1) % ringCapacity
        return (blendedL * gain, blendedR * gain)
    }

    /// Updates the common normalisation from the block just written. Call once per block, off the sample loop.
    func finishBlock(_ count: Int) {
        guard count > 0 else { return }
        let scale = 1 / Float(count)
        powerIn += smoothing * (sumIn * scale - powerIn)
        powerOut += smoothing * (sumOut * scale - powerOut)
        powerCross += smoothing * (sumCross * scale - powerCross)
        let m = min(max(mix, 0), 1)
        let mixed = (1 - m) * (1 - m) * powerIn + m * m * powerOut + 2 * m * (1 - m) * powerCross
        let target = mixed > 1e-20 ? (powerIn / mixed).squareRoot() : 1
        let bounded = min(max(target.isFinite ? target : 1, gainFloor), gainCeiling)
        gain += 0.2 * (bounded - gain)
        sumIn = 0; sumOut = 0; sumCross = 0
    }

    private func allpass(_ input: Float, ear: Int, stage: Int, definition: Stage) -> Float {
        let capacity = ringCapacity
        let base = (ear * 2 + stage) * capacity
        // Read the sample `delay` frames old, then overwrite the oldest: the region is twice the largest delay, so the
        // read never lands on the write of this frame.
        let write = cursor % capacity
        let read = (cursor - definition.delay + capacity) % capacity
        let delayedInput = xRing[base + read]
        let delayedOutput = yRing[base + read]
        let output = definition.coefficient * input + delayedInput - definition.coefficient * delayedOutput
        xRing[base + write] = input
        yRing[base + write] = output.isFinite ? output : 0
        return output.isFinite ? output : input
    }

    var description: String {
        "spatial.enhanced.decorrelator mix=\(appliedMix) gain=\(appliedGain) stages=\(stages.count)"
    }
}
