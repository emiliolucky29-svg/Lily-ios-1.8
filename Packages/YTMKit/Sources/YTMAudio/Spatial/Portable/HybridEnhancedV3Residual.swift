import Foundation

/// A residual generator: two signals, decorrelated from the ambient they are made from, at the same rate.
///
/// Every backend shares this interface, so the covariance renderer can use any of them without knowing which one it
/// has: one sample in, one sample of the residual out per ear, with its own latency, its own reset and its own
/// manifest. The renderer measures the residual's own covariance and scales it to fill only what the coherent part of
/// the transform cannot reach, so no backend has to fill the target by itself.
protocol HybridEnhancedV3ResidualBackend: AnyObject {
    /// A stable name, as the diagnostics state it.
    var identifier: String { get }
    /// Frames the backend delays the residual by: a causal FIR's own tail, never an added block.
    var latencyFrames: Int { get }
    /// What was generated and how, for the reproducible manifest.
    var manifest: String { get }
    /// Forgets every tail, as a seek or a new item does.
    func reset()
    /// One sample of the residual, from the permitted ambient pair.
    func process(_ left: Float, _ right: Float) -> (left: Float, right: Float)
    var description: String { get }
}

/// The deterministic noise every backend draws from. Reproducible from its seed, so a generated kernel is the same
/// kernel on every device and in every run of the tests.
struct HybridEnhancedV3Noise {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed | 1
    }

    /// Uniform in [0, 1).
    mutating func next() -> Float {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return Float(Double(state >> 11) / 9_007_199_254_740_992)
    }

    /// -1 or +1.
    mutating func sign() -> Float { next() < 0.5 ? -1 : 1 }

    /// A triangular deviate in [-1, 1]: the difference of two uniforms, which is what a bounded jitter needs.
    mutating func triangular() -> Float { next() - next() }
}

// MARK: - 1. Optimised all-pass

/// Backend 1: the causal all-pass decorrelator of version 2, with its delays and coefficients chosen by an offline
/// search instead of being taken as given.
///
/// Each ear keeps two first-order all-passes, `y[n] = a x[n] + x[n - D] - a y[n - D]`, stable for `|a| < 1`. The
/// magnitude response is flat, but the time structure is not: the tail and the group delay depend on both `a` and
/// `D`, and a long delay is what smears a transient. Version 2 used 13, 17, 37 and 43 frames at its own design
/// rate; those are the reference the search starts from, scaled to the render rate. A grid of delays and coefficients
/// around them is measured on an impulse for its effective tail, for the share of energy a transient keeps in its first
/// millisecond and for how much the two ears' kernels would coincide, and the combination with the lowest cost is kept.
/// The manifest names the delays, the coefficients, the number of candidates and the cost, so it is reproducible.
final class HybridEnhancedV3AllpassBackend: HybridEnhancedV3ResidualBackend {
    private struct Stage {
        var coefficient: Float
        var delay: Int
    }

    let identifier = "allpass"
    let latencyFrames: Int
    let manifest: String
    private let stages: [Stage]
    private let capacity: Int
    private let xRing: UnsafeMutablePointer<Float>
    private let yRing: UnsafeMutablePointer<Float>
    private var cursor = 0

    init?(rate: Double) {
        guard rate >= 8_000, rate <= 192_000 else { return nil }
        let scale = rate / 48_000
        func scaled(_ base: Int) -> Int { max(1, Int((Double(base) * scale).rounded())) }
        // Version 2's own four stages: left 13 and 37 with 0.55 and 0.71, right 17 and 43 with 0.62 and 0.66.
        let reference = [
            Stage(coefficient: 0.55, delay: scaled(13)), Stage(coefficient: 0.62, delay: scaled(17)),
            Stage(coefficient: 0.71, delay: scaled(37)), Stage(coefficient: 0.66, delay: scaled(43))
        ]
        let delays = [scaled(7), scaled(11), scaled(13), scaled(17), scaled(23), scaled(29), scaled(37), scaled(43)]
        let coefficients: [Float] = [0.45, 0.52, 0.58, 0.65, 0.72]
        var best = reference
        var bestCost = Self.cost(reference, rate: rate)
        var evaluated = 1
        for first in delays {
            for second in delays where second > first {
                for coefficient in coefficients {
                    let stages = [
                        Stage(coefficient: coefficient, delay: first),
                        Stage(coefficient: min(coefficient + 0.07, 0.90), delay: min(second + scaled(4), 512)),
                        Stage(coefficient: min(coefficient + 0.11, 0.94), delay: min(second * 2 + scaled(7), 1_024)),
                        Stage(coefficient: min(coefficient + 0.06, 0.90), delay: min(first * 2 + scaled(11), 1_024))
                    ]
                    let cost = Self.cost(stages, rate: rate)
                    evaluated += 1
                    if cost < bestCost {
                        bestCost = cost
                        best = stages
                    }
                }
            }
        }
        stages = best
        let ringCapacity = (best.map(\.delay).max() ?? 1) * 2 + 8
        capacity = ringCapacity
        xRing = .allocate(capacity: ringCapacity * 2)
        yRing = .allocate(capacity: ringCapacity * 2)
        xRing.initialize(repeating: 0, count: ringCapacity * 2)
        yRing.initialize(repeating: 0, count: ringCapacity * 2)
        latencyFrames = (best.map(\.delay).max() ?? 0) + 1
        manifest = "spatial.enhanced.v3.residual=allpass stages=\(best.count) "
            + "delays=\(best.map(\.delay).map(String.init).joined(separator: ",")) "
            + "coefficients=\(best.map(\.coefficient).map { String(format: "%.2f", $0) }.joined(separator: ",")) "
            + "evaluated=\(evaluated) cost=\(bestCost) reference=13,17,37,43 at 48 kHz scaled to \(rate) "
            + "cost=tail+millisecond-share+ear-coincidence"
    }

    deinit {
        xRing.deallocate()
        yRing.deallocate()
    }

    func reset() {
        xRing.update(repeating: 0, count: capacity * 2)
        yRing.update(repeating: 0, count: capacity * 2)
        cursor = 0
    }

    func process(_ left: Float, _ right: Float) -> (left: Float, right: Float) {
        let capacity = self.capacity
        var outL = left.isFinite ? left : 0
        var outR = right.isFinite ? right : 0
        let write = cursor
        for ear in 0..<2 {
            for stage in 0..<2 {
                let definition = stages[ear * 2 + stage]
                let base = (ear * 2 + stage) * capacity
                let read = (cursor - definition.delay + capacity * 2) % capacity
                let delayedInput = xRing[base + read]
                let delayedOutput = yRing[base + read]
                let input = ear == 0 ? outL : outR
                let value = definition.coefficient * input + delayedInput
                    - definition.coefficient * delayedOutput
                xRing[base + write] = input
                yRing[base + write] = value.isFinite ? value : 0
                if ear == 0 { outL = value } else { outR = value }
            }
        }
        cursor = (cursor + 1) % capacity
        return (outL.isFinite ? outL : 0, outR.isFinite ? outR : 0)
    }

    /// The cost of one set of stages, from an impulse through them: the effective tail in milliseconds relative to
    /// 1 ms, a penalty when a transient keeps less than a third of its energy in its first millisecond, and a penalty
    /// when the two ears' kernels coincide, which would make a centre image rather than a field.
    private static func cost(_ stages: [Stage], rate: Double) -> Double {
        let length = max((stages.map(\.delay).max() ?? 1) * 6, 64)
        let left = render(stages, impulse: 1, length: length)
        // The other ear through the same two stages with its own delays, so the pair's coincidence is measured.
        let right = render([stages[1], stages[0], stages[3], stages[2]], impulse: 1, length: length)
        var energyL: Double = 0
        var energyR: Double = 0
        var cross: Double = 0
        for index in 0..<length {
            energyL += Double(left[index]) * Double(left[index])
            energyR += Double(right[index]) * Double(right[index])
            cross += Double(left[index]) * Double(right[index])
        }
        guard energyL > 1e-20, energyR > 1e-20 else { return .infinity }
        let millisecond = max(1, Int(rate * 0.001))
        var early: Double = 0
        for index in 0..<min(millisecond, length) {
            early += Double(left[index]) * Double(left[index])
        }
        var accumulated: Double = 0
        var effective = length
        for index in 0..<length {
            accumulated += Double(left[index]) * Double(left[index])
            if accumulated >= 0.99 * energyL {
                effective = index
                break
            }
        }
        let tail = Double(effective) / Double(millisecond)
        let blur = max(0, 0.35 - early / energyL) * 40
        let coincidence = abs(cross) / (energyL * energyR).squareRoot()
        return tail + blur + coincidence * 6
    }

    /// One ear's impulse response through its own two first-order all-passes, each with its own delay line.
    private static func render(_ stages: [Stage], impulse: Float, length: Int) -> [Float] {
        var output = [Float](repeating: 0, count: length)
        for stage in 0..<min(stages.count, 2) {
            let definition = stages[stage]
            let delay = min(max(definition.delay, 1), length / 2)
            var inputRing = [Float](repeating: 0, count: length)
            var outputRing = [Float](repeating: 0, count: length)
            for index in 0..<length {
                let value = index == 0 ? impulse : output[index]
                let read = (index - delay + length * 4) % length
                let delayedInput = inputRing[read]
                let delayedOutput = outputRing[read]
                let next = definition.coefficient * value + delayedInput
                    - definition.coefficient * delayedOutput
                inputRing[index] = value
                outputRing[index] = next.isFinite ? next : 0
                output[index] = outputRing[index]
            }
        }
        return output
    }

    var description: String {
        "spatial.enhanced.v3.residual=allpass latencyFrames=\(latencyFrames) stages=\(stages.count)"
    }
}

// MARK: - 2. Quasi-all-pass, two in and two out

/// Backend 2: a two-in, two-out structure in the spirit of the quasi-all-pass externalization of Jot, Lukin and
/// Landschoot (AES 2022), adapted here as a residual generator rather than as a stereo-to-object processor.
///
/// The published algorithm is a two-channel matrix with causal delays, a rotation and a stable feedback branch that
/// keeps the whole response quasi-all-pass while producing the time and binaural properties of externalization, with a
/// bounded spectral correction. What is implemented here is that *structure*, as the residual leg of a covariance
/// renderer: there the matrix carries the front scene, here it only decorrelates what the ambient leaves over, and the
/// spectral correction of the published design is replaced by Enhanced's measured target covariance. It is therefore an
/// adaptation and not a reproduction, and the manifest says so.
///
///     v = (1 - g) x + g R(θ) v[n - D],   g < 1
///
/// `R(θ)` is orthogonal, so the rotation changes neither ear's power nor their sum, and `g < 1` makes the feedback
/// branch's energy sum converge, so the structure is bounded by construction. A second branch with its own delay and
/// its own angle is summed with a common, measured gain, so the residual's level follows the ambient's while the
/// interaural difference the ambient carries is kept.
final class HybridEnhancedV3QuasiAllpassBackend: HybridEnhancedV3ResidualBackend {
    let identifier = "quasiAllpass"
    let latencyFrames: Int
    let manifest: String

    private let delayLeft: Int
    private let delayRight: Int
    private let gainLeft: Float
    private let gainRight: Float
    private let capacity: Int
    private let ringLeft: UnsafeMutablePointer<Float>
    private let ringRight: UnsafeMutablePointer<Float>
    private let mixRingLeft: UnsafeMutablePointer<Float>
    private let mixRingRight: UnsafeMutablePointer<Float>
    private var cursor = 0
    private var energyIn: Float = 0
    private var energyOut: Float = 0
    private var gain: Float = 1
    private let smoothing: Float

    init?(rate: Double) {
        guard rate >= 8_000, rate <= 192_000 else { return nil }
        let scale = rate / 48_000
        let first = max(1, Int((19 * scale).rounded()))
        let second = max(2, Int((31 * scale).rounded()))
        delayLeft = first
        delayRight = second
        gainLeft = 0.58
        gainRight = 0.49
        let ringCapacity = second * 2 + 8
        capacity = ringCapacity
        ringLeft = .allocate(capacity: ringCapacity)
        ringRight = .allocate(capacity: ringCapacity)
        mixRingLeft = .allocate(capacity: ringCapacity)
        mixRingRight = .allocate(capacity: ringCapacity)
        ringLeft.initialize(repeating: 0, count: ringCapacity)
        ringRight.initialize(repeating: 0, count: ringCapacity)
        mixRingLeft.initialize(repeating: 0, count: ringCapacity)
        mixRingRight.initialize(repeating: 0, count: ringCapacity)
        latencyFrames = second + 1
        smoothing = Float(1 - exp(-512 / (rate * 0.150)))
        manifest = "spatial.enhanced.v3.residual=quasiAllpass delays=\(delayLeft),\(delayRight) "
            + "gains=\(gainLeft),\(gainRight) rotation=orthogonal feedback=stable |g|<1 "
            + "angles=35,62 degrees "
            + "structure=two-in-two-out adapted from Jot, Lukin and Landschoot 2022 (not a reproduction) "
            + "correction=Enhanced's measured target covariance, not the publication's spectral correction"
    }

    deinit {
        ringLeft.deallocate()
        ringRight.deallocate()
        mixRingLeft.deallocate()
        mixRingRight.deallocate()
    }

    func reset() {
        ringLeft.update(repeating: 0, count: capacity)
        ringRight.update(repeating: 0, count: capacity)
        mixRingLeft.update(repeating: 0, count: capacity)
        mixRingRight.update(repeating: 0, count: capacity)
        cursor = 0
        energyIn = 0
        energyOut = 0
        gain = 1
    }

    func process(_ left: Float, _ right: Float) -> (left: Float, right: Float) {
        let capacity = self.capacity
        let write = cursor
        let readLeft = (cursor - delayLeft + capacity) % capacity
        let readRight = (cursor - delayRight + capacity) % capacity
        let heldL = ringLeft[readLeft]
        let heldR = ringRight[readLeft]
        let secondL = mixRingLeft[readRight]
        let secondR = mixRingRight[readRight]
        // The two orthogonal rotations: 35 and 62 degrees, as the manifest records them.
        let cosineA: Float = 0.8192
        let sineA: Float = 0.5736
        let cosineB: Float = 0.4695
        let sineB: Float = 0.8829
        let firstL = cosineA * heldL - sineA * heldR
        let firstR = sineA * heldL + cosineA * heldR
        let secondRotatedL = cosineB * secondL - sineB * secondR
        let secondRotatedR = sineB * secondL + cosineB * secondR
        let inputL = left.isFinite ? left : 0
        let inputR = right.isFinite ? right : 0
        let outL = (1 - gainLeft) * inputL + gainLeft * firstL + 0.5 * gainRight * secondRotatedL
        let outR = (1 - gainRight) * inputR + gainRight * firstR + 0.5 * gainLeft * secondRotatedR
        ringLeft[write] = inputL
        ringRight[write] = inputR
        mixRingLeft[write] = outL.isFinite ? outL : 0
        mixRingRight[write] = outR.isFinite ? outR : 0
        cursor = (cursor + 1) % capacity
        energyIn += inputL * inputL + inputR * inputR
        energyOut += outL * outL + outR * outR
        if cursor == 0 {
            guard energyOut > 1e-20, energyIn > 1e-20 else {
                energyIn = 0
                energyOut = 0
                return (outL, outR)
            }
            // One common gain for both ears, so the residual's level follows the ambient's without its interaural
            // difference being touched, and bounded so a near-cancelling block cannot ask for a huge boost.
            let target = min(max((energyIn / energyOut).squareRoot(), 0.5), 2)
            gain += smoothing * (target - gain)
            energyIn = 0
            energyOut = 0
        }
        return (outL * gain, outR * gain)
    }

    var description: String {
        "spatial.enhanced.v3.residual=quasiAllpass latencyFrames=\(latencyFrames) gain=\(gain)"
    }
}

// MARK: - 3 and 4. Velvet noise

/// Backends 3 and 4: sparse velvet-noise kernels, and their dark extension with the two ways of relating the ears.
///
/// Velvet noise is a sequence of `±1` impulses at pseudo-random positions on a grid, not white noise that has been
/// filtered: its density and its length are chosen directly and its spectral flatness improves as the grid becomes
/// finer. Each ear gets its own kernel from its own seed, and the pair is chosen from a set of candidates by a
/// measured cost, so the two kernels are neither identical nor strongly correlated of their own accord. The kernel is
/// normalised to unit energy and convolved sparsely, so only the impulse positions cost anything per sample.
///
/// Dark velvet noise weights each impulse by a decaying envelope, which gives the residual a frequency-dependent
/// decay instead of a flat one. Its two variants differ in how the ears are related:
///
/// * **Cross-mixing.** The right ear's impulses are a mix of the left's and its own, `a v + b n` with
///   `a = √((1 + γ)/2)` and `b = √((1 - γ)/2)`, so a pair of equal power has coherence `γ` by construction.
/// * **Jitter.** The right ear's impulses are moved by a bounded triangular deviate, so the two ears' correlation is
///   the transform of that distribution: a narrow distribution correlates them, a wide one does not.
///
/// Both are causal FIRs, so their latency is their own tail and no block is added. Nothing is drawn in the callback.
final class HybridEnhancedV3VelvetBackend: HybridEnhancedV3ResidualBackend {
    let identifier: String
    let latencyFrames: Int
    let manifest: String

    private let positionsLeft: [Int]
    private let signsLeft: [Float]
    private let positionsRight: [Int]
    private let signsRight: [Float]
    private let length: Int
    private let ringLeft: UnsafeMutablePointer<Float>
    private let ringRight: UnsafeMutablePointer<Float>
    private var cursor = 0

    init?(dark: Bool, crossMixing: Bool, targetCoherence: Float, rate: Double) {
        guard rate >= 8_000, rate <= 192_000 else { return nil }
        let length = max(64, Int((rate * 0.012).rounded()))
        let impulses = max(16, length / 8)
        identifier = dark ? (crossMixing ? "darkVelvetCross" : "darkVelvetJitter") : "velvet"
        let common = min(max(targetCoherence, 0), 1)
        var bestCost = Double.infinity
        var bestLeft = ([Int](), [Float]())
        var bestRight = ([Int](), [Float]())
        var bestCoherence = 0.0
        var bestFlatness = 0.0
        for candidate in 0..<12 {
            let left = Self.generate(length: length, impulses: impulses, seed: UInt64(1_337 + 97 * candidate),
                                     dark: dark)
            let right: (positions: [Int], signs: [Float])
            if dark, crossMixing {
                right = Self.crossMix(left: left, targetCoherence: common,
                                      seed: UInt64(7_919 + 31 * candidate))
            } else if dark {
                right = Self.jitter(left: left, targetCoherence: common, seed: UInt64(5_003 + 13 * candidate),
                                    length: length)
            } else {
                right = Self.generate(length: length, impulses: impulses, seed: UInt64(2_711 + 71 * candidate),
                                      dark: false)
            }
            let measured = Self.coherence(left: left, right: right, length: length)
            let flatness = Self.flatness(left: left, length: length)
            // The cost: reach the target coherence the residual is filling for, and keep the spectrum flat.
            let cost = abs(measured - Double(common)) * 4 + flatness
            if cost < bestCost {
                bestCost = cost
                bestLeft = left
                bestRight = right
                bestCoherence = measured
                bestFlatness = flatness
            }
        }
        positionsLeft = bestLeft.0
        signsLeft = bestLeft.1
        positionsRight = bestRight.0
        signsRight = bestRight.1
        self.length = length
        ringLeft = .allocate(capacity: length)
        ringRight = .allocate(capacity: length)
        ringLeft.initialize(repeating: 0, count: length)
        ringRight.initialize(repeating: 0, count: length)
        latencyFrames = length - 1
        manifest = "spatial.enhanced.v3.residual=\(identifier) length=\(length) impulses=\(impulses) "
            + "density=\(Double(impulses) / Double(length)) targetCoherence=\(common) "
            + "measuredCoherence=\(bestCoherence) flatnessDeviation=\(bestFlatness) cost=\(bestCost) "
            + "candidates=12 deterministic=yes"
    }

    deinit {
        ringLeft.deallocate()
        ringRight.deallocate()
    }

    func reset() {
        ringLeft.update(repeating: 0, count: length)
        ringRight.update(repeating: 0, count: length)
        cursor = 0
    }

    func process(_ left: Float, _ right: Float) -> (left: Float, right: Float) {
        ringLeft[cursor] = left.isFinite ? left : 0
        ringRight[cursor] = right.isFinite ? right : 0
        var outL: Float = 0
        var outR: Float = 0
        for index in 0..<positionsLeft.count {
            let position = (cursor - positionsLeft[index] + length) % length
            outL += signsLeft[index] * ringLeft[position]
        }
        for index in 0..<positionsRight.count {
            let position = (cursor - positionsRight[index] + length) % length
            outR += signsRight[index] * ringRight[position]
        }
        cursor = (cursor + 1) % length
        return (outL.isFinite ? outL : 0, outR.isFinite ? outR : 0)
    }

    private static func generate(length: Int, impulses: Int, seed: UInt64,
                                  dark: Bool) -> (positions: [Int], signs: [Float]) {
        var noise = HybridEnhancedV3Noise(seed: seed)
        let cell = max(1, length / max(impulses, 1))
        var positions = [Int]()
        var signs = [Float]()
        positions.reserveCapacity(impulses)
        signs.reserveCapacity(impulses)
        var normalization: Float = 0
        for index in 0..<impulses {
            let start = index * cell
            let position = min(start + Int(noise.next() * Float(cell)), length - 1)
            var amplitude = noise.sign()
            if dark {
                // A decaying burst: each impulse is weighted by the envelope at its own position, which gives the
                // residual a frequency-dependent decay instead of a flat one.
                amplitude *= Float(exp(-Double(position) / (Double(length) * 0.32)))
            }
            positions.append(position)
            signs.append(amplitude)
            normalization += amplitude * amplitude
        }
        let scale = normalization > 0 ? 1 / normalization.squareRoot() : 0
        for index in 0..<signs.count { signs[index] *= scale }
        return (positions, signs)
    }

    /// The right ear as a mix of the left's impulses and its own, with the weights that give the target coherence.
    private static func crossMix(left: (positions: [Int], signs: [Float]), targetCoherence: Float,
                                 seed: UInt64) -> (positions: [Int], signs: [Float]) {
        var noise = HybridEnhancedV3Noise(seed: seed)
        let a = ((1 + targetCoherence) / 2).squareRoot()
        let b = max((1 - targetCoherence) / 2, 0).squareRoot()
        var positions = [Int]()
        var signs = [Float]()
        for index in 0..<left.positions.count {
            positions.append(left.positions[index])
            signs.append(a * left.signs[index] + b * noise.sign())
        }
        return (positions, signs)
    }

    /// The right ear from the left's, with each impulse moved by a bounded triangular jitter.
    private static func jitter(left: (positions: [Int], signs: [Float]), targetCoherence: Float,
                                seed: UInt64, length: Int) -> (positions: [Int], signs: [Float]) {
        var noise = HybridEnhancedV3Noise(seed: seed)
        // A narrower distribution keeps the pair correlated; a wider one decorrelates it. The width follows the
        // complement of the target, so a target near one is a nearly static offset.
        let width = max(1, Int(((1 - targetCoherence) * 6).rounded()))
        var moved = [Int]()
        var signs = [Float]()
        for index in 0..<left.positions.count {
            let offset = Int((noise.triangular() * Float(width)).rounded())
            let position = left.positions[index] + offset
            moved.append(((position % length) + length) % length)
            signs.append(left.signs[index])
        }
        let ordered = zip(moved, signs).sorted { $0.0 < $1.0 }
        return (ordered.map(\.0), ordered.map(\.1))
    }

    private static func kernel(_ value: (positions: [Int], signs: [Float]), length: Int) -> [Float] {
        var kernel = [Float](repeating: 0, count: length)
        for index in 0..<value.positions.count {
            let position = ((value.positions[index] % length) + length) % length
            kernel[position] += value.signs[index]
        }
        return kernel
    }

    private static func coherence(left: (positions: [Int], signs: [Float]),
                                    right: (positions: [Int], signs: [Float]), length: Int) -> Double {
        let a = kernel(left, length: length)
        let b = kernel(right, length: length)
        var energyA: Double = 0
        var energyB: Double = 0
        var cross: Double = 0
        for index in 0..<length {
            energyA += Double(a[index]) * Double(a[index])
            energyB += Double(b[index]) * Double(b[index])
            cross += Double(a[index]) * Double(b[index])
        }
        guard energyA > 1e-24, energyB > 1e-24 else { return 0 }
        return abs(cross) / (energyA * energyB).squareRoot()
    }

    private static func flatness(left: (positions: [Int], signs: [Float]), length: Int) -> Double {
        let a = kernel(left, length: length)
        let bins = max(length / 2, 1)
        var power = [Double](repeating: 0, count: bins)
        for bin in 0..<bins {
            var real: Double = 0
            var imaginary: Double = 0
            for index in 0..<length {
                let angle = 2 * Double.pi * Double(bin * index) / Double(length)
                real += Double(a[index]) * cos(angle)
                imaginary -= Double(a[index]) * sin(angle)
            }
            power[bin] = real * real + imaginary * imaginary
        }
        let mean = power.reduce(0, +) / Double(max(bins, 1))
        guard mean > 1e-24 else { return Double.infinity }
        var deviation: Double = 0
        for value in power { deviation += (value - mean) * (value - mean) }
        return (deviation / Double(max(bins, 1))).squareRoot() / mean
    }

    var description: String {
        "spatial.enhanced.v3.residual=\(identifier) latencyFrames=\(latencyFrames) length=\(length)"
    }
}

// MARK: - 5. Perceptual resonators

/// Backend 5: a residual built as a sum of damped sinusoids whose phases are chosen so the two ears are decorrelated
/// by perception rather than by level.
///
///     h[n] = Σ_k A_k R_k^n cos(ω_k n + φ_k)
///
/// Each resonator is a decaying sinusoid: `A_k` its amplitude, `R_k = exp(-1/(τ_k f_s))` its decay, `ω_k` its
/// digital frequency and `φ_k` its initial phase. The frequencies are spread evenly on the ERB rate, because that is
/// how the ear spaces them, and the decays follow the perceptual group-delay profile, shorter at high frequencies, so
/// the residual never sounds like a long tail at the top.
///
/// The published decorrelator of Fagerström and colleagues uses a large bank and optimises its phases; a bank of
/// hundreds would cost more than one leg of a phone's callback can spend, so the bank is shorter here and the
/// approximation is *measured*: the achieved coherence, the normalisation and the number of accepted moves are stated
/// in the manifest rather than assumed to be exact. The phases are optimised offline by a bounded coordinate search
/// that keeps a move only when it lowers the pair's coherence.
final class HybridEnhancedV3ResonatorBackend: HybridEnhancedV3ResidualBackend {
    let identifier = "resonator"
    let latencyFrames: Int
    let manifest: String

    private let kernelLeft: [Float]
    private let kernelRight: [Float]
    private let length: Int
    private let ringLeft: UnsafeMutablePointer<Float>
    private let ringRight: UnsafeMutablePointer<Float>
    private var cursor = 0

    init?(rate: Double) {
        guard rate >= 8_000, rate <= 192_000 else { return nil }
        let tapCount = max(96, Int((rate * 0.008).rounded()))
        length = tapCount
        let count = 48
        let frequencies = (0..<count).map { index -> Double in
            let start = HybridEnhancedV3BandLayout.erbRate(80)
            let end = HybridEnhancedV3BandLayout.erbRate(12_000)
            let value = start + (end - start) * Double(index) / Double(max(count - 1, 1))
            return (pow(10, value / 21.4) - 1) * 1_000 / 4.37
        }
        let decays = frequencies.map { frequency -> Double in
            // The perceptual group-delay profile: 40 ms at 80 Hz down to 6 ms at 12 kHz, in log frequency.
            let low = 0.040
            let high = 0.006
            let fraction = min(max((log(max(frequency, 40)) - log(80)) / (log(12_000) - log(80)), 0), 1)
            return low + (high - low) * fraction
        }
        let amplitudes = (0..<count).map { 1 / (1 + Double($0) * 0.02) }
        let phasesLeft = (0..<count).map { Double($0) * 2.399_963 }
        var phasesRight = (0..<count).map { Double($0) * 1.324_718 + 0.7 }
        var noise = HybridEnhancedV3Noise(seed: 20_250_115)
        let leftKernel = Self.render(amplitudes, decays, frequencies, phasesLeft, length: tapCount, rate: rate)
        var best = Self.coherence(left: leftKernel,
                                  right: Self.render(amplitudes, decays, frequencies, phasesRight,
                                                     length: tapCount, rate: rate))
        var accepted = 0
        for _ in 0..<240 {
            let index = Int(noise.next() * Float(count)) % count
            var candidate = phasesRight
            candidate[index] += Double(noise.sign()) * 0.25
            let measured = Self.coherence(left: leftKernel,
                                          right: Self.render(amplitudes, decays, frequencies, candidate,
                                                             length: tapCount, rate: rate))
            if measured < best {
                best = measured
                phasesRight = candidate
                accepted += 1
            }
        }
        let rightKernel = Self.render(amplitudes, decays, frequencies, phasesRight, length: tapCount, rate: rate)
        let normalization = Self.unit(leftKernel, rightKernel)
        kernelLeft = leftKernel.map { Float($0 * Double(normalization)) }
        kernelRight = rightKernel.map { Float($0 * Double(normalization)) }
        ringLeft = .allocate(capacity: tapCount)
        ringRight = .allocate(capacity: tapCount)
        ringLeft.initialize(repeating: 0, count: tapCount)
        ringRight.initialize(repeating: 0, count: tapCount)
        latencyFrames = tapCount - 1
        manifest = "spatial.enhanced.v3.residual=resonator length=\(tapCount) resonators=\(count) "
            + "range=80...12000 Hz on the ERB rate decay=40...6 ms "
            + "phases=coordinate-search iterations=240 accepted=\(accepted) "
            + "coherence=\(best) normalization=\(normalization) "
            + "approximation=the published bank is larger; the error is stated, not hidden"
    }

    deinit {
        ringLeft.deallocate()
        ringRight.deallocate()
    }

    func reset() {
        ringLeft.update(repeating: 0, count: length)
        ringRight.update(repeating: 0, count: length)
        cursor = 0
    }

    func process(_ left: Float, _ right: Float) -> (left: Float, right: Float) {
        ringLeft[cursor] = left.isFinite ? left : 0
        ringRight[cursor] = right.isFinite ? right : 0
        var outL: Float = 0
        var outR: Float = 0
        for index in 0..<min(kernelLeft.count, length) {
            let position = (cursor - index + length) % length
            outL += kernelLeft[index] * ringLeft[position]
            outR += kernelRight[index] * ringRight[position]
        }
        cursor = (cursor + 1) % length
        return (outL.isFinite ? outL : 0, outR.isFinite ? outR : 0)
    }

    private static func render(_ amplitudes: [Double], _ decays: [Double], _ frequencies: [Double],
                                _ phases: [Double], length: Int, rate: Double) -> [Double] {
        var kernel = [Double](repeating: 0, count: length)
        for index in 0..<amplitudes.count {
            let omega = 2 * Double.pi * frequencies[index] / rate
            let decay = exp(-1 / (max(decays[index], 1e-6) * rate))
            var envelope = amplitudes[index]
            for tap in 0..<length {
                kernel[tap] += envelope * cos(omega * Double(tap) + phases[index])
                envelope *= decay
            }
        }
        return kernel
    }

    private static func coherence(left: [Double], right: [Double]) -> Double {
        var energyA: Double = 0
        var energyB: Double = 0
        var cross: Double = 0
        for index in 0..<min(left.count, right.count) {
            energyA += left[index] * left[index]
            energyB += right[index] * right[index]
            cross += left[index] * right[index]
        }
        guard energyA > 1e-24, energyB > 1e-24 else { return 0 }
        return abs(cross) / (energyA * energyB).squareRoot()
    }

    private static func unit(_ left: [Double], _ right: [Double]) -> Float {
        var energy: Double = 0
        for value in left { energy += value * value }
        for value in right { energy += value * value }
        return energy > 1e-24 ? Float(1 / (energy * 0.5).squareRoot()) : 0
    }

    var description: String {
        "spatial.enhanced.v3.residual=resonator latencyFrames=\(latencyFrames) length=\(length)"
    }
}

/// The residual backend a strategy asks for. Every one is a real generator, none is a placeholder, and the stage runs
/// exactly one of them at a time.
enum HybridEnhancedV3Residual {
    /// Every backend, prepared once on the thread that builds the stage, so the laboratory's choice is the one that runs.
    struct Set {
        var allpass: HybridEnhancedV3ResidualBackend?
        var quasiAllpass: HybridEnhancedV3ResidualBackend?
        var velvet: HybridEnhancedV3ResidualBackend?
        var darkVelvetCross: HybridEnhancedV3ResidualBackend?
        var darkVelvetJitter: HybridEnhancedV3ResidualBackend?
        var resonator: HybridEnhancedV3ResidualBackend?

        func backend(_ residual: HybridEnhancedV3Configuration.Residual) -> HybridEnhancedV3ResidualBackend? {
            switch residual {
            case .allpass: allpass
            case .quasiAllpass: quasiAllpass
            case .velvet: velvet
            case .darkVelvetCross: darkVelvetCross
            case .darkVelvetJitter: darkVelvetJitter
            case .resonator: resonator
            case .none: nil
            }
        }
    }

    static func makeAll(rate: Double, configuration: HybridEnhancedV3Configuration) -> Set {
        Set(
            allpass: HybridEnhancedV3AllpassBackend(rate: rate),
            quasiAllpass: HybridEnhancedV3QuasiAllpassBackend(rate: rate),
            velvet: HybridEnhancedV3VelvetBackend(dark: false, crossMixing: false, targetCoherence: 0, rate: rate),
            darkVelvetCross: HybridEnhancedV3VelvetBackend(dark: true, crossMixing: true,
                                                           targetCoherence: configuration.targetBlend * 0.5,
                                                           rate: rate),
            darkVelvetJitter: HybridEnhancedV3VelvetBackend(dark: true, crossMixing: false,
                                                            targetCoherence: configuration.targetBlend * 0.5,
                                                            rate: rate),
            resonator: HybridEnhancedV3ResonatorBackend(rate: rate)
        )
    }

    static func make(_ residual: HybridEnhancedV3Configuration.Residual, rate: Double,
                     configuration: HybridEnhancedV3Configuration) -> HybridEnhancedV3ResidualBackend? {
        makeAll(rate: rate, configuration: configuration).backend(residual)
    }
}


/// Matches the residual's own band covariance to the reachable remainder of B's target, in the time domain and on the
/// very samples it processes.
///
/// This is what removes the extra window. Version 3's first residual leg synthesised the ambient, filtered it, analysed
/// the result again and only then applied the target covariance: that cascade put the residual one analysis window
/// (2047 frames, 42.7 ms at 48 kHz) behind the coherent part. A lag of estimation is not the same thing as a lag of
/// audio, and here the audio has none: the backend filters the ambient samples of the field's own index, and this mixer
/// shapes the result on those same samples.
///
/// The price is stated rather than hidden: the residual's covariance is matched per broad band, not per bin, because a
/// per-bin matrix needs the residual's spectrum, and its spectrum is exactly what would need the extra window. The
/// coherent part keeps the per-bin target; the residual fills the band-level remainder, which is the reachable part of a
/// rank-limited input. `T` is the per-band covariance `HybridEnhancedV3CovarianceRenderer` measured as unreachable, `S`
/// is measured here on the residual itself with a causal EMA, and `M` is the same covariance domain transform used for
/// the coherent part, with the same eigenvalue floors and the same singular value limit. When `T` is zero, `M` is zero
/// and no residual is added; when the backend's own output is silent, nothing is amplified to fill the target.
///
/// Real-time: every array is allocated in `init`. Nothing here allocates, locks, logs or waits.
final class HybridEnhancedV3ResidualMixer {
    static let bandCount = HybridEnhancedV3BandSplitter.bandCount

    let band: Int
    let block: Int
    /// The largest coefficient the mixer asked for in the last block, and the blocks in which it was limited.
    private(set) var largestGain: Float = 1
    private(set) var limited: UInt64 = 0
    /// Mean ratio between the residual's own band power and the target's, in dB: 0 dB means the residual already had
    /// the energy the target asked for, a negative value that it had to be scaled up.
    private(set) var matchDb: Float = 0
    /// Blocks in which the target was zero and the residual was therefore not added.
    private(set) var silentTargets: UInt64 = 0
    /// The largest singular value of the transform applied in each band, for the diagnostics.
    let bandGain: UnsafeMutablePointer<Float>

    private let splitter: HybridEnhancedV3BandSplitter
    private let bandLeft: UnsafeMutablePointer<Float>
    private let bandRight: UnsafeMutablePointer<Float>
    /// Measured covariance of the residual per band: `ll`, `rr`, `lr`, all real.
    private let measuredLL: UnsafeMutablePointer<Float>
    private let measuredRR: UnsafeMutablePointer<Float>
    private let measuredLR: UnsafeMutablePointer<Float>
    /// The blocked covariance of this block, before the smoothing.
    private let blockLL: UnsafeMutablePointer<Float>
    private let blockRR: UnsafeMutablePointer<Float>
    private let blockLR: UnsafeMutablePointer<Float>
    private let current: UnsafeMutablePointer<HybridEnhancedV3Transform>
    private let previous: UnsafeMutablePointer<HybridEnhancedV3Transform>
    private let smoothing: Float
    private let regularisation: Float
    private let ceiling: Float

    init?(rate: Double, block requested: Int, configuration: HybridEnhancedV3Configuration) {
        guard requested > 0, requested <= 4_096, rate >= 8_000,
              let splitter = HybridEnhancedV3BandSplitter(rate: rate) else { return nil }
        band = HybridEnhancedV3BandSplitter.bandCount
        block = requested
        self.splitter = splitter
        bandLeft = .allocate(capacity: HybridEnhancedV3BandSplitter.bandCount)
        bandRight = .allocate(capacity: HybridEnhancedV3BandSplitter.bandCount)
        measuredLL = .allocate(capacity: HybridEnhancedV3BandSplitter.bandCount)
        measuredRR = .allocate(capacity: HybridEnhancedV3BandSplitter.bandCount)
        measuredLR = .allocate(capacity: HybridEnhancedV3BandSplitter.bandCount)
        blockLL = .allocate(capacity: HybridEnhancedV3BandSplitter.bandCount)
        blockRR = .allocate(capacity: HybridEnhancedV3BandSplitter.bandCount)
        blockLR = .allocate(capacity: HybridEnhancedV3BandSplitter.bandCount)
        current = .allocate(capacity: HybridEnhancedV3BandSplitter.bandCount)
        previous = .allocate(capacity: HybridEnhancedV3BandSplitter.bandCount)
        bandGain = .allocate(capacity: HybridEnhancedV3BandSplitter.bandCount)
        for pointer in [bandLeft, bandRight, measuredLL, measuredRR, measuredLR, blockLL, blockRR, blockLR,
                        bandGain] {
            pointer.initialize(repeating: 0, count: HybridEnhancedV3BandSplitter.bandCount)
        }
        // The residual starts adding nothing: a zero target must not become an identity transform.
        for pointer in [current, previous] {
            pointer.initialize(repeating: .identity, count: HybridEnhancedV3BandSplitter.bandCount)
        }
        for index in 0..<HybridEnhancedV3BandSplitter.bandCount {
            current[index] = 0 * HybridEnhancedV3Transform.identity
            previous[index] = 0 * HybridEnhancedV3Transform.identity
        }
        // The residual's own covariance is integrated over the same window as the extraction's, so the two describe the
        // same music: an EMA that is shorter would chase a syllable, and a longer one would keep a tail that is gone.
        smoothing = Float(1 - exp(-Double(requested) / (rate * Double(configuration.covarianceSeconds))))
        regularisation = configuration.residualRegularisation
        ceiling = configuration.residualCeiling
    }

    deinit {
        for pointer in [bandLeft, bandRight, measuredLL, measuredRR, measuredLR, blockLL, blockRR, blockLR,
                        bandGain] {
            pointer.deallocate()
        }
        for pointer in [current, previous] { pointer.deallocate() }
    }

    /// Forgets every statistic, as a seek or a new item does.
    func reset() {
        let count = HybridEnhancedV3BandSplitter.bandCount
        for pointer in [measuredLL, measuredRR, measuredLR, blockLL, blockRR, blockLR, bandGain] {
            pointer.update(repeating: 0, count: count)
        }
        for index in 0..<count {
            current[index] = 0 * HybridEnhancedV3Transform.identity
            previous[index] = 0 * HybridEnhancedV3Transform.identity
        }
        splitter.reset()
        largestGain = 1
        matchDb = 0
    }

    /// One block of the residual, mixed toward the band target and written as the residual's contribution.
    ///
    /// `target` holds one covariance per band (the remainder the coherent transform could not reach), `permission` holds
    /// one mask per band, and `output` receives the contribution, which the caller adds to the field. Nothing is
    /// allocated, and the whole block is filtered with the splitter's own causal memory.
    func process(_ left: UnsafePointer<Float>, _ right: UnsafePointer<Float>, count: Int,
                 target: UnsafePointer<HybridEnhancedV3Covariance>,
                 permission: UnsafePointer<Float>, output: UnsafeMutablePointer<Float>) {
        guard count == block else { return }
        let bands = HybridEnhancedV3BandSplitter.bandCount
        // The ramp starts from what the previous block applied, so a change of target is crossed continuously.
        for indexBand in 0..<bands { previous[indexBand] = current[indexBand] }
        blockLL.update(repeating: 0, count: bands)
        blockRR.update(repeating: 0, count: bands)
        blockLR.update(repeating: 0, count: bands)
        for index in 0..<count {
            let l = left[index].isFinite ? left[index] : 0
            let r = right[index].isFinite ? right[index] : 0
            splitter.split(l, ear: 0, into: bandLeft)
            splitter.split(r, ear: 1, into: bandRight)
            let ramp = Float(index + 1) / Float(count)
            var outL: Float = 0
            var outR: Float = 0
            for indexBand in 0..<bands {
                let low = bandLeft[indexBand]
                let high = bandRight[indexBand]
                blockLL[indexBand] += low * low
                blockRR[indexBand] += high * high
                blockLR[indexBand] += low * high
                let start = previous[indexBand]
                let end = current[indexBand]
                let a = mix(start.a, end.a, ramp)
                let b = mix(start.b, end.b, ramp)
                let c = mix(start.c, end.c, ramp)
                let d = mix(start.d, end.d, ramp)
                outL += a * low + b * high
                outR += c * low + d * high
            }
            output[index] = outL.isFinite ? outL : 0
            output[count + index] = outR.isFinite ? outR : 0
        }
        // The measurement and the next block's target, from the residual's own bands.
        let scale = 1 / Float(count)
        var matchSum: Float = 0
        var counted = 0
        var largest: Float = 1
        var silent = false
        for indexBand in 0..<bands {
            let instantLL = blockLL[indexBand] * scale
            let instantRR = blockRR[indexBand] * scale
            let instantLR = blockLR[indexBand] * scale
            measuredLL[indexBand] += smoothing * (instantLL - measuredLL[indexBand])
            measuredRR[indexBand] += smoothing * (instantRR - measuredRR[indexBand])
            measuredLR[indexBand] += smoothing * (instantLR - measuredLR[indexBand])
            let low = max(measuredLL[indexBand], 0)
            let high = max(measuredRR[indexBand], 0)
            let cross = min(max(measuredLR[indexBand], -(low * high).squareRoot()), (low * high).squareRoot())
            let mean = max(0.5 * (low + high), 1e-20)
            let source = HybridEnhancedV3Covariance(ll: low + regularisation * mean,
                                                     rr: high + regularisation * mean,
                                                     lr: SpatialComplex(re: cross, im: 0))
            var wanted = target[indexBand]
            let mask = min(max(permission[indexBand], 0), 1)
            wanted = (mask * mask) * wanted
            if wanted.trace <= 1e-20 {
                // No residual is needed in this band: no residual is added, and the mixer opens again from zero.
                current[indexBand] = 0 * HybridEnhancedV3Transform.identity
                previous[indexBand] = 0 * HybridEnhancedV3Transform.identity
                bandGain[indexBand] = 0
                silent = true
                continue
            }
            let computed = HybridEnhancedV3Matrix.transform(from: source, to: wanted,
                                                            regularisation: regularisation, ceiling: ceiling)
            if computed.limited { limited &+= 1 }
            current[indexBand] = computed.value
            bandGain[indexBand] = computed.value.largestSingularValue
            largest = max(largest, computed.value.largestSingularValue)
            // The ratio between what the residual already carries and what the target asks for, in the band.
            let sourcePower = max(low + high, 1e-20)
            let targetPower = max(wanted.trace, 1e-20)
            matchSum += 10 * log10(targetPower / sourcePower)
            counted += 1
        }
        largestGain = largest
        matchDb = counted > 0 ? matchSum / Float(counted) : 0
        if silent { silentTargets &+= 1 }
    }

    private func mix(_ start: SpatialComplex, _ end: SpatialComplex, _ ramp: Float) -> Float {
        let value = start.re + (end.re - start.re) * ramp
        return value.isFinite ? value : 0
    }

    var description: String {
        """
        spatial.enhanced.v3.residualMixer bands=\(band) block=\(block) audioLagFrames=0 \
        largestGain=\(largestGain) matchDb=\(matchDb) limited=\(limited) silentTargets=\(silentTargets) \
        matching=per band, measured on the residual's own samples, no analysis window
        """
    }
}
