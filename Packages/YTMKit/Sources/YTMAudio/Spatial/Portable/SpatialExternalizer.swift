import Foundation

/// E and H: the externalization of the final stereo mix. The measured front pair carries the front scene the listener
/// hears in front of the head; the measured sides carry an ambient field that surrounds it, so the music is no longer
/// heard at the ears. Portable Swift: the STFT, the primary/ambient split, the phantom-centre correction and the
/// diffuse-field correction are Lily's own, and no Apple spatializer is called.
///
/// Output latency is `latencyFrames` (fftSize - 1), exact and fixed, the same as the adaptive upmixer's: output frame i
/// is input frame i - latencyFrames (zero before that), so a candidate switch never changes the declared latency and
/// the stage's own compensation of it stays valid for every candidate.
final class SpatialExternalizer {
    /// What the field does, as the one difference between the two candidates: same decomposition, same measured set,
    /// same latency, and a different acoustic decision for the centre and for the ambient.
    enum Mode: String, CaseIterable, Sendable {
        /// E — Externalized Stereo: the whole measured ambient around the listener above the bass, and the phantom
        /// centre corrected towards the set's own measured centre direction, so the centre stays in front of the head.
        case externalizedStereo
        /// H — Hybrid Externalization: the front pair exactly as measured, with a conservative, band-dependent
        /// ambient field, so the front scene's own fidelity is never touched.
        case hybrid

        var name: String {
            switch self {
            case .externalizedStereo: "Externalized Stereo"
            case .hybrid: "Hybrid Externalization"
            }
        }

        /// The ambient share the measured sides receive above the bass, before the bass and attack guards. E moves
        /// nearly all of it, H keeps a conservative half.
        var ambientShare: Float {
            switch self {
            case .externalizedStereo: 0.9
            case .hybrid: 0.5
            }
        }

        /// Below this frequency nothing moves sideways: the bass stays in front, in both ears, where it is felt.
        var lowCutHz: Float {
            switch self {
            case .externalizedStereo: 110
            case .hybrid: 150
            }
        }

        /// Only E corrects the phantom centre; H leaves the front scene exactly as it was measured.
        var correctsCentre: Bool { self == .externalizedStereo }
    }

    /// FL, FR, SL and SR of the measured renderer: the front scene and the ambient field.
    static let sourceCount = 4
    static let fftSize = 2_048
    static let hop = 512
    /// The correction every curve is limited to: ±6 dB, the smallest bound that can restore a measured centre
    /// without replacing the set's own tonality with another set's.
    static let correctionBound: Float = 2

    let mode: Mode
    let sampleRate: Double
    let fftSize: Int
    let hop: Int
    var latencyFrames: Int { fftSize - 1 }

    /// One bounded, smoothed correction per bin, from the set's own measured responses: the phantom centre against
    /// the measured centre direction, and the measured sides against the phantom centre.
    let centreGain: [Float]
    let lateralGain: [Float]

    /// Input samples that were not finite and were replaced by silence. Counted, never propagated.
    private(set) var rejectedSamples: UInt64 = 0
    /// Frames the field builder has been fed since it was made or reset, for the diagnostics.
    private(set) var framesProcessed: UInt64 = 0

    private let fft: ComplexFFT
    private let window: UnsafeMutablePointer<Float>
    private let normalisation: Float
    private let smoothingAlpha: Float
    private let ambientShare: Float
    private let lowCut: UnsafeMutablePointer<Float>
    private let statistics: UnsafeMutablePointer<SpatialCovariance>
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
    /// Position in `region` of the next output frame; `hop` when no region is waiting.
    private var regionPosition: Int

    /// `pairs[source]` is `[left taps, right taps]` of the measured set at the render rate, in the renderer's own
    /// order: FL, FR, C, SL, SR. The curves are prepared here, once, on the thread that allocates the stage.
    init?(mode: Mode, pairs: [[Float]], taps: Int, sampleRate requested: Double) {
        guard pairs.count >= 5, taps >= 256, pairs.allSatisfy({ $0.count >= taps * 2 }) else { return nil }
        self.mode = mode
        sampleRate = requested.isFinite && requested >= 8_000 && requested <= 192_000 ? requested : 48_000
        let n = Self.fftSize
        let h = Self.hop
        fftSize = n
        hop = h
        fft = ComplexFFT(size: n)
        let curves = Self.curvatures(pairs: pairs, taps: taps, bins: n / 2 + 1)
        centreGain = curves.centre
        lateralGain = curves.lateral
        ambientShare = mode.ambientShare

        window = .allocate(capacity: n)
        for index in 0..<n {
            let hann = 0.5 * (1 - cos(2 * Double.pi * Double(index) / Double(n)))
            window[index] = Float(hann.squareRoot())
        }
        // Sum of squared windows over the four overlapping frames: constant at 75% overlap, so one scale normalises it.
        var coverage: Float = 0
        for shift in 0..<4 { coverage += window[shift * h] * window[shift * h] }
        normalisation = 1 / coverage

        let rate = sampleRate
        // The same 50 ms covariance the adaptive upmixer smooths, so both read one scene the same way.
        smoothingAlpha = Float(1 - exp(-Double(h) / (rate * 0.05)))

        let bins = n / 2 + 1
        lowCut = .allocate(capacity: bins)
        let cutoff4 = pow(Double(mode.lowCutHz), 4)
        for k in 0..<bins {
            let frequency4 = pow(Double(k) * rate / Double(n), 4)
            lowCut[k] = Float(frequency4 / (frequency4 + cutoff4))
        }
        statistics = .allocate(capacity: bins)
        statistics.initialize(repeating: SpatialCovariance(), count: bins)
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
        specRe = .allocate(capacity: Self.sourceCount * n)
        specRe.initialize(repeating: 0, count: Self.sourceCount * n)
        specIm = .allocate(capacity: Self.sourceCount * n)
        specIm.initialize(repeating: 0, count: Self.sourceCount * n)
        overlap = .allocate(capacity: Self.sourceCount * n)
        overlap.initialize(repeating: 0, count: Self.sourceCount * n)
        region = .allocate(capacity: Self.sourceCount * h)
        region.initialize(repeating: 0, count: Self.sourceCount * h)
        stageLeft = .allocate(capacity: h)
        stageLeft.initialize(repeating: 0, count: h)
        stageRight = .allocate(capacity: h)
        stageRight.initialize(repeating: 0, count: h)
        regionPosition = h
    }

    deinit {
        window.deallocate()
        lowCut.deallocate()
        statistics.deallocate()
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
        let n = fftSize
        let bins = n / 2 + 1
        statistics.update(repeating: SpatialCovariance(), count: bins)
        frameLeft.update(repeating: 0, count: n)
        frameRight.update(repeating: 0, count: n)
        overlap.update(repeating: 0, count: Self.sourceCount * n)
        region.update(repeating: 0, count: Self.sourceCount * hop)
        stageLeft.update(repeating: 0, count: hop)
        stageRight.update(repeating: 0, count: hop)
        stageCount = 0
        regionPosition = hop
    }

    /// Any count of frames. `output` holds four planes of `count` samples each: channel c, frame i at
    /// output[c * count + i]. Channels are FL, FR, SL, SR: the front scene and the ambient field.
    func process(left: UnsafePointer<Float>, right: UnsafePointer<Float>, count: Int,
                 output: UnsafeMutablePointer<Float>) {
        framesProcessed &+= UInt64(count)
        for frame in 0..<count {
            var l = left[frame]
            var r = right[frame]
            if !l.isFinite || !r.isFinite {
                rejectedSamples &+= 1
                if !l.isFinite { l = 0 }
                if !r.isFinite { r = 0 }
            }
            // Bound pathological finite inputs before squaring into Float32 covariance. Normal PCM, including +24 dB
            // headroom, is unaffected.
            stageLeft[stageCount] = min(max(l, -16), 16)
            stageRight[stageCount] = min(max(r, -16), 16)
            stageCount += 1
            if stageCount == hop {
                runFrame()
                stageCount = 0
                regionPosition = 0
            }
            for channel in 0..<Self.sourceCount {
                output[channel * count + frame] = regionPosition < hop ? region[channel * hop + regionPosition] : 0
            }
            if regionPosition < hop { regionPosition += 1 }
        }
    }

    // MARK: Per-bin field

    private func store(_ value: SpatialComplex, _ channel: Int, _ bin: Int) {
        let index = channel * fftSize + bin
        specRe[index] = value.re
        specIm[index] = value.im
    }

    private func runFrame() {
        let n = fftSize
        let h = hop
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
        specRe.update(repeating: 0, count: Self.sourceCount * n)
        specIm.update(repeating: 0, count: Self.sourceCount * n)

        let alpha = smoothingAlpha
        let share = ambientShare
        let correctsCentre = mode.correctsCentre
        for k in 0...(n / 2) {
            let l = SpatialComplex(re: leftRe[k], im: leftIm[k])
            let r = SpatialComplex(re: rightRe[k], im: rightIm[k])
            var s = statistics[k]
            s.a += alpha * (l.norm2 - s.a)
            s.d += alpha * (r.norm2 - s.d)
            s.cross = s.cross + alpha * ((l * r.conj) - s.cross)
            statistics[k] = s

            let parts = PrimaryAmbientUpmixer.decompose(left: l, right: r, covariance: s)
            // The centred part, equal in both ears, as the adaptive upmixer extracts it: the power a mono source had
            // in L and R is kept, so the front scene is neither halved nor doubled.
            let centred = 0.5 * (parts.primaryL + parts.primaryR)
            // An energy rise faster than the covariance's 50 ms integration stays frontal: a transient is a drum, not
            // a room. This is a statistical attack guard, not a vocal or stem classifier.
            let instantaneous = l.norm2 + r.norm2
            let attack = min(1, ((s.a + s.d + 1e-12) / max(instantaneous, 1e-12)).squareRoot())
            // How much of the bin is genuinely diffuse: a coherent source that still carries a little room keeps its
            // centre, so a voice with reverb is not pushed to the sides with its reverb.
            let confidence = min(max(1 - parts.coherence * parts.centreAmount, 0), 1)
            // The lateral share: bounded by the mode's own share, the measured bass guard and the attack guard.
            let lateralShare = min(max(share * lowCut[k] * attack * confidence, 0), 1)
            // The complement is a power complement, not an amplitude one: `lateralShare² + frontShare² = 1`, so the
            // ambient is neither duplicated at both branches nor taken out of the music.
            let frontShare = (1 - lateralShare * lateralShare).squareRoot()
            // E only: the phantom centre is moved towards the set's own measured centre direction, and only for
            // content that is nearly centred: a source panned to a side is left exactly where it was measured, so the
            // correction neither narrows the image nor pulls an instrument towards the middle.
            let near = min(max((parts.centreAmount - 0.8) / 0.2, 0), 1)
            let correction = correctsCentre
                ? (centreGain[k] - 1) * near * centred
                : SpatialComplex.zero
            store(parts.primaryL + correction + frontShare * parts.ambientL, 0, k)
            store(parts.primaryR + correction + frontShare * parts.ambientR, 1, k)
            store(lateralGain[k] * lateralShare * parts.ambientL, 2, k)
            store(lateralGain[k] * lateralShare * parts.ambientR, 3, k)
        }

        for channel in 0..<Self.sourceCount {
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

    // MARK: Measured curves

    /// The two corrections the field applies, each from the set's own measured responses and limited to ±6 dB: the
    /// phantom centre against the set's measured centre direction, and the measured sides against the phantom centre.
    /// A set without a centre or side measurement gets no correction rather than an invented one.
    static func curvatures(pairs: [[Float]], taps: Int, bins: Int) -> (centre: [Float], lateral: [Float]) {
        let flat = [Float](repeating: 1, count: max(bins, 0))
        guard pairs.count >= 5, taps >= 256, bins > 1 else { return (flat, flat) }
        // The phantom centre is what the two front sources add in each ear, so the responses are summed before they
        // are squared: two 45 degree sources that add coherently are louder than the sum of their powers.
        let phantom = energy(pairs: pairs, sources: [0, 1], taps: taps, bins: bins)
        let centre = energy(pairs: pairs, sources: [2], taps: taps, bins: bins)
        let leftSide = energy(pairs: pairs, sources: [3], taps: taps, bins: bins)
        let rightSide = energy(pairs: pairs, sources: [4], taps: taps, bins: bins)
        let sides = (0..<bins).map { 0.5 * (leftSide[$0] + rightSide[$0]) }
        return (
            correction(target: centre, source: phantom, bins: bins, weight: phantom),
            correction(target: phantom, source: sides, bins: bins, weight: sides)
        )
    }

    /// A bounded, smoothed correction per bin, from two measured energies: the ratio in decibels, limited to ±6 dB,
    /// averaged over five bins (about a sixth of an octave at 1 kHz), and then normalised against `weight`, so it
    /// moves a band balance and never a level. Working in decibels is what makes the average a smoothing of the
    /// correction rather than of the ratio: a narrow notch is bounded, not inverted, and a peak is bounded, not cut
    /// away. The bound is also what keeps a set's own tonality from being replaced by another set's.
    static func correction(target: [Double], source: [Double], bins: Int, weight: [Double]? = nil) -> [Float] {
        guard bins > 0, target.count >= bins, source.count >= bins else {
            return [Float](repeating: 1, count: max(bins, 0))
        }
        let bound = correctionBound
        let limit = 20 * log10(Double(bound))
        var decibels = [Double](repeating: 0, count: bins)
        for bin in 0..<bins {
            let ratio = (max(target[bin], 0) / max(source[bin], 1e-30)).squareRoot()
            decibels[bin] = min(max(20 * log10(max(ratio, 1e-12)), -limit), limit)
        }
        let width = 2
        var smoothed = [Double](repeating: 0, count: bins)
        for bin in 0..<bins {
            var sum = 0.0
            var counted = 0
            for other in max(0, bin - width)...min(bins - 1, bin + width) {
                sum += decibels[other]
                counted += 1
            }
            smoothed[bin] = sum / Double(counted)
        }
        // The normalisation is what keeps the correction from changing a level: the loudest case would be a mono
        // mix, whose centre would otherwise leave up to 6 dB louder or quieter than it entered.
        let weights = weight ?? [Double](repeating: 1, count: bins)
        var power = 0.0
        var measured = 0.0
        for bin in 0..<bins where bin < weights.count {
            let amplitude = pow(10, smoothed[bin] / 20)
            power += amplitude * amplitude * weights[bin]
            measured += weights[bin]
        }
        let scale = power > 0 && measured > 0 ? (power / measured).squareRoot() : 1
        var curve = [Float](repeating: 1, count: bins)
        for bin in 0..<bins {
            let value = pow(10, smoothed[bin] / 20) / scale
            curve[bin] = Float(min(max(value, Double(1 / bound)), Double(bound)))
        }
        return curve
    }

    /// The energy per bin of the summed ear responses of `sources`: `|Σ (left + right)|²`, sampled at the STFT's own
    /// bins. The sum is taken before the transform, so sources that add coherently are measured as they add.
    static func energy(pairs: [[Float]], sources: [Int], taps: Int, bins: Int) -> [Double] {
        let fft = ComplexFFT(size: max(taps, 256))
        let n = fft.size
        var re = [Float](repeating: 0, count: n)
        var im = [Float](repeating: 0, count: n)
        for source in sources where source < pairs.count {
            let pair = pairs[source]
            for tap in 0..<min(taps, n) {
                let right = tap + taps < pair.count ? pair[tap + taps] : 0
                let value = pair[tap] + right
                re[tap] += value.isFinite ? value : 0
            }
        }
        re.withUnsafeMutableBufferPointer { r in
            im.withUnsafeMutableBufferPointer { i in
                if let rb = r.baseAddress, let ib = i.baseAddress { fft.transform(rb, ib, inverse: false) }
            }
        }
        let stride = bins > 1 ? n / (2 * (bins - 1)) : 0
        var energy = [Double](repeating: 0, count: bins)
        for bin in 0..<bins {
            let index = min(n / 2, bin * stride)
            energy[bin] = Double(re[index]) * Double(re[index]) + Double(im[index]) * Double(im[index])
        }
        return energy
    }

    /// What the builder is applying, for the diagnostics: the mode, its guards, and the range of both curves.
    var description: String {
        let centre = centreGain.min() ?? 1
        let centreMost = centreGain.max() ?? 1
        let lateral = lateralGain.min() ?? 1
        let lateralMost = lateralGain.max() ?? 1
        return """
        spatial.field=\(mode.rawValue) share=\(ambientShare) lowCut=\(mode.lowCutHz) Hz \
        centreCorrection=\(mode.correctsCentre ? "on" : "off") \(centre)...\(centreMost) \
        lateralCorrection=\(lateral)...\(lateralMost) bound=±6 dB \
        latencyFrames=\(latencyFrames) rejects=\(rejectedSamples)
        """
    }
}
