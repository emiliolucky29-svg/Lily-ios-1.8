import Foundation

/// R5: an original, generic two-front-speaker HRIR model, not an Apple response or a measured personal HRTF.
/// All coefficients and history are owned by one render thread. Preparation/destruction happen outside render.
public final class FixedSpatialKernel {
    public static let presetID = "lily-generic-fixed-v1"
    public let sampleRate: Double
    public let taps: Int
    public let interauralDelayFrames: Double
    /// No batching or common transport delay. Directional ear delays are part of the transfer function.
    public let latencyFrames = 0
    public private(set) var mix: Float = 0
    public private(set) var wetFrames: UInt64 = 0
    public private(set) var dryFrames: UInt64 = 0
    public private(set) var rejectedSamples: UInt64 = 0
    public private(set) var peak: Float = 0

    private let near: UnsafeMutablePointer<Float>
    private let far: UnsafeMutablePointer<Float>
    private let leftHistory: UnsafeMutablePointer<Float>
    private let rightHistory: UnsafeMutablePointer<Float>
    private var cursor = 0
    private var currentBalance: Float = 0
    private let ramp: Float
    public let gain: Float

    public init(sampleRate: Double) {
        self.sampleRate = sampleRate.isFinite && sampleRate >= 8_000 && sampleRate <= 192_000 ? sampleRate : 48_000
        // The acoustic model is scaled in seconds, not resampled from somebody else's impulse response.
        let angle = Double.pi / 6
        let radius = 0.0875
        let soundSpeed = 343.0
        interauralDelayFrames = radius / soundSpeed * (angle + sin(angle)) * self.sampleRate
        taps = max(64, Int(ceil(self.sampleRate * 0.003)))
        near = .allocate(capacity: taps)
        far = .allocate(capacity: taps)
        leftHistory = .allocate(capacity: taps)
        rightHistory = .allocate(capacity: taps)
        near.initialize(repeating: 0, count: taps)
        far.initialize(repeating: 0, count: taps)
        leftHistory.initialize(repeating: 0, count: taps)
        rightHistory.initialize(repeating: 0, count: taps)
        ramp = 1 / Float(self.sampleRate * 0.1)

        // First-order diffraction approximation: unity at DC, frequency-dependent near/far level difference.
        // H(z) = high + (1-high) * (1-p)/(1-p z^-1). No room reverb, LFE or Haas widening.
        let pole = exp(-soundSpeed / radius / self.sampleRate)
        let nearHigh = 1.15
        let farHigh = 0.35
        let delay = Int(interauralDelayFrames)
        let fraction = interauralDelayFrames - Double(delay)
        for n in 0..<taps {
            let low = (1 - pole) * pow(pole, Double(n))
            near[n] = Float((n == 0 ? nearHigh : 0) + (1 - nearHigh) * low)
            let value = Float((n == 0 ? farHigh : 0) + (1 - farHigh) * low)
            if n + delay < taps { far[n + delay] += value * Float(1 - fraction) }
            if n + delay + 1 < taps { far[n + delay + 1] += value * Float(fraction) }
        }
        // One common, fixed bound for both ears preserves ILD and leaves at least 1 dB sample headroom
        // for full-scale bounded input. It is not LUFS matching and not a true-peak limiter claim.
        var bound: Float = 0
        for n in 0..<taps { bound += abs(near[n]) + abs(far[n]) }
        gain = pow(10, -1.0 / 20) / max(bound, 1)
        for n in 0..<taps { near[n] *= gain; far[n] *= gain }
    }

    deinit {
        near.deallocate()
        far.deallocate()
        leftHistory.deallocate()
        rightHistory.deallocate()
    }

    /// Control thread/offline only: immutable filters for reproducible measurements, order LL, LR, RL, RR.
    public func impulseResponses() -> [[Float]] {
        let n = Array(UnsafeBufferPointer(start: near, count: taps))
        let f = Array(UnsafeBufferPointer(start: far, count: taps))
        return [n, f, f, n]
    }

    /// Seek/stop discards old samples. Call only on the owning render thread or while rendering is stopped.
    public func reset() {
        for n in 0..<taps { leftHistory[n] = 0; rightHistory[n] = 0 }
        cursor = 0
    }

    /// The caller passes the post-EQ raw signal and an already rendered legacy branch. Zero-added-latency
    /// causal convolution shares the dry time origin: no block delay is concealed in the 100 ms linear crossfade.
    /// Existing preferences are never rewritten. Balance is applied to the binaural ears, not virtual speakers.
    public func process(rawLeft: UnsafeBufferPointer<Float>, rawRight: UnsafeBufferPointer<Float>,
                        left: UnsafeMutableBufferPointer<Float>, right: UnsafeMutableBufferPointer<Float>,
                        enabled: Bool, balance: Float) {
        let count = min(rawLeft.count, rawRight.count, left.count, right.count)
        let pan = balance.isFinite ? min(max(balance, -1), 1) : 0
        for frame in 0..<count {
            let originalL = rawLeft[frame]
            let originalR = rawRight[frame]
            let l = originalL.isFinite ? originalL : 0
            let r = originalR.isFinite ? originalR : 0
            if !originalL.isFinite || !originalR.isFinite { rejectedSamples &+= 1 }
            leftHistory[cursor] = l
            rightHistory[cursor] = r
            currentBalance += min(max(pan - currentBalance, -2 * ramp), 2 * ramp)
            mix = enabled ? min(1, mix + ramp) : max(0, mix - ramp)
            if enabled {
                if !left[frame].isFinite { left[frame] = 0 }
                if !right[frame].isFinite { right[frame] = 0 }
            }
            if mix > 0 {
                var outL: Float = 0
                var outR: Float = 0
                var position = cursor
                for tap in 0..<taps {
                    let a = leftHistory[position]
                    let b = rightHistory[position]
                    outL += near[tap] * a + far[tap] * b
                    outR += far[tap] * a + near[tap] * b
                    position = position == 0 ? taps - 1 : position - 1
                }
                outL *= 1 - max(currentBalance, 0)
                outR *= 1 + min(currentBalance, 0)
                left[frame] += mix * (outL - left[frame])
                right[frame] += mix * (outR - right[frame])
                wetFrames &+= 1
            } else {
                // No multiply/copy on the old branch: off is bit-for-bit unchanged.
                dryFrames &+= 1
            }
            peak = max(peak, abs(left[frame]), abs(right[frame]))
            cursor = cursor + 1 == taps ? 0 : cursor + 1
        }
    }
}
