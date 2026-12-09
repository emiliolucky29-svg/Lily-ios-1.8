import Foundation

/// A Hermitian 2x2 matrix with a real diagonal: [[ll, lr], [conj lr, rr]].
struct HybridEnhancedHermitian {
    var ll: Float
    var rr: Float
    var lr: SpatialComplex

    static let zero = HybridEnhancedHermitian(ll: 0, rr: 0, lr: .zero)
}

/// A general complex 2x2 matrix: [[a, b], [c, d]].
struct HybridEnhancedMat2 {
    var a: SpatialComplex
    var b: SpatialComplex
    var c: SpatialComplex
    var d: SpatialComplex

    init(a: SpatialComplex, b: SpatialComplex, c: SpatialComplex, d: SpatialComplex) {
        self.a = a
        self.b = b
        self.c = c
        self.d = d
    }

    init(hermitian h: HybridEnhancedHermitian) {
        self.init(a: SpatialComplex(re: h.ll, im: 0), b: h.lr, c: h.lr.conj, d: SpatialComplex(re: h.rr, im: 0))
    }

    /// The inverse of a Hermitian matrix. Its determinant is floored, so a nearly singular matrix has a bounded inverse.
    init(inverseOf h: HybridEnhancedHermitian, determinantFloor floor: Float) {
        let determinant = max(h.ll * h.rr - h.lr.norm2, max(floor, 1e-30))
        let scale = 1 / determinant
        self.init(a: SpatialComplex(re: scale * h.rr, im: 0), b: (-scale) * h.lr,
                  c: (-scale) * h.lr.conj, d: SpatialComplex(re: scale * h.ll, im: 0))
    }

    static func * (lhs: HybridEnhancedMat2, rhs: HybridEnhancedMat2) -> HybridEnhancedMat2 {
        HybridEnhancedMat2(a: lhs.a * rhs.a + lhs.b * rhs.c, b: lhs.a * rhs.b + lhs.b * rhs.d,
                           c: lhs.c * rhs.a + lhs.d * rhs.c, d: lhs.c * rhs.b + lhs.d * rhs.d)
    }

    static func * (scale: Float, value: HybridEnhancedMat2) -> HybridEnhancedMat2 {
        HybridEnhancedMat2(a: scale * value.a, b: scale * value.b, c: scale * value.c, d: scale * value.d)
    }
}

enum HybridEnhancedMatrix {
    /// The principal square root of a positive semidefinite Hermitian 2x2 matrix: (A + sqrt(det) I) / sqrt(tr + 2 sqrt(det)).
    static func root(_ a: HybridEnhancedHermitian) -> HybridEnhancedHermitian {
        let determinant = max(a.ll * a.rr - a.lr.norm2, 0).squareRoot()
        let scale = 1 / max(a.ll + a.rr + 2 * determinant, 1e-30).squareRoot()
        return HybridEnhancedHermitian(ll: (a.ll + determinant) * scale, rr: (a.rr + determinant) * scale, lr: scale * a.lr)
    }
}

/// Hybrid Externalization Enhanced, path B: a diffuse binaural field from the ambient estimate of the stereo input.
///
/// The input is analysed with the same 2048-point sqrt-Hann STFT, hop 512, as the externalizer, so this field has the same
/// latency, fftSize - 1, and lines up with Hybrid Externalization's own field. Per bin, the input's covariance is smoothed,
/// the primary/ambient split of `PrimaryAmbientUpmixer.decompose` gives the ambient pair z = (zL, zR), and the ambient's
/// own covariance S is smoothed. The ambient is then mapped onto the lateral target T, the binaural covariance of the
/// measured SL and SR responses, normalised to a mean ear power of one:
///
///     M = sqrt(p) * T^(1/2) * (S + eps I)^(-1/2),   y = M z,   E[y y^H] = p T,
///
/// where p is the ambient's own mean ear power. The output is already binaural: no convolution runs on it, so no HRTF is
/// applied twice. Its energy follows the ambient's energy, and its coherence follows T rather than the input's. Where S is
/// nearly singular (a mono or panned ambient), the rank guard fades the bin out instead of inverting noise.
///
/// Guards multiply each bin. A coherent primary (a hard-panned source, a mono signal, a phase-locked pair) carries little
/// ambient, and its weight is (1 - coherence)^2. A centred vocal band is protected by up to half. The bass below
/// `bassCutHz` is left to Hybrid Externalization. An attack, a sudden rise of energy, closes the bin for that hop.
///
/// Stated plainly: T is the lateral pair only, so this is a diffuse field with that pair's coherence. It is not a measured
/// arrival of reflections from behind, and no direction is invented beyond the ones D1 measures.
final class HybridEnhancedDiffuseField {
    static let fftSize = SpatialExternalizer.fftSize
    static let hop = SpatialExternalizer.hop

    let configuration: HybridEnhancedConfiguration
    let sampleRate: Double
    var latencyFrames: Int { Self.fftSize - 1 }
    /// Mean guard weight of the last hop, 0 to 1: how much of the diffuse field the guards let through.
    private(set) var confidence: Float = 0
    /// Input samples that were not finite and were replaced by silence. Counted, never propagated.
    private(set) var rejectedSamples: UInt64 = 0

    private let fft: ComplexFFT
    private let window: UnsafeMutablePointer<Float>
    private let normalisation: Float
    private let smoothingAlpha: Float
    private let rankFloor: Float
    private let regularisation: Float
    private let lowCut: UnsafeMutablePointer<Float>
    private let vocal: UnsafeMutablePointer<Float>
    /// T^(1/2) per bin, from the measured lateral pair.
    private let targetRoot: UnsafeMutablePointer<HybridEnhancedHermitian>
    private let inputStatistics: UnsafeMutablePointer<SpatialCovariance>
    private let ambientStatistics: UnsafeMutablePointer<SpatialCovariance>
    private let frameLeft: UnsafeMutablePointer<Float>
    private let frameRight: UnsafeMutablePointer<Float>
    private let leftRe: UnsafeMutablePointer<Float>
    private let leftIm: UnsafeMutablePointer<Float>
    private let rightRe: UnsafeMutablePointer<Float>
    private let rightIm: UnsafeMutablePointer<Float>
    private let specRe: UnsafeMutablePointer<Float>
    private let specIm: UnsafeMutablePointer<Float>
    private let overlap: UnsafeMutablePointer<Float>
    private let region: UnsafeMutablePointer<Float>
    private let stageLeft: UnsafeMutablePointer<Float>
    private let stageRight: UnsafeMutablePointer<Float>
    private var stageCount = 0
    /// Residual decorrelation of this field only: a causal all-pass pair per ear, with its own state, applied after the
    /// synthesis so its dispersion is short and no extra latency is added to the field.
    private let decorrelation: HybridEnhancedDecorrelator?
    /// Position in `region` of the next output frame; `hop` when no region is waiting.
    private var regionPosition: Int

    /// `pairs[source]` is `[left taps, right taps]` of the measured set at the render rate, in the renderer's order:
    /// FL, FR, C, SL, SR. The lateral target is taken from sources 3 and 4 only.
    init?(pairs: [[Float]], taps: Int, sampleRate requested: Double, configuration: HybridEnhancedConfiguration) {
        guard pairs.count >= 5, taps >= 256, pairs.allSatisfy({ $0.count >= taps * 2 }) else { return nil }
        let rate = requested.isFinite && requested >= 8_000 && requested <= 192_000 ? requested : 48_000
        let n = Self.fftSize
        let h = Self.hop
        let bins = n / 2 + 1
        self.configuration = configuration
        sampleRate = rate
        fft = ComplexFFT(size: n)
        window = .allocate(capacity: n)
        for index in 0..<n {
            let hann = 0.5 * (1 - cos(2 * Double.pi * Double(index) / Double(n)))
            window[index] = Float(hann.squareRoot())
        }
        // Sum of squared windows over the four overlapping frames: constant at 75% overlap, so one scale normalises it.
        var coverage: Float = 0
        for shift in 0..<4 { coverage += window[shift * h] * window[shift * h] }
        normalisation = 1 / coverage
        smoothingAlpha = Float(1 - exp(-Double(h) / (rate * Double(configuration.covarianceSeconds))))
        rankFloor = configuration.rankRatioFloor
        regularisation = configuration.matchingRegularisation

        lowCut = .allocate(capacity: bins)
        vocal = .allocate(capacity: bins)
        let cutoff4 = pow(Double(configuration.bassCutHz), 4)
        for k in 0..<bins {
            let frequency = Double(k) * rate / Double(n)
            let frequency4 = pow(frequency, 4)
            // A quartic transition applied as power, so as an amplitude gain it is -3 dB at the cutoff and -6 dB an
            // octave below: the field keeps its body around 120-300 Hz instead of being thinned.
            lowCut[k] = Float((frequency4 / (frequency4 + cutoff4)).squareRoot())
            vocal[k] = Self.smoothStep(Float(frequency), configuration.vocalLowHz / 2, configuration.vocalLowHz)
                * (1 - Self.smoothStep(Float(frequency), configuration.vocalHighHz, 2 * configuration.vocalHighHz))
        }

        let roots = Self.lateralTarget(pairs: pairs, taps: taps, bins: bins, fftSize: n)
        targetRoot = .allocate(capacity: bins)
        targetRoot.initialize(repeating: HybridEnhancedHermitian.zero, count: bins)
        for k in 0..<bins {
            targetRoot[k] = HybridEnhancedMatrix.root(roots[k])
        }

        inputStatistics = .allocate(capacity: bins)
        inputStatistics.initialize(repeating: SpatialCovariance(), count: bins)
        ambientStatistics = .allocate(capacity: bins)
        ambientStatistics.initialize(repeating: SpatialCovariance(), count: bins)
        frameLeft = .allocate(capacity: n)
        frameLeft.initialize(repeating: 0, count: n)
        frameRight = .allocate(capacity: n)
        frameRight.initialize(repeating: 0, count: n)
        leftRe = .allocate(capacity: n)
        leftRe.initialize(repeating: 0, count: n)
        leftIm = .allocate(capacity: n)
        leftIm.initialize(repeating: 0, count: n)
        rightRe = .allocate(capacity: n)
        rightRe.initialize(repeating: 0, count: n)
        rightIm = .allocate(capacity: n)
        rightIm.initialize(repeating: 0, count: n)
        specRe = .allocate(capacity: 2 * n)
        specRe.initialize(repeating: 0, count: 2 * n)
        specIm = .allocate(capacity: 2 * n)
        specIm.initialize(repeating: 0, count: 2 * n)
        overlap = .allocate(capacity: 2 * n)
        overlap.initialize(repeating: 0, count: 2 * n)
        region = .allocate(capacity: 2 * h)
        region.initialize(repeating: 0, count: 2 * h)
        stageLeft = .allocate(capacity: h)
        stageLeft.initialize(repeating: 0, count: h)
        stageRight = .allocate(capacity: h)
        stageRight.initialize(repeating: 0, count: h)
        decorrelation = HybridEnhancedDecorrelator(rate: rate, configuration: configuration)
        regionPosition = h
    }

    deinit {
        window.deallocate()
        lowCut.deallocate()
        vocal.deallocate()
        targetRoot.deallocate()
        inputStatistics.deallocate()
        ambientStatistics.deallocate()
        frameLeft.deallocate()
        frameRight.deallocate()
        leftRe.deallocate()
        leftIm.deallocate()
        rightRe.deallocate()
        rightIm.deallocate()
        specRe.deallocate()
        specIm.deallocate()
        overlap.deallocate()
        region.deallocate()
        stageLeft.deallocate()
        stageRight.deallocate()
    }

    /// Forgets all history, as a seek or a new item does. Preallocated state only.
    func reset() {
        let n = Self.fftSize
        let bins = n / 2 + 1
        inputStatistics.update(repeating: SpatialCovariance(), count: bins)
        ambientStatistics.update(repeating: SpatialCovariance(), count: bins)
        frameLeft.update(repeating: 0, count: n)
        frameRight.update(repeating: 0, count: n)
        overlap.update(repeating: 0, count: 2 * n)
        region.update(repeating: 0, count: 2 * Self.hop)
        stageLeft.update(repeating: 0, count: Self.hop)
        stageRight.update(repeating: 0, count: Self.hop)
        stageCount = 0
        regionPosition = Self.hop
        confidence = 0
        decorrelation?.reset()
    }

    /// Any count of frames. The output is the diffuse field, `latencyFrames` late, as the externalizer's is.
    func process(left: UnsafePointer<Float>, right: UnsafePointer<Float>, count: Int,
                 outLeft: UnsafeMutablePointer<Float>, outRight: UnsafeMutablePointer<Float>) {
        for frame in 0..<count {
            var l = left[frame]
            var r = right[frame]
            if !l.isFinite || !r.isFinite {
                rejectedSamples &+= 1
                if !l.isFinite { l = 0 }
                if !r.isFinite { r = 0 }
            }
            stageLeft[stageCount] = min(max(l, -16), 16)
            stageRight[stageCount] = min(max(r, -16), 16)
            stageCount += 1
            if stageCount == Self.hop {
                runFrame()
                stageCount = 0
                regionPosition = 0
            }
            let fieldL = regionPosition < Self.hop ? region[regionPosition] : 0
            let fieldR = regionPosition < Self.hop ? region[Self.hop + regionPosition] : 0
            if let decorrelation, regionPosition < Self.hop {
                // The decorrelator replaces part of the residual with a decorrelated branch, scaled so the field keeps its
                // own energy, and it follows the guards through `confidence`, so a primary passage gets none of it.
                let decorrelated = decorrelation.process(fieldL, fieldR, confidence: confidence,
                                                        maximumMix: configuration.decorrelationMix)
                outLeft[frame] = decorrelated.0
                outRight[frame] = decorrelated.1
            } else {
                outLeft[frame] = fieldL
                outRight[frame] = fieldR
            }
            if regionPosition < Self.hop { regionPosition += 1 }
            if regionPosition == Self.hop { decorrelation?.finishBlock(Self.hop) }
        }
    }

    // MARK: Per-bin field

    private func store(_ value: SpatialComplex, _ channel: Int, _ bin: Int) {
        let index = channel * Self.fftSize + bin
        specRe[index] = value.re.isFinite ? value.re : 0
        specIm[index] = value.im.isFinite ? value.im : 0
    }

    private func runFrame() {
        let n = Self.fftSize
        let h = Self.hop
        let previous = n - h
        for index in 0..<previous {
            frameLeft[index] = frameLeft[index + h]
            frameRight[index] = frameRight[index + h]
        }
        for index in 0..<h {
            frameLeft[previous + index] = stageLeft[index]
            frameRight[previous + index] = stageRight[index]
        }
        for index in 0..<n {
            leftRe[index] = frameLeft[index] * window[index]
            leftIm[index] = 0
            rightRe[index] = frameRight[index] * window[index]
            rightIm[index] = 0
        }
        fft.transform(leftRe, leftIm, inverse: false)
        fft.transform(rightRe, rightIm, inverse: false)
        specRe.update(repeating: 0, count: 2 * n)
        specIm.update(repeating: 0, count: 2 * n)

        let alpha = smoothingAlpha
        let bins = n / 2 + 1
        var weightSum: Float = 0
        for k in 0..<bins {
            let l = SpatialComplex(re: leftRe[k], im: leftIm[k])
            let r = SpatialComplex(re: rightRe[k], im: rightIm[k])
            var s = inputStatistics[k]
            s.a += alpha * (l.norm2 - s.a)
            s.d += alpha * (r.norm2 - s.d)
            s.cross = s.cross + alpha * ((l * r.conj) - s.cross)
            inputStatistics[k] = s
            let parts = PrimaryAmbientUpmixer.decompose(left: l, right: r, covariance: s)
            let zL = parts.ambientL
            let zR = parts.ambientR

            var q = ambientStatistics[k]
            q.a += alpha * (zL.norm2 - q.a)
            q.d += alpha * (zR.norm2 - q.d)
            q.cross = q.cross + alpha * ((zL * zR.conj) - q.cross)
            ambientStatistics[k] = q

            // S + eps I, with eps relative to the mean ear power so the matching is level independent.
            let power = 0.5 * (q.a + q.d)
            let regularised = regularisation * power + 1e-12
            let qa = q.a + regularised
            let qd = q.d + regularised
            let determinant = qa * qd - q.cross.norm2
            let trace = qa + qd
            let rank = max(determinant, 0) / max(trace * trace, 1e-30)
            let rankGain = Self.smoothStep(rank, 0, rankFloor)

            // M = sqrt(p) T^(1/2) (S + eps I)^(-1/2), with the inverse square root of the covariance's own root.
            let root = HybridEnhancedMatrix.root(HybridEnhancedHermitian(ll: qa, rr: qd, lr: q.cross))
            let floor = rankFloor * (root.ll + root.rr) * (root.ll + root.rr) / 4
            let inverse = HybridEnhancedMat2(inverseOf: root, determinantFloor: floor)
            let matrix = power.squareRoot() * (HybridEnhancedMat2(hermitian: targetRoot[k]) * inverse)
            let yL = matrix.a * zL + matrix.b * zR
            let yR = matrix.c * zL + matrix.d * zR

            // `PrimaryAmbientUpmixer.decompose` reports coherence as 1 - lambdaMin / lambdaMax: 1 for a rank-one bin,
            // whether that rank-one is L = R, L = -R or one channel only, and 0 for an isotropic one. So the diffuseness
            // is linear in that measure, and it is neither Re(gamma) nor (1 - coherence)^2 applied twice.
            let diffuseness = min(max(1 - parts.coherence, 0), 1)
            // A guard for a hard-panned source: with one ear far below the other the covariance shape is less reliable,
            // so the send falls towards zero even when a momentary coherence looks low.
            let balance = min(s.a, s.d) / max(max(s.a, s.d), 1e-20)
            let balanced = Self.smoothStep(balance, 0.02, 0.20)
            // A rise of energy faster than the covariance's integration stays primary: a drum, not a room.
            let attack = min(1, ((s.a + s.d + 1e-12) / max(l.norm2 + r.norm2, 1e-12)).squareRoot())
            // Up to half of the field is held back where centred energy sits in the presence band. This is an amplitude
            // factor, not a power one, and it does not touch the hybrid itself.
            let vocalGuard = 1 - 0.5 * vocal[k] * parts.centreAmount
            // Eligibility, protection and level are kept separate and combined with a minimum, not a product of every
            // factor: a product of five factors below one is what makes a working field inaudible.
            let protection = min(min(lowCut[k], attack), min(balanced, vocalGuard))
            let weight = diffuseness * protection * rankGain
            weightSum += weight
            store(weight * yL, 0, k)
            store(weight * yR, 1, k)
        }
        confidence = weightSum / Float(bins)

        for channel in 0..<2 {
            let base = channel * n
            if n / 2 > 1 {
                for k in 1..<(n / 2) {
                    specRe[base + n - k] = specRe[base + k]
                    specIm[base + n - k] = -specIm[base + k]
                }
            }
            specIm[base] = 0
            specIm[base + n / 2] = 0
            fft.transform(specRe + base, specIm + base, inverse: true)
            let frame = overlap + base
            for index in 0..<n {
                frame[index] += specRe[base + index] * window[index]
            }
            for index in 0..<h {
                region[channel * h + index] = frame[index] * normalisation
            }
            for index in 0..<previous {
                frame[index] = frame[index + h]
            }
            for index in previous..<n {
                frame[index] = 0
            }
        }
    }

    // MARK: Measured target

    /// The lateral target T = 0.5 (h_SL h_SL^H + h_SR h_SR^H), from the binaural spectra of the measured SL and SR responses,
    /// normalised so that its mean ear power over the bins is one. Only the measured sides are used.
    static func lateralTarget(pairs: [[Float]], taps: Int, bins: Int, fftSize: Int) -> [HybridEnhancedHermitian] {
        let fft = ComplexFFT(size: max(taps, fftSize))
        let size = fft.size
        // Order: SL left, SL right, SR left, SR right.
        var spectra: [[SpatialComplex]] = []
        for source in [3, 4] {
            for ear in 0..<2 {
                var re = [Float](repeating: 0, count: size)
                var im = [Float](repeating: 0, count: size)
                for tap in 0..<taps {
                    let value = pairs[source][ear * taps + tap]
                    re[tap] = value.isFinite ? value : 0
                }
                re.withUnsafeMutableBufferPointer { r in
                    im.withUnsafeMutableBufferPointer { i in
                        if let rb = r.baseAddress, let ib = i.baseAddress { fft.transform(rb, ib, inverse: false) }
                    }
                }
                spectra.append((0..<bins).map { k in
                    let index = min(size / 2, k * size / fftSize)
                    return SpatialComplex(re: re[index], im: im[index])
                })
            }
        }
        var roots: [HybridEnhancedHermitian] = []
        roots.reserveCapacity(bins)
        var power: Double = 0
        for k in 0..<bins {
            let ll = 0.5 * (spectra[0][k].norm2 + spectra[2][k].norm2)
            let rr = 0.5 * (spectra[1][k].norm2 + spectra[3][k].norm2)
            let lr = 0.5 * (spectra[0][k] * spectra[1][k].conj + spectra[2][k] * spectra[3][k].conj)
            roots.append(HybridEnhancedHermitian(ll: ll, rr: rr, lr: lr))
            power += Double(ll + rr) * 0.5
        }
        let mean = power / Double(bins)
        let scale: Float = mean > 1e-30 ? Float(1 / mean) : 1
        return roots.map { HybridEnhancedHermitian(ll: scale * $0.ll, rr: scale * $0.rr, lr: scale * $0.lr) }
    }

    private static func smoothStep(_ value: Float, _ low: Float, _ high: Float) -> Float {
        let t = min(max((value - low) / max(high - low, 1e-12), 0), 1)
        return t * t * (3 - 2 * t)
    }

    /// The residual decorrelator's effective state, for the stage's snapshot.
    var decorrelationMix: Float { decorrelation?.appliedMix ?? 0 }
    var decorrelationGain: Float { decorrelation?.appliedGain ?? 1 }

    var description: String {
        "spatial.enhanced.diffuse=covariance matched to the lateral pair latencyFrames=\(latencyFrames) confidence=\(confidence) rejects=\(rejectedSamples)"
    }
}
