import Foundation

/// Offline preparation only. A 65-point Blackman-windowed sinc, with an anti-alias cutoff for downsampling.
/// Both ears use the same time origin and gain; no independent ear normalization or peak alignment.
/// This resamples an impulse response, not the music stream: there is no runtime resampler/FIFO latency.
enum HRIRResampler {
    static func convert(_ pairs: [HRIRPair], to rate: Double) -> [HRIRPair] {
        guard rate != 48_000 else { return pairs }
        let ratio = rate / 48_000
        let cutoff = min(1, ratio) * 0.94
        let radius = 32
        func convert(_ input: [Float]) -> [Float] {
            let count = Int(ceil(Double(input.count + 2 * radius) * ratio))
            return (0..<count).map { index in
                let position = Double(index) / ratio - Double(radius)
                let centre = Int(floor(position))
                var sum = 0.0
                for k in (centre - radius)...(centre + radius) where k >= 0 && k < input.count {
                    let distance = position - Double(k)
                    guard abs(distance) <= Double(radius) else { continue }
                    let phase = Double.pi * distance * cutoff
                    let sinc = abs(phase) < 1e-12 ? 1 : sin(phase) / phase
                    let window = 0.42 + 0.5 * cos(Double.pi * distance / Double(radius))
                        + 0.08 * cos(2 * Double.pi * distance / Double(radius))
                    sum += Double(input[k]) * cutoff * sinc * window / ratio
                }
                return Float(sum)
            }
        }
        return pairs.map { HRIRPair(left: convert($0.left), right: convert($0.right)) }
    }
}
