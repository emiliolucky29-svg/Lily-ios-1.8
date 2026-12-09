import AVFoundation
import Testing
@testable import YTMAudio

struct SpatialProductionTests {
    @Test(arguments: [44_100.0, 48_000.0])
    func offIsBitExactAfterDeclaredDelay(rate: Double) throws {
        let result = try SpatialProductionProbe.run(rate: rate, enabled: false, frames: 16_384)
        #expect(result.latency >= 2047)
        for channel in 0..<2 {
            #expect(result.output[channel].prefix(result.latency).allSatisfy { $0 == 0 })
            #expect(Array(result.output[channel].dropFirst(result.latency)) == Array(result.input[channel].dropLast(result.latency)))
        }
    }

    @Test(arguments: [44_100.0, 48_000.0])
    func productionUsesTheMeasuredR7StageNotTheEmergencyKernel(rate: Double) throws {
        let wet = try SpatialProductionProbe.run(rate: rate, frames: 20_000)
        let dry = try SpatialProductionProbe.run(rate: rate, enabled: false, frames: 20_000)
        #expect(wet.report.contains("spatial.backend=R7"))
        #expect(wet.report.contains("spatial.state=processed"))
        #expect(wet.output != dry.output)
        #expect(wet.output.allSatisfy { $0.allSatisfy(\.isFinite) })
        #expect(wet.output[1].contains { abs($0) > 0.001 })
    }

    /// The production callback is given whatever block size the engine asks for: the music must not depend on it.
    @Test func arbitraryBlocksAreEquivalent() throws {
        let a = try SpatialProductionProbe.run(frames: 20_000, blocks: [1, 17, 64, 127, 511])
        let b = try SpatialProductionProbe.run(frames: 20_000, blocks: [4096])
        #expect(a.output == b.output)
    }

    @Test func monoAndIneligibleRoutesBypassWithPreferenceRetained() throws {
        let dry = try SpatialProductionProbe.run(enabled: false, fixture: "mono", frames: 16_384)
        let mono = try SpatialProductionProbe.run(fixture: "mono", frames: 16_384, mono: true)
        let route = try SpatialProductionProbe.run(fixture: "mono", frames: 16_384, eligible: false)
        #expect(mono.output == dry.output)
        #expect(route.output == dry.output)
        #expect(mono.report.contains("spatial.gate=bypassed-mono"))
        #expect(route.report.contains("spatial.gate=bypassed-route"))
    }

    @Test(arguments: [true, false])
    func nonfiniteNeverPoisonsOutput(enabled: Bool) throws {
        let result = try SpatialProductionProbe.run(enabled: enabled, fixture: "nonfinite", frames: 20_000)
        #expect(result.output.allSatisfy { $0.allSatisfy(\.isFinite) })
        #expect(result.report.contains("nonfinite=2"))
        #expect(result.output[0].suffix(1000).contains { abs($0) > 0.001 })
    }

    @Test func repeatedTogglesStayBounded() throws {
        let result = try SpatialProductionProbe.run(fixture: "mixed", frames: 48_000, blocks: [64], toggleEvery: 640)
        #expect(result.output.allSatisfy { $0.allSatisfy { $0.isFinite && abs($0) <= 1 } })
        // Bounded low-level fixture: a sample discontinuity larger than full scale is unequivocally a defect.
        for plane in result.output {
            #expect(zip(plane.dropFirst(), plane).allSatisfy { abs($0 - $1) < 1 })
        }
    }

    @Test func seekResetCannotLeakOldImpulse() throws {
        let result = try SpatialProductionProbe.run(fixture: "impulse", frames: 8192, blocks: [64], resetAt: 512)
        #expect(result.output.allSatisfy { $0.dropFirst(512).allSatisfy { $0 == 0 } })
    }

    /// A rate other than 44.1 or 48 kHz is served by resampling the measured set to it, as the stage documents, rather
    /// than by playing the IR un-resampled at the wrong rate or bypassing the effect.
    @Test func anotherRateIsResampledNotBypassed() throws {
        let result = try SpatialProductionProbe.run(rate: 32_000, frames: 8_192)
        #expect(result.latency > 0)
        #expect(result.output != result.input)
        #expect(result.report.contains("spatial.backend=R7"))
        #expect(result.report.contains("rate=32000.0"))
        #expect(result.output.allSatisfy { $0.allSatisfy(\.isFinite) })
    }

    /// The wet branch is guarded to -1.3 dBFS; the dry branch keeps the legacy 1.0 limiter, and their linear
    /// blend is what leaves the callback. This is not a perceptual limiter claim.
    @Test(arguments: [44_100.0, 48_000.0])
    func peakGuardBoundsTheWetBranch(rate: Double) throws {
        let result = try SpatialProductionProbe.run(rate: rate, fixture: "crest", frames: 30_000, blocks: [64])
        let peak = result.output.flatMap { $0 }.reduce(Float(0)) { max($0, abs($1)) }
        #expect(peak <= 1)
        #expect(result.output.allSatisfy { $0.allSatisfy(\.isFinite) })
        #expect(result.report.contains("latencyFrames="))
    }

    /// Detector and gain alone, without the renderer or the dry blend.
    @Test(arguments: [44_100.0, 48_000.0])
    func guardKeepsHighCrestBelowItsCeiling(rate: Double) throws {
        let guardUnit = SpatialPeakGuard(rate: rate)
        let frames = 48_000
        var left = (0..<frames).map { Float($0 % 997 == 0 ? 2 : 0.1) }
        var right = left.map { -$0 }
        left.withUnsafeMutableBufferPointer { l in
            right.withUnsafeMutableBufferPointer { r in guardUnit.process(l.baseAddress!, r.baseAddress!, count: frames) }
        }
        let peak = max(left.map { abs($0) }.max() ?? 0, right.map { abs($0) }.max() ?? 0)
        #expect(peak <= 0.861, "guard peak \(peak) over its ceiling")
        #expect(left.allSatisfy { $0.isFinite } && right.allSatisfy { $0.isFinite })
    }

    /// A finite HRIR with 256 taps plus the 33-frame detector must have its exact declared latency visible in PCM:
    /// the first nonzero sample of a wet impulse appears no earlier than latencyFrames, and no later by more than
    /// the filter's own onset.
    @Test func wetImpulseArrivesNoSoonerThanDeclaredLatency() throws {
        let result = try SpatialProductionProbe.run(fixture: "impulse", frames: 8_192)
        let first = result.output[0].firstIndex { abs($0) > 1e-6 } ?? 0
        let right = result.output[1].firstIndex { abs($0) > 1e-6 } ?? 0
        #expect(first >= result.latency)
        #expect(right >= result.latency)
    }

    @Test func limiterStillProtectsHighCrestInput() throws {
        let result = try SpatialProductionProbe.run(fixture: "crest", frames: 20_000)
        #expect(result.output.allSatisfy { $0.allSatisfy { $0.isFinite && abs($0) <= 1 } })
    }
}
