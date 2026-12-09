import CryptoKit
import Foundation
import Testing
@testable import YTMAudio

/// The portable spatial path, checked against independent references: the FFT against a direct DFT, the upmixer's
/// identity, routing and invariance on PCM fixtures, the binaural FIR against a direct sum, and the embedded SADIE II
/// set against its checksum. Tolerances sit beside each check. A failing check is a defect to fix, not a number to relax.
struct PortableSpatialTests {
    static let steady = 4_096..<16_384

    /// Deterministic noise, so every run sees the same input.
    static func noise(_ count: Int, seed: UInt64, amplitude: Float = 0.2) -> [Float] {
        var state = seed
        return (0..<count).map { _ in
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Float(Double(state >> 11) / Double(1 << 53) * 2 - 1) * amplitude
        }
    }

    static func rms(_ values: [Float]) -> Double {
        (values.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(max(values.count, 1))).squareRoot()
    }

    /// The input window that corresponds to the output window `steady`, after a fixed latency.
    static func inputWindow(latency: Int) -> Range<Int> {
        (steady.lowerBound - latency)..<(steady.upperBound - latency)
    }

    /// Runs the upmixer over the whole input in blocks of `block` frames; returns six planes, one per channel.
    static func run(_ upmixer: PrimaryAmbientUpmixer, _ left: [Float], _ right: [Float], block: Int) -> [[Float]] {
        var planes = [[Float]](repeating: [], count: PrimaryAmbientUpmixer.channelCount)
        var start = 0
        while start < left.count {
            let count = min(block, left.count - start)
            let inputL = Array(left[start..<start + count])
            let inputR = Array(right[start..<start + count])
            var out = [Float](repeating: 0, count: PrimaryAmbientUpmixer.channelCount * count)
            inputL.withUnsafeBufferPointer { l in
                inputR.withUnsafeBufferPointer { r in
                    out.withUnsafeMutableBufferPointer { o in
                        upmixer.process(left: l.baseAddress!, right: r.baseAddress!, count: count, output: o.baseAddress!)
                    }
                }
            }
            for channel in 0..<PrimaryAmbientUpmixer.channelCount {
                planes[channel].append(contentsOf: out[channel * count..<(channel + 1) * count])
            }
            start += count
        }
        return planes
    }

    static func fft(_ re: inout [Float], _ im: inout [Float], inverse: Bool) {
        let transform = ComplexFFT(size: re.count)
        re.withUnsafeMutableBufferPointer { r in
            im.withUnsafeMutableBufferPointer { i in
                transform.transform(r.baseAddress!, i.baseAddress!, inverse: inverse)
            }
        }
    }

    static func peak(_ values: [Float]) -> Int {
        values.indices.max { abs(values[$0]) < abs(values[$1]) } ?? 0
    }

    // MARK: FFT

    @Test func fftMatchesADirectDFT() {
        let n = 16
        let x = Self.noise(n, seed: 50, amplitude: 1)
        var re = x
        var im = [Float](repeating: 0, count: n)
        Self.fft(&re, &im, inverse: false)
        var worst = 0.0
        for k in 0..<n {
            var sumRe = 0.0
            var sumIm = 0.0
            for j in 0..<n {
                let angle = -2 * Double.pi * Double(k * j) / Double(n)
                sumRe += Double(x[j]) * cos(angle)
                sumIm += Double(x[j]) * sin(angle)
            }
            worst = max(worst, abs(sumRe - Double(re[k])), abs(sumIm - Double(im[k])))
        }
        #expect(worst < 1e-5, "largest bin error against the DFT: \(worst)")
    }

    @Test func inverseFFTRecoversTheSignal() {
        let x = Self.noise(2_048, seed: 51, amplitude: 1)
        var re = x
        var im = [Float](repeating: 0, count: x.count)
        Self.fft(&re, &im, inverse: false)
        Self.fft(&re, &im, inverse: true)
        let worst = zip(re, x).map { abs($0 - $1) }.max() ?? 1
        #expect(worst < 1e-5, "round-trip error \(worst)")
    }

    // MARK: Upmixer

    /// G1: with the identity mapping, the front channels are the input delayed by exactly fftSize - 1 frames. The error
    /// is measured against the input's level, for every callback size, and the other channels stay silent.
    @Test(arguments: [1, 17, 64, 127, 512, 1_000])
    func identityMappingReconstructsTheInputAtFixedLatency(block: Int) {
        var configuration = PrimaryAmbientUpmixer.Configuration()
        configuration.identityMapping = true
        let upmixer = PrimaryAmbientUpmixer(sampleRate: 48_000, configuration: configuration)
        let latency = upmixer.latencyFrames
        #expect(latency == 2_047)
        let left = Self.noise(16_384, seed: 1)
        let right = Self.noise(16_384, seed: 2)
        let planes = Self.run(upmixer, left, right, block: block)
        let window = Self.inputWindow(latency: latency)
        let outputWindow = Self.steady
        let errorL = zip(outputWindow, window).map { planes[0][$0] - left[$1] }
        let errorR = zip(outputWindow, window).map { planes[1][$0] - right[$1] }
        let relative = max(Self.rms(errorL), Self.rms(errorR)) / Self.rms(Array(left[window]))
        #expect(relative < 1e-5, "identity error relative to input level: \(relative) at callback \(block)")
        #expect(planes[2...5].allSatisfy { $0.allSatisfy { $0 == 0 } }, "identity mapping leaves the other channels silent")
    }

    @Test func outputDoesNotDependOnCallSize() {
        let left = Self.noise(8_192, seed: 3)
        let right = Self.noise(8_192, seed: 4)
        let reference = Self.run(PrimaryAmbientUpmixer(sampleRate: 48_000), left, right, block: left.count)
        for block in [1, 17, 512] {
            let planes = Self.run(PrimaryAmbientUpmixer(sampleRate: 48_000), left, right, block: block)
            for channel in 0..<PrimaryAmbientUpmixer.channelCount {
                #expect(planes[channel] == reference[channel], "channel \(channel) changed with callback \(block)")
            }
        }
    }

    @Test func silenceStaysSilentAndEveryFrameIsDelivered() {
        let zeros = [Float](repeating: 0, count: 4_096)
        let planes = Self.run(PrimaryAmbientUpmixer(sampleRate: 48_000), zeros, zeros, block: 333)
        #expect(planes.allSatisfy { $0.count == zeros.count })
        #expect(planes.allSatisfy { $0.allSatisfy { $0 == 0 } })
    }

    @Test func nonFiniteInputIsCountedAndNeverReachesTheOutput() {
        var left = Self.noise(8_192, seed: 60)
        var right = Self.noise(8_192, seed: 61)
        left[100] = .nan
        right[5_000] = .infinity
        let upmixer = PrimaryAmbientUpmixer(sampleRate: 48_000)
        let planes = Self.run(upmixer, left, right, block: 512)
        #expect(planes.allSatisfy { $0.allSatisfy(\.isFinite) })
        #expect(upmixer.rejectedSamples == 2)
    }

    /// A mono source is coherent, so all of it is primary: it moves to the centre at sqrt(2) (equal power to L and R
    /// together), and the fronts and rears stay silent.
    @Test func monoSourceMovesToTheCentreWithoutAmbience() {
        let mono = Self.noise(16_384, seed: 5)
        let upmixer = PrimaryAmbientUpmixer(sampleRate: 48_000)
        let planes = Self.run(upmixer, mono, mono, block: 256)
        let input = Self.rms(Array(mono[Self.inputWindow(latency: upmixer.latencyFrames)]))
        let level = planes.map { Self.rms(Array($0[Self.steady])) / input }
        #expect(abs(level[2] - 2.0.squareRoot()) < 1e-3, "centre level \(level[2]) against sqrt(2)")
        #expect(level[0] < 1e-3 && level[1] < 1e-3, "fronts keep no mono copy: \(level[0]), \(level[1])")
        #expect(level[4] < 1e-3 && level[5] < 1e-3, "rears receive no coherent ambience: \(level[4]), \(level[5])")
    }

    /// L = -R is out of phase, not centred: it must not become centre content.
    @Test func antiphaseStaysInTheFrontsNotTheCentre() {
        let left = Self.noise(16_384, seed: 7)
        let right = left.map { -$0 }
        let upmixer = PrimaryAmbientUpmixer(sampleRate: 48_000)
        let planes = Self.run(upmixer, left, right, block: 256)
        let input = Self.rms(Array(left[Self.inputWindow(latency: upmixer.latencyFrames)]))
        let level = planes.map { Self.rms(Array($0[Self.steady])) / input }
        #expect(level[2] < 1e-3, "antiphase must not reach the centre: \(level[2])")
        #expect(abs(level[0] - 1) < 1e-3 && abs(level[1] - 1) < 1e-3, "fronts keep the antiphase image: \(level[0]), \(level[1])")
    }

    /// A left-only source stays left: no right front, no centre, no rear.
    @Test func leftOnlySourceStaysLeft() {
        let left = Self.noise(16_384, seed: 8)
        let upmixer = PrimaryAmbientUpmixer(sampleRate: 48_000)
        let planes = Self.run(upmixer, left, [Float](repeating: 0, count: left.count), block: 256)
        let input = Self.rms(Array(left[Self.inputWindow(latency: upmixer.latencyFrames)]))
        let level = planes.map { Self.rms(Array($0[Self.steady])) / input }
        #expect(abs(level[0] - 1) < 1e-3, "front left keeps the source: \(level[0])")
        #expect(level[1] < 1e-4, "front right must stay silent: \(level[1])")
        #expect(level[2] < 1e-4, "no centre for a one-sided source: \(level[2])")
    }

    /// Independent noise in both channels is mostly ambience: the rears must carry some of it, without a centre copy.
    @Test func independentChannelsSendAmbienceToTheRears() {
        let left = Self.noise(16_384, seed: 9)
        let right = Self.noise(16_384, seed: 10)
        let upmixer = PrimaryAmbientUpmixer(sampleRate: 48_000)
        let planes = Self.run(upmixer, left, right, block: 256)
        let level = planes.map { Self.rms(Array($0[Self.steady])) }
        let input = Self.rms(Array(left[Self.inputWindow(latency: upmixer.latencyFrames)]))
        #expect(level[4] / input > 0.05 && level[5] / input > 0.05, "rears carry ambience: \(level[4] / input), \(level[5] / input)")
        #expect(level[0] / input > 0.5, "fronts keep the direct signal: \(level[0] / input)")
    }

    /// Primary and ambient are an exact split of each bin. With primary P = c·u·(uᴴx) and ambient A = x − P, the
    /// inner product Pᴴ·A is (1 − c)/c·|P|², which is zero only for fully coherent bins: a weighted split, not a projection.
    @Test func decompositionSumsToTheBinAndMatchesTheWeightedInnerProduct() {
        let samples = 64
        let lr = Self.noise(samples, seed: 11, amplitude: 1)
        let li = Self.noise(samples, seed: 12, amplitude: 1)
        let rr = Self.noise(samples, seed: 13, amplitude: 1)
        let ri = Self.noise(samples, seed: 14, amplitude: 1)
        var covariance = SpatialCovariance()
        for index in 0..<samples {
            let l = SpatialComplex(re: lr[index], im: li[index])
            let r = SpatialComplex(re: rr[index], im: ri[index])
            covariance.a += l.norm2 / Float(samples)
            covariance.d += r.norm2 / Float(samples)
            covariance.cross = covariance.cross + (1 / Float(samples)) * (l * r.conj)
        }
        var worstSum: Float = 0
        var worstInner: Float = 0
        for index in 0..<samples {
            let l = SpatialComplex(re: lr[index], im: li[index])
            let r = SpatialComplex(re: rr[index], im: ri[index])
            let parts = PrimaryAmbientUpmixer.decompose(left: l, right: r, covariance: covariance)
            let sumL = parts.primaryL + parts.ambientL - l
            let sumR = parts.primaryR + parts.ambientR - r
            worstSum = max(worstSum, abs(sumL.re), abs(sumL.im), abs(sumR.re), abs(sumR.im))
            let c = parts.coherence
            #expect((0...1).contains(c) && (0...1).contains(parts.centreAmount))
            guard c > 1e-3 else { continue }
            let inner = parts.primaryL.conj * parts.ambientL + parts.primaryR.conj * parts.ambientR
            let primaryPower = parts.primaryL.norm2 + parts.primaryR.norm2
            let expected = (1 - c) / c * primaryPower
            worstInner = max(worstInner, abs(inner.re - expected), abs(inner.im))
        }
        #expect(worstSum < 1e-6, "primary + ambient must equal the bin: \(worstSum)")
        #expect(worstInner < 1e-3, "Pᴴ·A must equal (1 - c)/c·|P|²: largest deviation \(worstInner)")
    }

    @Test func emptyCovarianceGivesAllAmbientAndNoNaN() {
        let parts = PrimaryAmbientUpmixer.decompose(
            left: SpatialComplex(re: 0.5, im: -0.25), right: SpatialComplex(re: 0.1, im: 0.2), covariance: SpatialCovariance())
        #expect(parts.primaryL == .zero && parts.primaryR == .zero)
        #expect(parts.ambientL == SpatialComplex(re: 0.5, im: -0.25))
        #expect(parts.coherence == 0)
    }

    /// The all-pass sections of the rear decorrelator have flat magnitude: a steady sine keeps its level.
    @Test(arguments: [0.01, 0.1, 0.3])
    func allpassKeepsTheLevelOfASine(frequency: Double) {
        let section = AllpassSection(delay: 149, gain: 0.7)
        let count = 20_000
        let input = (0..<count).map { Float(sin(2 * Double.pi * frequency * Double($0))) }
        let output = input.map { section.process($0) }
        let tail = (count - 8_000)..<count
        let ratio = Self.rms(Array(output[tail])) / Self.rms(Array(input[tail]))
        #expect(abs(ratio - 1) < 1e-3, "all-pass level ratio \(ratio) at \(frequency) cycles per sample")
    }

    // MARK: Binaural FIR

    /// An impulse on one source returns that source's ear filters, after the common lead, and nothing else.
    @Test func impulseReturnsTheEarFiltersAfterTheCommonLead() throws {
        let length = 40
        let lead = 3
        var pairs: [HRIRPair] = []
        for source in 0..<2 {
            var left = Self.noise(length, seed: UInt64(10 + source), amplitude: 1)
            var right = Self.noise(length, seed: UInt64(20 + source), amplitude: 1)
            for k in 0..<lead {
                left[k] = 0
                right[k] = 0
            }
            pairs.append(HRIRPair(left: left, right: right))
        }
        let renderer = BinauralFIRRenderer(pairs: pairs)
        #expect(renderer.leadSamples == lead)
        #expect(renderer.filterLength == length - lead)
        let count = renderer.filterLength
        var sources = [Float](repeating: 0, count: 2 * count)
        sources[0] = 1
        var outL = [Float](repeating: 0, count: count)
        var outR = [Float](repeating: 0, count: count)
        sources.withUnsafeBufferPointer { s in
            outL.withUnsafeMutableBufferPointer { l in
                outR.withUnsafeMutableBufferPointer { r in
                    renderer.process(sources: s.baseAddress!, count: count, left: l.baseAddress!, right: r.baseAddress!)
                }
            }
        }
        for n in 0..<count {
            #expect(outL[n] == pairs[0].left[n + lead], "left ear tap \(n)")
            #expect(outR[n] == pairs[0].right[n + lead], "right ear tap \(n)")
        }
    }

    /// Random signals through two sources, against a direct double-precision sum over the same filters.
    @Test func convolutionMatchesADirectSum() {
        let length = 40
        let lead = 3
        let count = 500
        var pairs: [HRIRPair] = []
        for source in 0..<2 {
            var left = Self.noise(length, seed: UInt64(30 + source), amplitude: 1)
            var right = Self.noise(length, seed: UInt64(40 + source), amplitude: 1)
            for k in 0..<lead {
                left[k] = 0
                right[k] = 0
            }
            pairs.append(HRIRPair(left: left, right: right))
        }
        let signals = [Self.noise(count, seed: 50), Self.noise(count, seed: 51)]
        let renderer = BinauralFIRRenderer(pairs: pairs)
        var outL = [Float](repeating: 0, count: count)
        var outR = [Float](repeating: 0, count: count)
        let flat = signals[0] + signals[1]
        flat.withUnsafeBufferPointer { s in
            outL.withUnsafeMutableBufferPointer { l in
                outR.withUnsafeMutableBufferPointer { r in
                    renderer.process(sources: s.baseAddress!, count: count, left: l.baseAddress!, right: r.baseAddress!)
                }
            }
        }
        var worst = 0.0
        for n in 0..<count {
            var referenceL = 0.0
            var referenceR = 0.0
            for source in 0..<2 {
                for k in 0..<renderer.filterLength where n - k >= 0 {
                    referenceL += Double(pairs[source].left[k + lead]) * Double(signals[source][n - k])
                    referenceR += Double(pairs[source].right[k + lead]) * Double(signals[source][n - k])
                }
            }
            worst = max(worst, abs(referenceL - Double(outL[n])), abs(referenceR - Double(outR[n])))
        }
        #expect(worst < 1e-5, "largest difference from the direct sum: \(worst)")
    }

    // MARK: Embedded SADIE II set

    @Test func embeddedSetMatchesItsChecksum() throws {
        let data = try #require(Data(base64Encoded: SADIEProfile.encodedInt16LE, options: .ignoreUnknownCharacters))
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        #expect(data.count == SADIEProfile.sourceNames.count * 2 * SADIEProfile.taps * 2)
        #expect(digest == SADIEProfile.rawSHA256, "decoded bytes do not match the manifest")
    }

    @Test func embeddedSetKeepsEachSourceOnItsSide() {
        let pairs = SADIEBinauralSet.pairs()
        #expect(pairs.count == 5)
        #expect(pairs.allSatisfy { $0.left.count == SADIEProfile.taps && $0.right.count == SADIEProfile.taps })
        guard pairs.count == 5 else { return }
        // +30 (FL) and +110 (SL) are on the left: the left ear hears them first. The right-hand sources mirror that.
        #expect(Self.peak(pairs[0].left) < Self.peak(pairs[0].right), "FL must reach the left ear first")
        #expect(Self.peak(pairs[3].left) < Self.peak(pairs[3].right), "SL must reach the left ear first")
        #expect(Self.peak(pairs[1].right) < Self.peak(pairs[1].left), "FR must reach the right ear first")
        #expect(Self.peak(pairs[4].right) < Self.peak(pairs[4].left), "SR must reach the right ear first")
    }

    @Test func stereoSpeakersPlaceAnImpulseInBothEarsWithTheLeftEarFirst() throws {
        let renderer = try #require(SpatialSceneRenderer(mode: .stereoSpeakers, sampleRate: 48_000))
        let count = 1_024
        var left = [Float](repeating: 0, count: count)
        left[100] = 0.25
        let right = [Float](repeating: 0, count: count)
        var outL = [Float](repeating: 0, count: count)
        var outR = [Float](repeating: 0, count: count)
        left.withUnsafeBufferPointer { a in
            right.withUnsafeBufferPointer { b in
                outL.withUnsafeMutableBufferPointer { c in
                    outR.withUnsafeMutableBufferPointer { d in
                        renderer.process(left: a.baseAddress!, right: b.baseAddress!, count: count,
                                         outLeft: c.baseAddress!, outRight: d.baseAddress!)
                    }
                }
            }
        }
        #expect(Self.rms(outR) > 0, "the far ear must receive the source")
        #expect(Self.peak(outL) < Self.peak(outR), "a source on the left reaches the left ear first")
    }

    @Test func sceneRendererRefusesOtherSampleRatesAndReportsItsLatency() {
        #expect(SpatialSceneRenderer(mode: .upmixScene, sampleRate: 44_100) != nil)
        #expect(SpatialSceneRenderer(mode: .stereoSpeakers, sampleRate: 44_100) != nil)
        #expect(SpatialSceneRenderer(mode: .upmixScene, sampleRate: 32_000) == nil)
        #expect(SpatialSceneRenderer(mode: .upmixScene, sampleRate: 48_000)?.latencyFrames == 2_047)
        #expect(SpatialSceneRenderer(mode: .stereoSpeakers, sampleRate: 48_000)?.latencyFrames == 0)
    }

    /// The whole renderer, both modes: the same output for any maximum block size, and every sample finite.
    @Test(arguments: [SpatialSceneRenderer.Mode.stereoSpeakers, .upmixScene])
    func sceneRendererOutputDoesNotDependOnBlockSize(mode: SpatialSceneRenderer.Mode) throws {
        let count = 4_096
        let left = Self.noise(count, seed: 70)
        let right = Self.noise(count, seed: 71)
        func render(_ block: Int) throws -> (left: [Float], right: [Float]) {
            let renderer = try #require(SpatialSceneRenderer(mode: mode, sampleRate: 48_000, maximumFrames: block))
            var outL = [Float](repeating: 0, count: count)
            var outR = [Float](repeating: 0, count: count)
            left.withUnsafeBufferPointer { a in
                right.withUnsafeBufferPointer { b in
                    outL.withUnsafeMutableBufferPointer { c in
                        outR.withUnsafeMutableBufferPointer { d in
                            renderer.process(left: a.baseAddress!, right: b.baseAddress!, count: count,
                                             outLeft: c.baseAddress!, outRight: d.baseAddress!)
                        }
                    }
                }
            }
            return (outL, outR)
        }
        let small = try render(64)
        let large = try render(1_024)
        #expect(small.left == large.left && small.right == large.right, "output changed with the maximum block size")
        #expect(small.left.allSatisfy(\.isFinite) && small.right.allSatisfy(\.isFinite))
    }
}
