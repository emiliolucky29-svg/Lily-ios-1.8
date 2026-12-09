import Foundation

/// Seven band values as stored numbers, so a snapshot stays a value type: publishing one copies numbers and never
/// allocates, which is what the audio thread needs.
struct HybridEnhancedV3BandValues: Equatable {
    var b0: Float = 0
    var b1: Float = 0
    var b2: Float = 0
    var b3: Float = 0
    var b4: Float = 0
    var b5: Float = 0
    var b6: Float = 0

    init() {}

    subscript(index: Int) -> Float {
        get {
            switch index {
            case 0: b0
            case 1: b1
            case 2: b2
            case 3: b3
            case 4: b4
            case 5: b5
            default: b6
            }
        }
        set {
            switch index {
            case 0: b0 = newValue
            case 1: b1 = newValue
            case 2: b2 = newValue
            case 3: b3 = newValue
            case 4: b4 = newValue
            case 5: b5 = newValue
            default: b6 = newValue
            }
        }
    }

    var values: [Float] { [b0, b1, b2, b3, b4, b5, b6] }
}

/// A bounded, versioned snapshot of what Enhanced V3 is doing, with schema 3.
///
/// It holds numbers, fixed-count numbers and enumerations only: nothing is allocated and no string is built on the
/// audio thread, so a publication copies numbers and can be skipped without ever delaying the audio. Every field comes
/// from the processing itself rather than from a constant, and the names of the set and the kernels are added by
/// `report`, off the audio thread, so the readable form says where a snapshot came from without the audio thread ever
/// touching a string.
struct HybridEnhancedV3Snapshot: Equatable {
    /// Schema of this structure, bumped when a field changes meaning.
    static let schema = 3

    enum Fallback: String {
        case none
        case silence
        case strategyBypass
        case noLateTail
        case noAmbient
        case notFeasible
        case unavailable
    }

    // Identity
    var sequence: UInt64 = 0
    var strategy: HybridEnhancedV3Configuration.Strategy = .full
    var configurationVersion: Int = HybridEnhancedV3Configuration.version
    var backend: HybridEnhancedV3Configuration.Residual = .allpass
    /// The joint controller's profile, as its own index.
    var budgetProfile: Int = 0
    /// The measured set and the prepared kernels, as hashes: a report resolves the names off the audio thread.
    var brirHash: UInt32 = 0
    var kernelHash: UInt32 = 0

    // Format
    var sampleRate: Double = 0
    var block: Int = 0
    var fftSize: Int = 0
    var hop: Int = 0
    var latencyFrames: Int = 0
    var alignmentFrames: Int = 0
    /// The audio lag the residual adds, in frames: zero, because the residual is filtered on the field's own samples.
    var residualAudioLagFrames: Int = 0
    /// The lag of the statistics only, in frames: a causal EMA looks at the past and never delays the audio.
    var estimationLagFrames: Int = 0
    /// The dispersion of the selected backend's own impulse response, in frames. It is an acoustic property of the
    /// generated residual, not buffering.
    var backendTailFrames: Int = 0

    // The set and its kernels
    var taps: Int = 0
    var validSources: Int = 0
    var capacity: Float = 0

    // The correction
    var requestedRedistribution: Float = 0
    var redistribution: Float = 0
    var lateGain: Float = 0
    var diffuseGain: Float = 0
    var factor: Float = 0
    var bandLateGain = HybridEnhancedV3BandValues()
    var bandDiffuseGain = HybridEnhancedV3BandValues()
    var limitingBand: Int = -1
    var limitingEar: Int = -1

    // Extraction
    var ambientConfidence: Float = 0
    var primaryEnergy: Float = 0
    var ambientEnergy: Float = 0
    var inputCoherence: Float = 0
    var delayFrames: Float = 0
    var delayConfidence: Float = 0
    /// Residual of the phase-slope fit, in radians: how far the delay estimate's line is from the measured phases.
    var delayFit: Float = 0
    var ambiguity: Float = 0

    // Protection
    var transientProtection: Float = 1
    var primaryProtection: Float = 1
    var bassProtection: Float = 1
    var tonalProtection: Float = 1
    var confidenceProtection: Float = 1
    var protectionBand: Int = -1

    // The covariance transform and its residual
    var targetCoherence: Float = 0
    var reachedCoherence: Float = 0
    var covarianceErrorDb: Float = 0
    var residualErrorDb: Float = 0
    var residualShare: Float = 0
    var decorrelatorGain: Float = 1
    var projectedMass: Float = 0
    var condition: Float = 1
    var largestEigenvalue: Float = 0
    var smallestEigenvalue: Float = 0
    var largestGain: Float = 1
    var targetBlend: Float = 0
    /// How far the ambient's own coherence sits from the target's, and how much of B was suppressed because the
    /// ambient already carried it.
    var coherenceDistance: Float = 0
    var saturation: Float = 0

    // The time-domain residual mixer
    var residualBandGain = HybridEnhancedV3BandValues()
    var residualMatchDb: Float = 0
    var residualLargestGain: Float = 1
    var residualSilentTargets: UInt64 = 0

    // The budget's own guards
    var rampChecks: UInt64 = 0
    var rampFallbacks: UInt64 = 0
    var correctionGuards: UInt64 = 0
    var gramRepairs: UInt64 = 0

    // The exact budget
    var powerBase: Float = 0
    var powerLate: Float = 0
    var powerDiffuse: Float = 0
    var crossBaseLate: Float = 0
    var crossBaseDiffuse: Float = 0
    var crossLateDiffuse: Float = 0
    var predictedPower: Float = 0
    var measuredPower: Float = 0
    var crossShareDb: Float = 0

    // Lifecycle and failures
    var nonFinite: UInt64 = 0
    var resets: UInt64 = 0
    var blocks: UInt64 = 0
    var limitViolations: UInt64 = 0
    var strategyChanges: UInt64 = 0
    var fallbacks: UInt64 = 0
    var notFeasible: UInt64 = 0
    var skipped: UInt64 = 0
    var fallback: Fallback = .none
    var fallbackSilence: UInt64 = 0
    var fallbackBypass: UInt64 = 0
    var fallbackNoLateTail: UInt64 = 0
    var fallbackNoAmbient: UInt64 = 0
    var fallbackNotFeasible: UInt64 = 0
    var resetSeek: UInt64 = 0
    var resetLoad: UInt64 = 0
    var resetRoute: UInt64 = 0
    var resetStage: UInt64 = 0
    var resetConfiguration: UInt64 = 0

    /// Built off the audio thread, when the diagnostics screen asks for it. `brir` and `kernel` name the measured set
    /// and the prepared kernels, which the snapshot itself only carries as hashes.
    func report(brir: String = "", kernel: String = "") -> String {
        func decibel(_ value: Float) -> String {
            value.isFinite ? String(format: "%.2f", 10 * log10(max(Double(value), 1e-20))) : "undefined"
        }
        let gains = bandLateGain.values.map { String(format: "%.2f", $0) }.joined(separator: ",")
        let diffuse = bandDiffuseGain.values.map { String(format: "%.2f", $0) }.joined(separator: ",")
        return """
        spatial.enhanced.v3 snapshot=\(Self.schema) sequence=\(sequence) version=\(configurationVersion) \
        reference=\(HybridEnhancedV3Configuration.referenceProfile)
        spatial.enhanced.v3.state strategy=\(strategy.rawValue) backend=\(backend.rawValue) \
        profile=\(budgetProfile) fallback=\(fallback.rawValue)
        spatial.enhanced.v3.format rate=\(sampleRate) block=\(block) fft=\(fftSize) hop=\(hop) \
        latencyFrames=\(latencyFrames) alignmentFrames=\(alignmentFrames) \
        residualAudioLagFrames=\(residualAudioLagFrames) estimationLagFrames=\(estimationLagFrames) \
        backendTailFrames=\(backendTailFrames)
        spatial.enhanced.v3.brir identifier=\(brir) hash=\(String(brirHash, radix: 16)) taps=\(taps) \
        kernel=\(kernel) kernelHash=\(String(kernelHash, radix: 16)) validSources=\(validSources) \
        capacity=\(capacity)
        spatial.enhanced.v3.correction redistribution=\(redistribution) requested=\(requestedRedistribution) \
        lateGain=\(lateGain) diffuseGain=\(diffuseGain) factor=\(factor) \
        limitingBand=\(limitingBand) limitingEar=\(limitingEar)
        spatial.enhanced.v3.correction.bands late=[\(gains)] diffuse=[\(diffuse)]
        spatial.enhanced.v3.extraction confidence=\(ambientConfidence) primaryDb=\(decibel(primaryEnergy)) \
        ambientDb=\(decibel(ambientEnergy)) coherence=\(inputCoherence) delayFrames=\(delayFrames) \
        delayConfidence=\(delayConfidence) delayFit=\(delayFit) ambiguity=\(ambiguity)
        spatial.enhanced.v3.protection transient=\(transientProtection) primary=\(primaryProtection) \
        bass=\(bassProtection) tonal=\(tonalProtection) confidence=\(confidenceProtection) \
        limitingBand=\(protectionBand)
        spatial.enhanced.v3.covariance targetCoherence=\(targetCoherence) \
        reachedCoherence=\(reachedCoherence) errorDb=\(covarianceErrorDb) residualErrorDb=\(residualErrorDb) \
        residualShare=\(residualShare) decorrelatorGain=\(decorrelatorGain) projectedMass=\(projectedMass)
        spatial.enhanced.v3.covariance.matrix condition=\(condition) largestEigenvalue=\(largestEigenvalue) \
        smallestEigenvalue=\(smallestEigenvalue) largestGain=\(largestGain) targetBlend=\(targetBlend) \
        coherenceDistance=\(coherenceDistance) saturation=\(saturation)
        spatial.enhanced.v3.residualMixer gain=[\(residualBandGain.values.map { String(format: "%.2f", $0) }.joined(separator: ","))] \
        matchDb=\(residualMatchDb) largestGain=\(residualLargestGain) silentTargets=\(residualSilentTargets) \
        audioLagFrames=0
        spatial.enhanced.v3.budget baseDb=\(decibel(powerBase)) lateDb=\(decibel(powerLate)) \
        diffuseDb=\(decibel(powerDiffuse)) crossBaseLate=\(crossBaseLate) \
        crossBaseDiffuse=\(crossBaseDiffuse) crossLateDiffuse=\(crossLateDiffuse)
        spatial.enhanced.v3.budget predictedDb=\(decibel(predictedPower)) measuredDb=\(decibel(measuredPower)) \
        crossShareDb=\(crossShareDb)
        spatial.enhanced.v3.guards rampChecks=\(rampChecks) rampFallbacks=\(rampFallbacks) \
        correctionGuards=\(correctionGuards) gramRepairs=\(gramRepairs)
        spatial.enhanced.v3.lifecycle nonFinite=\(nonFinite) resets=\(resets) blocks=\(blocks) \
        violations=\(limitViolations) strategyChanges=\(strategyChanges) fallbacks=\(fallbacks) \
        notFeasible=\(notFeasible) skipped=\(skipped)
        spatial.enhanced.v3.fallbacks silence=\(fallbackSilence) bypass=\(fallbackBypass) \
        noLateTail=\(fallbackNoLateTail) noAmbient=\(fallbackNoAmbient) notFeasible=\(fallbackNotFeasible)
        spatial.enhanced.v3.resets seek=\(resetSeek) load=\(resetLoad) route=\(resetRoute) \
        stage=\(resetStage) configuration=\(resetConfiguration)
        """
    }

    /// The same numbers as JSON, built off the audio thread for the report's export.
    func json(brir: String = "", kernel: String = "") -> String {
        func number(_ value: Float) -> String {
            value.isFinite ? String(format: "%.6f", value) : "null"
        }
        func numbers(_ values: [Float]) -> String {
            "[" + values.map(number).joined(separator: ",") + "]"
        }
        return """
        {"schema":\(Self.schema),"sequence":\(sequence),"version":\(configurationVersion),\
        "reference":"\(HybridEnhancedV3Configuration.referenceProfile)","strategy":"\(strategy.rawValue)",\
        "backend":"\(backend.rawValue)","profile":\(budgetProfile),"fallback":"\(fallback.rawValue)",\
        "sampleRate":\(number(Float(sampleRate))),"block":\(block),"fft":\(fftSize),"hop":\(hop),\
        "latencyFrames":\(latencyFrames),"alignmentFrames":\(alignmentFrames),\
        "residualAudioLagFrames":\(residualAudioLagFrames),"estimationLagFrames":\(estimationLagFrames),\
        "backendTailFrames":\(backendTailFrames),\
        "brir":"\(brir)","brirHash":"\(String(brirHash, radix: 16))","taps":\(taps),\
        "kernel":"\(kernel)","kernelHash":"\(String(kernelHash, radix: 16))",\
        "validSources":\(validSources),"capacity":\(number(capacity)),\
        "redistribution":\(number(redistribution)),"requestedRedistribution":\(number(requestedRedistribution)),\
        "lateGain":\(number(lateGain)),"diffuseGain":\(number(diffuseGain)),"factor":\(number(factor)),\
        "bandLateGain":\(numbers(bandLateGain.values)),"bandDiffuseGain":\(numbers(bandDiffuseGain.values)),\
        "limitingBand":\(limitingBand),"limitingEar":\(limitingEar),\
        "ambientConfidence":\(number(ambientConfidence)),"primaryEnergy":\(number(primaryEnergy)),\
        "ambientEnergy":\(number(ambientEnergy)),"inputCoherence":\(number(inputCoherence)),\
        "delayFrames":\(number(delayFrames)),"delayConfidence":\(number(delayConfidence)),\
        "delayFit":\(number(delayFit)),"ambiguity":\(number(ambiguity)),\
        "transientProtection":\(number(transientProtection)),"primaryProtection":\(number(primaryProtection)),\
        "bassProtection":\(number(bassProtection)),"tonalProtection":\(number(tonalProtection)),\
        "confidenceProtection":\(number(confidenceProtection)),"protectionBand":\(protectionBand),\
        "targetCoherence":\(number(targetCoherence)),"reachedCoherence":\(number(reachedCoherence)),\
        "covarianceErrorDb":\(number(covarianceErrorDb)),"residualErrorDb":\(number(residualErrorDb)),\
        "residualShare":\(number(residualShare)),"decorrelatorGain":\(number(decorrelatorGain)),\
        "projectedMass":\(number(projectedMass)),"condition":\(number(condition)),\
        "largestEigenvalue":\(number(largestEigenvalue)),"smallestEigenvalue":\(number(smallestEigenvalue)),\
        "largestGain":\(number(largestGain)),"targetBlend":\(number(targetBlend)),\
        "coherenceDistance":\(number(coherenceDistance)),"saturation":\(number(saturation)),\
        "residualBandGain":\(numbers(residualBandGain.values)),"residualMatchDb":\(number(residualMatchDb)),\
        "residualLargestGain":\(number(residualLargestGain)),\
        "residualSilentTargets":\(residualSilentTargets),\
        "rampChecks":\(rampChecks),"rampFallbacks":\(rampFallbacks),\
        "correctionGuards":\(correctionGuards),"gramRepairs":\(gramRepairs),\
        "powerBase":\(number(powerBase)),"powerLate":\(number(powerLate)),\
        "powerDiffuse":\(number(powerDiffuse)),"crossBaseLate":\(number(crossBaseLate)),\
        "crossBaseDiffuse":\(number(crossBaseDiffuse)),"crossLateDiffuse":\(number(crossLateDiffuse)),\
        "predictedPower":\(number(predictedPower)),"measuredPower":\(number(measuredPower)),\
        "crossShareDb":\(number(crossShareDb)),"nonFinite":\(nonFinite),"resets":\(resets),\
        "blocks":\(blocks),"limitViolations":\(limitViolations),\
        "strategyChanges":\(strategyChanges),"fallbacks":\(fallbacks),\
        "notFeasible":\(notFeasible),"skipped":\(skipped)}
        """
    }
}

/// The mailbox between the audio thread and the diagnostics reader, for schema 3.
///
/// Two slots are allocated once. The producer fills the free one and swaps the indices; the reader copies the
/// published one. A snapshot is numbers and enumerations only, so filling a slot allocates nothing and builds no
/// string, and when the mailbox is busy the producer skips that publication rather than waiting. Two slots alone are
/// not claimed to be a lock-free queue: the guard is what makes the swap safe, and a skipped publication only means
/// the reader sees the previous complete snapshot.
final class HybridEnhancedV3Mailbox {
    private final class Slot { var snapshot = HybridEnhancedV3Snapshot() }

    private let lock = RenderHandoff()
    private let slots: [Slot]
    private var writeIndex = 0
    private var readIndex = 1
    private var available = false
    private var skippedPublications: UInt64 = 0

    init() {
        slots = [Slot(), Slot()]
    }

    func publish(_ snapshot: HybridEnhancedV3Snapshot) {
        guard lock.tryEnter() else {
            skippedPublications &+= 1
            return
        }
        slots[writeIndex].snapshot = snapshot
        let written = writeIndex
        writeIndex = readIndex
        readIndex = written
        available = true
        lock.leave()
    }

    /// Off the audio thread: the most recent published snapshot, and how many publications were skipped.
    func latest() -> (snapshot: HybridEnhancedV3Snapshot?, skipped: UInt64) {
        lock.enterControl()
        let snapshot = available ? slots[readIndex].snapshot : nil
        let skipped = skippedPublications
        lock.leave()
        return (snapshot, skipped)
    }
}
