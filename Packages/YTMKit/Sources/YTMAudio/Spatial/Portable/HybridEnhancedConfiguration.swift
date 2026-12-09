import Foundation

/// Hybrid Externalization Enhanced, configuration version 2. Every constant the candidate uses is here, with its unit and
/// its reason. Hybrid Externalization and Adaptive Surround BRIR never read it. These are engineering starting points: none
/// has been measured on a device or listened to.
struct HybridEnhancedConfiguration: Sendable, Equatable {
    /// Which paths run. `combined` (C) is the shipped preset; `late` (A) and `diffuse` (B) are internal ablations;
    /// `bypass` returns Hybrid Externalization's own wet unchanged.
    enum Strategy: String, Sendable, CaseIterable {
        case combined, late, diffuse, bypass
    }

    /// 2 adds A's per-band tail matching, B's residual decorrelator and C's band budget.
    static let version = 2
    static let derivation = "late-v2: onset = first 1 ms mean at 10% of its peak; raised-cosine late window; front tails exchanged with the same-side lateral tail; per-band energy matched, broadband energy restored; delta built for the nominal weight"

    var strategy: Strategy = .combined

    // MARK: A, the late field

    /// Start of the late field after each response's onset, in seconds. 80 ms is an acoustic reference, not a perceptual
    /// frontier.
    var lateStartSeconds: Float = 0.080
    /// Width of the raised-cosine transition around that start, in seconds.
    var lateTransitionSeconds: Float = 0.020
    /// Share of a front source's late tail taken from its same-side lateral partner, 0 to 0.5.
    var frontTailExchange: Float = 0.35
    /// Share of a lateral source's late tail taken from its frontal partner, 0 to 0.5. Zero by default: a lateral bus keeps
    /// its own tail, the measured part that carries the lateral cue.
    var lateralTailExchange: Float = 0
    /// Nominal late weight r, before A's capacity and the budget. The delta is built for it.
    var lateNominal: Float = 0.25
    /// Amplitude gain limit of the per-band matching, in dB.
    var bandGainLimitDb: Float = 2
    /// Amplitude gain limit of the final broadband correction, in dB.
    var broadbandGainLimitDb: Float = 3

    // MARK: B, the diffuse field and its decorrelator

    /// Nominal diffuse send, as power relative to Hybrid Externalization's wet, in dB.
    var diffuseNominalDb: Float = -18
    /// Largest amplitude gain the diffuse send may request.
    var diffuseGainCeiling: Float = 4
    /// Smoothing time of the input and ambient covariances, in seconds.
    var covarianceSeconds: Float = 0.080
    /// Bass left to Hybrid Externalization: quartic high-pass at this frequency, in Hz, applied as power.
    var bassCutHz: Float = 120
    /// The centred band, in Hz.
    var vocalLowHz: Float = 200
    var vocalHighHz: Float = 4_000
    /// Ambient covariance below this rank ratio (determinant over trace squared) is faded out, not inverted.
    var rankRatioFloor: Float = 0.05
    /// Regularisation of the ambient covariance, relative to its mean ear power.
    var matchingRegularisation: Float = 0.01
    /// Largest share of the residual that the decorrelator may replace, 0 to 0.5.
    var decorrelationMix: Float = 0.30
    /// All-pass coefficients, |a| < 1, and delays in frames: distinct per ear and stage, and short, so no echo is made.
    var decorrelationLeftA: Float = 0.55
    var decorrelationRightA: Float = 0.62
    var decorrelationLeftB: Float = 0.71
    var decorrelationRightB: Float = 0.66
    var decorrelationLeftDelay: Int = 13
    var decorrelationRightDelay: Int = 17
    var decorrelationLeftDelay2: Int = 37
    var decorrelationRightDelay2: Int = 43
    /// Bound of the decorrelator's normalisation gain, as an amplitude factor.
    var decorrelationGainCeiling: Float = 1.4

    // MARK: C, the budget

    /// Largest added power of the corrections above the base, in dB relative to it.
    var addedPowerCeilingDb: Float = -15
    /// Largest power of the corrections alone, in dB relative to the base.
    var correctionCeilingDb: Float = -18
    /// Lowest power the sum may fall to, in dB relative to the base.
    var cancellationFloorDb: Float = -3
    /// Added power ceiling per band, in dB relative to that band's base power: tighter in bass and vocal bands.
    var protectedBandCeilingDb: Float = 1
    var openBandCeilingDb: Float = 2.5
    /// Smoothing time of the budget powers, in seconds.
    var budgetSeconds: Float = 0.200
    /// Largest change of the budget factor per block.
    var budgetDropPerBlock: Float = 0.5
    var budgetRisePerBlock: Float = 0.05
    /// Below this base power, in mean squared sample value, no correction runs: silence stays silence.
    var silenceFloor: Float = 1e-18
}
