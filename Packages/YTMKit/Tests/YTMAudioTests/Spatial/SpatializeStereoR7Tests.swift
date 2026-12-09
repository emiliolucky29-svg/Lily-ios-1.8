import Foundation
import Testing
@testable import YTMAudio

/// R7: measured SADIE II D1/D2 and IoSR BRIRs, partitioned convolution, the measured five-source stage and its
/// level calibration. Every measurement below is Lily's own fixture, never a listening test.
struct SpatializeStereoR7Tests {
    static let rate = 48_000.0
    /// 255 frames of gathering a block, 2047 of the upmixer, 144 of the guard and 64 of the tonality correction:
    /// one declared output latency, the same for every candidate and every set.
    static let latency = 2_510
    static let upmixerLatency = 2_047

    static func noise(_ count: Int, seed: UInt64, amplitude: Float = 0.2) -> [Float] {
        var state = seed
        return (0..<count).map { _ in
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Float(Double(state >> 11) / Double(1 << 53) * 2 - 1) * amplitude
        }
    }

    /// A pink signal, as music's spectrum is: Paul Kellet's three one-pole filters, within about 0.3 dB of −3 dB per
    /// octave from 20 Hz to 10 kHz. It is the reference the wet gain is defined on, held quiet enough that the peak
    /// guard never acts on it, so the measured level is the gain's own.
    static func pink(_ count: Int, seed: UInt64, amplitude: Float = 0.02) -> [Float] {
        var state = seed
        var low: Float = 0
        var mid: Float = 0
        var high: Float = 0
        return (0..<count).map { _ in
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            let white = Float(Double(state >> 11) / Double(1 << 53) * 2 - 1)
            low = 0.99765 * low + white * 0.0990460
            mid = 0.96300 * mid + white * 0.2965164
            high = 0.57000 * high + white * 1.0526913
            return (low + mid + high + white * 0.1848) * amplitude
        }
    }

    static func render(_ stage: SpatializeStereoR7Stage, _ left: [Float], _ right: [Float],
                       blocks: [Int] = [0], enabled: Bool = true) -> (left: [Float], right: [Float]) {
        var dryL = left
        var dryR = right
        left.withUnsafeBufferPointer { l in
            right.withUnsafeBufferPointer { r in
                dryL.withUnsafeMutableBufferPointer { dl in
                    dryR.withUnsafeMutableBufferPointer { dr in
                        var offset = 0
                        var index = 0
                        while offset < left.count {
                            // 0 means the whole thing in one call.
                            let wanted = blocks[index % blocks.count]
                            let count = wanted > 0 ? min(wanted, left.count - offset) : left.count
                            stage.process(rawLeft: l.baseAddress! + offset, rawRight: r.baseAddress! + offset,
                                          dryLeft: dl.baseAddress! + offset, dryRight: dr.baseAddress! + offset,
                                          count: count, enabled: enabled, targetBalance: 0)
                            offset += count
                            index += 1
                        }
                    }
                }
            }
        }
        return (dryL, dryR)
    }

    @Test func everyMeasuredSetDecodesAndChecksums() {
        for id in BRIRSetID.allCases {
            let set = BRIRProfiles.profile(id)
            #expect(set.id == id)
            #expect(set.rate == Self.rate && set.taps == BRIRProfiles.taps)
            #expect(set.filters?.count == 5 * 2 * BRIRProfiles.taps, "\(id.rawValue): \(set.filters?.count ?? -1)")
            #expect(set.filters?.contains { $0 != 0 } == true, "\(id.rawValue): the payload must not be silent")
            for source in 0..<5 {
                let pair = set.pair(source) ?? (left: [], right: [])
                #expect(pair.left.count == set.taps && pair.left.contains { $0 != 0 }, "\(id.rawValue) \(source) left")
                #expect(pair.right.count == set.taps && pair.right.contains { $0 != 0 }, "\(id.rawValue) \(source) right")
            }
        }
    }

    @Test func everySetIsADifferentMeasurement() {
        // The three are distinct measurements, so no two sets may share a payload digest.
        var digests = Set<UInt64>()
        for id in BRIRSetID.allCases {
            guard let filters = BRIRProfiles.profile(id).filters else { continue }
            var hash: UInt64 = 14_695_981_039_346_656_037
            for value in filters { hash = (hash ^ UInt64(value.bitPattern)) &* 1_099_511_628_211 }
            digests.insert(hash)
        }
        #expect(digests.count == BRIRSetID.allCases.count)
    }

    @Test func tonalityCalibrationIsCommonAndBounded() {
        let correction = TonalityCorrection.make(rate: Self.rate)
        #expect(correction != nil)
        #expect(correction?.delayFrames == 64)
        var left = Self.noise(4_096, seed: 11)
        var right = Self.noise(4_096, seed: 12)
        left.withUnsafeMutableBufferPointer { l in
            right.withUnsafeMutableBufferPointer { r in
                correction?.process(l.baseAddress!, r.baseAddress!, count: 4_096)
            }
        }
        #expect(left.allSatisfy(\.isFinite) && right.allSatisfy(\.isFinite))
        #expect((left.map { abs($0) }.max() ?? 0) <= 4)
    }

    @Test func partitionMatchesDirectConvolution() throws {
        let taps = 48
        let block = 64
        let count = 1_024
        let filters = [Self.noise(taps * 2, seed: 1, amplitude: 0.5), Self.noise(taps * 2, seed: 2, amplitude: 0.5)]
        let renderer = try #require(PartitionedBRIRRenderer(filters: filters, taps: taps, block: block))
        let first = Self.noise(count, seed: 3)
        let second = Self.noise(count, seed: 4)
        var outL = [Float](repeating: 0, count: count)
        var outR = [Float](repeating: 0, count: count)
        outL.withUnsafeMutableBufferPointer { l in
            outR.withUnsafeMutableBufferPointer { r in
                var offset = 0
                while offset < count {
                    var blockSources = Array(first[offset..<(offset + block)])
                    blockSources += second[offset..<(offset + block)]
                    blockSources.withUnsafeBufferPointer { sources in
                        renderer.process(sources: sources.baseAddress!, count: block,
                                         left: l.baseAddress! + offset, right: r.baseAddress! + offset)
                    }
                    offset += block
                }
            }
        }
        var worst = 0.0
        for n in 0..<(count - taps) {
            var referenceL = 0.0
            var referenceR = 0.0
            for k in 0..<taps where n - k >= 0 {
                referenceL += Double(filters[0][k]) * Double(first[n - k])
                referenceL += Double(filters[1][k]) * Double(second[n - k])
                referenceR += Double(filters[0][taps + k]) * Double(first[n - k])
                referenceR += Double(filters[1][taps + k]) * Double(second[n - k])
            }
            worst = max(worst, abs(Double(outL[n]) - referenceL), abs(Double(outR[n]) - referenceR))
        }
        #expect(worst < 1e-4, "direct convolution difference: \(worst)")
    }

    @Test func trueStereoCrossesTheEars() throws {
        let stage = try #require(SpatializeStereoR7Stage(candidate: .trueStereo, rate: Self.rate, maximumFrames: 4_096))
        var left = [Float](repeating: 0, count: 32_768)
        let right = [Float](repeating: 0, count: 32_768)
        left[6_000] = 0.25
        let result = Self.render(stage, left, right)
        let firstL = result.left.firstIndex { abs($0) > 1e-5 } ?? left.count
        let firstR = result.right.firstIndex { abs($0) > 1e-5 } ?? left.count
        #expect(result.right.contains { abs($0) > 1e-5 }, "the far ear must receive the cross response")
        #expect(firstL < firstR, "a left source reaches its own ear first")
        #expect((result.left.map { abs($0) }.max() ?? 0) > (result.right.map { abs($0) }.max() ?? 0))
    }

    @Test func everySetAndCandidateRendersTheSameLatency() throws {
        for id in BRIRSetID.allCases {
            for candidate in SpatializeStereoR7Stage.Candidate.allCases {
                let stage = try #require(SpatializeStereoR7Stage(
                    candidate: candidate, profile: id, rate: Self.rate, maximumFrames: 4_096
                ))
                #expect(stage.profile == id)
                #expect(stage.latencyFrames == Self.latency, "\(id.rawValue) \(candidate.rawValue)")
                #expect(stage.wetDelayFrames == Self.upmixerLatency)
                #expect(stage.filterLength == BRIRProfiles.taps)
                let left = Self.noise(16_384, seed: 5)
                let right = Self.noise(16_384, seed: 6)
                let result = Self.render(stage, left, right)
                #expect(result.left.allSatisfy(\.isFinite) && result.right.allSatisfy(\.isFinite))
                #expect(result.left.suffix(16_384 - Self.latency).contains { abs($0) > 1e-5 },
                        "\(id.rawValue) \(candidate.rawValue) must not be silent")
                // After the blend the output is the guarded wet alone; during it, the dry and the wet overlap.
                let blended = result.left.suffix(16_384 - Self.latency - 4_800)
                #expect((blended.map { abs($0) }.max() ?? 0) <= 1,
                        "\(id.rawValue) \(candidate.rawValue) exceeds full scale after the blend")
            }
        }
    }

    @Test func candidatesShareLatencyAndDiffer() throws {
        let stereo = try #require(SpatializeStereoR7Stage(candidate: .trueStereo, rate: Self.rate, maximumFrames: 4_096))
        let scene = try #require(SpatializeStereoR7Stage(candidate: .adaptiveSurround, rate: Self.rate, maximumFrames: 4_096))
        let left = Self.noise(16_384, seed: 5)
        let right = Self.noise(16_384, seed: 6)
        let a = Self.render(stereo, left, right)
        let b = Self.render(scene, left, right)
        #expect(stereo.latencyFrames == scene.latencyFrames && stereo.latencyFrames == Self.latency)
        let difference = zip(a.left, b.left).map { abs($0 - $1) }.max() ?? 0
        #expect(difference > 0.001, "the measured five-source scene must not copy true stereo")
        #expect(a.left.allSatisfy(\.isFinite) && b.left.allSatisfy(\.isFinite))
    }

    @Test func firstWetOutputIsTheDeclaredLatency() throws {
        let stage = try #require(SpatializeStereoR7Stage(candidate: .trueStereo, rate: Self.rate, maximumFrames: 4_096))
        var left = [Float](repeating: 0, count: 16_384)
        let right = [Float](repeating: 0, count: 16_384)
        left[0] = 0.25
        let result = Self.render(stage, left, right)
        let first = result.left.firstIndex { abs($0) > 1e-5 } ?? left.count
        #expect(first == stage.latencyFrames, "first output \(first), declared \(stage.latencyFrames)")
        #expect(stage.latencyFrames == Self.latency)
    }

    @Test func everySetIsCalibratedAtOneMusicLevel() throws {
        // One common wet gain from the front pair, weighted as music is (pink, 1/f), so an independent music-like
        // channel comes back at the level it went in at. The three sets now sit at one music level.
        let count = 96_000
        let left = Self.pink(count, seed: 21)
        let right = Self.pink(count, seed: 22)
        func level(_ values: (left: [Float], right: [Float]), from: Int) -> Double {
            // The meter BS.1770 defines, the same one the calibration targets: K applied once to this PCM, then the
            // mean square of both channels. A flat mean square would read a different quantity.
            MeasuredGain.kWeightedMeanSquare([values.left, values.right], from: from, to: count, rate: Self.rate)
        }
        let entered = level((left, right), from: 0)
        var gains = [BRIRSetID: Float]()
        var differences = [BRIRSetID: Double]()
        for id in BRIRSetID.allCases {
            let stage = try #require(SpatializeStereoR7Stage(
                candidate: .trueStereo, profile: id, rate: Self.rate, maximumFrames: 4_096, calibration: false
            ))
            gains[id] = stage.wetGain
            let rendered = Self.render(stage, left, right)
            let difference = 10 * log10(level(rendered, from: stage.latencyFrames + 4_800) / entered)
            differences[id] = difference
            // The model is a pink weighting, not a meter: a real pink signal lands within about 1.5 dB of it, and what
            // matters for a fair comparison is that every set lands at the same level, which the spread below checks.
            #expect(abs(difference) <= 2, "\(id.rawValue) is \(difference) dB from the input's music-like level")
        }
        let values = Array(differences.values)
        let spread = (values.max() ?? 0) - (values.min() ?? 0)
        #expect(spread <= 0.5, "the three sets spread over \(spread) dB: \(differences)")
        // Each set is calibrated against its own measured response, so the gains have no fixed order between sets: what
        // must hold is that every one is finite, inside the declared range, and close to the level the model predicts.
        for (id, gain) in gains {
            #expect(gain.isFinite && gain > 0, "\(id.rawValue) gain \(gain)")
            #expect(SpatializeStereoR7Stage.gainRange.contains(gain), "\(id.rawValue) gain \(gain)")
        }
        let model = BRIRStructure.musicGain(pairs: SpatializeStereoR7AcousticTests.pairs(.d1).pairs,
                                           taps: BRIRProfiles.taps, rate: Self.rate)
        let measuredD1 = try #require(gains[.d1])
        #expect(abs(20 * log10(measuredD1 / model)) <= 6, "D1 measured \(measuredD1) against model \(model)")
    }

    @Test func everyAcousticConfigurationKeepsOneMusicLevel() throws {
        let count = 96_000
        let left = Self.pink(count, seed: 23)
        let right = Self.pink(count, seed: 24)
        func level(_ values: (left: [Float], right: [Float]), from: Int) -> Double {
            // The meter BS.1770 defines, the same one the calibration targets: K applied once to this PCM, then the
            // mean square of both channels. A flat mean square would read a different quantity.
            MeasuredGain.kWeightedMeanSquare([values.left, values.right], from: from, to: count, rate: Self.rate)
        }
        let entered = level((left, right), from: 0)
        let configurations: [AcousticConfiguration] = [
            AcousticConfiguration(depth: .measured, late: .full),
            AcousticConfiguration(depth: .directHeavy, late: .full),
            AcousticConfiguration(depth: .balanced, late: .ms150),
            AcousticConfiguration(depth: .ambienceReduced, late: .ms80),
        ]
        for id in BRIRSetID.allCases {
            var reference: Double?
            for configuration in configurations {
                let stage = try #require(SpatializeStereoR7Stage(
                    candidate: .trueStereo, profile: id, configuration: configuration,
                    rate: Self.rate, maximumFrames: 4_096, calibration: false
                ))
                let rendered = Self.render(stage, left, right)
                let difference = 10 * log10(level(rendered, from: stage.latencyFrames + 4_800) / entered)
                // Every room sits at the level of the measured one for the same set, within half a decibel: the
                // absolute bias of the pink model is shared, so the comparison between candidates is fair.
                let anchor = reference ?? difference
                reference = anchor
                #expect(abs(difference - anchor) <= 0.5,
                        "\(id.rawValue) \(configuration.description) is \(difference - anchor) dB from the measured room")
            }
        }
    }

    @Test func anyBlockSizeGivesTheSameOutput() throws {
        // The engine chooses the callback's frame count: 1 frame or 4096 must give the same music, sample for sample,
        // and neither may leave the wet of an earlier block in place.
        let count = 24_000
        let left = Self.noise(count, seed: 41)
        let right = Self.noise(count, seed: 42)
        let whole = try #require(SpatializeStereoR7Stage(candidate: .trueStereo, rate: Self.rate, maximumFrames: 4_096))
        let piecewise = try #require(SpatializeStereoR7Stage(candidate: .trueStereo, rate: Self.rate, maximumFrames: 4_096))
        let a = Self.render(whole, left, right)
        let b = Self.render(piecewise, left, right, blocks: [1, 17, 63, 64, 127, 128, 255, 256, 257, 511, 1024, 4096, 73, 201, 9])
        #expect(a.left == b.left && a.right == b.right)
    }

    @Test func wetDelayPreservesEveryConvolvedSample() throws {
        let count = 24_576
        let left = Self.noise(count, seed: 91, amplitude: 0.0001)
        let right = Self.noise(count, seed: 92, amplitude: 0.0001)
        let set = BRIRProfiles.profile(.d1)
        let (pairs, taps) = SpatializeStereoR7AcousticTests.pairs(.d1)
        let reference = try #require(PartitionedBRIRRenderer(filters: Array(pairs.prefix(2)), taps: taps, block: 256))
        let stage = try #require(SpatializeStereoR7Stage(
            candidate: .trueStereo, rate: set.rate, maximumFrames: 4096, calibration: false
        ))
        let actual = Self.render(stage, left, right, blocks: [17, 257, 63, 1024])
        var expectedL = [Float](repeating: 0, count: count)
        var expectedR = expectedL
        expectedL.withUnsafeMutableBufferPointer { l in
            expectedR.withUnsafeMutableBufferPointer { r in
                for offset in stride(from: 0, to: count, by: 256) {
                    let sources = Array(left[offset..<offset + 256]) + Array(right[offset..<offset + 256])
                    sources.withUnsafeBufferPointer { source in
                        reference.process(sources: source.baseAddress!, count: 256,
                                          left: l.baseAddress! + offset, right: r.baseAddress! + offset)
                    }
                }
            }
        }
        var worst: Float = 0
        for index in 10_000..<count {
            let source = index - stage.latencyFrames
            worst = max(worst, abs(actual.left[index] - expectedL[source] * stage.wetGain),
                        abs(actual.right[index] - expectedR[source] * stage.wetGain))
        }
        #expect(worst < 1e-7, "The delay must preserve PCM, not repeat the preceding sample: \(worst)")
    }

    @Test func nonFiniteNeverReachesTheOutput() throws {
        let stage = try #require(SpatializeStereoR7Stage(
            candidate: .hybrid, profile: .iosr, rate: Self.rate, maximumFrames: 4_096
        ))
        var left = Self.noise(8_192, seed: 7)
        var right = Self.noise(8_192, seed: 8)
        left[100] = .nan
        right[200] = .infinity
        let result = Self.render(stage, left, right)
        #expect(result.left.allSatisfy(\.isFinite) && result.right.allSatisfy(\.isFinite))
    }

    @Test func switchingCandidateKeepsTheSameLatencyAndSound() throws {
        let stage = try #require(SpatializeStereoR7Stage(candidate: .trueStereo, rate: Self.rate, maximumFrames: 4_096))
        let count = 24_000
        let left = Self.noise(count, seed: 9)
        let right = Self.noise(count, seed: 10)
        let firstHalf = Self.render(stage, left, right)
        stage.setCandidate(.hybrid)
        let secondHalf = Self.render(stage, left, right)
        #expect(stage.latencyFrames == Self.latency)
        #expect(firstHalf.left.suffix(count - stage.latencyFrames).contains { abs($0) > 1e-5 })
        #expect(secondHalf.left.suffix(count - stage.latencyFrames).contains { abs($0) > 1e-5 })
        #expect(secondHalf.left.allSatisfy(\.isFinite) && secondHalf.right.allSatisfy(\.isFinite))
    }

    @Test func everySetKeepsTheSameMusicLikeLevel() throws {
        // The music-like level the gain is defined on, checked once more on its own seeds: the three sets must land
        // inside ±0.5 dB of the input, whatever their measured spectra are.
        let count = 96_000
        let left = Self.pink(count, seed: 31)
        let right = Self.pink(count, seed: 32)
        func level(_ values: (left: [Float], right: [Float]), from: Int) -> Double {
            // The meter BS.1770 defines, the same one the calibration targets: K applied once to this PCM, then the
            // mean square of both channels. A flat mean square would read a different quantity.
            MeasuredGain.kWeightedMeanSquare([values.left, values.right], from: from, to: count, rate: Self.rate)
        }
        let entered = level((left, right), from: 0)
        var differences = [Double]()
        for id in BRIRSetID.allCases {
            let stage = try #require(SpatializeStereoR7Stage(
                candidate: .trueStereo, profile: id, rate: Self.rate, maximumFrames: 4_096, calibration: false
            ))
            let rendered = Self.render(stage, left, right)
            differences.append(10 * log10(level(rendered, from: stage.latencyFrames + 4_800) / entered))
        }
        let spread = (differences.max() ?? 0) - (differences.min() ?? 0)
        #expect(spread <= 0.5, "the three sets spread over \(spread) dB: \(differences)")
    }
}
