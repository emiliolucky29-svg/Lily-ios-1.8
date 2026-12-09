import Foundation

/// B: the adaptive covariance domain field of Enhanced V3, from the ambient of the extraction and the measured set.
///
/// For every bin the ambient pair `a` has a covariance `Ra`, the set's measured sides give a target `Rdiffuse`, and a
/// transform `M` is chosen so that `M Ra Mᴴ` is as close to the target as the input's own rank allows:
///
///     Rt = (1 - q) Ra + q Rdiffuse
///     M  = Ra^(-1/2) (Ra^(1/2) Rt Ra^(1/2))^(1/2) Ra^(-1/2)
///
/// Both are Hermitian and positive semidefinite, so `Rt` is, and the eigenvalues of `Ra` are floored, which keeps a
/// nearly singular ambient from being inverted into a huge gain. The singular values of `M` are limited as well, and the
/// largest one is reported.
///
/// **B fills an opportunity, it does not double a field that is already there.** `q` is the ambient confidence times
/// the target blend, and it is then saturated by how far the ambient's own coherence already sits from the target's:
/// `q = confidence · blend · min(1, |γ_ambient - γ_target| / tolerance)`. When the ambient already carries the
/// target's coherence, B stops adding; when it does not, B works at full confidence. The saturation is reported, so
/// the diagnostics say how much of B was asked for and why.
///
/// **What the coherent transform cannot reach is handed to the residual.** `Rres = Rt - M Ra Mᴴ` is projected onto the
/// positive semidefinite cone, with the mass it had to remove reported, and averaged over the seven broad bands: the
/// residual is matched in the time domain by `HybridEnhancedV3ResidualMixer` on the very samples it processes, so its
/// covariance is measured where it is applied and no analysis window is added to the audio. The coherent part keeps
/// the per-bin target; the residual fills the band-level remainder, which is the reachable part of a rank-limited
/// input. The band average is a documented simplification against a per-bin fill, and it is the one that costs no
/// extra window.
///
/// **Target.** `Rdiffuse` is `0.5 (h_SL h_SLᴴ + h_SR h_SRᴴ)` from the measured sides, smoothed over three bins and
/// normalised to a mean ear power of one: its coherence is the measured pair's own and varies with frequency. The set
/// has no measurement behind the listener, so nothing is invented there.
///
/// **Ablations.** With `.coherenceMatching` the target's cross term is the ambient's own, so B changes power and not
/// coherence; with `.covariance` the field is the ambient with no transform at all and no residual target.
///
/// Real-time: every array is allocated in `init`. Nothing here allocates, locks, logs or waits.
final class HybridEnhancedV3CovarianceRenderer {
    static let bandCount = HybridEnhancedBands.count

    let bins: Int
    /// Mean covariance error of the transform against its target, in dB.
    private(set) var errorDb: Float = 0
    /// Largest singular value the transform asked for in the last frame.
    private(set) var largestGain: Float = 1
    /// Mass of negative eigenvalue that the residual projection had to remove in the last frame.
    private(set) var projectedMass: Float = 0
    /// Frames in which the transform was limited.
    private(set) var limited: UInt64 = 0
    /// Mean `q` of the last frame, and how much of it was suppressed by the saturation.
    private(set) var blend: Float = 0
    private(set) var saturation: Float = 0
    /// Mean distance between the ambient's and the target's coherence, and the mean target coherence.
    private(set) var coherenceDistance: Float = 0
    private(set) var targetCoherence: Float = 0
    /// The input covariance's own geometry in the last frame.
    private(set) var largestEigenvalue: Float = 0
    private(set) var smallestEigenvalue: Float = 0
    private(set) var condition: Float = 1
    /// The band-level covariance that the coherent part could not reach, for the time-domain residual mixer.
    let residualTarget: UnsafeMutablePointer<HybridEnhancedV3Covariance>

    /// `Rdiffuse` per bin, mean ear power one.
    private let target: UnsafeMutablePointer<HybridEnhancedV3Covariance>
    private let targetCoherenceTable: UnsafeMutablePointer<Float>
    private let targetBalance: UnsafeMutablePointer<Float>
    /// The smoothed transform per bin, and a scratch transform for the frequency smoothing.
    private let transform: UnsafeMutablePointer<HybridEnhancedV3Transform>
    private let scratchTransform: UnsafeMutablePointer<HybridEnhancedV3Transform>
    /// The broad band each bin belongs to, and how many bins that band has, so a band average costs a division.
    private let bandOfBin: UnsafeMutablePointer<Int32>
    private let binsInBand: UnsafeMutablePointer<Float>
    private let smoothing: Float
    private let regularisation: Float
    private let gainCeiling: Float
    private let blendCeiling: Float
    private let frequencySmoothing: Float
    private let coherenceTolerance: Float
    private let matchesCoherence: Bool
    private let transforms: Bool

    /// `pairs` holds FL, FR, C, SL and SR at the render rate, in the renderer's order, as the stage has them.
    init?(pairs: [[Float]], taps: Int, bins: Int, fftSize: Int, rate: Double,
          configuration: HybridEnhancedV3Configuration) {
        guard bins > 8, taps >= 256, pairs.count >= 5, pairs.allSatisfy({ $0.count >= taps * 2 }),
              fftSize >= 256 else { return nil }
        self.bins = bins
        target = .allocate(capacity: bins)
        targetCoherenceTable = .allocate(capacity: bins)
        targetBalance = .allocate(capacity: bins)
        transform = .allocate(capacity: bins)
        scratchTransform = .allocate(capacity: bins)
        bandOfBin = .allocate(capacity: bins)
        binsInBand = .allocate(capacity: Self.bandCount)
        residualTarget = .allocate(capacity: Self.bandCount)
        target.initialize(repeating: .zero, count: bins)
        residualTarget.initialize(repeating: .zero, count: Self.bandCount)
        for pointer in [transform, scratchTransform] {
            pointer.initialize(repeating: .identity, count: bins)
        }
        targetCoherenceTable.update(repeating: 0, count: bins)
        targetBalance.update(repeating: 0, count: bins)

        let table = Self.measuredTarget(pairs: pairs, taps: taps, bins: bins, fftSize: fftSize, rate: rate)
        for bin in 0..<bins {
            target[bin] = table.covariance[bin]
            targetCoherenceTable[bin] = table.coherence[bin]
            targetBalance[bin] = table.balance[bin]
        }
        // The broad band of every bin, from the same edges the time-domain splitter uses, so the residual target and
        // the residual's own bands name the same ranges.
        var counts = [Int](repeating: 0, count: Self.bandCount)
        for bin in 0..<bins {
            let frequency = Float(Double(bin) * rate / Double(fftSize))
            var band = 0
            for edge in HybridEnhancedBands.edges where frequency >= edge { band += 1 }
            band = min(band, Self.bandCount - 1)
            bandOfBin[bin] = Int32(band)
            counts[band] += 1
        }
        for band in 0..<Self.bandCount {
            binsInBand[band] = Float(max(counts[band], 1))
        }
        smoothing = Float(1 - exp(-Double(max(configuration.hop, 1))
                                    / (rate * Double(configuration.covarianceSeconds))))
        regularisation = configuration.regularisation
        gainCeiling = configuration.covarianceGainCeiling
        blendCeiling = configuration.targetBlend
        frequencySmoothing = configuration.transformSmoothing
        coherenceTolerance = configuration.coherenceTolerance
        matchesCoherence = !configuration.isAblated(.coherenceMatching)
        transforms = !configuration.isAblated(.covariance)
    }

    deinit {
        for pointer in [target, residualTarget] { pointer.deallocate() }
        for pointer in [targetCoherenceTable, targetBalance, binsInBand] { pointer.deallocate() }
        for pointer in [transform, scratchTransform] { pointer.deallocate() }
        bandOfBin.deallocate()
    }

    /// Forgets every statistic, as a seek or a new item does.
    func reset() {
        for pointer in [transform, scratchTransform] {
            pointer.update(repeating: .identity, count: bins)
        }
        residualTarget.update(repeating: .zero, count: Self.bandCount)
        errorDb = 0
        largestGain = 1
        projectedMass = 0
        blend = 0
        saturation = 0
        coherenceDistance = 0
        targetCoherence = 0
        largestEigenvalue = 0
        smallestEigenvalue = 0
        condition = 1
    }

    /// One frame: the ambient in, B's coherent field out, and the band-level residual target for the mixer.
    func process(ambientLeftRe: UnsafePointer<Float>, ambientLeftIm: UnsafePointer<Float>,
                 ambientRightRe: UnsafePointer<Float>, ambientRightIm: UnsafePointer<Float>,
                 covariance: UnsafePointer<HybridEnhancedV3Covariance>, confidence: UnsafePointer<Float>,
                 permission: UnsafePointer<Float>,
                 outLeftRe: UnsafeMutablePointer<Float>, outLeftIm: UnsafeMutablePointer<Float>,
                 outRightRe: UnsafeMutablePointer<Float>, outRightIm: UnsafeMutablePointer<Float>) {
        let count = bins
        residualTarget.update(repeating: .zero, count: Self.bandCount)
        var errorSum: Double = 0
        var counted = 0
        var blendSum: Float = 0
        var saturationSum: Float = 0
        var distanceSum: Float = 0
        var coherenceSum: Float = 0
        var largest: Float = 1
        var projected: Float = 0
        var largestEigenvalue: Float = 0
        var smallestEigenvalue: Float = .greatestFiniteMagnitude
        var condition: Float = 1
        for bin in 0..<count {
            let ambient = HybridEnhancedV3Vector(first: SpatialComplex(re: ambientLeftRe[bin], im: ambientLeftIm[bin]),
                                                second: SpatialComplex(re: ambientRightRe[bin],
                                                                      im: ambientRightIm[bin]))
            let ra = covariance[bin]
            let mean = max(ra.mean, 1e-20)
            let basis = HybridEnhancedV3Matrix.eigen(ra)
            largestEigenvalue = max(largestEigenvalue, basis.major)
            if basis.major > 1e-24 { smallestEigenvalue = min(smallestEigenvalue, basis.minor) }
            if basis.minor > 1e-24 { condition = max(condition, basis.major / basis.minor) }
            let floor = max(regularisation * mean, 1e-20)
            let distance = abs(ra.coherence - targetCoherenceTable[bin])
            distanceSum += distance
            coherenceSum += targetCoherenceTable[bin]
            // q: the confidence and the blend, saturated by how close the ambient already is to the target's coherence.
            let raw = min(max(confidence[bin] * blendCeiling, 0), 1)
            let saturation = min(1, distance / max(coherenceTolerance, 1e-3))
            let q = raw * saturation
            blendSum += q
            if raw > 1e-6 { saturationSum += 1 - q / raw }
            var scaledTarget = HybridEnhancedV3Covariance(ll: mean * target[bin].ll, rr: mean * target[bin].rr,
                                                          lr: mean * target[bin].lr)
            if !matchesCoherence {
                // The ablation keeps the ambient's own coherence: B then changes power, not coherence.
                scaledTarget.lr = ra.lr
            }
            var rt = (1 - q) * ra + q * scaledTarget
            if !rt.isFinite { rt = ra }
            let reached: HybridEnhancedV3Covariance
            var value = HybridEnhancedV3Transform.identity
            if transforms, q > 1e-6 {
                let computed = HybridEnhancedV3Matrix.transform(from: ra, to: rt, regularisation: regularisation,
                                                                ceiling: gainCeiling)
                largest = max(largest, computed.value.largestSingularValue)
                if computed.limited { limited &+= 1 }
                value = computed.value
                // A light smoothing across frequency, so two neighbouring bins do not step. The covariance error
                // below is the error of the transform that is actually applied.
                if frequencySmoothing > 0, bin > 0, bin + 1 < count, scratchTransform[bin].isFinite {
                    value = value.blended(toward: scratchTransform[bin], weight: 0.5 * frequencySmoothing)
                }
                scratchTransform[bin] = value
                reached = value.applied(to: ra)
            } else {
                rt = ra
                reached = ra
            }
            transform[bin] = value
            let coherent = value.apply(ambient)
            let difference = rt - reached
            errorSum += Double(max(abs(difference.ll) + abs(difference.rr) + 2 * difference.lr.norm2, 0))
                / Double(max(rt.trace + floor, 1e-20))
            counted += 1
            // The band-level remainder, projected onto the cone with its mass reported: this is what the residual
            // mixer will match, in the time domain, on the samples it actually processes.
            if transforms {
                let projectedResidual = HybridEnhancedV3Matrix.projected(difference)
                projected += projectedResidual.removed
                let band = Int(bandOfBin[bin])
                let weight = 1 / binsInBand[band]
                let slot = band
                residualTarget[slot] = residualTarget[slot] + weight * projectedResidual.value
            }
            let mask = min(max(permission[bin], 0), 1)
            let left = mask * coherent.first
            let right = mask * coherent.second
            outLeftRe[bin] = left.re.isFinite ? left.re : 0
            outLeftIm[bin] = left.im.isFinite ? left.im : 0
            outRightRe[bin] = right.re.isFinite ? right.re : 0
            outRightIm[bin] = right.im.isFinite ? right.im : 0
        }
        errorDb = counted > 0 ? Float(10 * log10(1 + errorSum / Double(counted))) : 0
        largestGain = largest
        projectedMass = projected
        blend = count > 0 ? blendSum / Float(count) : 0
        saturation = count > 0 ? saturationSum / Float(count) : 0
        coherenceDistance = count > 0 ? distanceSum / Float(count) : 0
        targetCoherence = count > 0 ? coherenceSum / Float(count) : 0
        self.largestEigenvalue = largestEigenvalue
        self.smallestEigenvalue = smallestEigenvalue.isFinite ? smallestEigenvalue : 0
        self.condition = condition
    }

    /// The measured target of one bin: `0.5 (h_SL h_SLᴴ + h_SR h_SRᴴ)` from the set's own sides, smoothed over
    /// three bins and normalised to a mean ear power of one, with its coherence and its balance.
    static func measuredTarget(pairs: [[Float]], taps: Int, bins: Int, fftSize: Int,
                                rate: Double) -> (covariance: [HybridEnhancedV3Covariance],
                                                  coherence: [Float], balance: [Float]) {
        let fft = ComplexFFT(size: max(taps, fftSize))
        let size = fft.size
        var spectra: [[SpatialComplex]] = []
        // Order: SL left, SL right, SR left, SR right.
        for source in [3, 4] {
            for ear in 0..<2 {
                var re = [Float](repeating: 0, count: size)
                var im = [Float](repeating: 0, count: size)
                for tap in 0..<min(taps, size) {
                    let value = pairs[source][ear * taps + tap]
                    re[tap] = value.isFinite ? value : 0
                }
                re.withUnsafeMutableBufferPointer { r in
                    im.withUnsafeMutableBufferPointer { i in
                        if let rb = r.baseAddress, let ib = i.baseAddress {
                            fft.transform(rb, ib, inverse: false)
                        }
                    }
                }
                spectra.append((0..<bins).map { bin in
                    let index = min(size / 2, bin * size / fftSize)
                    return SpatialComplex(re: re[index], im: im[index])
                })
            }
        }
        var raw = [HybridEnhancedV3Covariance](repeating: .zero, count: bins)
        for bin in 0..<bins {
            raw[bin] = HybridEnhancedV3Covariance(
                ll: 0.5 * (spectra[0][bin].norm2 + spectra[2][bin].norm2),
                rr: 0.5 * (spectra[1][bin].norm2 + spectra[3][bin].norm2),
                lr: 0.5 * (spectra[0][bin] * spectra[1][bin].conj + spectra[2][bin] * spectra[3][bin].conj)
            )
        }
        // Three bins of smoothing, so a notch in one measured response does not become a notch in the field.
        var smoothed = [HybridEnhancedV3Covariance](repeating: .zero, count: bins)
        for bin in 0..<bins {
            var sum = HybridEnhancedV3Covariance.zero
            var count: Float = 0
            for other in max(0, bin - 1)...min(bins - 1, bin + 1) {
                sum = sum + raw[other]
                count += 1
            }
            smoothed[bin] = (1 / max(count, 1)) * sum
        }
        var power: Double = 0
        for bin in 0..<bins { power += Double(smoothed[bin].mean) }
        let mean = power / Double(max(bins, 1))
        let scale: Float = mean > 1e-30 ? Float(1 / mean) : 1
        var covariance = [HybridEnhancedV3Covariance](repeating: .zero, count: bins)
        var coherence = [Float](repeating: 0, count: bins)
        var balance = [Float](repeating: 1, count: bins)
        for bin in 0..<bins {
            covariance[bin] = HybridEnhancedV3Covariance(ll: scale * smoothed[bin].ll,
                                                          rr: scale * smoothed[bin].rr,
                                                          lr: scale * smoothed[bin].lr)
            coherence[bin] = covariance[bin].coherence
            let ratio = covariance[bin].rr / max(covariance[bin].ll, 1e-20)
            balance[bin] = ratio.isFinite ? min(max(ratio.squareRoot(), 0.25), 4) : 1
        }
        _ = rate
        return (covariance, coherence, balance)
    }

    /// The residual target of one band, for the diagnostics: its own power relative to the coherent field's.
    func residualTargetPower(_ band: Int) -> Float {
        band >= 0 && band < Self.bandCount ? residualTarget[band].mean : 0
    }

    var description: String {
        """
        spatial.enhanced.v3.covariance bins=\(bins) errorDb=\(errorDb) largestGain=\(largestGain) \
        projectedMass=\(projectedMass) blend=\(blend) saturation=\(saturation) \
        coherenceDistance=\(coherenceDistance) targetCoherence=\(targetCoherence) limited=\(limited) \
        target=measured lateral pair, three-bin smoothing, mean ear power one \
        residual=per-band target for the time-domain mixer, no analysis window added
        """
    }
}
