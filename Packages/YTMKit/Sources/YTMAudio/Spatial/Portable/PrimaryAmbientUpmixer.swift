import Foundation

/// A complex value in single precision, for the per-bin arithmetic of the STFT stages.
struct SpatialComplex: Equatable {
    var re: Float
    var im: Float

    static let zero = SpatialComplex(re: 0, im: 0)

    var conj: SpatialComplex { SpatialComplex(re: re, im: -im) }
    var norm2: Float { re * re + im * im }

    static func + (lhs: SpatialComplex, rhs: SpatialComplex) -> SpatialComplex {
        SpatialComplex(re: lhs.re + rhs.re, im: lhs.im + rhs.im)
    }

    static func - (lhs: SpatialComplex, rhs: SpatialComplex) -> SpatialComplex {
        SpatialComplex(re: lhs.re - rhs.re, im: lhs.im - rhs.im)
    }

    static func * (lhs: SpatialComplex, rhs: SpatialComplex) -> SpatialComplex {
        SpatialComplex(re: lhs.re * rhs.re - lhs.im * rhs.im, im: lhs.re * rhs.im + lhs.im * rhs.re)
    }

    static func * (scale: Float, value: SpatialComplex) -> SpatialComplex {
        SpatialComplex(re: scale * value.re, im: scale * value.im)
    }
}

/// Smoothed 2x2 Hermitian covariance of one bin: a = E|L|^2, d = E|R|^2, cross = E[L conj(R)].
struct SpatialCovariance {
    var a: Float = 0
    var d: Float = 0
    var cross = SpatialComplex.zero
}

/// Schroeder all-pass H(z) = (z^-M - g) / (1 - g z^-M): unit magnitude, so it changes phase and time structure only.
final class AllpassSection {
    private let buffer: UnsafeMutablePointer<Float>
    private let length: Int
    private let gain: Float
    private var index = 0

    init(delay: Int, gain: Float) {
        length = max(1, delay)
        self.gain = gain
        buffer = .allocate(capacity: length)
        buffer.initialize(repeating: 0, count: length)
    }

    deinit {
        buffer.deallocate()
    }

    func reset() {
        buffer.update(repeating: 0, count: length)
        index = 0
    }

    func process(_ input: Float) -> Float {
        let delayed = buffer[index]
        let state = input + gain * delayed
        buffer[index] = abs(state) < 1e-20 ? 0 : state
        index += 1
        if index == length { index = 0 }
        return delayed - gain * state
    }
}

/// Adaptive primary/ambient upmix, stereo to 5.0 with the LFE left silent, in the STFT domain. Portable Swift with no
/// Apple component. It follows the principles of pnck/foo_out_avfoundation's dsp_upmix (Apache-2.0: 2048-point
/// sqrt-Hann STFT with 75% overlap, smoothed covariance, rear all-pass decorrelation with 149/211 and 179/263 samples at
/// 48 kHz, 0.7 gain), reimplemented here: no lines were copied, and the centre, low-cut and coherence rules are this
/// project's own. Unvalidated against any reference: it is not Apple's upmixer.
///
/// Output latency is `latencyFrames` (fftSize - 1), exact and fixed: output frame i is the input frame i - latencyFrames
/// (zero before that). Dry paths that are mixed with this output must be delayed by the same amount.
final class PrimaryAmbientUpmixer {
    enum Channel: Int, CaseIterable {
        case frontLeft, frontRight, centre, lfe, surroundLeft, surroundRight
    }

    static let channelCount = 6
    private static let squareRootOfTwo: Float = Float(2.0.squareRoot())

    struct Configuration: Equatable {
        var fftSize = 2048
        var smoothingSeconds: Float = 0.05
        /// Ambient level sent to the rears; the fronts get the power complement, so ambient energy is not duplicated.
        var rearAmbientDb: Float = -3
        var rearLowCutHz: Float = 120
        var decorrelate = true
        /// Laboratory mapping for reconstruction tests only: FL/FR carry the STFT input, all other channels are silent.
        var identityMapping = false

        var sanitized: Configuration {
            var copy = self
            copy.fftSize = [1024, 2048, 4096].contains(fftSize) ? fftSize : 2048
            copy.smoothingSeconds = smoothingSeconds.isFinite ? min(max(smoothingSeconds, 0.005), 1) : 0.05
            copy.rearAmbientDb = rearAmbientDb.isFinite ? min(max(rearAmbientDb, -60), 0) : -3
            copy.rearLowCutHz = rearLowCutHz.isFinite ? min(max(rearLowCutHz, 20), 400) : 120
            return copy
        }
    }

    /// The decomposition of one bin: `primary` is the coherence-weighted projection onto the dominant eigenvector,
    /// `ambient` the residual, so primary + ambient equals the input bin exactly.
    struct Decomposition {
        var primaryL = SpatialComplex.zero
        var primaryR = SpatialComplex.zero
        var ambientL = SpatialComplex.zero
        var ambientR = SpatialComplex.zero
        /// 1 for a rank-one (coherent) bin, 0 for an isotropic one.
        var coherence: Float = 0
        /// How much of the primary sits in phase at equal level, the centre: 1 for L = R, 0 for L only or L = -R.
        var centreAmount: Float = 0
    }

    let configuration: Configuration
    let sampleRate: Double
    let fftSize: Int
    let hop: Int
    var latencyFrames: Int { fftSize - 1 }
    /// Input samples that were not finite and were replaced by silence. Counted, never propagated.
    private(set) var rejectedSamples: UInt64 = 0
    /// Frames the upmixer has been fed since it was made or reset, for the diagnostics.
    private(set) var framesProcessed: UInt64 = 0

    private let fft: ComplexFFT
    private let window: UnsafeMutablePointer<Float>
    private let normalisation: Float
    private let smoothingAlpha: Float
    private let rearGain: Float
    private let frontAmbientGain: Float
    private let rearLowCut: UnsafeMutablePointer<Float>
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
    private let surroundLeftA: AllpassSection
    private let surroundLeftB: AllpassSection
    private let surroundRightA: AllpassSection
    private let surroundRightB: AllpassSection
    private var stageCount = 0
    /// Position in `region` of the next output frame; `hop` when no region is waiting.
    private var regionPosition: Int

    init(sampleRate: Double, configuration requested: Configuration = Configuration()) {
        let settings = requested.sanitized
        configuration = settings
        self.sampleRate = sampleRate.isFinite && sampleRate >= 8_000 && sampleRate <= 192_000 ? sampleRate : 48_000
        let n = settings.fftSize
        let h = n / 4
        fftSize = n
        hop = h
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

        let rate = self.sampleRate
        smoothingAlpha = Float(1 - exp(-Double(h) / (rate * Double(settings.smoothingSeconds))))
        let gain = pow(10, Double(settings.rearAmbientDb) / 20)
        rearGain = Float(gain)
        frontAmbientGain = Float((1 - gain * gain).squareRoot())

        let bins = n / 2 + 1
        rearLowCut = .allocate(capacity: bins)
        let cutoff4 = pow(Double(settings.rearLowCutHz), 4)
        for k in 0..<bins {
            let frequency4 = pow(Double(k) * rate / Double(n), 4)
            rearLowCut[k] = Float(frequency4 / (frequency4 + cutoff4))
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
        specRe = .allocate(capacity: Self.channelCount * n)
        specRe.initialize(repeating: 0, count: Self.channelCount * n)
        specIm = .allocate(capacity: Self.channelCount * n)
        specIm.initialize(repeating: 0, count: Self.channelCount * n)
        overlap = .allocate(capacity: Self.channelCount * n)
        overlap.initialize(repeating: 0, count: Self.channelCount * n)
        region = .allocate(capacity: Self.channelCount * h)
        region.initialize(repeating: 0, count: Self.channelCount * h)
        stageLeft = .allocate(capacity: h)
        stageLeft.initialize(repeating: 0, count: h)
        stageRight = .allocate(capacity: h)
        stageRight.initialize(repeating: 0, count: h)

        // Rear decorrelation: two sections per rear, distinct lengths left and right, delays scaled from 48 kHz.
        let scale = rate / 48_000
        func delay(_ base: Int) -> Int { max(1, Int((Double(base) * scale).rounded())) }
        surroundLeftA = AllpassSection(delay: delay(149), gain: 0.7)
        surroundLeftB = AllpassSection(delay: delay(211), gain: 0.7)
        surroundRightA = AllpassSection(delay: delay(179), gain: 0.7)
        surroundRightB = AllpassSection(delay: delay(263), gain: 0.7)
        regionPosition = h
    }

    deinit {
        window.deallocate()
        rearLowCut.deallocate()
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
        overlap.update(repeating: 0, count: Self.channelCount * n)
        region.update(repeating: 0, count: Self.channelCount * hop)
        stageLeft.update(repeating: 0, count: hop)
        stageRight.update(repeating: 0, count: hop)
        surroundLeftA.reset()
        surroundLeftB.reset()
        surroundRightA.reset()
        surroundRightB.reset()
        stageCount = 0
        regionPosition = hop
    }

    /// Any count of frames. `output` holds six planes of `count` samples each: channel c, frame i at output[c * count + i].
    /// Channels follow `Channel`: FL, FR, C, LFE (always silent), SL, SR.
    func process(left: UnsafePointer<Float>, right: UnsafePointer<Float>, count: Int, output: UnsafeMutablePointer<Float>) {
        framesProcessed &+= UInt64(count)
        for frame in 0..<count {
            var l = left[frame]
            var r = right[frame]
            if !l.isFinite || !r.isFinite {
                rejectedSamples &+= 1
                if !l.isFinite { l = 0 }
                if !r.isFinite { r = 0 }
            }
            // Bound pathological finite inputs before squaring into Float32 covariance.
            // Normal PCM (including +24 dB headroom) is unaffected.
            stageLeft[stageCount] = min(max(l, -16), 16)
            stageRight[stageCount] = min(max(r, -16), 16)
            stageCount += 1
            if stageCount == hop {
                runFrame()
                stageCount = 0
                regionPosition = 0
            }
            for channel in 0..<Self.channelCount {
                output[channel * count + frame] = regionPosition < hop ? region[channel * hop + regionPosition] : 0
            }
            if regionPosition < hop { regionPosition += 1 }
        }
    }

    // MARK: Per-bin decomposition

    /// One bin. The dominant eigenvector of the covariance gives the primary direction u; the primary is the projection
    /// onto u weighted by coherence (1 - lambda_min / lambda_max), and the ambient is what remains.
    static func decompose(left: SpatialComplex, right: SpatialComplex, covariance s: SpatialCovariance) -> Decomposition {
        var out = Decomposition()
        let total = s.a + s.d
        guard total > 1e-12 else {
            out.ambientL = left
            out.ambientR = right
            return out
        }
        let half = 0.5 * total
        let difference = 0.5 * (s.a - s.d)
        let spread = (difference * difference + s.cross.norm2).squareRoot()
        let upper = half + spread
        let lower = max(half - spread, 0)
        // For [[a, b], [conj b, d]] the eigenvector of the larger eigenvalue is (b, upper - a).
        var v0 = s.cross
        var v1 = SpatialComplex(re: upper - s.a, im: 0)
        var power = v0.norm2 + v1.norm2
        if power < 1e-30 {
            // Exactly diagonal and degenerate: take the louder channel's axis.
            v0 = s.a >= s.d ? SpatialComplex(re: 1, im: 0) : .zero
            v1 = s.a >= s.d ? .zero : SpatialComplex(re: 1, im: 0)
            power = 1
        }
        let scale = 1 / power.squareRoot()
        let u0 = scale * v0
        let u1 = scale * v1
        let projection = u0.conj * left + u1.conj * right
        let coherence = min(max(1 - lower / upper, 0), 1)
        out.coherence = coherence
        out.primaryL = coherence * (u0 * projection)
        out.primaryR = coherence * (u1 * projection)
        out.ambientL = left - out.primaryL
        out.ambientR = right - out.primaryR
        out.centreAmount = min(max(2 * (u0 * u1.conj).re, 0), 1)
        return out
    }

    // MARK: Frame processing

    private func store(_ value: SpatialComplex, _ channel: Channel, _ bin: Int) {
        let index = channel.rawValue * fftSize + bin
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
        specRe.update(repeating: 0, count: Self.channelCount * n)
        specIm.update(repeating: 0, count: Self.channelCount * n)

        let alpha = smoothingAlpha
        for k in 0...(n / 2) {
            let l = SpatialComplex(re: leftRe[k], im: leftIm[k])
            let r = SpatialComplex(re: rightRe[k], im: rightIm[k])
            var s = statistics[k]
            s.a += alpha * (l.norm2 - s.a)
            s.d += alpha * (r.norm2 - s.d)
            s.cross = s.cross + alpha * ((l * r.conj) - s.cross)
            statistics[k] = s
            if configuration.identityMapping {
                store(l, .frontLeft, k)
                store(r, .frontRight, k)
                continue
            }
            let parts = Self.decompose(left: l, right: r, covariance: s)
            // The centred part, equal in both ears, moves to the centre. sqrt(2) restores the power a mono source had in
            // L and R, so the move neither halves nor doubles it.
            let centred = parts.centreAmount * 0.5 * (parts.primaryL + parts.primaryR)
            // An energy rise faster than the covariance's 50 ms integration stays frontal.
            // This is a statistical attack guard, not a vocal/stem classifier.
            let instantaneous = l.norm2 + r.norm2
            let attack = min(1, ((s.a + s.d + 1e-12) / max(instantaneous, 1e-12)).squareRoot())
            let rearWeight = rearGain * rearLowCut[k] * attack
            // The complement must follow the actual rear weight, including bass and attack protection.
            // The former constant complement discarded up to 3 dB of uncorrelated bass.
            let frontWeight = max(0, 1 - rearWeight * rearWeight).squareRoot()
            store(parts.primaryL - centred + frontWeight * parts.ambientL, .frontLeft, k)
            store(parts.primaryR - centred + frontWeight * parts.ambientR, .frontRight, k)
            store(Self.squareRootOfTwo * centred, .centre, k)
            store(rearWeight * parts.ambientL, .surroundLeft, k)
            store(rearWeight * parts.ambientR, .surroundRight, k)
        }

        for channel in 0..<Self.channelCount {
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

        if configuration.decorrelate {
            let leftBase = Channel.surroundLeft.rawValue * h
            let rightBase = Channel.surroundRight.rawValue * h
            for index in 0..<h {
                region[leftBase + index] = surroundLeftB.process(surroundLeftA.process(region[leftBase + index]))
                region[rightBase + index] = surroundRightB.process(surroundRightA.process(region[rightBase + index]))
            }
        }
    }
}
