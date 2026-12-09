import Foundation

/// The primary/ambient extraction of Enhanced V3, from the complex 2x2 covariance of one bin.
///
/// A panned instrument is not ambient, a lateral voice is not ambient, and a stereo synth is not diffuse: a
/// decomposition on Mid and Side would answer all three wrongly. What is used here is the covariance's own
/// geometry. With `R = Σ λ_i u_i u_i^H`, the coherent share of a bin is `1 - λ_min / λ_max`, and the coherent
/// component is that share of the projection onto the dominant eigenvector; the ambient is exactly what is left, so
/// `ambient + primary` reconstructs the bin to the last bit of Float arithmetic. A source panned hard left, a source
/// panned hard right and a centred source are all rank-one, so all three are kept as primary; a bin where two
/// independent sources are equally loud is rank two with equal eigenvalues, and its direction is not determined: the
/// coherent share then falls to zero and the ambiguity is reported rather than invented into a direction.
///
/// ICTD. A coherent source of two instruments can arrive a few frames apart in the two channels, which lowers the
/// measured coherence without making it ambient. A bounded delay `d` is therefore estimated per frame from the slope
/// of the cross spectrum's phase over the bins that are coherent, `φ(k + 1) - φ(k) = -2πd/N`, which is unambiguous
/// while `|d| < N/2`, and the right channel is rotated by `e^{jωd}` for the extraction only. The rotation is undone
/// before the ambient leaves this object, so no source is ever re-timed: it is used to recognise a relation, not to
/// move it. A compensated correlation is evidence only while the delay is worth compensating and the coherence
/// supports it; otherwise the delay is faded out.
///
/// The ambient's own covariance is smoothed per bin, and that is what B renders from, so the field is produced from
/// the measured ambient rather than from a Mid/Side assumption.
///
/// Real-time: everything is allocated in `init`. Nothing here allocates, locks, logs or waits.
final class HybridEnhancedV3Extractor {
    struct Decomposition {
        var primaryLeft = SpatialComplex.zero
        var primaryRight = SpatialComplex.zero
        var ambientLeft = SpatialComplex.zero
        var ambientRight = SpatialComplex.zero
        /// `1 - λ_min / λ_max`, 1 for a coherent bin and 0 for an isotropic one.
        var coherence: Float = 0
        /// How much of the primary sits in phase at equal level, 1 for `L = R`, 0 for `L` only or `L = -R`.
        var centreAmount: Float = 0
        var rankRatio: Float = 0
    }

    let bins: Int
    let fftSize: Int
    let sampleRate: Double
    let hop: Int

    /// The spectrally analysed ambient pair, per bin: the extraction's output, timing untouched.
    let ambientLeftRe: UnsafeMutablePointer<Float>
    let ambientLeftIm: UnsafeMutablePointer<Float>
    let ambientRightRe: UnsafeMutablePointer<Float>
    let ambientRightIm: UnsafeMutablePointer<Float>
    /// Ambient confidence `qA` in [0, 1] per bin: how much of this bin may be treated as diffuse.
    let confidence: UnsafeMutablePointer<Float>
    /// `|γ|` of the bin, from the delay-compensated covariance.
    let coherence: UnsafeMutablePointer<Float>
    /// How centred the coherent part is, per bin.
    let centred: UnsafeMutablePointer<Float>
    /// Smoothed covariance of the ambient, per bin: what B's target blending reads.
    let ambientCovariance: UnsafeMutablePointer<HybridEnhancedV3Covariance>
    /// Smoothed covariance of the delay-compensated input, per bin: what the extraction's weights read.
    let alignedCovariance: UnsafeMutablePointer<HybridEnhancedV3Covariance>
    /// Spectral flux per bin, positive rise of power over the slow statistic, in dB.
    let flux: UnsafeMutablePointer<Float>
    /// Persistence of a spectral peak, 0 for a flat region and 1 for a stable tone.
    let tonality: UnsafeMutablePointer<Float>
    /// Stability of the coherent direction over the stability time, 0 to 1.
    let directionStability: UnsafeMutablePointer<Float>
    /// Slow and fast mean ear power per bin, for the transient and the budget statistics.
    let slowPower: UnsafeMutablePointer<Float>
    let fastPower: UnsafeMutablePointer<Float>
    /// Evidence of a coherent source outside the centre, per bin, used to protect lateral sources.
    let lateralEvidence: UnsafeMutablePointer<Float>

    /// The frame's own delay estimate in frames, and its own ambiguity: the mean of `1 - coherence`.
    private(set) var delayFrames: Float = 0
    /// How much the delay estimate is trusted, 0 to 1, and the residual of its phase-slope fit in radians.
    private(set) var delayConfidence: Float = 0
    private(set) var delayFit: Float = 0
    private(set) var ambiguity: Float = 0
    /// Frames since the extractor was made or reset.
    private(set) var frames: UInt64 = 0

    private let rotationRe: UnsafeMutablePointer<Float>
    private let rotationIm: UnsafeMutablePointer<Float>
    private let magnitude: UnsafeMutablePointer<Float>
    private let lastMagnitude: UnsafeMutablePointer<Float>
    private let alphaFast: Float
    private let alphaSlow: Float
    private let alphaCovariance: Float
    private let alphaTonal: Float
    private let alphaDirection: Float
    private let alphaDelay: Float
    private let regularisation: Float
    private let rankFloor: Float
    private let delayFloor: Float
    /// Largest phase-slope fit residual at which the compensation is used at all.
    private let delayFitFloor: Float
    private let maximumDelay: Float
    private let lowBin: Int
    private let highBin: Int

    init?(bins: Int, fftSize: Int, hop: Int, sampleRate: Double,
          configuration: HybridEnhancedV3Configuration) {
        guard bins > 8, fftSize >= 256, hop >= 32, sampleRate >= 8_000 else { return nil }
        self.bins = bins
        self.fftSize = fftSize
        self.hop = hop
        self.sampleRate = sampleRate
        ambientLeftRe = .allocate(capacity: bins)
        ambientLeftIm = .allocate(capacity: bins)
        ambientRightRe = .allocate(capacity: bins)
        ambientRightIm = .allocate(capacity: bins)
        confidence = .allocate(capacity: bins)
        coherence = .allocate(capacity: bins)
        centred = .allocate(capacity: bins)
        flux = .allocate(capacity: bins)
        tonality = .allocate(capacity: bins)
        directionStability = .allocate(capacity: bins)
        slowPower = .allocate(capacity: bins)
        fastPower = .allocate(capacity: bins)
        lateralEvidence = .allocate(capacity: bins)
        rotationRe = .allocate(capacity: bins)
        rotationIm = .allocate(capacity: bins)
        magnitude = .allocate(capacity: bins)
        lastMagnitude = .allocate(capacity: bins)
        ambientCovariance = .allocate(capacity: bins)
        alignedCovariance = .allocate(capacity: bins)
        for pointer in [ambientLeftRe, ambientLeftIm, ambientRightRe, ambientRightIm, confidence, coherence,
                        centred, flux, tonality, directionStability, slowPower, fastPower, lateralEvidence,
                        rotationRe, rotationIm, magnitude, lastMagnitude] {
            pointer.update(repeating: 0, count: bins)
        }
        ambientCovariance.initialize(repeating: HybridEnhancedV3Covariance(), count: bins)
        alignedCovariance.initialize(repeating: HybridEnhancedV3Covariance(), count: bins)
        for bin in 0..<bins {
            rotationRe[bin] = 1
            rotationIm[bin] = 0
        }
        let rate = sampleRate
        alphaFast = Float(1 - exp(-Double(hop) / (rate * Double(configuration.fastSeconds))))
        alphaSlow = Float(1 - exp(-Double(hop) / (rate * Double(configuration.slowSeconds))))
        alphaCovariance = Float(1 - exp(-Double(hop) / (rate * Double(configuration.covarianceSeconds))))
        alphaTonal = Float(1 - exp(-Double(hop) / (rate * Double(configuration.tonalSeconds))))
        alphaDirection = Float(1 - exp(-Double(hop) / (rate * Double(configuration.stabilitySeconds))))
        // The delay itself moves with the content, so it is smoothed over a few frames only: a source that moves
        // should not keep a compensation it no longer needs.
        alphaDelay = 0.25
        regularisation = configuration.regularisation
        rankFloor = configuration.rankFloor
        delayFloor = configuration.delayCoherenceFloor
        delayFitFloor = max(configuration.delayFitFloor, 1e-3)
        maximumDelay = Float(min(configuration.maximumDelayFrames, fftSize / 8))
        let low = Int(150 * Double(fftSize) / rate)
        let high = Int(4_000 * Double(fftSize) / rate)
        lowBin = min(max(low, 1), bins - 2)
        highBin = min(max(high, lowBin + 1), bins - 1)
    }

    deinit {
        for pointer in [ambientLeftRe, ambientLeftIm, ambientRightRe, ambientRightIm, confidence, coherence,
                        centred, flux, tonality, directionStability, slowPower, fastPower, lateralEvidence,
                        rotationRe, rotationIm, magnitude, lastMagnitude, ambientCovariance, alignedCovariance] {
            pointer.deallocate()
        }
    }

    /// Forgets every statistic, as a seek or a new item does.
    func reset() {
        for pointer in [ambientLeftRe, ambientLeftIm, ambientRightRe, ambientRightIm, confidence, coherence,
                        centred, flux, tonality, directionStability, slowPower, fastPower, lateralEvidence,
                        magnitude, lastMagnitude] {
            pointer.update(repeating: 0, count: bins)
        }
        ambientCovariance.update(repeating: HybridEnhancedV3Covariance(), count: bins)
        alignedCovariance.update(repeating: HybridEnhancedV3Covariance(), count: bins)
        for bin in 0..<bins {
            rotationRe[bin] = 1
            rotationIm[bin] = 0
        }
        delayFrames = 0
        delayConfidence = 0
        delayFit = 0
        ambiguity = 0
        frames = 0
    }

    /// One analysed frame. `left` and `right` are the input's spectra, `layout` the bands of the diagnostics.
    func analyse(leftRe: UnsafePointer<Float>, leftIm: UnsafePointer<Float>,
                 rightRe: UnsafePointer<Float>, rightIm: UnsafePointer<Float>,
                 layout: HybridEnhancedV3BandLayout) {
        frames &+= 1
        let count = bins
        // 1. The instantaneous covariance, and the magnitude the tonal test compares with the last frame's.
        var coherenceSum: Float = 0
        var counted = 0
        for bin in 0..<count {
            let l = SpatialComplex(re: leftRe[bin], im: leftIm[bin])
            let r = SpatialComplex(re: rightRe[bin], im: rightIm[bin])
            let instant = HybridEnhancedV3Covariance(outer: HybridEnhancedV3Vector(first: l, second: r))
            let previous = alignedCovariance[bin]
            alignedCovariance[bin] = previous.smoothed(toward: instant, alpha: alphaCovariance)
            let power = l.norm2 + r.norm2
            let value = power.squareRoot()
            magnitude[bin] = value
            slowPower[bin] += alphaSlow * (power - slowPower[bin])
            fastPower[bin] += alphaFast * (power - fastPower[bin])
            let rise = 10 * log10((power + 1e-20) / (slowPower[bin] + 1e-20))
            flux[bin] = min(max(rise, 0), 24)
            // A peak that survives a hundred milliseconds is a tone; a peak that does not is noise or a transient.
            let neighbour = 0.5 * (lastMagnitude[max(bin - 1, 0)] + lastMagnitude[min(bin + 1, count - 1)])
            let peak = neighbour > 1e-20 ? value / neighbour : 1
            let instantTone = min(max((peak - 1) / 2, 0), 1)
            tonality[bin] += alphaTonal * (instantTone - tonality[bin])
            lastMagnitude[bin] = value
            if bin > 0, bin < highBin, bin >= lowBin {
                coherenceSum += instant.coherence
                counted += 1
            }
        }
        // 2. The delay estimate, from the slope of the phase of the cross spectrum, weighted by both the coherence and
        // the bin's own energy. A loud, coherent bin carries a usable phase; a quiet one carries noise, and an unwrap that
        // weights them alike is unstable, which is why the weight is the coherence times the power.
        var weighted: Float = 0
        var weightSum: Float = 0
        var sumOfSquares: Float = 0
        if counted > 0 {
            // The bins at DC and at Nyquist have no phase difference to estimate: they are excluded, and so is any bin
            // whose coherence or energy is not worth trusting.
            let firstBin = max(lowBin, 1)
            let lastBin = min(highBin, count - 2)
            for bin in firstBin...max(firstBin, lastBin) {
                let smoothed = alignedCovariance[bin]
                let weight = smoothed.coherence * max(smoothed.trace, 1e-20)
                guard smoothed.coherence > delayFloor else { continue }
                let this = smoothed.lr
                let next = alignedCovariance[min(bin + 1, count - 1)].lr
                let first = atan2(Double(this.im), Double(this.re))
                let second = atan2(Double(next.im), Double(next.re))
                var difference = second - first
                if difference > .pi { difference -= 2 * .pi }
                if difference < -.pi { difference += 2 * .pi }
                weighted += weight * Float(difference)
                weightSum += weight
            }
        }
        let mean = weightSum > 1e-12 ? weighted / weightSum : 0
        // The fit's own residual: how far the measured phase differences sit from the line the slope describes. A
        // tonal, periodic or doubly arriving pair leaves a large residual, and the compensation is then withdrawn.
        if weightSum > 1e-12 {
            let firstBin = max(lowBin, 1)
            let lastBin = min(highBin, count - 2)
            for bin in firstBin...max(firstBin, lastBin) {
                let smoothed = alignedCovariance[bin]
                guard smoothed.coherence > delayFloor else { continue }
                let weight = smoothed.coherence * max(smoothed.trace, 1e-20)
                let this = smoothed.lr
                let next = alignedCovariance[min(bin + 1, count - 1)].lr
                let first = atan2(Double(this.im), Double(this.re))
                let second = atan2(Double(next.im), Double(next.re))
                var difference = second - first
                if difference > .pi { difference -= 2 * .pi }
                if difference < -.pi { difference += 2 * .pi }
                let error = Float(difference) - mean
                sumOfSquares += weight * error * error
            }
        }
        let fit = weightSum > 1e-12 ? (sumOfSquares / weightSum).squareRoot() : Float.pi
        let estimate = weightSum > 1e-12
            ? -Float(fftSize) * mean / (2 * Float.pi)
            : 0
        let bounded = estimate.isFinite ? min(max(estimate, -maximumDelay), maximumDelay) : 0
        // The estimate is used only where the coherence, the fit and the tonal context all support it: the support is a
        // smooth minimum of the three, never a product that a single weak factor could close.
        let coherenceSupport = weightSum > 1e-12
            ? min(weightSum / Float(max(counted, 1)) / max(delayFloor, 1e-6), 1)
            : 0
        let fitSupport = delayFitFloor > 0 ? min(max(1 - fit / delayFitFloor, 0), 1) : 1
        var tonalMean: Float = 0
        var tonalCount = 0
        for bin in max(lowBin, 1)..<max(max(lowBin, 1), min(highBin, count - 1)) {
            tonalMean += tonality[bin]
            tonalCount += 1
        }
        tonalMean = tonalCount > 0 ? tonalMean / Float(tonalCount) : 0
        let tonalSupport = min(max(1 - 0.7 * tonalMean, 0), 1)
        let support = min(coherenceSupport, min(fitSupport, tonalSupport))
        delayFit = fit
        delayConfidence += alphaDelay * (support - delayConfidence)
        if !delayConfidence.isFinite { delayConfidence = 0 }
        // The compensation is withdrawn smoothly when the evidence weakens: a stale delay is worse than none.
        delayFrames += alphaDelay * (bounded * delayConfidence - delayFrames)
        if !delayFrames.isFinite { delayFrames = 0 }
        // 3. The rotation that compensates it, and the extraction itself.
        var ambiguitySum: Float = 0
        for bin in 0..<count {
            let angle = 2 * Double.pi * Double(bin) * Double(delayFrames) / Double(fftSize)
            let cosine = Float(cos(angle))
            let sine = Float(sin(angle))
            rotationRe[bin] = cosine
            rotationIm[bin] = sine
            let l = SpatialComplex(re: leftRe[bin], im: leftIm[bin])
            let r = SpatialComplex(re: rightRe[bin], im: rightIm[bin])
            let alignedR = SpatialComplex(re: r.re * cosine - r.im * sine, im: r.re * sine + r.im * cosine)
            let parts = decompose(left: l, right: alignedR, covariance: alignedCovariance[bin])
            coherence[bin] = parts.coherence
            centred[bin] = parts.centreAmount
            ambiguitySum += 1 - parts.coherence
            // The ambient is rotated back, so its own timing is the input's: nothing is re-timed.
            let backL = SpatialComplex(re: parts.ambientLeft.re * cosine + parts.ambientLeft.im * sine,
                                       im: parts.ambientLeft.im * cosine - parts.ambientLeft.re * sine)
            let backR = SpatialComplex(re: parts.ambientRight.re * cosine + parts.ambientRight.im * sine,
                                       im: parts.ambientRight.im * cosine - parts.ambientRight.re * sine)
            ambientLeftRe[bin] = backL.re
            ambientLeftIm[bin] = backL.im
            ambientRightRe[bin] = backR.re
            ambientRightIm[bin] = backR.im
            ambientCovariance[bin] = ambientCovariance[bin].smoothed(
                toward: HybridEnhancedV3Covariance(outer: HybridEnhancedV3Vector(first: backL, second: backR)),
                alpha: alphaCovariance
            )
            confidence[bin] = confidenceOf(bin: bin, covariance: alignedCovariance[bin], parts: parts)
            // A coherent component away from the centre is a lateral source: it is evidence for protection, and it
            // rises with coherence and with how far the direction sits from the centre axis.
            let lateral = max(parts.coherence - 0.2, 0) / 0.8 * (1 - parts.centreAmount)
            lateralEvidence[bin] += alphaSlow * (min(max(lateral, 0), 1) - lateralEvidence[bin])
            let instantStability = min(lateralEvidence[bin], 1) * parts.coherence
            directionStability[bin] += alphaDirection * (instantStability - directionStability[bin])
        }
        ambiguity = count > 0 ? min(max(ambiguitySum / Float(count), 0), 1) : 0
        _ = layout
    }

    /// The ambient confidence of one bin, in [0, 1].
    ///
    /// Four pieces of evidence are required, and each of them alone is not enough: the covariance's rank, the bin's
    /// diffuseness, the agreement between the fast and the slow statistic, and the absence of a stable tone. They are
    /// multiplied because this is a confidence, not the permission mask: a lower confidence means less processing,
    /// which is always the safe direction. Silence is not measured here; the caller closes the stage below its own
    /// silence floor.
    private func confidenceOf(bin: Int, covariance: HybridEnhancedV3Covariance,
                              parts: Decomposition) -> Float {
        let rank = min(max(2 * parts.rankRatio.squareRoot(), 0), 1)
        let diffuseness = min(max(1 - parts.coherence, 0), 1)
        let evidence = (rank * diffuseness).squareRoot()
        let total = covariance.trace
        guard total > 1e-20 else { return 0 }
        // A hard-panned source has one ear far below the other: its covariance's shape is less reliable, so the send
        // falls toward zero even when a momentary coherence looks low.
        let balance = min(covariance.ll, covariance.rr) / max(max(covariance.ll, covariance.rr), 1e-20)
        let balanced = smoothstep(balance, 0.02, 0.20)
        // The fast statistic differs from the slow one during an attack; that difference is not diffuseness.
        let fast = fastPower[bin]
        let slow = slowPower[bin]
        let agreement = slow > 1e-20 ? min(1, (fast / slow).squareRoot()) : 0
        // A stable tone is a source, not a room.
        let tonal = 1 - 0.9 * min(max(tonality[bin], 0), 1)
        let value = evidence * balanced * agreement * tonal
        return value.isFinite ? min(max(value, 0), 1) : 0
    }

    /// The decomposition of one bin, from the delay-compensated pair and the smoothed covariance.
    ///
    /// `primary = coherence * u₁ (u₁^H x)` and `ambient = x - primary`, exactly, so their sum is the input bin.
    /// A covariance that is nearly isotropic has no determined direction, and the coherent share is then near zero,
    /// so nothing is taken for a source; a rank-one covariance keeps all of its projection.
    static func decompose(left: SpatialComplex, right: SpatialComplex,
                          covariance: HybridEnhancedV3Covariance) -> Decomposition {
        var out = Decomposition()
        let total = covariance.trace
        guard total > 1e-24, covariance.isFinite else {
            out.ambientLeft = left
            out.ambientRight = right
            return out
        }
        let basis = HybridEnhancedV3Matrix.eigen(covariance)
        let coherence = basis.major > 1e-20 ? min(max(1 - basis.minor / basis.major, 0), 1) : 0
        out.coherence = coherence
        out.rankRatio = covariance.rankRatio
        let axis = basis.first
        let projection = axis.inner(HybridEnhancedV3Vector(first: left, second: right))
        out.primaryLeft = coherence * (axis.first * projection)
        out.primaryRight = coherence * (axis.second * projection)
        out.ambientLeft = left - out.primaryLeft
        out.ambientRight = right - out.primaryRight
        out.centreAmount = min(max(2 * (axis.first * axis.second.conj).re, 0), 1)
        return out
    }

    private func smoothstep(_ value: Float, _ low: Float, _ high: Float) -> Float {
        let t = min(max((value - low) / max(high - low, 1e-12), 0), 1)
        return t * t * (3 - 2 * t)
    }

    var description: String {
        "spatial.enhanced.v3.extraction delayFrames=\(delayFrames) delayConfidence=\(delayConfidence) "
            + "delayFit=\(delayFit) ambiguity=\(ambiguity) frames=\(frames)"
    }
}
