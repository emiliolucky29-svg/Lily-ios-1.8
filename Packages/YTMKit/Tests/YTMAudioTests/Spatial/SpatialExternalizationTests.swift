import Foundation
import Testing
@testable import YTMAudio

/// E — Externalized Stereo and H — Hybrid Externalization: the front scene and the ambient field the measured set
/// carries around the listener. Every measurement here is Lily's own host test on the bundled sets, never a listening
/// test and never a comparison against Apple's spatializer.
struct SpatialExternalizationTests {
    static let rate = 48_000.0

    static func pairs(_ id: BRIRSetID) -> (pairs: [[Float]], taps: Int) {
        SpatializeStereoR7AcousticTests.pairs(id)
    }

    static func noise(_ count: Int, seed: UInt64, amplitude: Float = 0.2) -> [Float] {
        var state = seed
        return (0..<count).map { _ in
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Float(Double(state >> 11) / Double(1 << 53) * 2 - 1) * amplitude
        }
    }

    /// The field's four planes, rendered as the stage renders them: front left and right, then the sides.
    static func field(_ externalizer: SpatialExternalizer, _ left: [Float], _ right: [Float]) -> [[Float]] {
        let count = min(left.count, right.count)
        var output = [Float](repeating: 0, count: 4 * count)
        output.withUnsafeMutableBufferPointer { out in
            left.withUnsafeBufferPointer { l in
                right.withUnsafeBufferPointer { r in
                    externalizer.process(left: l.baseAddress!, right: r.baseAddress!, count: count,
                                         output: out.baseAddress!)
                }
            }
        }
        return (0..<4).map { Array(output[$0 * count..<($0 + 1) * count]) }
    }

    static func energy(_ plane: [Float], from: Int = 0, to: Int? = nil) -> Double {
        let end = min(to ?? plane.count, plane.count)
        guard from < end else { return 0 }
        var sum = 0.0
        for index in from..<end { sum += Double(plane[index]) * Double(plane[index]) }
        return sum
    }

    /// The energy of what one candidate adds to another: a gain or a latency would be seen here as a difference,
    /// and both are shared, so what is left is the field's own contribution.
    static func difference(_ a: (left: [Float], right: [Float]), _ b: (left: [Float], right: [Float]),
                           from: Int) -> Double {
        var sum = 0.0
        for index in from..<min(a.left.count, b.left.count) {
            let left = Double(a.left[index] - b.left[index])
            let right = Double(a.right[index] - b.right[index])
            sum += left * left + right * right
        }
        return sum
    }

    @Test func everyCorrectionIsBoundedAndSmoothed() {
        for id in BRIRSetID.allCases {
            let (pairs, taps) = Self.pairs(id)
            let curves = SpatialExternalizer.curvatures(pairs: pairs, taps: taps, bins: 1_025)
            let phantom = SpatialExternalizer.energy(pairs: pairs, sources: [0, 1], taps: taps, bins: 1_025)
            let sides = SpatialExternalizer.energy(pairs: pairs, sources: [3], taps: taps, bins: 1_025)
            let named = [("centre", curves.centre, phantom), ("lateral", curves.lateral, sides)]
            for (name, curve, weight) in named {
                let bound = 2.0
                #expect(curve.count == 1_025, "\(id.rawValue) \(name)")
                let finite: Bool = curve.allSatisfy { $0.isFinite }
                #expect(finite, "\(id.rawValue) \(name) must be finite")
                // A correction is limited to ±6 dB, so no narrow null is inverted and no peak is cut away.
                let bounded: Bool = curve.allSatisfy { $0 >= Float(1 / bound) && $0 <= Float(bound) }
                #expect(bounded, "\(id.rawValue) \(name): \(curve.min() ?? 0)...\(curve.max() ?? 0)")
                // The five-bin average in decibels is what keeps a voice from being modulated as it moves between
                // bins: no bin changes the correction by more than the smoothing itself allows. The first and last
                // bins are the window's own ramp, where it has fewer neighbours to average.
                var worst = 0.0
                for bin in 3..<(curve.count - 3) {
                    let step = 20 * log10(Double(curve[bin]) / Double(curve[bin - 1]))
                    worst = max(worst, abs(step))
                }
                #expect(worst <= 2.5, "\(id.rawValue) \(name) jumps \(worst) dB between bins")
                // The curve moves a band balance, not a level: it is normalised against the set's own energy, so a
                // mono mix is not left louder or quieter than it entered.
                var power = 0.0
                var entered = 0.0
                for bin in 0..<curve.count {
                    power += Double(curve[bin]) * Double(curve[bin]) * weight[bin]
                    entered += weight[bin]
                }
                let level = 10 * log10(power / max(entered, 1e-30))
                #expect(abs(level) <= 0.5, "\(id.rawValue) \(name) changes the level by \(level) dB")
                // The measured directions are not the same response, so the curves are not the identity: what the
                // set measures at its own centre and sides is what is corrected, not an assumed flat room.
                #expect(Self.deviates(curve), "\(id.rawValue) \(name) corrects nothing")
            }
        }
    }

    @Test func energyMatchesAnIndependentTransform() {
        // The field's measured energy is checked against a direct transform in Float64, written here without the FFT
        // table: a shared error in the transform would show up as a shared error in every correction.
        let bins = 33
        for id in BRIRSetID.allCases {
            let (pairs, taps) = Self.pairs(id)
            let measured = SpatialExternalizer.energy(pairs: pairs, sources: [0, 1], taps: taps, bins: bins)
            let summed = (0..<taps).map { tap in
                Double(pairs[0][tap]) + Double(pairs[0][tap + taps])
                    + Double(pairs[1][tap]) + Double(pairs[1][tap + taps])
            }
            let size = ComplexFFT(size: max(taps, 256)).size
            let stride = size / (2 * (bins - 1))
            for bin in 0..<bins {
                let index = min(size / 2, bin * stride)
                var real = 0.0
                var imaginary = 0.0
                for tap in 0..<taps {
                    let phase = 2 * Double.pi * Double(index * tap) / Double(size)
                    real += summed[tap] * cos(phase)
                    imaginary -= summed[tap] * sin(phase)
                }
                let reference = real * real + imaginary * imaginary
                let ratio = measured[bin] / max(reference, 1e-30)
                #expect(abs(ratio - 1) < 0.01,
                        "\(id.rawValue) bin \(bin): \(measured[bin]) against \(reference)")
            }
        }
    }

    @Test func theFieldSharesTheAdaptiveUpmixersLatency() throws {
        // One declared output latency for every candidate: the field is built on the same STFT as the upmixer, and
        // the stage compensates both with one delay, so a switch never moves the wet against the dry.
        let upmixer = PrimaryAmbientUpmixer(sampleRate: Self.rate)
        for id in BRIRSetID.allCases {
            let (pairs, taps) = Self.pairs(id)
            for mode in SpatialExternalizer.Mode.allCases {
                let field = try #require(SpatialExternalizer(mode: mode, pairs: pairs, taps: taps, sampleRate: Self.rate))
                #expect(field.latencyFrames == upmixer.latencyFrames, "\(id.rawValue) \(mode.rawValue)")
                #expect(field.centreGain.count == SpatialExternalizer.fftSize / 2 + 1)
                #expect(field.lateralGain.count == SpatialExternalizer.fftSize / 2 + 1)
            }
        }
    }

    @Test func aMonoMixNeverReachesTheSides() throws {
        // Mono has one source, in the centre: the measured sides must receive nothing, and the front pair must
        // carry the same signal in both planes, so no room is invented around a centred voice.
        for mode in SpatialExternalizer.Mode.allCases {
            let (pairs, taps) = Self.pairs(.d1)
            let field = try #require(SpatialExternalizer(mode: mode, pairs: pairs, taps: taps, sampleRate: Self.rate))
            let count = 48_000
            let mono = SpatializeStereoR7Tests.pink(count, seed: 81)
            let planes = Self.field(field, mono, mono)
            let from = field.latencyFrames + 9_600
            let front = Self.energy(planes[0], from: from)
            let lateral = Self.energy(planes[2], from: from) + Self.energy(planes[3], from: from)
            let planesSum = Self.energy(planes[0], from: from) + Self.energy(planes[1], from: from)
            let input = Self.energy(mono, from: from) * 2
            #expect(front > 0, "\(mode.rawValue): the front scene must not be silent")
            #expect(lateral < front * 0.01, "\(mode.rawValue): a mono mix reached the sides: \(lateral / front)")
            // The centre correction moves a band balance, not a level: a centred mix keeps the level it entered at.
            let level = 10 * log10(planesSum / max(input, 1e-30))
            #expect(abs(level) <= 2, "\(mode.rawValue): a mono mix left at \(level) dB")
            var difference = 0.0
            for index in from..<count {
                difference = max(difference, abs(Double(planes[0][index] - planes[1][index])))
            }
            #expect(difference < Self.energy(mono, from: from).squareRoot() * 0.01,
                    "\(mode.rawValue): a mono mix left the centre: \(difference)")
        }
    }

    @Test func aStablePannedSourceIsNotMoved() throws {
        // A source panned to a side is one coherent source, not an ambient field: nothing is added to it and nothing
        // is moved behind the listener, so its own position and level survive.
        for mode in SpatialExternalizer.Mode.allCases {
            let (pairs, taps) = Self.pairs(.d1)
            let field = try #require(SpatialExternalizer(mode: mode, pairs: pairs, taps: taps, sampleRate: Self.rate))
            let count = 48_000
            let signal = Self.noise(count, seed: 91)
            let left = signal.map { 0.7 * $0 }
            let right = signal.map { 0.3 * $0 }
            let planes = Self.field(field, left, right)
            let from = field.latencyFrames + 9_600
            let frontLeft = Self.energy(planes[0], from: from)
            let frontRight = Self.energy(planes[1], from: from)
            let lateral = Self.energy(planes[2], from: from) + Self.energy(planes[3], from: from)
            #expect(lateral < (frontLeft + frontRight) * 0.01, "\(mode.rawValue): a panned source reached the sides")
            #expect(abs(frontRight / frontLeft - 0.09 / 0.49) < 0.02,
                    "\(mode.rawValue): the pan moved to \(frontRight / frontLeft)")
        }
    }

    @Test func aLeftOnlySourceStaysOnTheLeft() throws {
        // A channel that only exists on one side is the left speaker's own, not an ambient field: it must be
        // reproduced on that side, and nothing may appear in the other plane or at the sides.
        for mode in SpatialExternalizer.Mode.allCases {
            let (pairs, taps) = Self.pairs(.d1)
            let field = try #require(SpatialExternalizer(mode: mode, pairs: pairs, taps: taps, sampleRate: Self.rate))
            let count = 48_000
            let signal = Self.noise(count, seed: 95)
            let silence = [Float](repeating: 0, count: count)
            let planes = Self.field(field, signal, silence)
            let from = field.latencyFrames + 9_600
            let frontLeft = Self.energy(planes[0], from: from)
            let frontRight = Self.energy(planes[1], from: from)
            let lateral = Self.energy(planes[2], from: from) + Self.energy(planes[3], from: from)
            #expect(frontLeft > 0, "\(mode.rawValue): the left channel must be heard")
            #expect(frontRight < frontLeft * 1e-3, "\(mode.rawValue): the left channel leaked right")
            #expect(lateral < frontLeft * 0.01, "\(mode.rawValue): the left channel reached the sides")
        }
    }

    @Test func theFieldKeepsTheBassInFront() throws {
        // Independent music-like programme in both ears, read through one band split: the energy below the guard
        // stays in front, where it is felt, and the band above it is what the measured sides receive.
        let (pairs, taps) = Self.pairs(.d1)
        let field = try #require(SpatialExternalizer(mode: .externalizedStereo, pairs: pairs, taps: taps, sampleRate: Self.rate))
        let count = 96_000
        let from = field.latencyFrames + 9_600
        let planes = Self.field(field, SpatializeStereoR7Tests.pink(count, seed: 121),
                                SpatializeStereoR7Tests.pink(count, seed: 122))
        // One pole at about 110 Hz at 48 kHz, the guard's own corner: what it passes is the bass, and what it
        // leaves is the band above it. Both are measured on the field's own output.
        let coefficient: Float = 0.0144
        func split(_ planes: [[Float]]) -> (bass: Double, above: Double) {
            var below = 0.0
            var over = 0.0
            for plane in planes {
                var state: Float = 0
                for index in from..<count {
                    state += coefficient * (plane[index] - state)
                    let rest = plane[index] - state
                    below += Double(state) * Double(state)
                    over += Double(rest) * Double(rest)
                }
            }
            return (below, over)
        }
        let front = split([planes[0], planes[1]])
        let lateral = split([planes[2], planes[3]])
        #expect(front.bass + front.above > 0, "the field must not be silent")
        #expect(lateral.bass < front.bass * 0.1,
                "the bass reached the sides: \(lateral.bass / max(front.bass, 1e-30))")
        #expect(lateral.above > lateral.bass * 3, "the band above the bass did not reach the sides")
    }

    @Test func aSuddenOnsetReachesTheSidesOnlyOnceTheCovarianceSettles() throws {
        // Independent noise that starts from silence: during the onset the guard keeps it frontal, and only once the
        // covariance has integrated it does the ambient reach the sides. A drum is not a room.
        let (pairs, taps) = Self.pairs(.d1)
        let field = try #require(SpatialExternalizer(mode: .externalizedStereo, pairs: pairs, taps: taps, sampleRate: Self.rate))
        let count = 96_000
        let onset = 10_000
        let noiseLeft = Self.noise(count, seed: 101)
        let noiseRight = Self.noise(count, seed: 102)
        var left = [Float](repeating: 0, count: count)
        var right = [Float](repeating: 0, count: count)
        for index in onset..<count {
            left[index] = noiseLeft[index - onset]
            right[index] = noiseRight[index - onset]
        }
        let planes = Self.field(field, left, right)
        guard let first = planes[0].firstIndex(where: { abs($0) > 1e-7 }) else {
            Issue.record("the field is silent")
            return
        }
        // The first frame that carries the onset: the input's own silence is the latency, so the windows are taken
        // from it, not from the start of the output.
        func share(_ offset: Int, _ length: Int) -> Double {
            let front = Self.energy(planes[0], from: first + offset, to: first + offset + length)
                + Self.energy(planes[1], from: first + offset, to: first + offset + length)
            let lateral = Self.energy(planes[2], from: first + offset, to: first + offset + length)
                + Self.energy(planes[3], from: first + offset, to: first + offset + length)
            return lateral / max(front, 1e-30)
        }
        let early = share(1_500, 2_000)
        let settled = share(24_000, 9_600)
        #expect(settled > 0.01, "independent noise must reach the sides once it settles: \(settled)")
        #expect(early < settled * 0.5, "the onset was sent to the sides: \(early) against \(settled)")
    }

    @Test func independentAmbientStereoIsExternalized() throws {
        // An independently recorded stereo pair is the ambient field's own material: E must move it around the
        // listener, H must move a conservative part of it, and both must stay inside the music's own energy.
        let count = 96_000
        let left = SpatializeStereoR7Tests.pink(count, seed: 71)
        let right = SpatializeStereoR7Tests.pink(count, seed: 72)
        let trueStereo = try #require(SpatializeStereoR7Stage(candidate: .trueStereo, rate: Self.rate, maximumFrames: 4_096))
        let externalizedStereo = try #require(SpatializeStereoR7Stage(
            candidate: .externalizedStereo, rate: Self.rate, maximumFrames: 4_096
        ))
        let hybrid = try #require(SpatializeStereoR7Stage(candidate: .hybrid, rate: Self.rate, maximumFrames: 4_096))
        let t = SpatializeStereoR7Tests.render(trueStereo, left, right)
        let e = SpatializeStereoR7Tests.render(externalizedStereo, left, right)
        let h = SpatializeStereoR7Tests.render(hybrid, left, right)
        #expect(trueStereo.latencyFrames == externalizedStereo.latencyFrames
                && externalizedStereo.latencyFrames == hybrid.latencyFrames)
        let from = count / 2
        let movedE = Self.difference(e, t, from: from)
        let movedH = Self.difference(h, t, from: from)
        let between = Self.difference(e, h, from: from)
        let total = Self.energy(t.left, from: from) + Self.energy(t.right, from: from)
        #expect(movedE > total * 0.02, "the ambient field must reach the sides: \(movedE / total)")
        #expect(movedH > total * 0.005, "H must reach the sides too: \(movedH / total)")
        // E and H are two different acoustics, not one name on the same field: what each one does to true stereo
        // differs from what the other does, and the measured directions follow the shares they declare.
        #expect(between > movedH * 0.01, "E and H render the same field: \(between) against \(movedH)")
        // Envelopment is the interaural coherence, not the summed level: what moves the music out of the head is a
        // lower coherence between the ears, and E must leave it lower than H, and H lower than true stereo.
        func iacc(_ values: (left: [Float], right: [Float]), from start: Int) -> Double {
            var cross = 0.0
            var leftPower = 0.0
            var rightPower = 0.0
            for index in start..<values.left.count {
                let a = Double(values.left[index])
                let b = Double(values.right[index])
                cross += a * b
                leftPower += a * a
                rightPower += b * b
            }
            return cross / max((leftPower * rightPower).squareRoot(), 1e-30)
        }
        #expect(iacc(t, from: from) > iacc(h, from: from), "H must lower the coherence: \(iacc(t, from: from))")
        #expect(iacc(h, from: from) > iacc(e, from: from), "E must lower it further: \(iacc(h, from: from))")
        // The field's own lateral share is what separates them, as the modes declare: E moves nearly all the ambient
        // and H moves a conservative part of it.
        let (pairs, taps) = Self.pairs(.d1)
        let externalizer = try #require(SpatialExternalizer(mode: .externalizedStereo, pairs: pairs, taps: taps,
                                                          sampleRate: Self.rate))
        let hybridizer = try #require(SpatialExternalizer(mode: .hybrid, pairs: pairs, taps: taps, sampleRate: Self.rate))
        let ePlanes = Self.field(externalizer, left, right)
        let hPlanes = Self.field(hybridizer, left, right)
        let eSides = Self.energy(ePlanes[2], from: from) + Self.energy(ePlanes[3], from: from)
        let hSides = Self.energy(hPlanes[2], from: from) + Self.energy(hPlanes[3], from: from)
        #expect(eSides > hSides * 1.5, "E must send more of the ambient to the sides: \(eSides) against \(hSides)")
        #expect(e.left.allSatisfy(\.isFinite) && e.right.allSatisfy(\.isFinite))
        #expect(h.left.allSatisfy(\.isFinite) && h.right.allSatisfy(\.isFinite))
        // Nothing is invented: the field redistributes the music's own energy, it does not add to it.
        #expect(Self.energy(e.left, from: from) + Self.energy(e.right, from: from) <= total * 1.5)
        #expect(Self.energy(h.left, from: from) + Self.energy(h.right, from: from) <= total * 1.5)
    }

    @Test func everySetCarriesTheExternalizedField() throws {
        // Every measured set, not just D1: the field is built from each set's own responses and stays calibrated,
        // so changing the set never changes the candidate's declared latency or its level.
        for id in BRIRSetID.allCases {
            let stage = try #require(SpatializeStereoR7Stage(
                candidate: .externalizedStereo, profile: id, rate: Self.rate, maximumFrames: 4_096
            ))
            #expect(stage.profile == id)
            #expect(stage.latencyFrames == SpatializeStereoR7Tests.latency, "\(id.rawValue)")
            #expect(SpatializeStereoR7Stage.gainRange.contains(stage.wetGain), "\(id.rawValue) gain \(stage.wetGain)")
            let count = 24_000
            let left = Self.noise(count, seed: 111)
            let right = Self.noise(count, seed: 112)
            let result = SpatializeStereoR7Tests.render(stage, left, right)
            #expect(result.left.allSatisfy(\.isFinite) && result.right.allSatisfy(\.isFinite))
            #expect(result.left.suffix(count - stage.latencyFrames).contains { abs($0) > 1e-5 },
                    "\(id.rawValue) must not be silent")
        }
    }

    @Test func everyModeIsBuiltFromTheMeasuredCentreAndSides() throws {
        // The payload of each set holds a measured centre and measured sides: the field reads them, and a set that
        // has no centre or sides is not corrected at all rather than corrected with an invented response.
        let (pairs, taps) = Self.pairs(.d2)
        let curves = SpatialExternalizer.curvatures(pairs: pairs, taps: taps, bins: 1_025)
        let none = SpatialExternalizer.curvatures(pairs: Array(pairs.prefix(3)), taps: taps, bins: 1_025)
        #expect(Self.deviates(curves.centre), "the measured centre must change the correction")
        #expect(Self.deviates(curves.lateral), "the measured sides must change the correction")
        #expect(!Self.deviates(none.centre) && !Self.deviates(none.lateral), "a set without them is not corrected")
        #expect(SpatialExternalizer.Mode.externalizedStereo.correctsCentre)
        #expect(!SpatialExternalizer.Mode.hybrid.correctsCentre)
        #expect(SpatialExternalizer.Mode.externalizedStereo.ambientShare > SpatialExternalizer.Mode.hybrid.ambientShare)
        #expect(SpatialExternalizer.Mode.externalizedStereo.lowCutHz < SpatialExternalizer.Mode.hybrid.lowCutHz)
        for mode in SpatialExternalizer.Mode.allCases {
            let field = try #require(SpatialExternalizer(mode: mode, pairs: pairs, taps: taps, sampleRate: Self.rate))
            #expect(field.centreGain.count == 1_025 && field.lateralGain.count == 1_025)
            #expect(field.centreGain.allSatisfy { $0 >= 0.5 && $0 <= 2 })
            #expect(field.lateralGain.allSatisfy { $0 >= 0.5 && $0 <= 2 })
        }
    }

    @Test func aFieldWithoutItsSetIsNotBuilt() {
        // No invented acoustics: a set with fewer directions than the field needs, or too few taps to measure,
        // leaves the stage without that field rather than with a synthetic room.
        #expect(SpatialExternalizer(mode: .hybrid, pairs: [], taps: 16_384, sampleRate: Self.rate) == nil)
        #expect(SpatialExternalizer(mode: .hybrid, pairs: Array(repeating: [], count: 5), taps: 16_384,
                                   sampleRate: Self.rate) == nil)
        #expect(SpatialExternalizer(mode: .hybrid, pairs: Array(repeating: [Float](repeating: 0, count: 100), count: 5),
                                   taps: 16_384, sampleRate: Self.rate) == nil)
    }

    static func deviates(_ curve: [Float]) -> Bool {
        curve.contains { abs($0 - 1) > 0.01 }
    }
}
