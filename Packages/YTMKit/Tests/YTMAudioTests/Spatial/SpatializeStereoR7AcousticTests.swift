import Foundation
import Testing
@testable import YTMAudio

/// R7.1: the acoustic preparation of the measured sets. Direct arrival, early reflections and late field are separated
/// with complementary windows, combined under one gain each, and the combined filters must restore the payload exactly
/// when nothing is removed. Every measurement here is Lily's own host test, not a listening test.
struct SpatializeStereoR7AcousticTests {
    static let rate = 48_000.0

    static func pairs(_ id: BRIRSetID) -> (pairs: [[Float]], taps: Int) {
        let set = BRIRProfiles.profile(id)
        let taps = set.taps
        guard let filters = set.filters else { return ([], taps) }
        var pairs: [[Float]] = []
        for source in 0..<set.sourceNames.count {
            let start = source * 2 * taps
            pairs.append(Array(filters[start..<start + taps]) + Array(filters[start + taps..<start + 2 * taps]))
        }
        return (pairs, taps)
    }

    static func energy(_ values: ArraySlice<Float>) -> Double {
        values.reduce(0.0) { $0 + Double($1) * Double($1) }
    }

    /// The best lag of the right ear against the left one, by cross-correlation: the measured interaural time
    /// difference of one source, never a per-ear alignment.
    static func lag(_ pair: [Float], taps: Int) -> Int {
        var best = (lag: 0, value: -Double.infinity)
        for shift in -128...128 {
            var sum = 0.0
            for tap in 0..<taps {
                let other = tap + shift
                guard other >= 0, other < taps else { continue }
                sum += Double(pair[tap]) * Double(pair[taps + other])
            }
            if sum > best.value { best = (shift, sum) }
        }
        return best.lag
    }

    @Test func componentsRestoreThePayloadExactly() {
        for id in BRIRSetID.allCases {
            let (pairs, taps) = Self.pairs(id)
            #expect(!pairs.isEmpty)
            // Unit gains and the full tail: the three windows must add up to the payload itself.
            let restored = BRIRStructure.combine(
                pairs: pairs, taps: taps, gains: (1, 1, 1), lateSeconds: nil, rate: Self.rate
            )
            var worst = 0.0
            for (index, pair) in pairs.enumerated() {
                for tap in 0..<(taps * 2) {
                    worst = max(worst, abs(Double(restored[index][tap]) - Double(pair[tap])))
                }
            }
            #expect(worst < 1e-6, "\(id.rawValue) restores within \(worst)")
        }
    }

    @Test func windowsSumToOneAtEveryTap() {
        for id in BRIRSetID.allCases {
            let (pairs, taps) = Self.pairs(id)
            let onset = BRIRStructure.onset(pairs: pairs, taps: taps, rate: Self.rate)
            #expect(onset >= 0 && onset < taps)
            let parts = BRIRStructure.windows(taps: taps, onset: onset, rate: Self.rate)
            var worst = 0.0
            for tap in 0..<taps {
                let sum = Double(parts.direct[tap]) + Double(parts.early[tap]) + Double(parts.late[tap])
                worst = max(worst, abs(sum - 1))
            }
            #expect(worst < 1e-6, "\(id.rawValue) sums to one within \(worst)")
            // The direct arrival is the head of the response and the late field is the tail, not the other way round:
            // the direct window is open after its 0.5 ms rise and the late one 200 ms after the onset.
            let directTap = min(taps - 1, onset + Int(Self.rate * 0.001))
            let lateTap = min(taps - 1, onset + Int(Self.rate * 0.2))
            #expect(parts.direct[directTap] > 0.5, "\(id.rawValue) has no direct arrival after its onset")
            #expect(parts.late[lateTap] > 0.9, "\(id.rawValue) has no late field at 200 ms")
        }
    }

    @Test func shorteningTheTailHoldsLessOfTheRoom() {
        for id in BRIRSetID.allCases {
            let (pairs, taps) = Self.pairs(id)
            // The whole response with the measured gains, so the tail is the only thing the duration changes.
            var energies = [AcousticLate: Double]()
            for late in AcousticLate.allCases {
                let combined = BRIRStructure.combine(
                    pairs: pairs, taps: taps, gains: (1, 1, 1), lateSeconds: late.seconds, rate: Self.rate
                )
                energies[late] = combined.reduce(0.0) { sum, pair in
                    sum + pair.reduce(0.0) { $0 + Double($1) * Double($1) }
                }
            }
            let full = energies[.full] ?? 0
            let ms250 = energies[.ms250] ?? 0
            let ms150 = energies[.ms150] ?? 0
            let ms80 = energies[.ms80] ?? 0
            // Truncating never adds energy. A tail that ends after the measured response does not remove anything:
            // IoSR's own room stops before 300 ms, so its 250 ms tail changes no tap, and that is not an error.
            #expect(full >= ms250 && ms250 >= ms150 && ms150 >= ms80, "\(id.rawValue): \(energies)")
            #expect(ms80 < full, "\(id.rawValue): 80 ms must remove part of the room")
            // The head of the response is kept at every length: only the far end of the room goes.
            #expect(ms80 / max(full, 1e-30) > 0.05, "\(id.rawValue): 80 ms is \(ms80 / max(full, 1e-30)) of the set")
        }
    }

    @Test func depthKeepsTheDirectArrivalAndTakesTheRoomDown() {
        for id in BRIRSetID.allCases {
            let (pairs, taps) = Self.pairs(id)
            func total(_ gains: (Float, Float, Float)) -> (whole: Double, late: Double) {
                let combined = BRIRStructure.combine(
                    pairs: pairs, taps: taps, gains: gains, lateSeconds: nil, rate: Self.rate
                )
                let parts = BRIRStructure.windows(
                    taps: taps, onset: BRIRStructure.onset(pairs: pairs, taps: taps, rate: Self.rate), rate: Self.rate
                )
                var whole = 0.0
                var late = 0.0
                for pair in combined {
                    for tap in 0..<taps {
                        whole += Double(pair[tap]) * Double(pair[tap])
                        late += Double(pair[tap]) * Double(pair[tap]) * Double(parts.late[tap])
                    }
                }
                return (whole, late)
            }
            let measured = total(AcousticDepth.measured.gains)
            let reduced = total(AcousticDepth.ambienceReduced.gains)
            #expect(reduced.whole < measured.whole, "\(id.rawValue): the room must go down")
            #expect(reduced.late < measured.late, "\(id.rawValue): the late field must go down")
        }
    }

    @Test func interauralTimingSurvivesEveryConfiguration() {
        for id in BRIRSetID.allCases {
            let (pairs, taps) = Self.pairs(id)
            let original = Self.lag(pairs[0], taps: taps)
            for configuration in [
                AcousticConfiguration(depth: .directHeavy, late: .full),
                AcousticConfiguration(depth: .balanced, late: .ms150),
                AcousticConfiguration(depth: .ambienceReduced, late: .ms80),
                AcousticConfiguration(depth: .measured, late: .ms250),
            ] {
                let combined = BRIRStructure.combine(
                    pairs: pairs, taps: taps, configuration: configuration, rate: Self.rate
                )
                let measured = Self.lag(combined[0], taps: taps)
                #expect(abs(measured - original) <= 1,
                        "\(id.rawValue) \(configuration.description): ITD \(measured) against \(original)")
            }
        }
    }

    @Test func eachSetCanCarryItsOwnTonality() throws {
        // Every set's correction is generated from its own payload, so no set is corrected with another's response. The
        // 129-tap filter gives 64 frames of delay, and it must not amplify its own samples.
        var delays = [Int]()
        for id in BRIRSetID.allCases {
            let correction = try #require(TonalityCorrection.make(for: BRIRProfiles.profile(id), rate: Self.rate))
            delays.append(correction.delayFrames)
            var left = [Float](repeating: 0, count: 4_096)
            var right = [Float](repeating: 0, count: 4_096)
            left[100] = 0.25
            let count = left.count
            left.withUnsafeMutableBufferPointer { lb in
                right.withUnsafeMutableBufferPointer { rb in
                    correction.process(lb.baseAddress!, rb.baseAddress!, count: count)
                }
            }
            let allSamplesFinite: Bool = left.allSatisfy { $0.isFinite }
            #expect(allSamplesFinite)
            #expect((left.map { abs($0) }.max() ?? 0) <= 1, "\(id.rawValue) must not amplify its samples")
        }
        #expect(delays == [64, 64, 64], "one declared tonality delay for every set: \(delays)")
    }

    @Test func generatedTonalityHasBoundedMeasuredResponse() throws {
        for id in BRIRSetID.allCases {
            let correction = try #require(TonalityCorrection.make(for: BRIRProfiles.profile(id), rate: Self.rate))
            var impulse = [Float](repeating: 0, count: 512)
            var other = impulse
            impulse[0] = 1
            impulse.withUnsafeMutableBufferPointer { l in
                other.withUnsafeMutableBufferPointer { r in
                    correction.process(l.baseAddress!, r.baseAddress!, count: 512)
                }
            }
            for frequency in stride(from: 0.0, through: 24_000.0, by: 125) {
                var real = 0.0
                var imaginary = 0.0
                for index in impulse.indices {
                    let phase = 2 * Double.pi * frequency * Double(index) / Self.rate
                    real += Double(impulse[index]) * cos(phase)
                    imaginary -= Double(impulse[index]) * sin(phase)
                }
                let db = 10 * log10(max(real * real + imaginary * imaginary, 1e-30))
                #expect(abs(db) <= 3.5, "\(id.rawValue) at \(frequency) Hz: \(db) dB")
            }
            for index in 0..<129 {
                #expect(abs(impulse[index] - impulse[128 - index]) < 1e-6,
                        "The linear-phase FIR must be centred at its declared 64-frame delay")
            }
        }
    }

    @Test func everyConfigurationSharesTheSameLatencyAndFirstOutput() throws {
        let configurations = [
            AcousticConfiguration(depth: .measured, late: .full),
            AcousticConfiguration(depth: .directHeavy, late: .ms80),
            AcousticConfiguration(depth: .ambienceReduced, late: .ms150),
        ]
        for id in BRIRSetID.allCases {
            for configuration in configurations {
                let stage = try #require(SpatializeStereoR7Stage(
                    candidate: .trueStereo, profile: id, configuration: configuration,
                    rate: Self.rate, maximumFrames: 4_096
                ))
                #expect(stage.latencyFrames == 2_510, "\(id.rawValue) \(configuration.description)")
                var left = [Float](repeating: 0, count: 16_384)
                let right = [Float](repeating: 0, count: 16_384)
                left[0] = 0.25
                var dryL = left
                var dryR = right
                left.withUnsafeBufferPointer { l in
                    right.withUnsafeBufferPointer { r in
                        dryL.withUnsafeMutableBufferPointer { dl in
                            dryR.withUnsafeMutableBufferPointer { dr in
                                stage.process(rawLeft: l.baseAddress!, rawRight: r.baseAddress!,
                                              dryLeft: dl.baseAddress!, dryRight: dr.baseAddress!,
                                              count: left.count, enabled: true, targetBalance: 0)
                            }
                        }
                    }
                }
                let first = dryL.firstIndex { abs($0) > 1e-5 } ?? left.count
                #expect(first == stage.latencyFrames,
                        "\(id.rawValue) \(configuration.description): first \(first)")
            }
        }
    }
}
