import Foundation

/// Stereo-linked 4x intersample detector, fixed 3 ms lookahead, 1 ms bounded attack and 100 ms release.
/// The 33-tap/phase Blackman-sinc detector has 16 frames of delay, inside the lookahead budget.
/// A 0.3 dB reconstruction margin below the -1 dBTP target is intentional; offline oversampling verifies fixtures.
/// Only the wet branch uses this gain. The dry branch is delayed equally and retains the legacy limiter.
final class SpatialPeakGuard {
    let latencyFrames: Int
    private let length: Int
    private let ring: UnsafeMutablePointer<Float>
    private let coefficients: UnsafeMutablePointer<Float>
    private let history: UnsafeMutablePointer<Float>
    private var cursor = 0
    private var head = 0
    private var hold = 0
    private var target: Float = 1
    private let attack: Float
    private let release: Float
    private(set) var gain: Float = 1
    private(set) var detectedPeak: Float = 0

    init(rate: Double) {
        latencyFrames = max(64, Int((rate * 0.003).rounded()))
        length = latencyFrames + 1
        ring = .allocate(capacity: length * 2)
        ring.initialize(repeating: 0, count: length * 2)
        history = .allocate(capacity: 66)
        history.initialize(repeating: 0, count: 66)
        coefficients = .allocate(capacity: 4 * 33)
        for phase in 0..<4 {
            var sum = 0.0
            for k in 0..<33 {
                let x = Double(k - 16) + Double(phase) / 4
                let sinc = abs(x) < 1e-12 ? 1 : sin(Double.pi * x) / (Double.pi * x)
                let window = 0.42 + 0.5 * cos(Double.pi * x / 17) + 0.08 * cos(2 * Double.pi * x / 17)
                coefficients[phase * 33 + k] = Float(sinc * window)
                sum += sinc * window
            }
            for k in 0..<33 { coefficients[phase * 33 + k] /= Float(sum) }
        }
        attack = Float(1 / (rate * 0.001))
        release = Float(1 - exp(-1 / (rate * 0.1)))
    }

    deinit { ring.deallocate(); history.deallocate(); coefficients.deallocate() }

    func reset() {
        ring.update(repeating: 0, count: length * 2)
        history.update(repeating: 0, count: 66)
        cursor = 0; head = 0; hold = 0; target = 1; gain = 1
    }

    func process(_ left: UnsafeMutablePointer<Float>, _ right: UnsafeMutablePointer<Float>, count: Int) {
        let ceiling: Float = 0.86099375 // -1.3 dBFS detector ceiling; -1 dBTP target has 0.3 dB margin
        for i in 0..<count {
            let l = left[i].isFinite ? left[i] : 0
            let r = right[i].isFinite ? right[i] : 0
            history[head] = l; history[33 + head] = r
            var peak = max(abs(l), abs(r))
            for phase in 0..<4 {
                var a: Float = 0, b: Float = 0
                for k in 0..<33 {
                    let index = (head + 33 - k) % 33
                    let c = coefficients[phase * 33 + k]
                    a += c * history[index]; b += c * history[33 + index]
                }
                peak = max(peak, abs(a), abs(b))
            }
            detectedPeak = max(detectedPeak, peak)
            let required = peak > ceiling ? ceiling / peak : 1
            if required < target { target = required; hold = latencyFrames + 33 }
            if required <= target { hold = latencyFrames + 33 }
            if hold > 0 { hold -= 1 } else { target += (1 - target) * release }
            gain = gain > target ? max(target, gain - attack) : target
            ring[cursor] = l; ring[length + cursor] = r
            cursor = (cursor + 1) % length
            // Read the sample written `length - 1` frames ago, so the gain has already acted on it.
            left[i] = ring[cursor] * gain
            right[i] = ring[length + cursor] * gain
            head = (head + 1) % 33
        }
    }
}
