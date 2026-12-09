import Foundation

/// Hybrid Externalization Enhanced V3: A's redistributed late field and B's covariance-matched ambient, added to
/// Hybrid Externalization's own wet under one exact budget.
///
///     y[n] = y₀[n] + Σ_b (gA_b dA_b[n] + gB_b dB_b[n])
///
/// `y₀` is Hybrid Externalization's wet, untouched: it is not passed through the decorrelator, through a new
/// equalisation, through a reverb or through a spatial matrix. `dA` is A's late correction, rendered on the same four
/// buses H renders; `dB` is B's field: the coherent part of the covariance transform, synthesised once, plus the residual
/// that the transform could not reach, mixed in the time domain on the samples it processes. With every correction at
/// zero the output is `y₀` sample for sample.
///
/// **One clock, and no extra window.** A frame's region is emitted from the sample that completes it, and the renderer's
/// own field starts at the sample it is given, so the three branches are all `fftSize - 1` behind the input and the
/// corrections are summed on the same frame as the base. The residual is deliberately not re-analysed: the backend filters
/// the ambient plane this stage's own synthesis produced, and the residual mixer shapes those same samples, so the residual
/// carries no analysis window of its own. `residualAudioLagFrames` is therefore zero, and the only lag left is the lag of
/// the statistics, which are causal EMAs and are reported as `estimationLagFrames`.
///
/// **What runs.** One shared analyser, one extraction, one protection mask, one late field, one residual backend, one
/// covariance renderer, one time-domain residual mixer and one budget. Each has one job; they are not a chain of
/// cumulative spatial effects. The late field and the residual backend are prepared off the render thread, and a strategy
/// change resets the state the new strategy did not keep rather than resuming an old tail.
///
/// **Real-time.** Every allocation happens in `init`, on the thread that builds the stage. `process` allocates nothing,
/// takes no lock it can wait on, builds no string, reads no file and logs nothing. A publication is skipped when the
/// mailbox is busy, which never delays the audio.
final class HybridEnhancedV3Stage {
    /// Why the stage was reset, for the diagnostics: each reason is counted separately.
    enum ResetReason: Int {
        case seek = 0
        case load
        case route
        case stage
        case configuration
    }

    let configuration: HybridEnhancedV3Configuration
    let block: Int
    /// Latency of the field itself, in frames. The stage adds no further delay, and the residual none at all.
    let latencyFrames: Int
    /// Energy share of the measured sources with a usable late tail.
    let capacity: Float
    let identifier: String
    /// The lag of the statistics, in frames: a causal EMA looks at the past and never delays the audio.
    let estimationLagFrames: Int

    private let analyzer: HybridEnhancedV3Analyzer
    private let extractor: HybridEnhancedV3Extractor
    private let protection: HybridEnhancedV3Protection
    private let layout: HybridEnhancedV3BandLayout
    private let covariance: HybridEnhancedV3CovarianceRenderer?
    private let budget: HybridEnhancedV3Budget
    private let late: PartitionedBRIRRenderer?
    /// Every backend is prepared here, on the thread that allocates these resources, so the laboratory's choice of
    /// backend is the backend that actually runs: a strategy never renders with another one's generator.
    private let allpassBackend: HybridEnhancedV3ResidualBackend?
    private let quasiBackend: HybridEnhancedV3ResidualBackend?
    private let velvetBackend: HybridEnhancedV3ResidualBackend?
    private let darkCrossBackend: HybridEnhancedV3ResidualBackend?
    private let darkJitterBackend: HybridEnhancedV3ResidualBackend?
    private let resonatorBackend: HybridEnhancedV3ResidualBackend?
    private let residualMixer: HybridEnhancedV3ResidualMixer?
    private let lateField: HybridEnhancedV3LateField.Prepared
    /// Precomputed off the audio thread, so a publication never builds a string or hashes one.
    private let kernelName: String
    private let kernelHash: UInt32
    private let brirHash: UInt32
    private let validSourceCount: Int

    private let lateBuffer: UnsafeMutablePointer<Float>
    private let coherentBuffer: UnsafeMutablePointer<Float>
    private let residualBuffer: UnsafeMutablePointer<Float>
    private let mixedBuffer: UnsafeMutablePointer<Float>
    private let diffuseBuffer: UnsafeMutablePointer<Float>
    private let lock = RenderHandoff()
    private var requestedStrategy: HybridEnhancedV3Configuration.Strategy
    private(set) var strategy: HybridEnhancedV3Configuration.Strategy
    private var lastSilent = false
    private var meanConfidence: Float = 0
    private var meanTonal: Float = 1
    private var meanPrimary: Float = 0
    private var meanAmbient: Float = 0
    private var meanCoherence: Float = 0
    private var lastResidualShare: Float = 0
    private let mailbox = HybridEnhancedV3Mailbox()
    private let publishInterval = 32
    private var publishCounter = 0
    private var sequence: UInt64 = 0
    private(set) var resets: UInt64 = 0
    private(set) var blocks: UInt64 = 0
    private(set) var frames: UInt64 = 0
    private(set) var fallbacks: UInt64 = 0
    private var resetCounts = [UInt64](repeating: 0, count: 5)
    private var fallbackCounts = [UInt64](repeating: 0, count: 7)

    /// `pairs` holds FL, FR, C, SL and SR at the render rate, in the renderer's order. `identifier` names the set
    /// and the kernels, so a report says which measured data a snapshot came from.
    init?(pairs: [[Float]], taps: Int, rate: Double, block: Int, identifier: String,
          configuration requested: HybridEnhancedV3Configuration = HybridEnhancedV3Configuration()) {
        let settings = requested.sanitized
        guard block > 0, block <= 4_096, rate >= 8_000, rate <= 192_000, taps >= 256,
              pairs.count >= 5, pairs.allSatisfy({ $0.count >= taps * 2 }) else { return nil }
        guard let analyzer = HybridEnhancedV3Analyzer(fftSize: settings.fftSize, hop: settings.hop, rate: rate),
              let extractor = HybridEnhancedV3Extractor(bins: analyzer.bins, fftSize: analyzer.fftSize,
                                                        hop: analyzer.hop, sampleRate: rate,
                                                        configuration: settings),
              let layout = HybridEnhancedV3BandLayout(bins: analyzer.bins, sampleRate: rate,
                                                      fftSize: analyzer.fftSize, count: settings.bandCount,
                                                      lowHz: settings.bandLowHz, highHz: settings.bandHighHz),
              let protection = HybridEnhancedV3Protection(bins: analyzer.bins, sampleRate: rate,
                                                         fftSize: analyzer.fftSize, hop: analyzer.hop,
                                                         layout: layout, configuration: settings),
              let budget = HybridEnhancedV3Budget(rate: rate, block: block, configuration: settings)
        else { return nil }
        // The stage must consume at most one analysis hop per block: a bigger block would run two frames inside one
        // block and the second would overwrite the region the first had not finished being read from.
        guard block <= analyzer.hop else { return nil }
        let residuals = HybridEnhancedV3Residual.makeAll(rate: rate, configuration: settings)
        // FL, FR, SL and SR: the sources Hybrid Externalization renders, in its order.
        let prepared = HybridEnhancedV3LateField.prepare(
            sources: [pairs[0], pairs[1], pairs[3], pairs[4]], taps: taps, rate: rate, settings: settings,
            identifier: identifier
        )
        self.configuration = settings
        self.block = block
        self.identifier = identifier
        capacity = prepared.capacity
        lateField = prepared
        kernelName = "\(identifier)-late-\(prepared.entries.count)"
        kernelHash = Self.hash(prepared.manifest)
        brirHash = Self.hash(identifier)
        validSourceCount = prepared.valid.filter { $0 }.count
        estimationLagFrames = Int(Double(settings.covarianceSeconds) * rate)
        self.analyzer = analyzer
        self.extractor = extractor
        self.protection = protection
        self.layout = layout
        self.budget = budget
        allpassBackend = residuals.allpass
        quasiBackend = residuals.quasiAllpass
        velvetBackend = residuals.velvet
        darkCrossBackend = residuals.darkVelvetCross
        darkJitterBackend = residuals.darkVelvetJitter
        resonatorBackend = residuals.resonator
        late = prepared.capacity > 0
            ? PartitionedBRIRRenderer(filters: prepared.corrections, taps: taps, block: block)
            : nil
        covariance = HybridEnhancedV3CovarianceRenderer(
            pairs: pairs, taps: taps, bins: analyzer.bins, fftSize: analyzer.fftSize, rate: rate,
            configuration: settings
        )
        // The mixer is always built, so a live switch to a strategy that wants a residual finds it: it costs one band
        // splitter and seven transforms, and it is idle when no strategy uses it.
        residualMixer = HybridEnhancedV3ResidualMixer(rate: rate, block: block, configuration: settings)
        latencyFrames = analyzer.latencyFrames
        lateBuffer = .allocate(capacity: 2 * block)
        lateBuffer.initialize(repeating: 0, count: 2 * block)
        coherentBuffer = .allocate(capacity: 2 * block)
        coherentBuffer.initialize(repeating: 0, count: 2 * block)
        residualBuffer = .allocate(capacity: 2 * block)
        residualBuffer.initialize(repeating: 0, count: 2 * block)
        mixedBuffer = .allocate(capacity: 2 * block)
        mixedBuffer.initialize(repeating: 0, count: 2 * block)
        diffuseBuffer = .allocate(capacity: 2 * block)
        diffuseBuffer.initialize(repeating: 0, count: 2 * block)
        requestedStrategy = settings.strategy
        strategy = settings.strategy
    }

    deinit {
        lateBuffer.deallocate()
        coherentBuffer.deallocate()
        residualBuffer.deallocate()
        mixedBuffer.deallocate()
        diffuseBuffer.deallocate()
    }

    /// The strategy the laboratory asks for. A change resets what the old strategy left behind, because a branch that
    /// was not running has stale state and resuming its old tail would be wrong.
    func setStrategy(_ value: HybridEnhancedV3Configuration.Strategy) {
        lock.enterControl()
        requestedStrategy = value
        lock.leave()
    }

    /// Forgets every tail, as a seek, a load, a route change or a rebuild does. Preallocated state only.
    func reset(_ reason: ResetReason = .seek) {
        resets &+= 1
        resetCounts[reason.rawValue] &+= 1
        analyzer.reset()
        extractor.reset()
        protection.reset()
        covariance?.reset()
        budget.reset()
        late?.reset()
        allpassBackend?.reset()
        quasiBackend?.reset()
        velvetBackend?.reset()
        darkCrossBackend?.reset()
        darkJitterBackend?.reset()
        resonatorBackend?.reset()
        residualMixer?.reset()
        lateBuffer.update(repeating: 0, count: 2 * block)
        coherentBuffer.update(repeating: 0, count: 2 * block)
        residualBuffer.update(repeating: 0, count: 2 * block)
        mixedBuffer.update(repeating: 0, count: 2 * block)
        diffuseBuffer.update(repeating: 0, count: 2 * block)
        meanConfidence = 0
        meanTonal = 1
        meanPrimary = 0
        meanAmbient = 0
        meanCoherence = 0
        lastResidualShare = 0
        lastSilent = false
    }

    /// One block. `left` and `right` are the block's input, `sides` H's four source planes (FL, FR, SL, SR), `base`
    /// H's wet (two planes) and `output` receives Enhanced's wet (two planes). Every plane is `block` frames long.
    func process(left: UnsafePointer<Float>, right: UnsafePointer<Float>, sides: UnsafePointer<Float>,
                 base: UnsafePointer<Float>, output: UnsafeMutablePointer<Float>) {
        let n = block
        if lock.tryEnter() {
            let wanted = requestedStrategy
            lock.leave()
            if wanted != strategy {
                strategy = wanted
                reset(.stage)
            }
        }
        blocks &+= 1
        // The bypass is the null test: H's wet, sample for sample, with nothing added.
        if strategy == .bypass || strategy == .reference {
            for index in 0..<(2 * n) {
                output[index] = base[index]
            }
            lastResidualShare = 0
            publishCounter += 1
            if publishCounter >= publishInterval {
                publishCounter = 0
                publish()
            }
            return
        }
        let useLate = strategy.usesLate && late != nil
        let useAmbient = strategy.usesAmbient && covariance != nil
        let backend = self.backend(for: strategy.residual)
        let useResidual = useAmbient && strategy.usesResidual && backend != nil && residualMixer != nil
        if useLate, let late {
            late.process(sources: sides, count: n, left: lateBuffer, right: lateBuffer + n)
        } else {
            lateBuffer.update(repeating: 0, count: 2 * n)
        }
        for index in 0..<n {
            if analyzer.pushInput(left[index], right[index]) { runFrame(useAmbient: useAmbient) }
            var ambientL: Float = 0
            var ambientR: Float = 0
            analyzer.pullAmbient(&ambientL, &ambientR)
            if useResidual, let backend {
                let z = backend.process(ambientL, ambientR)
                residualBuffer[index] = z.left.isFinite ? z.left : 0
                residualBuffer[n + index] = z.right.isFinite ? z.right : 0
            } else {
                residualBuffer[index] = 0
                residualBuffer[n + index] = 0
            }
            var fieldL: Float = 0
            var fieldR: Float = 0
            analyzer.pullOutput(&fieldL, &fieldR)
            coherentBuffer[index] = useAmbient && fieldL.isFinite ? fieldL : 0
            coherentBuffer[n + index] = useAmbient && fieldR.isFinite ? fieldR : 0
        }
        // The residual is shaped here, on the very samples the backend produced, so no analysis window is added.
        if useResidual, let residualMixer, let covariance {
            residualMixer.process(UnsafePointer(residualBuffer), UnsafePointer(residualBuffer + n), count: n,
                                  target: UnsafePointer(covariance.residualTarget),
                                  permission: UnsafePointer(protection.bandPermission), output: mixedBuffer)
        } else {
            mixedBuffer.update(repeating: 0, count: 2 * n)
        }
        var residualPower: Float = 0
        var fieldPower: Float = 0
        for index in 0..<(2 * n) {
            let value = coherentBuffer[index] + mixedBuffer[index]
            diffuseBuffer[index] = value.isFinite ? value : 0
            residualPower += mixedBuffer[index] * mixedBuffer[index]
            fieldPower += diffuseBuffer[index] * diffuseBuffer[index]
        }
        lastResidualShare = fieldPower > 1e-20 ? min(max(residualPower / fieldPower, 0), 1) : 0
        budget.process(base: base, late: UnsafePointer(lateBuffer), diffuse: UnsafePointer(diffuseBuffer),
                       count: n, enabled: useLate || useAmbient, confidence: meanConfidence,
                       capacity: capacity, tonalBudget: meanTonal, output: output)
        if budget.factor == 0 { lastSilent = true } else { lastSilent = false }
        publishCounter += 1
        if publishCounter >= publishInterval {
            publishCounter = 0
            publish()
        }
    }

    /// One analysed frame: the extraction, the protection and B's coherent field, all on the same spectra and instant.
    private func runFrame(useAmbient: Bool) {
        frames &+= 1
        let bins = analyzer.bins
        extractor.analyse(leftRe: UnsafePointer(analyzer.inputLeftRe),
                          leftIm: UnsafePointer(analyzer.inputLeftIm),
                          rightRe: UnsafePointer(analyzer.inputRightRe),
                          rightIm: UnsafePointer(analyzer.inputRightIm),
                          layout: layout)
        var power: Float = 0
        var confidence: Float = 0
        var primary: Float = 0
        var ambient: Float = 0
        var coherence: Float = 0
        for bin in 0..<bins {
            power += extractor.slowPower[bin]
            confidence += extractor.confidence[bin]
            coherence += extractor.coherence[bin]
            ambient += extractor.ambientLeftRe[bin] * extractor.ambientLeftRe[bin]
                + extractor.ambientLeftIm[bin] * extractor.ambientLeftIm[bin]
                + extractor.ambientRightRe[bin] * extractor.ambientRightRe[bin]
                + extractor.ambientRightIm[bin] * extractor.ambientRightIm[bin]
        }
        let scale = Float(max(bins, 1))
        meanConfidence = confidence / scale
        meanCoherence = coherence / scale
        meanAmbient = ambient / scale
        meanPrimary = max(power / scale - meanAmbient, 0)
        let silent = power / scale <= configuration.silenceFloor
        lastSilent = silent
        protection.process(coherence: UnsafePointer(extractor.coherence),
                           centred: UnsafePointer(extractor.centred),
                           flux: UnsafePointer(extractor.flux),
                           tonality: UnsafePointer(extractor.tonality),
                           lateral: UnsafePointer(extractor.lateralEvidence),
                           confidence: UnsafePointer(extractor.confidence),
                           power: UnsafePointer(extractor.slowPower), isSilent: silent)
        var tonal: Float = 0
        for band in 0..<protection.bandCount { tonal += protection.bandTonal[band] }
        meanTonal = protection.bandCount > 0 ? tonal / Float(protection.bandCount) : 1
        // The ambient's spectra are what the residual backend reads; B's coherent field is written over the output
        // spectra by the renderer.
        for bin in 0..<bins {
            analyzer.ambientLeftRe[bin] = extractor.ambientLeftRe[bin]
            analyzer.ambientLeftIm[bin] = extractor.ambientLeftIm[bin]
            analyzer.ambientRightRe[bin] = extractor.ambientRightRe[bin]
            analyzer.ambientRightIm[bin] = extractor.ambientRightIm[bin]
        }
        if useAmbient, let covariance {
            covariance.process(ambientLeftRe: UnsafePointer(extractor.ambientLeftRe),
                                ambientLeftIm: UnsafePointer(extractor.ambientLeftIm),
                                ambientRightRe: UnsafePointer(extractor.ambientRightRe),
                                ambientRightIm: UnsafePointer(extractor.ambientRightIm),
                                covariance: UnsafePointer(extractor.ambientCovariance),
                                confidence: UnsafePointer(extractor.confidence),
                                permission: UnsafePointer(protection.permission),
                                outLeftRe: analyzer.outputLeftRe, outLeftIm: analyzer.outputLeftIm,
                                outRightRe: analyzer.outputRightRe, outRightIm: analyzer.outputRightIm)
        } else {
            analyzer.outputLeftRe.update(repeating: 0, count: bins)
            analyzer.outputLeftIm.update(repeating: 0, count: bins)
            analyzer.outputRightRe.update(repeating: 0, count: bins)
            analyzer.outputRightIm.update(repeating: 0, count: bins)
        }
        analyzer.synthesise()
    }

    /// Publishes a bounded snapshot, at most once every `publishInterval` blocks. A skipped publication never delays
    /// the audio, and the reader then sees the previous complete snapshot.
    private func publish() {
        sequence &+= 1
        var snapshot = HybridEnhancedV3Snapshot()
        snapshot.sequence = sequence
        snapshot.strategy = strategy
        snapshot.backend = strategy.residual
        snapshot.budgetProfile = budget.profile.rawValue
        snapshot.sampleRate = analyzer.sampleRate
        snapshot.block = block
        snapshot.fftSize = analyzer.fftSize
        snapshot.hop = analyzer.hop
        snapshot.latencyFrames = latencyFrames
        snapshot.alignmentFrames = 0
        snapshot.residualAudioLagFrames = 0
        snapshot.estimationLagFrames = estimationLagFrames
        snapshot.backendTailFrames = backend(for: strategy.residual)?.latencyFrames ?? 0
        snapshot.taps = lateField.corrections.first?.count ?? 0
        snapshot.brirHash = brirHash
        snapshot.kernelHash = kernelHash
        snapshot.validSources = validSourceCount
        snapshot.capacity = capacity
        snapshot.requestedRedistribution = budget.requestedRedistribution
        snapshot.redistribution = budget.redistribution
        snapshot.lateGain = budget.lateGain[0]
        snapshot.diffuseGain = budget.diffuseGain[0]
        snapshot.factor = budget.factor
        // The per-band gains are copied band by band into the snapshot's own stored numbers: no array is made here.
        var bandLate = HybridEnhancedV3BandValues()
        var bandDiffuse = HybridEnhancedV3BandValues()
        var bandResidual = HybridEnhancedV3BandValues()
        let mixer = residualMixer
        for band in 0..<min(budget.bandCount, 7) {
            bandLate[band] = budget.lateGain[band]
            bandDiffuse[band] = budget.diffuseGain[band]
            bandResidual[band] = mixer?.bandGain[band] ?? 0
        }
        snapshot.bandLateGain = bandLate
        snapshot.bandDiffuseGain = bandDiffuse
        snapshot.residualBandGain = bandResidual
        snapshot.residualMatchDb = mixer?.matchDb ?? 0
        snapshot.residualLargestGain = mixer?.largestGain ?? 1
        snapshot.residualSilentTargets = mixer?.silentTargets ?? 0
        snapshot.limitingBand = budget.limitingBand
        snapshot.limitingEar = budget.limitingEar
        snapshot.ambientConfidence = meanConfidence
        snapshot.primaryEnergy = meanPrimary
        snapshot.ambientEnergy = meanAmbient
        snapshot.inputCoherence = meanCoherence
        snapshot.delayFrames = extractor.delayFrames
        snapshot.delayConfidence = extractor.delayConfidence
        snapshot.delayFit = extractor.delayFit
        snapshot.ambiguity = extractor.ambiguity
        snapshot.transientProtection = protection.bandTransient[0]
        snapshot.primaryProtection = protection.bandPrimary[0]
        snapshot.tonalProtection = protection.bandTonal[0]
        snapshot.confidenceProtection = protection.bandConfidence[0]
        var bassSum: Float = 0
        for bin in 0..<analyzer.bins { bassSum += protection.bassMask[bin] }
        snapshot.bassProtection = analyzer.bins > 0 ? bassSum / Float(analyzer.bins) : 0
        snapshot.protectionBand = protection.limitingBand
        if let covariance {
            snapshot.targetCoherence = covariance.targetCoherence
            snapshot.covarianceErrorDb = covariance.errorDb
            snapshot.residualShare = lastResidualShare
            snapshot.projectedMass = covariance.projectedMass
            snapshot.largestGain = covariance.largestGain
            snapshot.condition = covariance.condition
            snapshot.largestEigenvalue = covariance.largestEigenvalue
            snapshot.smallestEigenvalue = covariance.smallestEigenvalue
            snapshot.targetBlend = covariance.blend
            snapshot.coherenceDistance = covariance.coherenceDistance
            snapshot.saturation = covariance.saturation
            snapshot.residualErrorDb = covariance.errorDb
            snapshot.reachedCoherence = covariance.targetCoherence * covariance.blend
        }
        // The residual leg's own gain: what the budget puts into B, relative to the ambient it was made from.
        snapshot.decorrelatorGain = budget.factor > 0 ? budget.diffuseGain[0] : 0
        snapshot.powerBase = budget.levelBase
        snapshot.powerLate = budget.levelLate
        snapshot.powerDiffuse = budget.levelDiffuse
        snapshot.crossBaseLate = budget.levelCrossBaseLate
        snapshot.crossBaseDiffuse = budget.levelCrossBaseDiffuse
        snapshot.crossLateDiffuse = budget.levelCrossLateDiffuse
        snapshot.predictedPower = exp10(budget.predictedDb)
        snapshot.measuredPower = exp10(budget.measuredDb)
        snapshot.crossShareDb = budget.crossDb
        snapshot.nonFinite = analyzer.rejected
        snapshot.resets = resets
        snapshot.blocks = blocks
        snapshot.limitViolations = budget.violations
        snapshot.strategyChanges = budget.changes
        snapshot.fallbacks = fallbacks
        snapshot.notFeasible = budget.notFeasible
        snapshot.rampChecks = budget.rampChecks
        snapshot.rampFallbacks = budget.rampFallbacks
        snapshot.correctionGuards = budget.correctionGuards
        snapshot.gramRepairs = budget.gramRepairs
        snapshot.fallback = fallback()
        snapshot.fallbackSilence = fallbackCounts[1]
        snapshot.fallbackBypass = fallbackCounts[2]
        snapshot.fallbackNoLateTail = fallbackCounts[3]
        snapshot.fallbackNoAmbient = fallbackCounts[4]
        snapshot.fallbackNotFeasible = fallbackCounts[5]
        snapshot.resetSeek = resetCounts[0]
        snapshot.resetLoad = resetCounts[1]
        snapshot.resetRoute = resetCounts[2]
        snapshot.resetStage = resetCounts[3]
        snapshot.resetConfiguration = resetCounts[4]
        mailbox.publish(snapshot)
    }

    private func exp10(_ decibels: Float) -> Float {
        decibels.isFinite ? Float(pow(10, Double(decibels) / 10)) : 0
    }

    /// The backend that runs for a residual choice. It is a switch over prepared instances, so selecting one allocates
    /// nothing and never builds a kernel on the audio thread.
    private func backend(for residual: HybridEnhancedV3Configuration.Residual) -> HybridEnhancedV3ResidualBackend? {
        switch residual {
        case .allpass: allpassBackend
        case .quasiAllpass: quasiBackend
        case .velvet: velvetBackend
        case .darkVelvetCross: darkCrossBackend
        case .darkVelvetJitter: darkJitterBackend
        case .resonator: resonatorBackend
        case .none: nil
        }
    }

    private var backendIdentifier: String { backend(for: strategy.residual)?.identifier ?? "off" }

    private var backendManifest: String {
        backend(for: strategy.residual)?.manifest ?? "spatial.enhanced.v3.residual=none"
    }

    /// FNV-1a over a name or a manifest, so a report names exactly the data and the kernels a snapshot came from.
    private static func hash(_ value: String) -> UInt32 {
        var hash: UInt32 = 2_166_136_261
        for byte in value.utf8 { hash = (hash ^ UInt32(byte)) &* 16_777_619 }
        return hash
    }

    private func fallback() -> HybridEnhancedV3Snapshot.Fallback {
        if strategy == .bypass || strategy == .reference { return .strategyBypass }
        if budget.factor == 0, lastSilent { return .silence }
        if budget.factor == 0 { return .notFeasible }
        if late == nil { return .noLateTail }
        return .none
    }

    /// The most recent published snapshot, read off the audio thread.
    func snapshot() -> HybridEnhancedV3Snapshot? { mailbox.latest().snapshot }

    /// A report for the diagnostics screen, built off the audio thread. The names of the set and of the kernels are
    /// added here, because the snapshot itself only carries their hashes: the audio thread never builds a string.
    var diagnostics: String {
        let latest = mailbox.latest()
        guard let snapshot = latest.snapshot else { return "spatial.enhanced.v3.snapshot=unavailable" }
        return snapshot.report(brir: identifier, kernel: kernelName)
            + "\nspatial.enhanced.v3.publications skipped=\(latest.skipped)"
            + "\nspatial.enhanced.v3.bank\n" + lateField.manifest
            + "\nspatial.enhanced.v3.residual\n" + backendManifest
            + "\nspatial.enhanced.v3.mixer\n" + (residualMixer?.description
                ?? "spatial.enhanced.v3.residualMixer=off")
    }

    /// The same, as JSON, for the report's export.
    func json() -> String {
        mailbox.latest().snapshot?.json(brir: identifier, kernel: kernelName) ?? "{}"
    }

    var description: String {
        """
        spatial.enhanced.v3=\(strategy.rawValue) version=\(HybridEnhancedV3Configuration.version) \
        derivation=v3 shared 2048/512 WOLA, covariance extraction, covariance domain rendering, \
        time-domain band residual, exact budget
        spatial.enhanced.v3.late capacity=\(capacity) latencyFrames=\(latencyFrames) alignmentFrames=0 \
        sources=\(validSourceCount) of \(HybridEnhancedV3LateField.sourceCount) \
        kernel=\(kernelName) hash=\(String(kernelHash, radix: 16))
        spatial.enhanced.v3.clock fieldLatencyFrames=\(latencyFrames) residualAudioLagFrames=0 \
        estimationLagFrames=\(estimationLagFrames) \
        backendTailFrames=\(backend(for: strategy.residual)?.latencyFrames ?? 0)
        spatial.enhanced.v3.residual=\(backendIdentifier)
        \(budget.description)
        \(covariance?.description ?? "spatial.enhanced.v3.covariance=unavailable")
        \(extractor.description)
        \(protection.description)
        \(diagnostics)
        """
    }
}
