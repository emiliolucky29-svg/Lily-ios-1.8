import Foundation

/// One post-EQ scene for the entire musical mix. Lifetime belongs to AU resource allocation, not settings changes.
/// A constant dry delay is intentional: changing latency on a live toggle would drop/repeat music or change pitch.
/// OFF is the original Stereo + Limiter signal delayed, not a bypass through another spatializer.
final class SpatialProductionStage {
    static let presetID = "lily-r6-sadie-d1-v2"
    let renderer: SpatialSceneRenderer
    let latencyFrames: Int
    let capacity: Int
    let rate: Double
    private let guardUnit: SpatialPeakGuard
    private let dry: UnsafeMutablePointer<Float>
    private let wet: UnsafeMutablePointer<Float>
    private var cursor = 0
    private var primed = 0
    private var balance: Float = 0
    private(set) var mix: Float = 0
    private(set) var wetFrames: UInt64 = 0
    private(set) var dryFrames: UInt64 = 0
    private(set) var peak: Float = 0
    private(set) var peakDetection: Float = 0
    /// Fixed profile trim, never a per-block normalizer. Objective fixtures determine the release value.
    static let trim: Float = 1

    init?(rate: Double, maximumFrames: Int) {
        guard let scene = SpatialSceneRenderer(mode: .upmixScene, sampleRate: rate, maximumFrames: maximumFrames) else { return nil }
        renderer = scene
        guardUnit = SpatialPeakGuard(rate: rate)
        latencyFrames = scene.alignmentFrames + guardUnit.latencyFrames
        capacity = maximumFrames
        self.rate = rate
        dry = .allocate(capacity: max(1, latencyFrames) * 2)
        dry.initialize(repeating: 0, count: max(1, latencyFrames) * 2)
        wet = .allocate(capacity: capacity * 2)
        wet.initialize(repeating: 0, count: capacity * 2)
    }

    deinit { dry.deallocate(); wet.deallocate() }

    func reset() {
        renderer.reset()
        guardUnit.reset()
        dry.update(repeating: 0, count: max(1, latencyFrames) * 2)
        wet.update(repeating: 0, count: capacity * 2)
        cursor = 0
        primed = 0
        mix = 0
    }

    /// Raw input is post-EQ; dryLeft/dryRight already passed through the original Stereo processor.
    /// Both pointers may alias their corresponding raw input only if the caller has preserved that raw input.
    func process(rawLeft: UnsafePointer<Float>, rawRight: UnsafePointer<Float>,
                 dryLeft: UnsafeMutablePointer<Float>, dryRight: UnsafeMutablePointer<Float>, count: Int,
                 enabled: Bool, targetBalance: Float) {
        renderer.process(left: rawLeft, right: rawRight, count: count, outLeft: wet, outRight: wet + capacity)
        // True-peak protection belongs to the wet branch only; the dry branch keeps the legacy limiter.
        // Its lookahead is part of `latencyFrames`, so both branches stay time-aligned.
        guardUnit.process(wet, wet + capacity, count: count)
        peakDetection = guardUnit.detectedPeak
        let step = Float(1 / (0.1 * rate))
        let balanceStep = Float(1 / (0.05 * rate))
        for frame in 0..<count {
            let delayedL = dry[cursor]
            let delayedR = dry[latencyFrames + cursor]
            dry[cursor] = dryLeft[frame]
            dry[latencyFrames + cursor] = dryRight[frame]
            cursor += 1
            if cursor == latencyFrames { cursor = 0 }
            primed = min(primed + 1, latencyFrames + renderer.filterLength)
            let target: Float = enabled && primed >= latencyFrames + renderer.filterLength ? 1 : 0
            mix += min(max(target - mix, -step), step)
            balance += min(max(targetBalance - balance, -balanceStep), balanceStep)
            let l = wet[frame] * Self.trim * (balance > 0 ? 1 - balance : 1)
            let r = wet[capacity + frame] * Self.trim * (balance < 0 ? 1 + balance : 1)
            // Linear, bounded blend: equal-power adds 3 dB for correlated branches.
            dryLeft[frame] = mix == 0 ? delayedL : (1 - mix) * delayedL + mix * l
            dryRight[frame] = mix == 0 ? delayedR : (1 - mix) * delayedR + mix * r
            if mix > 0 { wetFrames &+= 1 } else { dryFrames &+= 1 }
            peak = max(peak, abs(dryLeft[frame]), abs(dryRight[frame]))
        }
    }
}
