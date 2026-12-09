import Foundation

/// Hybrid Externalization Enhanced, version 3: every constant the candidate reads, with its unit and its reason.
///
/// Version 2's profile is kept whole and untouched (`HybridEnhancedConfiguration`, `HybridEnhancedStage`,
/// `HybridEnhancedDiffuseField`, `HybridEnhancedLateField`, `HybridEnhancedTailMatcher`, `HybridEnhancedDecorrelator`,
/// `HybridEnhancedBands`). Version 3 is a separate pipeline with its own state; the laboratory can run either one.
/// None of these numbers has been measured on a device or listened to: they are engineering starting points, with the
/// reason each one has the value it has written beside it.
public struct HybridEnhancedV3Configuration: Sendable, Equatable {
    /// Which pipeline runs. `.reference` is version 2 exactly as shipped: `SpatializeStereoR7Stage` builds version 2
    /// for it, so its arithmetic is not re-entered here. Every other case runs version 3's own machinery.
    public enum Strategy: String, CaseIterable, Sendable {
        /// Version 2, kept as the laboratory's regression reference.
        case reference
        /// The whole of version 3: A's redistributed late field, B's covariance-matched ambient, C's exact budget.
        case full
        /// A only: the redistributed late field on H's own wet, with no diffuse field.
        case lateOnly
        /// B only: the covariance-matched diffuse field, with no late redistribution.
        case ambientOnly
        /// B without its residual decorrelator: the coherent part of the transform only, an ablation.
        case covarianceOnly
        /// The whole of version 3 with the all-pass residual backend.
        case allpass
        /// The whole of version 3 with the quasi-all-pass (two-in, two-out) residual backend.
        case quasiAllpass
        /// The whole of version 3 with the sparse velvet-noise residual backend.
        case velvet
        /// The whole of version 3 with the dark velvet noise backend, cross-mixing variant.
        case darkVelvetCross
        /// The whole of version 3 with the dark velvet noise backend, jitter variant.
        case darkVelvetJitter
        /// The whole of version 3 with the perceptual resonator residual backend.
        case resonator
        /// H's wet unchanged: the null test, sample for sample.
        case bypass

        public var name: String {
            switch self {
            case .reference: "Enhanced V2 (reference)"
            case .full: "Enhanced V3"
            case .lateOnly: "V3, late field only"
            case .ambientOnly: "V3, ambient field only"
            case .covarianceOnly: "V3, covariance only"
            case .allpass: "V3, optimised all-pass"
            case .quasiAllpass: "V3, quasi-all-pass"
            case .velvet: "V3, velvet noise"
            case .darkVelvetCross: "V3, dark velvet, cross-mixing"
            case .darkVelvetJitter: "V3, dark velvet, jitter"
            case .resonator: "V3, perceptual resonators"
            case .bypass: "V3, bypass"
            }
        }

        /// Whether A's late correction runs.
        var usesLate: Bool {
            switch self {
            case .full, .lateOnly, .allpass, .quasiAllpass, .velvet, .darkVelvetCross, .darkVelvetJitter,
                 .resonator:
                true
            default:
                false
            }
        }

        /// Whether B's diffuse field runs.
        var usesAmbient: Bool {
            switch self {
            case .full, .ambientOnly, .covarianceOnly, .allpass, .quasiAllpass, .velvet, .darkVelvetCross,
                 .darkVelvetJitter, .resonator:
                true
            default:
                false
            }
        }

        /// Whether B's residual decorrelator runs.
        var usesResidual: Bool {
            switch self {
            case .full, .ambientOnly, .allpass, .quasiAllpass, .velvet, .darkVelvetCross, .darkVelvetJitter,
                 .resonator:
                true
            default:
                false
            }
        }

        var residual: HybridEnhancedV3Configuration.Residual {
            switch self {
            case .quasiAllpass: .quasiAllpass
            case .velvet: .velvet
            case .darkVelvetCross: .darkVelvetCross
            case .darkVelvetJitter: .darkVelvetJitter
            case .resonator: .resonator
            case .full, .ambientOnly, .lateOnly, .allpass: .allpass
            case .covarianceOnly, .bypass, .reference: .none
            }
        }
    }

    /// The residual decorrelators. Each one is a real, separate generator; the laboratory compares them one at a time.
    public enum Residual: String, CaseIterable, Sendable {
        case allpass
        case quasiAllpass
        case velvet
        case darkVelvetCross
        case darkVelvetJitter
        case resonator
        case none
    }

    /// Laboratory-only switches, one per protection or mechanism. Empty runs every protection: the shipped profile.
    /// They exist so a mechanism can be ablated and measured; nothing in the app writes them outside Sound Lab.
    public enum Ablation: String, CaseIterable, Sendable {
        case transients
        case primary
        case temporalMatching
        case spectralMatching
        case coherenceMatching
        case covariance
        case residual
        case jointControl

        /// As Sound Lab names it.
        public var name: String {
            switch self {
            case .transients: "Transient protection"
            case .primary: "Primary and voice protection"
            case .temporalMatching: "Temporal tail matching"
            case .spectralMatching: "Spectral tail matching"
            case .coherenceMatching: "Coherence matching"
            case .covariance: "Covariance rendering"
            case .residual: "Residual decorrelator"
            case .jointControl: "Joint A/B controller"
            }
        }

        /// Parses the stored list, ignoring a name it does not know, so an old string never closes every protection.
        public static func set(_ stored: String) -> Set<Ablation> {
            var set = Set<Ablation>()
            for part in stored.split(separator: ",") {
                if let value = Ablation(rawValue: part.trimmingCharacters(in: .whitespaces)) { set.insert(value) }
            }
            return set
        }
    }

    public static let version = 3
    /// What version 3 keeps of version 2, named in the diagnostics so a report says which profile it compares with.
    public static let referenceProfile = "v2"

    public var strategy: Strategy = .full
    /// Laboratory ablations; empty in the shipped profile.
    public var ablation: Set<Ablation> = []

    // MARK: Shared analysis

    /// FFT size of the shared analyser. 2048 keeps version 2's own resolution and latency; a bass note below
    /// about 23 Hz still resolves, and 21 ms of window is short enough not to smear a drum.
    public var fftSize = 2_048
    /// Hop of the shared analyser: 75% overlap, so the sqrt-Hann pair reconstructs exactly.
    public var hop = 512

    // MARK: Auditory bands

    /// Number of auditory bands, between the 24 and 32 the resolution can carry at this FFT size.
    public var bandCount = 28
    /// Lowest band edge; below it the bass is left to Hybrid Externalization.
    public var bandLowHz: Float = 40
    /// Highest band edge; above it the FFT has more bins than the ear resolves, so they are grouped.
    public var bandHighHz: Float = 16_000

    // MARK: Statistics

    /// Fast statistic of the analyser, in seconds: short enough to see an attack.
    public var fastSeconds: Float = 0.010
    /// Slow statistic, in seconds: long enough to hold a sustained note's direction.
    public var slowSeconds: Float = 0.120
    /// Covariance integration of the extraction and of B, in seconds. 80 ms is version 2's own integration.
    public var covarianceSeconds: Float = 0.080
    /// Integration of the direction and tonality stability measures, in seconds.
    public var stabilitySeconds: Float = 0.250

    // MARK: Primary and ambient extraction

    /// Largest interchannel delay the extraction compensates, in frames at 48 kHz. 32 frames is 0.67 ms: farther
    /// than any arrival a stereo mix carries, short enough that a compensation cannot re-time a source.
    public var maximumDelayFrames = 32
    /// Lowest magnitude-squared coherence at which a delay estimate is used at all.
    public var delayCoherenceFloor: Float = 0.30
    /// Regularisation of a covariance before it is inverted, relative to its mean ear power.
    public var regularisation: Float = 0.01
    /// Below this rank ratio (determinant over the squared trace) a bin's ambient pair is faded out, not inverted.
    public var rankFloor: Float = 0.02
    /// Weight of the slow statistic in the ambient confidence. The fast statistic differs from it during a transient,
    /// and that difference closes the ambient rather than opening it.
    public var confidenceAgreement: Float = 0.60

    // MARK: Perceptual protection

    /// A rise of band energy in one hop that counts as an attack, in dB above the slow statistic.
    public var transientRiseDb: Float = 3
    /// How long a detected attack keeps its protection, in seconds.
    public var transientHoldSeconds: Float = 0.030
    /// How long the protection takes to withdraw after the hold, in seconds.
    public var transientReleaseSeconds: Float = 0.100
    /// Bass reference left to Hybrid Externalization, in Hz, applied as a power contour with a smooth transition.
    public var bassHz: Float = 120
    /// Width of that transition, as a fraction of the reference: 0.5 spans 60 to 180 Hz smoothly.
    public var bassTransition: Float = 0.5
    /// The centred band whose presence is protected, in Hz.
    public var vocalLowHz: Float = 200
    public var vocalHighHz: Float = 4_000
    /// Spectral flatness below which a bin is tonal, and the integration of that test in seconds.
    public var tonalFlatness: Float = 0.25
    public var tonalSeconds: Float = 0.150
    /// Floor of the permission mask: even every protection at once leaves this much processing, so the mask cannot
    /// close a field permanently. A product of five masks below one is what made version 2's field inaudible.
    public var permissionFloor: Float = 0.06
    /// Temperature of the smooth minimum that combines the masks, in mask units. 0.08 behaves as a minimum but does
    /// not switch between two masks at a boundary.
    public var permissionTemperature: Float = 0.08

    // MARK: A, the spectro-temporal late field

    /// Start of the late field after each measured response's onset, in seconds. 80 ms is an acoustic reference.
    public var lateStartSeconds: Float = 0.080
    /// Width of the raised-cosine transition around that start, in seconds.
    public var lateTransitionSeconds: Float = 0.020
    /// Share of a front source's late tail taken from its same-side lateral partner, 0 to 0.5.
    public var frontTailExchange: Float = 0.35
    /// Share of a lateral source's late tail taken from its frontal partner. Zero: a lateral tail keeps the cue it carries.
    public var lateralTailExchange: Float = 0
    /// Nominal redistribution r0 the kernel bank builds its delta for.
    public var lateNominal: Float = 0.25
    /// The redistribution values the bank prepares. 0 is the unchanged tail; 0.25 is version 2's ceiling.
    public var lateRedistribution: [Float] = [0, 0.0625, 0.125, 0.1875, 0.25]
    /// Per-band amplitude gain limit of the spectral matching, in dB.
    public var bandGainLimitDb: Float = 2
    /// Broadband amplitude gain limit of the spectral matching, in dB.
    public var broadbandGainLimitDb: Float = 3
    /// Iterations of the spectral matching. Ten is fixed and bounded: the kernel is built off the render thread.
    public var matchingIterations = 10
    /// Weight of the smoothness term of the spectral matching, relative to its energy term.
    public var matchingSmoothness: Float = 0.20
    /// Segments of the decay analysis, in milliseconds.
    public var decaySegmentsMs: [Float] = [20, 40, 80]

    // MARK: B, the covariance domain field

    /// Largest amplitude gain the covariance transform may ask for.
    public var covarianceGainCeiling: Float = 3
    /// How far the target covariance may move from the input's own toward the diffuse target, 0 to 1.
    public var targetBlend: Float = 1
    /// Longest the residual may replace of the target, as an amplitude factor, so a decorrelator never dominates.
    public var residualCeiling: Float = 1.2
    /// Regularisation of the residual generation, relative to the residual covariance's own trace.
    public var residualRegularisation: Float = 0.02
    /// Smoothing of the transform across bins, so neighbouring bins do not step; a fraction of the transform.
    public var transformSmoothing: Float = 0.5
    /// Nominal diffuse send, as power relative to the base, in dB: version 2's own reference.
    public var diffuseNominalDb: Float = -18

    // MARK: C, the budget and its joint controller

    /// Largest added power of the corrections, in dB relative to the base.
    public var addedPowerCeilingDb: Float = -15
    /// Largest power of the corrections alone, in dB relative to the base.
    public var correctionCeilingDb: Float = -18
    /// Lowest power the sum may fall to, in dB relative to the base: more cancellation than this is rejected.
    public var cancellationFloorDb: Float = -3
    /// Per-band added power ceiling, in dB relative to that band's base power: tighter in bass and voice.
    public var protectedBandCeilingDb: Float = 1
    public var openBandCeilingDb: Float = 2.5
    /// Integration of the budget's band powers, in seconds.
    public var budgetSeconds: Float = 0.200
    /// The internal headroom the correction alone is kept under, as an amplitude, relative to full scale. It is a
    /// limit on the corrections, not a second limiter: `y₀` is never touched to make room for a correction.
    public var outputHeadroom: Float = 0.95
    /// How quickly a per-sample reduction of the correction recovers, in seconds. Fast to act, slow to open again.
    public var guardReleaseSeconds: Float = 0.060
    /// Largest distance between the ambient's coherence and the target's at which B still asks for its own field. When
    /// the ambient already carries the target's coherence, B stops adding: it fills an opportunity, it never doubles a
    /// field that is already there.
    public var coherenceTolerance: Float = 0.30
    /// Largest residual of the phase-slope fit at which the ICTD compensation is used at all.
    public var delayFitFloor: Float = 0.35
    /// Energy that may escape before the late field's own start, relative to its late energy, in dB. The matching
    /// re-imposes causal support when it is exceeded, and the escape is reported.
    public var lateCausalityEscapeDb: Float = -30
    /// Largest fall of the budget factor in one block, and largest rise.
    public var budgetDropPerBlock: Float = 0.5
    public var budgetRisePerBlock: Float = 0.05
    /// How long a chosen strategy is held before another may replace it, in seconds.
    public var strategyHoldSeconds: Float = 0.400
    /// Candidates the joint controller evaluates per block: t from 1 down to 0 in this many steps.
    public var budgetCandidates = 21
    /// Largest step of a per-band gain inside one block, so a change never clicks.
    public var bandGainStep: Float = 0.25
    /// Below this base power, in mean squared sample value, no correction runs: silence stays silence.
    public var silenceFloor: Float = 1e-18

    public init() {}

    /// What the DSP may rely on: every value finite and inside the range its mechanism is stable in. A caller's
    /// configuration is never trusted, and nothing here can make a filter unstable.
    var sanitized: HybridEnhancedV3Configuration {
        var copy = self
        copy.fftSize = [1_024, 2_048, 4_096].contains(fftSize) ? fftSize : 2_048
        copy.hop = copy.fftSize / 4
        copy.bandCount = min(max(bandCount, 16), 48)
        copy.bandLowHz = copy.bandLowHz.isFinite ? min(max(bandLowHz, 20), 400) : 40
        copy.bandHighHz = copy.bandHighHz.isFinite ? min(max(bandHighHz, 4_000), 20_000) : 16_000
        if copy.bandHighHz <= copy.bandLowHz { copy.bandHighHz = copy.bandLowHz * 8 }
        copy.fastSeconds = copy.fastSeconds.isFinite ? min(max(fastSeconds, 0.002), 0.050) : 0.010
        copy.slowSeconds = copy.slowSeconds.isFinite ? min(max(slowSeconds, 0.040), 1) : 0.120
        copy.covarianceSeconds = copy.covarianceSeconds.isFinite ? min(max(covarianceSeconds, 0.010), 1) : 0.080
        copy.stabilitySeconds = copy.stabilitySeconds.isFinite ? min(max(stabilitySeconds, 0.050), 2) : 0.250
        copy.maximumDelayFrames = min(max(maximumDelayFrames, 0), 128)
        copy.delayCoherenceFloor = copy.delayCoherenceFloor.isFinite
            ? min(max(delayCoherenceFloor, 0), 0.95) : 0.30
        copy.regularisation = copy.regularisation.isFinite ? min(max(regularisation, 1e-4), 0.5) : 0.01
        copy.rankFloor = copy.rankFloor.isFinite ? min(max(rankFloor, 1e-4), 0.5) : 0.02
        copy.confidenceAgreement = copy.confidenceAgreement.isFinite ? min(max(confidenceAgreement, 0), 1) : 0.60
        copy.transientRiseDb = copy.transientRiseDb.isFinite ? min(max(transientRiseDb, 0.5), 12) : 3
        copy.transientHoldSeconds = copy.transientHoldSeconds.isFinite
            ? min(max(transientHoldSeconds, 0.005), 0.2) : 0.030
        copy.transientReleaseSeconds = copy.transientReleaseSeconds.isFinite
            ? min(max(transientReleaseSeconds, 0.010), 0.5) : 0.100
        copy.bassHz = copy.bassHz.isFinite ? min(max(bassHz, 40), 300) : 120
        copy.bassTransition = copy.bassTransition.isFinite ? min(max(bassTransition, 0.05), 2) : 0.5
        copy.tonalFlatness = copy.tonalFlatness.isFinite ? min(max(tonalFlatness, 0.01), 0.9) : 0.25
        copy.tonalSeconds = copy.tonalSeconds.isFinite ? min(max(tonalSeconds, 0.020), 1) : 0.150
        copy.permissionFloor = copy.permissionFloor.isFinite ? min(max(permissionFloor, 0), 0.5) : 0.06
        copy.permissionTemperature = copy.permissionTemperature.isFinite
            ? min(max(permissionTemperature, 0.01), 0.5) : 0.08
        copy.lateStartSeconds = copy.lateStartSeconds.isFinite ? min(max(lateStartSeconds, 0.005), 0.5) : 0.080
        copy.lateTransitionSeconds = copy.lateTransitionSeconds.isFinite
            ? min(max(lateTransitionSeconds, 0.001), 0.2) : 0.020
        copy.frontTailExchange = copy.frontTailExchange.isFinite ? min(max(frontTailExchange, 0), 0.5) : 0.35
        copy.lateralTailExchange = copy.lateralTailExchange.isFinite
            ? min(max(lateralTailExchange, 0), 0.5) : 0
        copy.lateNominal = copy.lateNominal.isFinite ? min(max(lateNominal, 0.05), 0.5) : 0.25
        let sorted = lateRedistribution.filter { $0.isFinite }.map { min(max($0, 0), lateNominal) }.sorted()
        copy.lateRedistribution = sorted.isEmpty ? [0] : Array(Set(sorted)).sorted()
        copy.bandGainLimitDb = copy.bandGainLimitDb.isFinite ? min(max(bandGainLimitDb, 0), 12) : 2
        copy.broadbandGainLimitDb = copy.broadbandGainLimitDb.isFinite
            ? min(max(broadbandGainLimitDb, 0), 12) : 3
        copy.matchingIterations = min(max(matchingIterations, 1), 32)
        copy.matchingSmoothness = copy.matchingSmoothness.isFinite
            ? min(max(matchingSmoothness, 0), 4) : 0.20
        copy.covarianceGainCeiling = copy.covarianceGainCeiling.isFinite
            ? min(max(covarianceGainCeiling, 1), 8) : 3
        copy.targetBlend = copy.targetBlend.isFinite ? min(max(targetBlend, 0), 1) : 1
        copy.residualCeiling = copy.residualCeiling.isFinite ? min(max(residualCeiling, 0), 2) : 1.2
        copy.residualRegularisation = copy.residualRegularisation.isFinite
            ? min(max(residualRegularisation, 1e-4), 0.5) : 0.02
        copy.transformSmoothing = copy.transformSmoothing.isFinite
            ? min(max(transformSmoothing, 0), 0.95) : 0.5
        copy.diffuseNominalDb = copy.diffuseNominalDb.isFinite ? min(max(diffuseNominalDb, -60), 0) : -18
        copy.addedPowerCeilingDb = copy.addedPowerCeilingDb.isFinite
            ? min(max(addedPowerCeilingDb, -60), 6) : -15
        copy.correctionCeilingDb = copy.correctionCeilingDb.isFinite
            ? min(max(correctionCeilingDb, -60), 6) : -18
        copy.cancellationFloorDb = copy.cancellationFloorDb.isFinite
            ? min(max(cancellationFloorDb, -24), 0) : -3
        copy.protectedBandCeilingDb = copy.protectedBandCeilingDb.isFinite
            ? min(max(protectedBandCeilingDb, -12), 6) : 1
        copy.openBandCeilingDb = copy.openBandCeilingDb.isFinite
            ? min(max(openBandCeilingDb, -12), 6) : 2.5
        copy.budgetSeconds = copy.budgetSeconds.isFinite ? min(max(budgetSeconds, 0.020), 1) : 0.200
        copy.budgetDropPerBlock = copy.budgetDropPerBlock.isFinite
            ? min(max(budgetDropPerBlock, 0.05), 1) : 0.5
        copy.budgetRisePerBlock = copy.budgetRisePerBlock.isFinite
            ? min(max(budgetRisePerBlock, 0.005), 0.5) : 0.05
        copy.strategyHoldSeconds = copy.strategyHoldSeconds.isFinite
            ? min(max(strategyHoldSeconds, 0), 5) : 0.400
        copy.budgetCandidates = min(max(budgetCandidates, 3), 64)
        copy.bandGainStep = copy.bandGainStep.isFinite ? min(max(bandGainStep, 0.01), 1) : 0.25
        copy.outputHeadroom = copy.outputHeadroom.isFinite ? min(max(outputHeadroom, 0.5), 1) : 0.95
        copy.guardReleaseSeconds = copy.guardReleaseSeconds.isFinite
            ? min(max(guardReleaseSeconds, 0.005), 0.5) : 0.060
        copy.coherenceTolerance = copy.coherenceTolerance.isFinite
            ? min(max(coherenceTolerance, 0.02), 1) : 0.30
        copy.delayFitFloor = copy.delayFitFloor.isFinite ? min(max(delayFitFloor, 0.02), 2) : 0.35
        copy.lateCausalityEscapeDb = copy.lateCausalityEscapeDb.isFinite
            ? min(max(lateCausalityEscapeDb, -60), -6) : -30
        return copy
    }

    /// Whether an ablation is on. A protection that is ablated is the laboratory's own choice, never the app's.
    func isAblated(_ name: Ablation) -> Bool { ablation.contains(name) }

    var derivation: String {
        """
        v3: shared 2048/512 sqrt-Hann WOLA; primary/ambient from the complex 2x2 covariance with bounded ICTD \
        compensation; 28 ERB bands over 7 protective bands; spectro-temporal BRIR matching of A on an offline kernel \
        bank; covariance domain rendering of B with a measured residual; per-band exact power budget with a bounded \
        joint search; residual decorrelator selectable among five generators
        """
    }
}
