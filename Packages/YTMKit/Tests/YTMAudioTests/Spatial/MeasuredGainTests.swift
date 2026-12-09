import Foundation
import Testing
@testable import YTMAudio

/// The measured gain: a pink stereo programme rendered through the real partitioned renderer, K-weighted once at each
/// end. Every value below is Lily's own host measurement, not a listening test and not an EBU certification.
struct MeasuredGainTests {
    static let rate = 48_000.0

    @Test func measuresEverySetAtItsOwnRateAndSeeds() throws {
        for id in BRIRSetID.allCases {
            let (pairs, taps) = SpatializeStereoR7AcousticTests.pairs(id)
            let results = try #require(MeasuredGain.measure(pairs: Array(pairs.prefix(2)), taps: taps, rate: Self.rate))
            #expect(results.count == MeasuredGain.seeds.count, "\(id.rawValue): \(results.count) seeds")
            for result in results {
                #expect(result.input.isFinite && result.input > 0, "\(id.rawValue) input power \(result.input)")
                #expect(result.output.isFinite && result.output > 0, "\(id.rawValue) output power \(result.output)")
                #expect(result.gain.isFinite, "\(id.rawValue) gain \(result.gain)")
            }
        }
    }

    @Test func gainIsStableAcrossSeeds() throws {
        // The seeds are not used to tune the method; their spread shows whether one realisation drives the result.
        for id in BRIRSetID.allCases {
            let (pairs, taps) = SpatializeStereoR7AcousticTests.pairs(id)
            let gains = try #require(MeasuredGain.measure(pairs: Array(pairs.prefix(2)), taps: taps, rate: Self.rate))
                .map { 20 * log10($0.gain) }
            let spread = (gains.max() ?? 0) - (gains.min() ?? 0)
            #expect(spread <= 0.5, "\(id.rawValue) seeds spread \(spread) dB")
        }
    }
}
