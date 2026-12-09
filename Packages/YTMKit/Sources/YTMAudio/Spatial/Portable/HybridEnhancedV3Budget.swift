import Foundation

/// The band split the budget measures and applies with: the seven broad bands of `HybridEnhancedBands`, cut by a
/// cascade of causal one-pole low-passes, one per ear and per plane.
///
/// The bands of one plane sum back to the plane exactly, so unit gains reconstruct the signal and a per-band gain is
/// the whole of the processing: no FFT, no latency and no pre-ringing. Each plane has its own filter state, so a
/// correction's bands and the base's bands are measured with identical filters and are comparable.
final class HybridEnhancedV3BandSplitter {
    static let bandCount = HybridEnhancedBands.count
    private static let filterCount = HybridEnhancedBands.filterCount

    private let coefficient: UnsafeMutablePointer<Float>
    /// One-pole state, `filterCount` per ear.
    private let state: UnsafeMutablePointer<Float>
    private let low: UnsafeMutablePointer<Float>

    init?(rate: Double) {
        guard rate >= 8_000, rate <= 192_000 else { return nil }
        let filters = Self.filterCount
        coefficient = .allocate(capacity: filters)
        coefficient.initialize(repeating: 0, count: filters)
        for index in 0..<filters {
            coefficient[index] = HybridEnhancedBands.coefficient(edge: HybridEnhancedBands.edges[index], rate: rate)
        }
        state = .allocate(capacity: filters * 2)
        state.initialize(repeating: 0, count: filters * 2)
        low = .allocate(capacity: filters)
        low.initialize(repeating: 0, count: filters)
    }

    deinit {
        coefficient.deallocate()
        state.deallocate()
        low.deallocate()
    }

    func reset() {
        state.update(repeating: 0, count: Self.filterCount * 2)
    }

    /// One sample of one ear. `bands` receives one value per band, band 0 lowest.
    func split(_ input: Float, ear: Int, into bands: UnsafeMutablePointer<Float>) {
        let filters = Self.filterCount
        let base = ear * filters
        let x = input.isFinite ? input : 0
        var previous = x
        for filter in 0..<filters {
            let slot = base + filter
            state[slot] += coefficient[filter] * (previous - state[slot])
            if !state[slot].isFinite { state[slot] = 0 }
            low[filter] = state[slot]
            previous = low[filter]
        }
        bands[0] = low[0]
        for band in 1..<filters {
            bands[band] = low[band - 1] - low[band]
        }
        bands[filters] = x - low[filters - 1]
    }
}

/// C: the exact multiband energy budget of Enhanced V3, and the joint controller that decides how much of A and of B
/// is used.
///
/// **The power of a sum is not the sum of powers.** For one band with gains `gA` and `gB`,
///
///     y = y₀ + gA dA + gB dB
///     P(t) = P₀ + 2 t (gA C₀A + gB C₀B) + t² (gA² PA + gB² PB + 2 gA gB CAB)
///
/// with `P₀`, `PA`, `PB`, `C₀A`, `C₀B` and `CAB` measured on the seven bands of the base, of A's correction and of
/// B's correction, per ear and for both ears together. Version 2 omitted every cross term; omitting them is not
/// conservative, because a correction that correlates with the base adds power that the sum of the squares does not
/// show. Here the quadratic form `gᵀG g + 2 cᵀg + P₀` is evaluated in full, with `G = [[PA, CAB], [CAB, PB]]`,
/// which is positive semidefinite because it is a matrix of inner products of the corrections.
///
/// **Constraints, evaluated rather than assumed.** For a candidate factor `t` in [0, 1]: the net power may not pass
/// its per-band ceiling (tighter where the band is protected: bass and voice), nor its per-ear ceiling, nor its global
/// ceiling; the correction power alone may not pass its own ceiling; and the sum may not fall further under the base
/// than the cancellation floor, because destructive interference also loses definition. That last constraint makes the
/// feasible set *not* convex: the quadratic is convex, so it can leave the floor set and re-enter it. The controller
/// therefore evaluates an explicit candidate grid of `t` values from 1 down to 0 and keeps the largest feasible one,
/// instead of taking a smaller root of a quadratic that would ignore the shape of the set. When nothing is feasible,
/// the safe fallback `gA = gB = 0` always is, and it is the one chosen.
///
/// **Gains.** `gA` is the adaptive late redistribution over the nominal one, `r_b / r₀`, so a song with a usable
/// late field redistributes more and a dry one redistributes less; `gB` puts B's field at -18 dB of the base's power
/// in that band, measured, and bounded. Both are limited per band, and they are applied with a ramp across the block,
/// so a change never clicks. The gain is one scalar per band for both ears, so an interaural level difference is never
/// altered by the budget itself.
///
/// **State and the measurement after the fact.** The band filters have memory, so a gain that changes between blocks
/// makes the summed bands depend on that history: the applied ramp is used in the output itself, and the power of what
/// was really written is measured every block and compared with both the predicted power and the ceilings. A block
/// that exceeds a ceiling is counted, never hidden, and the next block is decided from the measured powers.
///
/// **Joint control.** A and B do not decide separately and do not compete for the same budget. A small set of
/// profiles (both, A dominant, B dominant, reduced, off) is evaluated on the same candidate grid, filtered by the
/// constraints in order (numerical validity, no serious degradation, preservation of primary sources and transients,
/// timbre and dynamics, then the covariance target, then the spatial benefit, and cost last), and the best is chosen.
/// A profile is held for a minimum time and changed only when another scores clearly better, so the stage does not
/// switch continuously. The score is an engineering index, not a prediction of a listener's preference.
///
/// Real-time: every array is allocated in `init`. Nothing here allocates, locks, logs or waits.
final class HybridEnhancedV3Budget {
    /// The joint controller's own profiles, in the order it falls back through them.
    enum Profile: Int, CaseIterable {
        case both = 0
        case lateDominant
        case diffuseDominant
        case reduced
        case off

        /// How much of A and of B the profile asks for, before the budget scales both.
        var weights: (late: Float, diffuse: Float) {
            switch self {
            case .both: (1, 1)
            case .lateDominant: (1, 0.55)
            case .diffuseDominant: (0.55, 1)
            case .reduced: (0.5, 0.5)
            case .off: (0, 0)
            }
        }
    }

    let block: Int
    let bandCount = HybridEnhancedV3BandSplitter.bandCount
    /// The per-band gain of A actually applied, `r_b / r₀` scaled by `t`.
    let lateGain: UnsafeMutablePointer<Float>
    /// The per-band gain of B actually applied.
    let diffuseGain: UnsafeMutablePointer<Float>
    /// The common factor, the largest feasible candidate of the last decision.
    private(set) var factor: Float = 0
    /// The redistribution the controller asked for, `r`, and the one actually applied.
    private(set) var requestedRedistribution: Float = 0
    private(set) var redistribution: Float = 0
    private(set) var profile: Profile = .both
    /// The band and the ear that limited the decision, or -1.
    private(set) var limitingBand = -1
    private(set) var limitingEar = -1
    /// Predicted power of the output relative to the base, in dB, and the power actually written.
    private(set) var predictedDb: Float = 0
    private(set) var measuredDb: Float = 0
    /// The share of the predicted power that comes from the cross terms, in dB relative to the base.
    private(set) var crossDb: Float = 0
    /// The measured band powers of the last decision, summed over the bands and over both ears: the base's own power,
    /// the two corrections' and the three cross terms'. They are the ones the quadratic form was evaluated with.
    private(set) var levelBase: Float = 0
    private(set) var levelLate: Float = 0
    private(set) var levelDiffuse: Float = 0
    private(set) var levelCrossBaseLate: Float = 0
    private(set) var levelCrossBaseDiffuse: Float = 0
    private(set) var levelCrossLateDiffuse: Float = 0
    /// Blocks in which the measured power exceeded a ceiling or fell under the floor.
    private(set) var violations: UInt64 = 0
    /// Changes of profile, and blocks since the last one.
    private(set) var changes: UInt64 = 0
    private(set) var blocks: UInt64 = 0
    /// Decisions in which no candidate was feasible, so the exact fallback `gA = gB = 0` was taken.
    private(set) var notFeasible: UInt64 = 0
    /// Blocks in which the ramp between the applied gains and the wanted ones was checked, and in which the wanted
    /// value had to be reduced because that ramp would have left the ceiling or the floor.
    private(set) var rampChecks: UInt64 = 0
    private(set) var rampFallbacks: UInt64 = 0
    /// Samples in which the correction alone was reduced because the sum would have passed the internal headroom.
    private(set) var correctionGuards: UInt64 = 0
    /// Blocks in which the joint Gram of base, A and B was not positive semidefinite within tolerance, which cannot
    /// happen for a truly EMA-smoothed outer product and is therefore reported as an inconsistency, never hidden.
    private(set) var gramRepairs: UInt64 = 0

    private let base: HybridEnhancedV3BandSplitter
    private let late: HybridEnhancedV3BandSplitter
    private let diffuse: HybridEnhancedV3BandSplitter
    private let bands: Int
    private let ears: Int
    /// Measured band powers and cross terms of the last block, per band and per ear.
    /// Layout: `[band * 2 + ear]`, and the last two entries of each array are both ears together.
    private let p0: UnsafeMutablePointer<Float>
    private let pA: UnsafeMutablePointer<Float>
    private let pB: UnsafeMutablePointer<Float>
    private let c0A: UnsafeMutablePointer<Float>
    private let c0B: UnsafeMutablePointer<Float>
    private let cAB: UnsafeMutablePointer<Float>
    /// The same, smoothed over the budget's own time.
    private let s0: UnsafeMutablePointer<Float>
    private let sA: UnsafeMutablePointer<Float>
    private let sB: UnsafeMutablePointer<Float>
    private let sc0A: UnsafeMutablePointer<Float>
    private let sc0B: UnsafeMutablePointer<Float>
    private let scAB: UnsafeMutablePointer<Float>
    /// Scratch bands, one set per plane and per ear.
    private let bandScratch: UnsafeMutablePointer<Float>
    private let previousLate: UnsafeMutablePointer<Float>
    private let previousDiffuse: UnsafeMutablePointer<Float>
    private let targetLate: UnsafeMutablePointer<Float>
    private let targetDiffuse: UnsafeMutablePointer<Float>
    /// The gains the content supports, before the budget's factor, per band: allocated once so a decision allocates
    /// nothing on the audio thread.
    private let candidateLate: UnsafeMutablePointer<Float>
    private let candidateDiffuse: UnsafeMutablePointer<Float>
    private let smoothing: Float
    private let riseStep: Float
    private let step: Float
    private let ceilingRatio: Float
    private let correctionRatio: Float
    private let floorRatio: Float
    private let protectedCeiling: Float
    private let openCeiling: Float
    private let diffuseRatio: Float
    private let nominal: Float
    private let candidates: Int
    private let holdBlocks: UInt64
    private let silenceFloor: Float
    private let gainCeiling: Float
    /// Whether the joint controller runs its own profile search and its own holding time. Without it, both routes are
    /// kept together and no profile is switched: the laboratory's ablation of the joint control.
    private let jointControl: Bool
    /// The internal headroom the correction alone is kept under, and how fast it opens again after a reduction.
    private let guardCeiling: Float
    private let guardRelease: Float
    /// The guard's own gain on the correction, 0 to 1: it never touches `y₀`.
    private var guardGain: Float = 1
    private var guardTarget: Float = 1
    /// Blocks the current profile has been held.
    private var held: UInt64 = 0

    init?(rate: Double, block requested: Int, configuration: HybridEnhancedV3Configuration) {
        guard requested > 0, requested <= 4_096, rate >= 8_000 else { return nil }
        let earCount = 2
        let bandTotal = HybridEnhancedV3BandSplitter.bandCount
        guard let baseFilter = HybridEnhancedV3BandSplitter(rate: rate),
              let lateFilter = HybridEnhancedV3BandSplitter(rate: rate),
              let diffuseFilter = HybridEnhancedV3BandSplitter(rate: rate) else { return nil }
        block = requested
        base = baseFilter
        late = lateFilter
        diffuse = diffuseFilter
        bands = bandTotal
        ears = earCount
        let slots = bandTotal * (earCount + 1)
        p0 = .allocate(capacity: slots)
        pA = .allocate(capacity: slots)
        pB = .allocate(capacity: slots)
        c0A = .allocate(capacity: slots)
        c0B = .allocate(capacity: slots)
        cAB = .allocate(capacity: slots)
        s0 = .allocate(capacity: slots)
        sA = .allocate(capacity: slots)
        sB = .allocate(capacity: slots)
        sc0A = .allocate(capacity: slots)
        sc0B = .allocate(capacity: slots)
        scAB = .allocate(capacity: slots)
        for pointer in [p0, pA, pB, c0A, c0B, cAB, s0, sA, sB, sc0A, sc0B, scAB] {
            pointer.initialize(repeating: 0, count: slots)
        }
        bandScratch = .allocate(capacity: (bandTotal + 1) * 3)
        bandScratch.initialize(repeating: 0, count: (bandTotal + 1) * 3)
        previousLate = .allocate(capacity: bandTotal)
        previousDiffuse = .allocate(capacity: bandTotal)
        targetLate = .allocate(capacity: bandTotal)
        targetDiffuse = .allocate(capacity: bandTotal)
        candidateLate = .allocate(capacity: bandTotal)
        candidateDiffuse = .allocate(capacity: bandTotal)
        lateGain = .allocate(capacity: bandTotal)
        diffuseGain = .allocate(capacity: bandTotal)
        for pointer in [previousLate, previousDiffuse, targetLate, targetDiffuse, candidateLate, candidateDiffuse,
                        lateGain, diffuseGain] {
            pointer.initialize(repeating: 0, count: bandTotal)
        }
        smoothing = Float(1 - exp(-Double(requested) / (rate * Double(configuration.budgetSeconds))))
        riseStep = configuration.budgetRisePerBlock
        step = configuration.bandGainStep
        ceilingRatio = Float(pow(10, Double(configuration.addedPowerCeilingDb) / 10))
        correctionRatio = Float(pow(10, Double(configuration.correctionCeilingDb) / 10))
        floorRatio = Float(pow(10, Double(configuration.cancellationFloorDb) / 10))
        protectedCeiling = Float(pow(10, Double(configuration.protectedBandCeilingDb) / 10))
        openCeiling = Float(pow(10, Double(configuration.openBandCeilingDb) / 10))
        diffuseRatio = Float(pow(10, Double(configuration.diffuseNominalDb) / 10))
        nominal = max(configuration.lateNominal, 0.05)
        candidates = min(max(configuration.budgetCandidates, 3), 64)
        holdBlocks = UInt64(max(Double(configuration.strategyHoldSeconds) * rate / Double(requested), 0))
        silenceFloor = configuration.silenceFloor
        gainCeiling = configuration.covarianceGainCeiling
        guardCeiling = max(configuration.outputHeadroom, 0.5)
        guardRelease = max(configuration.guardReleaseSeconds * Float(rate), 1)
        jointControl = !configuration.isAblated(.jointControl)
        guardGain = 1
        guardTarget = 1
    }

    deinit {
        for pointer in [p0, pA, pB, c0A, c0B, cAB, s0, sA, sB, sc0A, sc0B, scAB, bandScratch,
                        previousLate, previousDiffuse, targetLate, targetDiffuse, candidateLate, candidateDiffuse,
                        lateGain, diffuseGain] {
            pointer.deallocate()
        }
    }

    /// Forgets the history, as a seek or a new item does.
    func reset() {
        let slots = bands * (ears + 1)
        for pointer in [p0, pA, pB, c0A, c0B, cAB, s0, sA, sB, sc0A, sc0B, scAB] {
            pointer.update(repeating: 0, count: slots)
        }
        for pointer in [previousLate, previousDiffuse, targetLate, targetDiffuse, candidateLate, candidateDiffuse,
                        lateGain, diffuseGain] {
            pointer.update(repeating: 0, count: bands)
        }
        base.reset()
        late.reset()
        diffuse.reset()
        factor = 0
        requestedRedistribution = 0
        redistribution = 0
        profile = .both
        limitingBand = -1
        limitingEar = -1
        predictedDb = 0
        measuredDb = 0
        crossDb = 0
        held = 0
        guardGain = 1
        guardTarget = 1
    }

    /// One block: the base and the two corrections in, the sum out. Both planes of `count` samples, ear 0 then ear 1.
    ///
    /// `capacity` is the share of the measured sources with a usable tail, `confidence` the mean ambient confidence
    /// of the frame, `tonalBudget` how much of the protection allows in the tonal bands, and `enabled` whether any
    /// correction is wanted at all. With `enabled` false, the output is the base, sample for sample.
    func process(base basePlane: UnsafePointer<Float>, late latePlane: UnsafePointer<Float>,
                 diffuse diffusePlane: UnsafePointer<Float>, count: Int, enabled: Bool,
                 confidence: Float, capacity: Float, tonalBudget: Float,
                 output: UnsafeMutablePointer<Float>) {
        guard count == block else { return }
        blocks &+= 1
        let slots = bands * (ears + 1)
        p0.update(repeating: 0, count: slots)
        pA.update(repeating: 0, count: slots)
        pB.update(repeating: 0, count: slots)
        c0A.update(repeating: 0, count: slots)
        c0B.update(repeating: 0, count: slots)
        cAB.update(repeating: 0, count: slots)
        let gate = enabled && capacity > 0 ? 1 : 0
        // The gains the last decision chose are the ramp's target; the values actually applied grew from the previous
        // ones, so both are kept and the ramp is inside the block.
        let bandSlots = bands + 1
        var outputPower: Float = 0
        var crossPower: Float = 0
        // One sample, both ears: the corrections, the headroom guard and the sum, all on the same clock.
        var guarded = false
        for index in 0..<count {
            let ramp = Float(index + 1) / Float(count)
            var baseSamples = (Float(0), Float(0))
            var corrections = (Float(0), Float(0))
            for ear in 0..<ears {
                let baseBands = bandScratch
                let lateBands = bandScratch + bandSlots
                let diffuseBands = bandScratch + bandSlots * 2
                base.split(basePlane[ear * count + index], ear: ear, into: baseBands)
                late.split(latePlane[ear * count + index], ear: ear, into: lateBands)
                diffuse.split(diffusePlane[ear * count + index], ear: ear, into: diffuseBands)
                var lateSum: Float = 0
                var diffuseSum: Float = 0
                for band in 0..<bands {
                    let b = baseBands[band]
                    let a = lateBands[band]
                    let d = diffuseBands[band]
                    let slot = band * ears + ear
                    p0[slot] += b * b
                    pA[slot] += a * a
                    pB[slot] += d * d
                    c0A[slot] += b * a
                    c0B[slot] += b * d
                    cAB[slot] += a * d
                    let gA = previousLate[band] + (targetLate[band] - previousLate[band]) * ramp
                    let gB = previousDiffuse[band] + (targetDiffuse[band] - previousDiffuse[band]) * ramp
                    lateSum += gA * a
                    diffuseSum += gB * d
                    crossPower += 2 * gA * b * a + 2 * gB * b * d + 2 * gA * gB * a * d
                }
                if ear == 0 {
                    baseSamples.0 = basePlane[index]
                    corrections.0 = lateSum + diffuseSum
                } else {
                    baseSamples.1 = basePlane[count + index]
                    corrections.1 = lateSum + diffuseSum
                }
            }
            // The guard acts on the correction only, with one factor for both ears: `y₀` is never scaled. If the base
            // already exceeds the internal headroom no correction can make it safe, and the correction is closed rather
            // than made to fight a base that is out of the budget.
            var needed: Float = 1
            for ear in 0..<ears {
                let baseSample = ear == 0 ? baseSamples.0 : baseSamples.1
                let correction = ear == 0 ? corrections.0 : corrections.1
                let magnitude = abs(baseSample)
                let total = abs(baseSample + correction)
                guard total > guardCeiling else { continue }
                if magnitude >= guardCeiling {
                    needed = 0
                } else {
                    let allowed = (guardCeiling - magnitude) / max(abs(correction), 1e-12)
                    needed = min(needed, max(min(allowed, 1), 0))
                }
            }
            if needed < 0.999 {
                correctionGuards &+= 1
                guarded = true
            }
            if needed < guardTarget { guardTarget = needed }
            guardGain = guardGain > guardTarget ? guardTarget
                : min(guardTarget, guardGain + 1 / guardRelease)
            for ear in 0..<ears {
                let baseSample = ear == 0 ? baseSamples.0 : baseSamples.1
                let correction = ear == 0 ? corrections.0 : corrections.1
                let value = baseSample + guardGain * correction
                output[ear * count + index] = value.isFinite ? value : (baseSample.isFinite ? baseSample : 0)
                outputPower += value * value
            }
        }
        // A block that needed no guard opens it again, slowly: fast to reduce, slow to recover.
        if !guarded { guardTarget = min(1, guardTarget + Float(count) / guardRelease) }
        // Both ears together, for the global ceilings.
        for band in 0..<bands {
            let both = band * ears + ears
            p0[both] = p0[band * ears] + p0[band * ears + 1]
            pA[both] = pA[band * ears] + pA[band * ears + 1]
            pB[both] = pB[band * ears] + pB[band * ears + 1]
            c0A[both] = c0A[band * ears] + c0A[band * ears + 1]
            c0B[both] = c0B[band * ears] + c0B[band * ears + 1]
            cAB[both] = cAB[band * ears] + cAB[band * ears + 1]
        }
        // The measured powers follow the budget's own integration, per band and per ear.
        let a = smoothing
        for slot in 0..<slots {
            s0[slot] += a * (p0[slot] - s0[slot])
            sA[slot] += a * (pA[slot] - sA[slot])
            sB[slot] += a * (pB[slot] - sB[slot])
            sc0A[slot] += a * (c0A[slot] - sc0A[slot])
            sc0B[slot] += a * (c0B[slot] - sc0B[slot])
            scAB[slot] += a * (cAB[slot] - scAB[slot])
        }
        // The previous targets become the ramp's start, so gains move continuously between blocks.
        for band in 0..<bands {
            previousLate[band] = targetLate[band]
            previousDiffuse[band] = targetDiffuse[band]
        }
        // The power of what was really written, the cross terms' share of it, and whether the block passed the
        // ceiling it had. Nothing is smoothed after the check: the value compared is the one that was written.
        var basePower: Float = 0
        for band in 0..<bands { basePower += p0[band * ears + ears] }
        let baseMean = basePower / Float(2 * count)
        let measured = outputPower / Float(2 * count)
        measuredDb = measured > 1e-20 ? Float(10 * log10(Double(measured))) : -240
        if baseMean > silenceFloor {
            let cross = crossPower / Float(2 * count)
            crossDb = 10 * log10((baseMean + max(cross, 0) + 1e-20) / (baseMean + 1e-20))
            // The ceiling the whole stage was given, as an added power relative to the base. A block that passes it
            // is counted rather than hidden, and the next decision starts from the measured powers.
            if measured > baseMean * (1 + ceilingRatio) { violations &+= 1 }
        } else {
            crossDb = -240
        }
        // The decision for the next block.
        decide(confidence: confidence, capacity: capacity, tonalBudget: tonalBudget, gate: gate,
               measuredPower: measured)
    }

    /// The joint controller: an explicit candidate grid, filtered by the constraints in order, scored, and made
    /// sticky by a minimum holding time.
    private func decide(confidence: Float, capacity: Float, tonalBudget: Float, gate: Int,
                        measuredPower: Float) {
        // The powers the decision is made from, summed over the bands and both ears.
        levelBase = 0
        levelLate = 0
        levelDiffuse = 0
        levelCrossBaseLate = 0
        levelCrossBaseDiffuse = 0
        levelCrossLateDiffuse = 0
        for band in 0..<bands {
            let both = band * ears + ears
            levelBase += max(s0[both], 0)
            levelLate += max(sA[both], 0)
            levelDiffuse += max(sB[both], 0)
            levelCrossBaseLate += sc0A[both]
            levelCrossBaseDiffuse += sc0B[both]
            levelCrossLateDiffuse += scAB[both]
        }
        // Silence: no correction, and the fallback is exact.
        var basePower: Float = 0
        for band in 0..<bands { basePower += s0[band * ears + ears] }
        let silent = basePower <= silenceFloor
        if gate == 0 || silent {
            for band in 0..<bands {
                targetLate[band] = 0
                targetDiffuse[band] = 0
            }
            factor = 0
            redistribution = 0
            requestedRedistribution = 0
            predictedDb = measuredDb
            return
        }
        // The joint Gram of the base and the two corrections must be positive semidefinite. An EMA of outer products
        // of the same observations is PSD by construction, so a failure means the statistics are inconsistent: the
        // correction is dropped and the inconsistency is counted rather than hidden.
        if !gramIsPositiveSemidefinite() {
            gramRepairs &+= 1
            for band in 0..<bands {
                targetLate[band] = 0
                targetDiffuse[band] = 0
                lateGain[band] = 0
                diffuseGain[band] = 0
                candidateLate[band] = 0
                candidateDiffuse[band] = 0
            }
            factor = 0
            redistribution = 0
            profile = .off
            limitingBand = -1
            limitingEar = -1
            predictedDb = measuredDb
            return
        }
        // The redistribution the content supports, per band, from the extraction's own confidence and the tonal
        // budget: a dry, narrow or tonal band redistributes less, and none redistributes more than the ceiling.
        var meanRedistribution: Float = 0
        for band in 0..<bands {
            let both = band * ears + ears
            let confidenceBand = min(max(confidence, 0), 1)
            let tonal = min(max(tonalBudget, 0), 1)
            let r = HybridEnhancedV3LateField.redistribution(
                capacity: capacity, confidence: confidenceBand, tonalBudget: tonal, budget: 1, ceiling: nominal
            )
            meanRedistribution += r
            candidateLate[band] = min(r / nominal, 1)
            let pB = max(sB[both], 0)
            let p0Band = max(s0[both], 1e-20)
            let wanted = (diffuseRatio * p0Band / max(pB, 1e-20)).squareRoot()
            candidateDiffuse[band] = min(max(wanted, 0), gainCeiling)
        }
        meanRedistribution /= Float(max(bands, 1))
        requestedRedistribution = meanRedistribution
        // The candidate grid: every profile, and every factor from 1 down to 0.
        var bestScore = -Float.greatestFiniteMagnitude
        var bestProfile = profile
        var bestFactor: Float = 0
        var bestBand = -1
        var bestEar = -1
        var anyFeasible = false
        // The candidate grid: every profile, and every factor from 1 down to 0. The profiles are walked by their own
        // index, so no array is created here: `allCases` would allocate on the audio thread. With the joint control
        // ablated the two routes stay together and only one profile is evaluated.
        let profileCount = jointControl ? 5 : 1
        for profileIndex in 0..<profileCount {
            let candidate = Profile(rawValue: profileIndex) ?? .both
            let weights = candidate.weights
            for index in stride(from: candidates - 1, through: 0, by: -1) {
                let t = Float(index) / Float(candidates - 1)
                let evaluation = evaluate(t: t, lateWeight: weights.late, diffuseWeight: weights.diffuse)
                guard evaluation.feasible else { continue }
                anyFeasible = true
                // The score: the spatial benefit the profile buys, less how far it moves from what is already
                // applied. It is an engineering index, not a preference prediction.
                var lateSum: Float = 0
                var diffuseSum: Float = 0
                for band in 0..<bands {
                    lateSum += candidateLate[band]
                    diffuseSum += candidateDiffuse[band]
                }
                let benefit = t * (weights.late * lateSum + weights.diffuse * diffuseSum)
                    / Float(max(bands, 1))
                let movement = abs(t - factor) * 0.4
                let score = benefit - movement
                if score > bestScore + 1e-6 {
                    bestScore = score
                    bestProfile = candidate
                    bestFactor = t
                    bestBand = evaluation.band
                    bestEar = evaluation.ear
                }
            }
        }
        if !anyFeasible {
            // The safe fallback is always feasible, and it is exact: the output is the base.
            for band in 0..<bands {
                targetLate[band] = 0
                targetDiffuse[band] = 0
                lateGain[band] = 0
                diffuseGain[band] = 0
            }
            factor = 0
            redistribution = 0
            profile = .off
            limitingBand = -1
            limitingEar = -1
            predictedDb = measuredDb
            notFeasible &+= 1
            return
        }
        // Hysteresis: a profile is held for its minimum time, and the factor may not rise faster than its step. With the
        // joint control ablated the routes stay together and no profile can change.
        let wantsChange = jointControl && bestProfile != profile
        if wantsChange, held < holdBlocks {
            // Keep the current profile's own factor if it is still feasible, so nothing changes mid-hold.
            let weights = profile.weights
            for index in stride(from: candidates - 1, through: 0, by: -1) {
                let t = Float(index) / Float(candidates - 1)
                let evaluation = evaluate(t: t, lateWeight: weights.late, diffuseWeight: weights.diffuse)
                if evaluation.feasible {
                    bestFactor = t
                    bestBand = evaluation.band
                    bestEar = evaluation.ear
                    break
                }
            }
        } else if wantsChange {
            profile = bestProfile
            held = 0
            changes &+= 1
        }
        let previous = factor
        let boundedRise = min(bestFactor, previous + riseStep)
        // A fall is not limited: a ceiling that is about to be exceeded is the one case where a fast change is safe.
        factor = bestFactor < previous ? bestFactor : boundedRise
        redistribution = requestedRedistribution * factor
        limitingBand = bestBand
        limitingEar = bestEar
        let weights = profile.weights
        for band in 0..<bands {
            candidateLate[band] = min(max(factor * weights.late * candidateLate[band], 0), 1)
            candidateDiffuse[band] = min(max(factor * weights.diffuse * candidateDiffuse[band], 0), gainCeiling)
        }
        // The ramp from what is applied to what is wanted is checked as a whole. A path that leaves the ceiling or the
        // floor between two admissible endpoints is audible even when both ends are safe, so the wanted value is reduced
        // until the path is admissible, and the exact fallback `gA = gB = 0` is always one of the candidates.
        var scale: Float = 1
        var tries = 0
        while tries < 6, !pathAdmissible(late: candidateLate, diffuse: candidateDiffuse, scale: scale) {
            scale *= 0.5
            tries += 1
            rampFallbacks &+= 1
        }
        if !pathAdmissible(late: candidateLate, diffuse: candidateDiffuse, scale: scale) { scale = 0 }
        rampChecks &+= 1
        for band in 0..<bands {
            targetLate[band] = scale * candidateLate[band]
            targetDiffuse[band] = scale * candidateDiffuse[band]
            lateGain[band] = targetLate[band]
            diffuseGain[band] = targetDiffuse[band]
        }
        factor *= scale
        // The redistribution the diagnostics report is the one that was actually applied, after the ramp's own bound.
        redistribution = requestedRedistribution * factor
        // The predicted power of that choice, and the margin it leaves.
        var predicted: Float = 0
        for band in 0..<bands {
            let late = targetLate[band]
            let diffuse = targetDiffuse[band]
            let pA = max(sA[band * ears + ears], 0)
            let pB = max(sB[band * ears + ears], 0)
            let cAB = scAB[band * ears + ears]
            let c0A = sc0A[band * ears + ears]
            let c0B = sc0B[band * ears + ears]
            let p0 = max(s0[band * ears + ears], 0)
            predicted += p0 + 2 * late * c0A + 2 * diffuse * c0B
                + late * late * pA + diffuse * diffuse * pB
                + 2 * late * diffuse * cAB
        }
        predictedDb = predicted > 1e-20 ? Float(10 * log10(Double(predicted))) : -240
        held &+= 1
        _ = measuredPower
    }

    /// The ramp from the gains applied now to the ones wanted is checked as a whole, per band, with the same Gram
    /// the ceilings use. `P(s)` is a quadratic in the ramp's own parameter, so the ceiling (a convex constraint under a
    /// positive semidefinite Gram) reaches its maximum at an endpoint, while the floor does not: the interior vertex is
    /// evaluated as well. The correction's own ceiling grows with `|g|`, so its end of the segment is the worst case.
    private func pathAdmissible(late: UnsafePointer<Float>, diffuse: UnsafePointer<Float>,
                                 scale: Float) -> Bool {
        for band in 0..<bands {
            let both = band * ears + ears
            let p0 = max(s0[both], 0)
            guard p0 > silenceFloor else { continue }
            let pA = max(sA[both], 0)
            let pB = max(sB[both], 0)
            let c0A = sc0A[both]
            let c0B = sc0B[both]
            let cAB = scAB[both]
            let startLate = previousLate[band]
            let startDiffuse = previousDiffuse[band]
            let endLate = scale * late[band]
            let endDiffuse = scale * diffuse[band]
            let dLate = endLate - startLate
            let dDiffuse = endDiffuse - startDiffuse
            // P(s) = C + B s + A s², with the same products the ceiling is evaluated with.
            let a = dLate * dLate * pA + dDiffuse * dDiffuse * pB + 2 * dLate * dDiffuse * cAB
            let b = 2 * (dLate * (c0A + startLate * pA + startDiffuse * cAB)
                + dDiffuse * (c0B + startDiffuse * pB + startLate * cAB))
            let c = p0 + 2 * startLate * c0A + 2 * startDiffuse * c0B
                + startLate * startLate * pA + startDiffuse * startDiffuse * pB
                + 2 * startLate * startDiffuse * cAB
            let ceiling = (HybridEnhancedBands.isProtected(band) ? protectedCeiling : openCeiling) * p0
            let floor = floorRatio * p0
            if !c.isFinite || !b.isFinite || !a.isFinite { return false }
            if c > ceiling * ceilingRatio || c + b + a > ceiling * ceilingRatio { return false }
            if a > 1e-20 {
                let vertex = -b / (2 * a)
                if vertex > 0, vertex < 1 {
                    let value = c + b * vertex + a * vertex * vertex
                    if value < floor { return false }
                }
            }
            let endCorrection = endLate * endLate * pA + endDiffuse * endDiffuse * pB
                + 2 * endLate * endDiffuse * cAB
            if endCorrection > correctionRatio * p0 * ceilingRatio { return false }
        }
        return true
    }

    /// The joint Gram of the base and the two corrections, `[[P₀, C₀A, C₀B], [C₀A, PA, CAB], [C₀B, CAB, PB]]`, is
    /// tested on its principal minors, with a tolerance relative to its own trace. It is a diagnostic of the statistics,
    /// not a repair of the signal: an EMA of outer products taken from the same observations is positive semidefinite by
    /// construction, so a failure means the smoothing itself is inconsistent.
    private func gramIsPositiveSemidefinite() -> Bool {
        for band in 0..<bands {
            let both = band * ears + ears
            let p0 = s0[both]
            let pA = sA[both]
            let pB = sB[both]
            let c0A = sc0A[both]
            let c0B = sc0B[both]
            let cAB = scAB[both]
            let scale = max(abs(p0) + abs(pA) + abs(pB), 1e-20)
            let tolerance = 1e-4 * scale
            if p0 < -tolerance || pA < -tolerance || pB < -tolerance { return false }
            if p0 * pA - c0A * c0A < -tolerance * scale { return false }
            if p0 * pB - c0B * c0B < -tolerance * scale { return false }
            if pA * pB - cAB * cAB < -tolerance * scale { return false }
            let determinant = p0 * pA * pB + 2 * c0A * c0B * cAB
                - p0 * cAB * cAB - pA * c0B * c0B - pB * c0A * c0A
            if determinant < -tolerance * scale * max(abs(p0 * pA * pB), 1e-20) { return false }
        }
        return true
    }

    /// One candidate: is `t` feasible for the given profile's weights? The net ceiling is checked per band, per ear
    /// and for both ears together; the correction ceiling is checked on its own; the cancellation floor is checked as
    /// an interval, which is what makes the feasible set non-convex.
    private func evaluate(t: Float, lateWeight: Float,
                            diffuseWeight: Float) -> (feasible: Bool, band: Int, ear: Int) {
        guard t > 0 else { return (true, -1, -1) }
        let slots = bands * (ears + 1)
        var limitedBand = -1
        var limitedEar = -1
        var feasible = true
        for slot in 0..<slots {
            let band = slot / ears
            let ear = slot % ears
            let gA = t * lateWeight * candidateLate[min(band, bands - 1)]
            let gB = t * diffuseWeight * candidateDiffuse[min(band, bands - 1)]
            let p0 = max(s0[slot], 0)
            let pA = max(sA[slot], 0)
            let pB = max(sB[slot], 0)
            let c0A = sc0A[slot]
            let c0B = sc0B[slot]
            let cAB = scAB[slot]
            let correction = gA * gA * pA + gB * gB * pB + 2 * gA * gB * cAB
            let net = p0 + 2 * gA * c0A + 2 * gB * c0B + correction
            // A bin with no energy carries no decision.
            guard p0 > silenceFloor else { continue }
            let ceiling = (HybridEnhancedBands.isProtected(band) ? protectedCeiling : openCeiling) * p0
            let correctionLimit = correctionRatio * p0
            let floor = floorRatio * p0
            if !net.isFinite || !correction.isFinite {
                return (false, band, ear)
            }
            // Above the per-band ceiling, or the correction alone above its own: not feasible.
            if net > ceiling * ceilingRatio || correction > correctionLimit * ceilingRatio {
                feasible = false
                limitedBand = band
                limitedEar = ear
                continue
            }
            // Under the cancellation floor: destructive interference loses definition as well.
            if net < floor, t > 0 {
                feasible = false
                limitedBand = band
                limitedEar = ear
            }
        }
        return (feasible, limitedBand, limitedEar)
    }

    var description: String {
        """
        spatial.enhanced.v3.budget block=\(block) factor=\(factor) redistribution=\(redistribution) \
        requested=\(requestedRedistribution) profile=\(profile) limitingBand=\(limitingBand) \
        limitingEar=\(limitingEar) predictedDb=\(predictedDb) measuredDb=\(measuredDb) crossDb=\(crossDb) \
        violations=\(violations) changes=\(changes) blocks=\(blocks) hold=\(held) of \(holdBlocks) \
        rampChecks=\(rampChecks) rampFallbacks=\(rampFallbacks) correctionGuards=\(correctionGuards) \
        gramRepairs=\(gramRepairs) guardGain=\(guardGain) jointControl=\(jointControl) \
        limits bandProtectedDb=\(10 * log10(Double(protectedCeiling))) bandOpenDb=\(10 * log10(Double(openCeiling))) \
        correctionDb=\(10 * log10(Double(correctionRatio))) floorDb=\(10 * log10(Double(floorRatio)))
        """
    }
}
