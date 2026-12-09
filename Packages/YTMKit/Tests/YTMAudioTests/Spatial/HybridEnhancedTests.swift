import Foundation
import Testing
@testable import YTMAudio

/// Hybrid Externalization Enhanced: its own paths (A, B and C), its latency, and its equivalence with Hybrid
/// Externalization when no correction runs. Lily's own fixture, never a listening test.
struct HybridEnhancedTests {
    static let rate = 48_000.0
    static let latency = 2_510

    static func noise(_ count: Int, seed: UInt64, amplitude: Float = 0.2) -> [Float] {
        var state = seed
        return (0..<count).map { _ in
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Float(Double(state >> 11) / Double(1 << 53) * 2 - 1) * amplitude
        }
    }

    static func render(_ stage: SpatializeStereoR7Stage, _ left: [Float], _ right: [Float]) -> (left: [Float], right: [Float]) {
        var dryL = left
        var dryR = right
        left.withUnsafeBufferPointer { l in
            right.withUnsafeBufferPointer { r in
                dryL.withUnsafeMutableBufferPointer { dl in
                    dryR.withUnsafeMutableBufferPointer { dr in
                        var offset = 0
                        while offset < left.count {
                            let count = min(Self.latency, left.count - offset)
                            stage.process(rawLeft: l.baseAddress! + offset, rawRight: r.baseAddress! + offset,
                                          dryLeft: dl.baseAddress! + offset, dryRight: dr.baseAddress! + offset,
                                          count: count, enabled: true, targetBalance: 0)
                            offset += count
                        }
                    }
                }
            }
        }
        return (dryL, dryR)
    }

    /// Enhanced declares the same output latency as every other candidate, so a switch moves nothing.
    @Test func enhancedSharesTheDeclaredLatency() throws {
        let stage = try #require(SpatializeStereoR7Stage(candidate: .hybridExternalizationEnhanced,
                                                        rate: Self.rate, maximumFrames: 4_096))
        #expect(stage.latencyFrames == Self.latency)
        #expect(stage.wetDelayFrames > 0)
        let left = Self.noise(16_384, seed: 21)
        let right = Self.noise(16_384, seed: 22)
        let result = Self.render(stage, left, right)
        #expect(result.left.allSatisfy(\.isFinite) && result.right.allSatisfy(\.isFinite))
        #expect(result.left.suffix(16_384 - Self.latency).contains { abs($0) > 1e-5 })
    }

    /// With every correction off, Enhanced is Hybrid Externalization: the bypass path is the same arithmetic on the same
    /// buses, so the two candidates leave the same samples.
    @Test func bypassLeavesHybridExternalizationUnchanged() throws {
        let hybrid = try #require(SpatializeStereoR7Stage(candidate: .hybrid, rate: Self.rate, maximumFrames: 4_096))
        var configuration = HybridEnhancedConfiguration()
        configuration.strategy = .bypass
        let enhanced = try #require(SpatializeStereoR7Stage(
            candidate: .hybridExternalizationEnhanced, rate: Self.rate, maximumFrames: 4_096,
            enhancedConfiguration: configuration
        ))
        let left = Self.noise(16_384, seed: 31)
        let right = Self.noise(16_384, seed: 32)
        let a = Self.render(hybrid, left, right)
        let b = Self.render(enhanced, left, right)
        let worst = max(zip(a.left, b.left).map { abs($0 - $1) }.max() ?? 0,
                        zip(a.right, b.right).map { abs($0 - $1) }.max() ?? 0)
        #expect(worst == 0, "Enhanced must be Hybrid Externalization when no correction runs: \(worst)")
    }

    /// A mono input has no ambient to send: the guards close the diffuse path instead of inventing a field. This checks
    /// path B alone against Hybrid Externalization; path A still redistributes the measured front tail on such material.
    @Test func monoInputKeepsHybridExternalization() throws {
        var configuration = HybridEnhancedConfiguration()
        configuration.strategy = .diffuse
        let enhanced = try #require(SpatializeStereoR7Stage(
            candidate: .hybridExternalizationEnhanced, rate: Self.rate, maximumFrames: 4_096,
            enhancedConfiguration: configuration
        ))
        var off = HybridEnhancedConfiguration()
        off.strategy = .bypass
        let reference = try #require(SpatializeStereoR7Stage(
            candidate: .hybridExternalizationEnhanced, rate: Self.rate, maximumFrames: 4_096,
            enhancedConfiguration: off
        ))
        let mono = Self.noise(16_384, seed: 41)
        let a = Self.render(enhanced, mono, mono)
        let b = Self.render(reference, mono, mono)
        let worst = zip(a.left, b.left).map { abs($0 - $1) }.max() ?? 0
        #expect(worst < 1e-4, "a centred source must not gain a diffuse field: \(worst)")
    }

    /// A lateral input does light the diffuse path, and the result stays bounded after the blend.
    @Test func lateralInputAddsABoundedField() throws {
        var configuration = HybridEnhancedConfiguration()
        configuration.strategy = .combined
        let enhanced = try #require(SpatializeStereoR7Stage(
            candidate: .hybridExternalizationEnhanced, rate: Self.rate, maximumFrames: 4_096,
            enhancedConfiguration: configuration
        ))
        var off = HybridEnhancedConfiguration()
        off.strategy = .bypass
        let reference = try #require(SpatializeStereoR7Stage(
            candidate: .hybridExternalizationEnhanced, rate: Self.rate, maximumFrames: 4_096,
            enhancedConfiguration: off
        ))
        let left = Self.noise(16_384, seed: 51)
        var right = Self.noise(16_384, seed: 52)
        for index in 0..<right.count { right[index] = -0.8 * left[index] + 0.2 * right[index] }
        let a = Self.render(enhanced, left, right)
        let b = Self.render(reference, left, right)
        let difference = zip(a.left, b.left).map { abs($0 - $1) }.max() ?? 0
        #expect(difference > 1e-4, "an uncorrelated field must reach the output")
        let blended = a.left.suffix(16_384 - Self.latency - 4_800)
        #expect((blended.map { abs($0) }.max() ?? 0) <= 1, "the budget must keep the sum within full scale")
    }
}
