import Foundation

/// Hybrid Externalization Enhanced: the energy budget that combines two corrections on top of Hybrid Externalization's wet.
///
///     y = y0 + t * (r * dA + g * dB)
///
/// y0 is Hybrid Externalization's wet, from the same buses and the same convolution, untouched. dA is the late-field
/// redistribution (path A), rendered on those same four buses, so it adds to y0 linearly. dB is the diffuse binaural field
/// (path B), from the input's ambient estimate with its own state. Both corrections are aligned to y0's own frame.
///
/// r = lateNominal * A's capacity, where the capacity is the energy share of the sources with a usable tail, so A fades
/// out on content whose measured tails are not usable rather than on a count of channels. g puts dB at -18 dB of y0's
/// power, scaled by the diffuse guards' confidence. t, from 0 to 1, is the budget: the largest factor that keeps the
/// added power and the correction power under their ceilings relative to y0's power, and the sum above a cancellation
/// floor. It falls in one block when a ceiling is exceeded and rises over twenty, and is ramped across the block, so a
/// change never clicks.
///
/// With the bypass strategy, in silence, or with no valid tail and no confidence, y equals y0.
final class HybridEnhancedStage {
    let configuration: HybridEnhancedConfiguration
    let block: Int
    /// Energy share of the sources with a usable late tail, 0 to 1.
    let capacity: Float
    private let late: PartitionedBRIRRenderer?
    private let diffuse: HybridEnhancedDiffuseField
    /// Carries the diffuse field by one renderer block, the delay the base accumulates inside H's renderer, so the two
    /// corrections are summed on the same input frame.
    private let alignmentDelay: UnsafeMutablePointer<Float>
    private var alignmentCursor = 0
    /// dA and dB, two planes of `block` samples each, as the renderers write them.
    private let lateBuffer: UnsafeMutablePointer<Float>
    private let diffuseBuffer: UnsafeMutablePointer<Float>
    private let smoothing: Float
    private let ceilingRatio: Float
    private let correctionRatio: Float
    private let floorRatio: Float
    private let diffuseRatio: Float
    private var lastStrategy: HybridEnhancedConfiguration.Strategy
    private var powerBase: Float = 0
    private var powerLate: Float = 0
    private var powerDiffuse: Float = 0
    private var crossBaseLate: Float = 0
    private var crossBaseDiffuse: Float = 0
    private var crossLateDiffuse: Float = 0
    private var factor: Float = 0
    private(set) var lateWeight: Float = 0
    private(set) var diffuseWeight: Float = 0
    private(set) var budgetFactor: Float = 0
    /// The three band banks, identical for the base, the late correction and the diffuse field, so their bands are comparable.
    private let baseBands: HybridEnhancedBandAnalyzer?
    private let lateBands: HybridEnhancedBandAnalyzer?
    private let diffuseBands: HybridEnhancedBandAnalyzer?
    private(set) var bandFactor: Float = 1
    private(set) var limitingBand: Int = -1
    /// Diagnostics: a bounded snapshot published at low rate, never blocking the audio thread.
    private let mailbox = HybridEnhancedMailbox()
    private let publishInterval = 32
    private var publishCounter = 0
    private var sequence: UInt64 = 0
    private var lastSilent = false
    private(set) var resets: UInt64 = 0
    private(set) var blocks: UInt64 = 0

    init?(pairs: [[Float]], taps: Int, rate: Double, block: Int,
          configuration: HybridEnhancedConfiguration = HybridEnhancedConfiguration()) {
        guard block > 0,
              let field = HybridEnhancedDiffuseField(pairs: pairs, taps: taps, sampleRate: rate,
                                                    configuration: configuration)
        else { return nil }
        // FL, FR, SL and SR: the sources Hybrid Externalization renders, in its order.
        let prepared = HybridEnhancedLateField.prepare(sources: [pairs[0], pairs[1], pairs[3], pairs[4]], taps: taps,
                                                       rate: rate, settings: configuration)
        self.configuration = configuration
        self.block = block
        diffuse = field
        capacity = prepared.capacity
        late = prepared.capacity > 0 ? PartitionedBRIRRenderer(filters: prepared.corrections, taps: taps, block: block)
                                     : nil
        lateBuffer = .allocate(capacity: 2 * block)
        lateBuffer.initialize(repeating: 0, count: 2 * block)
        diffuseBuffer = .allocate(capacity: 2 * block)
        diffuseBuffer.initialize(repeating: 0, count: 2 * block)
        alignmentDelay = .allocate(capacity: 2 * block)
        alignmentDelay.initialize(repeating: 0, count: 2 * block)
        smoothing = Float(1 - exp(-Double(block) / (rate * Double(configuration.budgetSeconds))))
        ceilingRatio = Float(pow(10, Double(configuration.addedPowerCeilingDb) / 10))
        correctionRatio = Float(pow(10, Double(configuration.correctionCeilingDb) / 10))
        floorRatio = Float(pow(10, Double(configuration.cancellationFloorDb) / 10))
        diffuseRatio = Float(pow(10, Double(configuration.diffuseNominalDb) / 10))
        baseBands = HybridEnhancedBandAnalyzer(rate: rate)
        lateBands = HybridEnhancedBandAnalyzer(rate: rate)
        diffuseBands = HybridEnhancedBandAnalyzer(rate: rate)
        lastStrategy = configuration.strategy
    }

    deinit {
        lateBuffer.deallocate()
        diffuseBuffer.deallocate()
        alignmentDelay.deallocate()
    }

    /// Forgets all history, as a seek or a new item does. Preallocated state only.
    func reset() {
        resets &+= 1
        diffuse.reset()
        late?.reset()
        lateBuffer.update(repeating: 0, count: 2 * block)
        diffuseBuffer.update(repeating: 0, count: 2 * block)
        alignmentDelay.update(repeating: 0, count: 2 * block)
        alignmentCursor = 0
        powerBase = 0
        powerLate = 0
        powerDiffuse = 0
        crossBaseLate = 0
        crossBaseDiffuse = 0
        crossLateDiffuse = 0
        factor = 0
        lateWeight = 0
        diffuseWeight = 0
        budgetFactor = 0
        lastStrategy = configuration.strategy
    }

    /// One block. `sides` are Hybrid Externalization's four source planes, `base` its wet, and `output` receives the
    /// Enhanced wet. `left` and `right` are the block's input frames, as the diffuse field reads them.
    func process(left: UnsafePointer<Float>, right: UnsafePointer<Float>, sides: UnsafePointer<Float>,
                 base: UnsafePointer<Float>, output: UnsafeMutablePointer<Float>) {
        let n = block
        let strategy = configuration.strategy
        if strategy != lastStrategy {
            // A branch that was not running has stale state: it restarts from silence instead of resuming an old tail.
            reset()
        }
        let useLate = late != nil && (strategy == .combined || strategy == .late)
        let useDiffuse = strategy == .combined || strategy == .diffuse
        if useDiffuse {
            diffuse.process(left: left, right: right, count: n, outLeft: diffuseBuffer, outRight: diffuseBuffer + n)
            // The diffuse field is one block earlier than the base, which passes through H's renderer: read before the write,
            // so the ring holds exactly one block.
            let alignment = block
            for index in 0..<n {
                let position = alignmentCursor
                let heldL = alignmentDelay[position]
                let heldR = alignmentDelay[alignment + position]
                alignmentDelay[position] = diffuseBuffer[index]
                alignmentDelay[alignment + position] = diffuseBuffer[n + index]
                diffuseBuffer[index] = heldL
                diffuseBuffer[n + index] = heldR
                alignmentCursor += 1
                if alignmentCursor == alignment { alignmentCursor = 0 }
            }
        }
        if useLate, let late {
            late.process(sources: sides, count: n, left: lateBuffer, right: lateBuffer + n)
        }

        // Powers and cross terms over both ears, smoothed across blocks and clamped to Cauchy-Schwarz before use.
        var sumBase: Float = 0
        var sumLate: Float = 0
        var sumDiffuse: Float = 0
        var crossL: Float = 0
        var crossD: Float = 0
        var crossLD: Float = 0
        for index in 0..<(2 * n) {
            let y = base[index]
            let a = lateBuffer[index]
            let b = diffuseBuffer[index]
            sumBase += y * y
            sumLate += a * a
            sumDiffuse += b * b
            crossL += y * a
            crossD += y * b
            crossLD += a * b
        }
        let scale = 1 / Float(2 * n)
        let s = smoothing
        powerBase += s * (sumBase * scale - powerBase)
        powerLate += s * (sumLate * scale - powerLate)
        powerDiffuse += s * (sumDiffuse * scale - powerDiffuse)
        crossBaseLate = clamped(crossBaseLate + s * (crossL * scale - crossBaseLate), powerBase, powerLate)
        crossBaseDiffuse = clamped(crossBaseDiffuse + s * (crossD * scale - crossBaseDiffuse), powerBase, powerDiffuse)
        crossLateDiffuse = clamped(crossLateDiffuse + s * (crossLD * scale - crossLateDiffuse), powerLate, powerDiffuse)

        // Nominal weights. In silence, or with no usable late tail, r and g are zero and the output is the base.
        let silent = powerBase < configuration.silenceFloor
        let r: Float = useLate && !silent ? configuration.lateNominal * capacity : 0
        var g: Float = 0
        if useDiffuse, !silent, powerBase > 1e-20 {
            let ratio = diffuseRatio * powerBase / max(powerDiffuse, 1e-20)
            g = min(ratio.squareRoot(), configuration.diffuseGainCeiling) * diffuse.confidence
        }
        lateWeight = r
        diffuseWeight = g

        // Band energies of the three paths, then the band ceilings: the corrections may not exceed a band's own ceiling
        // relative to that band's base power, and the tightest band limits the factor actually applied. The band limits omit
        // the cross terms, so they are conservative by construction.
        baseBands?.accumulate(left: base, right: base + n, count: n)
        if useLate, let lateBands { lateBands.accumulate(left: lateBuffer, right: lateBuffer + n, count: n) }
        if useDiffuse, let diffuseBands { diffuseBands.accumulate(left: diffuseBuffer, right: diffuseBuffer + n, count: n) }
        var bandCap: Float = 1
        var limitedBand = -1
        if !silent, r > 0 || g > 0, let baseBands, let lateBands, let diffuseBands {
            for band in 0..<HybridEnhancedBandAnalyzer.bandCount {
                let baseband = baseBands.power(band) + 1e-20
                let added = r * r * lateBands.power(band) + g * g * diffuseBands.power(band)
                let ceilingDb = HybridEnhancedBands.isProtected(band)
                    ? configuration.protectedBandCeilingDb
                    : configuration.openBandCeilingDb
                let ceiling = Float(pow(10, Double(ceilingDb) / 10)) * baseband
                if added > ceiling {
                    let cap = (ceiling / added).squareRoot()
                    if cap < bandCap {
                        bandCap = cap
                        limitedBand = band
                    }
                }
            }
        } else {
            baseBands?.clear(); lateBands?.clear(); diffuseBands?.clear()
        }
        bandFactor = bandCap
        limitingBand = limitedBand
        lastSilent = silent

        // The budget: P(t) = P0 + 2 t b + t^2 a must stay under its ceilings and above its floor.
        let b = r * crossBaseLate + g * crossBaseDiffuse
        let a = r * r * powerLate + g * g * powerDiffuse + 2 * r * g * crossLateDiffuse
        let netCap = silent ? 0 : budgetCap(base: powerBase, coefficient: b, power: a)
        // The correction power is capped on its own: a correction that correlates with the base can pass the net ceiling
        // while still being large.
        let correctionCap = silent || a <= 1e-20
            ? 1
            : min(1, (correctionRatio * powerBase / a).squareRoot())
        let target = min(max(min(min(netCap, correctionCap), bandCap), 0), 1)
        let previous = factor
        let next = target < previous
            ? max(target, previous - configuration.budgetDropPerBlock)
            : min(target, previous + configuration.budgetRisePerBlock)
        factor = next
        budgetFactor = next

        // The factor ramps across the block, so a change of t never clicks.
        for index in 0..<(2 * n) {
            let frame = index % n
            let ramp = previous + (next - previous) * Float(frame + 1) / Float(n)
            let value = base[index] + ramp * (r * lateBuffer[index] + g * diffuseBuffer[index])
            output[index] = value.isFinite ? value : base[index]
        }
        blocks &+= 1
        publishCounter += 1
        if publishCounter >= publishInterval {
            publishCounter = 0
            publish()
        }
    }

    /// Publishes a snapshot, at most once every `publishInterval` blocks. A skipped publication never delays the audio.
    private func publish() {
        sequence &+= 1
        var snapshot = HybridEnhancedSnapshot()
        snapshot.sequence = sequence
        snapshot.strategy = configuration.strategy
        snapshot.sampleRate = sampleRate
        snapshot.block = block
        snapshot.latencyFrames = block - 1
        snapshot.wetDelayFrames = block
        snapshot.validSources = late == nil ? 0 : Int(capacity * Float(HybridEnhancedLateField.sourceCount))
        snapshot.lateCapacity = capacity
        snapshot.lateWeight = lateWeight
        snapshot.lateBandMatched = late != nil
        snapshot.diffuseConfidence = diffuse.confidence
        snapshot.diffuseWeight = diffuseWeight
        snapshot.decorrelationMix = diffuse.decorrelationMix
        snapshot.decorrelationGain = diffuse.decorrelationGain
        snapshot.powerBase = powerBase
        snapshot.powerLate = powerLate
        snapshot.powerDiffuse = powerDiffuse
        snapshot.correctionPower = lateWeight * lateWeight * powerLate
            + diffuseWeight * diffuseWeight * powerDiffuse
            + 2 * lateWeight * diffuseWeight * crossLateDiffuse
        snapshot.budgetFactor = budgetFactor
        snapshot.bandFactor = bandFactor
        snapshot.limitingBand = limitingBand
        snapshot.resets = resets
        snapshot.blocks = blocks
        switch configuration.strategy {
        case .bypass: snapshot.fallback = .strategyBypass
        case .late: snapshot.fallback = .lateOnly
        case .diffuse: snapshot.fallback = .diffuseOnly
        case .combined:
            if lastSilent {
                snapshot.fallback = .silence
            } else if late == nil {
                snapshot.fallback = .noLateTail
            } else if diffuseWeight == 0 && diffuse.confidence == 0 {
                snapshot.fallback = .noAmbient
            } else {
                snapshot.fallback = .none
            }
        }
        mailbox.publish(snapshot)
    }

    /// The most recent published snapshot, read off the audio thread. Its version, strategy, powers, factors and the band
    /// that limited the budget are included; `nil` before the first publication.
    func snapshot() -> HybridEnhancedSnapshot? { mailbox.latest().snapshot }

    /// A report for the diagnostics screen, built off the audio thread.
    var diagnostics: String {
        let latest = mailbox.latest()
        guard let snapshot = latest.snapshot else { return "spatial.enhanced.snapshot=unavailable" }
        return snapshot.report() + "\nspatial.enhanced.publications skipped=\(latest.skipped)"
    }

    /// The largest t in [0, 1] whose net power stays under the ceiling and above the floor. The safe set is the
    /// interval around zero bounded by the first roots, not the last: the quadratic is convex, so it can fall under the
    /// floor and rise again. A degenerate quadratic falls back to its linear bound.
    private func budgetCap(base: Float, coefficient: Float, power: Float) -> Float {
        let ceiling = ceilingRatio * base
        let deficit = (1 - floorRatio) * base
        var cap: Float = 1
        if power > 1e-20 {
            let plus = (-coefficient + (coefficient * coefficient + power * ceiling).squareRoot()) / power
            cap = min(cap, max(plus, 0))
            let discriminant = coefficient * coefficient - power * deficit
            if discriminant >= 0 {
                // The smaller root: the first crossing of the floor on the way up from zero.
                let first = (-coefficient - discriminant.squareRoot()) / power
                if first > 0 { cap = min(cap, first) }
            }
        } else if coefficient > 1e-20 {
            cap = min(cap, ceiling / (2 * coefficient))
        } else if coefficient < -1e-20 {
            cap = min(cap, deficit / (-2 * coefficient))
        }
        return cap
    }

    /// Keeps a cross term inside its Cauchy-Schwarz bound: |E<u,v>| <= sqrt(E|u|^2 E|v|^2). The clamp is smooth in
    /// the powers and only trims numerical violations, so it never hides a large inconsistency.
    private func clamped(_ value: Float, _ first: Float, _ second: Float) -> Float {
        let bound = (max(first, 0) * max(second, 0)).squareRoot() * 1.05
        guard bound.isFinite, bound > 0 else { return 0 }
        return min(max(value, -bound), bound)
    }

    var description: String {
        """
        spatial.enhanced=\(configuration.strategy.rawValue) version=\(HybridEnhancedConfiguration.version) derivation=\(HybridEnhancedConfiguration.derivation)
        spatial.enhanced.late capacity=\(capacity) weight=\(lateWeight) partitions=\(late == nil ? "off" : "on")
        \(diffuse.description) weight=\(diffuseWeight)
        spatial.enhanced.budget factor=\(budgetFactor) ceilingDb=\(configuration.addedPowerCeilingDb) correctionDb=\(configuration.correctionCeilingDb) floorDb=\(configuration.cancellationFloorDb) blocks=\(blocks)
        """
    }
}
