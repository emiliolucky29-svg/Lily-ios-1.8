import Foundation

/// The shared time-frequency engine of Hybrid Externalization Enhanced V3: one sqrt-Hann analysis and one weighted
/// overlap-add synthesis for every decision the candidate makes, and no residual re-analysis.
///
/// The engine exists so that the extraction, the protection, A's late field and B's field all read the same bins at the
/// same instant. The ambient plane and the field plane are the two it synthesises, and both come from the same window,
/// the same hop and the same frame numbering, so a bin means the same frequency in every one of them and a frame means
/// the same instant.
///
/// **One index clock.** `frames` counts the frames analysed since the engine was made or reset, and `hopStart` is the
/// input sample index of the newest frame's first sample. Every plane here is emitted `latencyFrames` behind its input,
/// which is `fftSize - 1`: a frame's region is opened from the sample that completes that frame, so output sample `i`
/// carries input sample `i - latency`. Nothing else in V3 adds a delay to a branch: the residual is produced in the time
/// domain from the ambient plane this engine synthesises, so it shares that same index, and the diagnostics report the
/// audio lag as zero and name the statistics' own estimation lag separately.
///
/// **Weighted overlap-add.** With analysis and synthesis window `w` and hop `H`, the output is
/// `Σ_m x_m[n - mH] w²[n - mH]`, and the scaling the summation needs is measured here from the window itself at
/// every phase of the hop, not assumed to be a constant of some other overlap. Because that sum is constant for
/// `H = N / 4` with a sqrt-Hann window, one measured scale reconstructs the input to the last bit of Float32
/// arithmetic.
///
/// **Power convention.** A one-sided spectrum of a real frame represents a power spectrum whose interior bins count
/// twice: `spectralWeight(bin)` returns 1 for DC and Nyquist and 2 for every other bin, and `spectralPowerScale` is
/// the measured window scale. Every decision V3 makes is a ratio of two powers taken with the same weight, where the
/// weight cancels; the budget's absolute band powers are measured in the time domain by
/// `HybridEnhancedV3BandSplitter`, so no spectral absolute power ever enters a ceiling.
///
/// Real-time: everything is allocated in `init`, on the thread that builds the stage. The public calls allocate
/// nothing, take no lock, build no string and never wait.
final class HybridEnhancedV3Analyzer {
    let fftSize: Int
    let hop: Int
    let bins: Int
    let sampleRate: Double
    var latencyFrames: Int { fftSize - 1 }

    /// Frames analysed since the engine was made or reset.
    private(set) var frames: UInt64 = 0
    /// Samples that were not finite and were replaced by silence. Counted, never propagated.
    private(set) var rejected: UInt64 = 0
    /// The input sample index of the newest analysed frame's first sample, for the diagnostics.
    private(set) var hopStart: Int = 0
    /// The scale that turns a one-sided weighted bin power into a mean square, from the window: measured, not assumed.
    let spectralPowerScale: Float

    private let fft: ComplexFFT
    private let window: UnsafeMutablePointer<Float>
    private let normalisation: Float

    // The input planes, analysed.
    private let inputStageLeft: UnsafeMutablePointer<Float>
    private let inputStageRight: UnsafeMutablePointer<Float>
    private let inputFrameLeft: UnsafeMutablePointer<Float>
    private let inputFrameRight: UnsafeMutablePointer<Float>
    private var inputCount = 0
    /// Spectrum of the last input frame, per bin.
    let inputLeftRe: UnsafeMutablePointer<Float>
    let inputLeftIm: UnsafeMutablePointer<Float>
    let inputRightRe: UnsafeMutablePointer<Float>
    let inputRightIm: UnsafeMutablePointer<Float>

    // The ambient plane, synthesised: what the residual backend reads, with no gain of the budget yet.
    /// Spectra the caller writes for the ambient field, per bin, before `synthesise`.
    let ambientLeftRe: UnsafeMutablePointer<Float>
    let ambientLeftIm: UnsafeMutablePointer<Float>
    let ambientRightRe: UnsafeMutablePointer<Float>
    let ambientRightIm: UnsafeMutablePointer<Float>
    private let ambientOverlapLeft: UnsafeMutablePointer<Float>
    private let ambientOverlapRight: UnsafeMutablePointer<Float>
    private let ambientRegionLeft: UnsafeMutablePointer<Float>
    private let ambientRegionRight: UnsafeMutablePointer<Float>
    private var ambientPosition = 0

    // The field plane, synthesised: B's coherent part, which the budget sums with H's wet.
    /// Spectra the caller writes for the output field, per bin, before `synthesise`.
    let outputLeftRe: UnsafeMutablePointer<Float>
    let outputLeftIm: UnsafeMutablePointer<Float>
    let outputRightRe: UnsafeMutablePointer<Float>
    let outputRightIm: UnsafeMutablePointer<Float>
    private let outputOverlapLeft: UnsafeMutablePointer<Float>
    private let outputOverlapRight: UnsafeMutablePointer<Float>
    private let outputRegionLeft: UnsafeMutablePointer<Float>
    private let outputRegionRight: UnsafeMutablePointer<Float>
    private var outputPosition = 0

    /// Scratch for one transform, `fftSize` long.
    private let scratchRe: UnsafeMutablePointer<Float>
    private let scratchIm: UnsafeMutablePointer<Float>

    init?(fftSize requested: Int, hop requestedHop: Int, rate: Double) {
        guard requested >= 256, requestedHop >= 32, requestedHop < requested,
              rate >= 8_000, rate <= 192_000 else { return nil }
        let n = requested
        let h = requestedHop
        fftSize = n
        hop = h
        bins = n / 2 + 1
        sampleRate = rate
        fft = ComplexFFT(size: n)

        window = .allocate(capacity: n)
        for index in 0..<n {
            let hann = 0.5 * (1 - cos(2 * Double.pi * Double(index) / Double(n)))
            window[index] = Float(hann.squareRoot())
        }
        // The sum of the squared windows over the frames that overlap a sample, measured at every phase of the hop, so
        // no constant of some other overlap is assumed. For 2048/512 it is the 75% overlap version 2 relies on; for
        // another hop the same measurement still gives that hop's own normalisation.
        var worstCoverage: Float = .greatestFiniteMagnitude
        var bestCoverage: Float = 0
        for phase in 0..<h {
            var coverage: Float = 0
            var offset = phase
            while offset < n {
                coverage += window[offset] * window[offset]
                offset += h
            }
            bestCoverage = max(bestCoverage, coverage)
            worstCoverage = min(worstCoverage, coverage)
        }
        normalisation = bestCoverage > 1e-12 ? 1 / bestCoverage : 1
        // The one-sided convention: DC and Nyquist count once, every interior bin twice; the scale is the window's own
        // energy, which is the fraction of the frame the window keeps.
        var windowPower: Float = 0
        for index in 0..<n { windowPower += window[index] * window[index] }
        spectralPowerScale = windowPower > 1e-12 ? 1 / (Float(n) * windowPower) : 0
        _ = worstCoverage

        inputStageLeft = .allocate(capacity: h)
        inputStageRight = .allocate(capacity: h)
        inputFrameLeft = .allocate(capacity: n)
        inputFrameRight = .allocate(capacity: n)
        inputLeftRe = .allocate(capacity: bins)
        inputLeftIm = .allocate(capacity: bins)
        inputRightRe = .allocate(capacity: bins)
        inputRightIm = .allocate(capacity: bins)
        ambientLeftRe = .allocate(capacity: bins)
        ambientLeftIm = .allocate(capacity: bins)
        ambientRightRe = .allocate(capacity: bins)
        ambientRightIm = .allocate(capacity: bins)
        ambientOverlapLeft = .allocate(capacity: n)
        ambientOverlapRight = .allocate(capacity: n)
        ambientRegionLeft = .allocate(capacity: h)
        ambientRegionRight = .allocate(capacity: h)
        outputLeftRe = .allocate(capacity: bins)
        outputLeftIm = .allocate(capacity: bins)
        outputRightRe = .allocate(capacity: bins)
        outputRightIm = .allocate(capacity: bins)
        outputOverlapLeft = .allocate(capacity: n)
        outputOverlapRight = .allocate(capacity: n)
        outputRegionLeft = .allocate(capacity: h)
        outputRegionRight = .allocate(capacity: h)
        scratchRe = .allocate(capacity: n)
        scratchIm = .allocate(capacity: n)

        inputStageLeft.update(repeating: 0, count: h)
        inputStageRight.update(repeating: 0, count: h)
        ambientRegionLeft.update(repeating: 0, count: h)
        ambientRegionRight.update(repeating: 0, count: h)
        outputRegionLeft.update(repeating: 0, count: h)
        outputRegionRight.update(repeating: 0, count: h)
        inputFrameLeft.update(repeating: 0, count: n)
        inputFrameRight.update(repeating: 0, count: n)
        ambientOverlapLeft.update(repeating: 0, count: n)
        ambientOverlapRight.update(repeating: 0, count: n)
        outputOverlapLeft.update(repeating: 0, count: n)
        outputOverlapRight.update(repeating: 0, count: n)
        scratchRe.update(repeating: 0, count: n)
        scratchIm.update(repeating: 0, count: n)
        for pointer in [inputLeftRe, inputLeftIm, inputRightRe, inputRightIm, ambientLeftRe, ambientLeftIm,
                        ambientRightRe, ambientRightIm, outputLeftRe, outputLeftIm, outputRightRe,
                        outputRightIm] {
            pointer.update(repeating: 0, count: bins)
        }
        ambientPosition = h
        outputPosition = h
    }

    deinit {
        for pointer in [inputStageLeft, inputStageRight, inputFrameLeft, inputFrameRight, inputLeftRe, inputLeftIm,
                        inputRightRe, inputRightIm, ambientLeftRe, ambientLeftIm, ambientRightRe, ambientRightIm,
                        ambientOverlapLeft, ambientOverlapRight, ambientRegionLeft, ambientRegionRight,
                        outputLeftRe, outputLeftIm, outputRightRe, outputRightIm, outputOverlapLeft,
                        outputOverlapRight, outputRegionLeft, outputRegionRight, scratchRe, scratchIm, window] {
            pointer.deallocate()
        }
    }

    /// Forgets every tail, as a seek or a new item does. Preallocated state only.
    func reset() {
        let n = fftSize
        let h = hop
        let count = bins
        inputStageLeft.update(repeating: 0, count: h)
        inputStageRight.update(repeating: 0, count: h)
        ambientRegionLeft.update(repeating: 0, count: h)
        ambientRegionRight.update(repeating: 0, count: h)
        outputRegionLeft.update(repeating: 0, count: h)
        outputRegionRight.update(repeating: 0, count: h)
        inputFrameLeft.update(repeating: 0, count: n)
        inputFrameRight.update(repeating: 0, count: n)
        ambientOverlapLeft.update(repeating: 0, count: n)
        ambientOverlapRight.update(repeating: 0, count: n)
        outputOverlapLeft.update(repeating: 0, count: n)
        outputOverlapRight.update(repeating: 0, count: n)
        for pointer in [inputLeftRe, inputLeftIm, inputRightRe, inputRightIm, ambientLeftRe, ambientLeftIm,
                        ambientRightRe, ambientRightIm, outputLeftRe, outputLeftIm, outputRightRe,
                        outputRightIm] {
            pointer.update(repeating: 0, count: count)
        }
        inputCount = 0
        ambientPosition = h
        outputPosition = h
        frames = 0
        hopStart = 0
    }

    /// The weight of one bin in a one-sided power spectrum: 1 for DC and Nyquist, 2 for every interior bin.
    func spectralWeight(_ bin: Int) -> Float {
        bin == 0 || bin == fftSize / 2 ? 1 : 2
    }

    /// The mean square that one bin's spectral power represents, with the one-sided convention and the measured scale.
    func meanSquare(_ re: Float, _ im: Float, bin: Int) -> Float {
        spectralWeight(bin) * (re * re + im * im) * spectralPowerScale
    }

    // MARK: Input

    /// One frame of the input. Returns true when a new input spectrum is ready: the caller then processes the bins,
    /// writes the two synthesised spectra, and calls `synthesise` before reading the regions.
    @discardableResult
    func pushInput(_ left: Float, _ right: Float) -> Bool {
        var l = left
        var r = right
        if !l.isFinite || !r.isFinite {
            rejected &+= 1
            if !l.isFinite { l = 0 }
            if !r.isFinite { r = 0 }
        }
        // Bounded before squaring into a Float32 covariance; normal PCM, including +24 dB of headroom, is unchanged.
        inputStageLeft[inputCount] = min(max(l, -16), 16)
        inputStageRight[inputCount] = min(max(r, -16), 16)
        inputCount += 1
        guard inputCount == hop else { return false }
        inputCount = 0
        let n = fftSize
        let h = hop
        let previous = n - h
        for index in 0..<previous {
            inputFrameLeft[index] = inputFrameLeft[index + h]
            inputFrameRight[index] = inputFrameRight[index + h]
        }
        for index in 0..<h {
            inputFrameLeft[previous + index] = inputStageLeft[index]
            inputFrameRight[previous + index] = inputStageRight[index]
        }
        transformFrame(frame: inputFrameLeft, real: inputLeftRe, imaginary: inputLeftIm)
        transformFrame(frame: inputFrameRight, real: inputRightRe, imaginary: inputRightIm)
        hopStart = Int(frames &* UInt64(hop))
        frames &+= 1
        return true
    }

    /// Forward transform of one windowed frame into one spectrum of `bins`.
    private func transformFrame(frame: UnsafeMutablePointer<Float>, real: UnsafeMutablePointer<Float>,
                                imaginary: UnsafeMutablePointer<Float>) {
        let n = fftSize
        for index in 0..<n {
            scratchRe[index] = frame[index] * window[index]
            scratchIm[index] = 0
        }
        fft.transform(scratchRe, scratchIm, inverse: false)
        for bin in 0..<bins {
            real[bin] = scratchRe[bin].isFinite ? scratchRe[bin] : 0
            imaginary[bin] = scratchIm[bin].isFinite ? scratchIm[bin] : 0
        }
    }

    // MARK: Synthesis

    /// Reconstructs both synthesised planes from the spectra the caller wrote, and opens their regions. Called once
    /// per input frame, from the sample that completes it, so both regions start at the same sample.
    func synthesise() {
        reconstruct(real: ambientLeftRe, imaginary: ambientLeftIm, overlap: ambientOverlapLeft,
                    region: ambientRegionLeft)
        reconstruct(real: ambientRightRe, imaginary: ambientRightIm, overlap: ambientOverlapRight,
                    region: ambientRegionRight)
        ambientPosition = 0
        reconstruct(real: outputLeftRe, imaginary: outputLeftIm, overlap: outputOverlapLeft, region: outputRegionLeft)
        reconstruct(real: outputRightRe, imaginary: outputRightIm, overlap: outputOverlapRight,
                    region: outputRegionRight)
        outputPosition = 0
    }

    /// One inverse transform, weighted by the synthesis window, added to the overlap, whose first hop becomes the
    /// region. The rest of the overlap moves down by one hop, so the next frame adds where it belongs.
    private func reconstruct(real: UnsafeMutablePointer<Float>, imaginary: UnsafeMutablePointer<Float>,
                             overlap: UnsafeMutablePointer<Float>, region: UnsafeMutablePointer<Float>) {
        let n = fftSize
        let h = hop
        for bin in 0..<bins {
            scratchRe[bin] = real[bin].isFinite ? real[bin] : 0
            scratchIm[bin] = imaginary[bin].isFinite ? imaginary[bin] : 0
        }
        // Rebuild the conjugate half the inverse transform needs for a real output, and force the bins that have no
        // imaginary part to be real.
        if n / 2 > 1 {
            for bin in 1..<(n / 2) {
                scratchRe[n - bin] = scratchRe[bin]
                scratchIm[n - bin] = -scratchIm[bin]
            }
        }
        scratchIm[0] = 0
        scratchIm[n / 2] = 0
        fft.transform(scratchRe, scratchIm, inverse: true)
        for index in 0..<n {
            overlap[index] += scratchRe[index] * window[index]
        }
        for index in 0..<h {
            let value = overlap[index] * normalisation
            region[index] = value.isFinite ? value : 0
        }
        let previous = n - h
        for index in 0..<previous {
            overlap[index] = overlap[index + h]
        }
        for index in previous..<n {
            overlap[index] = 0
        }
    }

    /// One sample of the ambient field, as the residual backend reads it. Zero until the synthesis has primed.
    func pullAmbient(_ left: inout Float, _ right: inout Float) {
        if ambientPosition < hop {
            left = ambientRegionLeft[ambientPosition]
            right = ambientRegionRight[ambientPosition]
            ambientPosition += 1
        } else {
            left = 0
            right = 0
        }
    }

    /// One sample of B's coherent field, for the budget. Zero until the synthesis has primed.
    func pullOutput(_ left: inout Float, _ right: inout Float) {
        if outputPosition < hop {
            left = outputRegionLeft[outputPosition]
            right = outputRegionRight[outputPosition]
            outputPosition += 1
        } else {
            left = 0
            right = 0
        }
    }

    /// Whether a synthesis region is still waiting, for the diagnostics.
    var outputWaiting: Bool { outputPosition < hop }

    /// The frame's own power of one plane, with the one-sided convention, for the diagnostics only.
    func power(leftRe: UnsafePointer<Float>, leftIm: UnsafePointer<Float>,
               rightRe: UnsafePointer<Float>, rightIm: UnsafePointer<Float>) -> Float {
        var sum: Float = 0
        for bin in 0..<bins {
            sum += meanSquare(leftRe[bin], leftIm[bin], bin: bin)
            sum += meanSquare(rightRe[bin], rightIm[bin], bin: bin)
        }
        return sum
    }

    /// A neutral round trip, for the laboratory's reconstruction test: analysis followed by synthesis with no change.
    /// The result is `latencyFrames` longer than the input; the caller drops that latency before comparing.
    static func reconstructNeutral(_ input: [Float], fftSize: Int, hop: Int) -> [Float] {
        guard let engine = HybridEnhancedV3Analyzer(fftSize: fftSize, hop: hop, rate: 48_000) else { return input }
        var output = [Float](repeating: 0, count: input.count + engine.latencyFrames)
        for index in 0..<output.count {
            let sample = index < input.count ? input[index] : 0
            if engine.pushInput(sample, sample) {
                for bin in 0..<engine.bins {
                    engine.outputLeftRe[bin] = engine.inputLeftRe[bin]
                    engine.outputLeftIm[bin] = engine.inputLeftIm[bin]
                }
                engine.synthesise()
            }
            var left: Float = 0
            var right: Float = 0
            engine.pullOutput(&left, &right)
            output[index] = left
        }
        return output
    }
}
