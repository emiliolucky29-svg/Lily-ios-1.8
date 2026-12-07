import Accelerate
import Foundation

/// One virtual loudspeaker's pair of head-related impulse responses, one per ear, at the same sample rate.
struct HRIRPair: Equatable {
    var left: [Float]
    var right: [Float]
}

/// Direct-form FIR binaural renderer. Each planar source is convolved with its two ear filters and the results are summed
/// per ear: y_ear[n] = sum over sources s and taps k of h_s,ear[k] * x_s[n - k]. The filters are prepared on the control
/// thread, with the set's common leading silence removed (the same delay on every filter, so every interaural time
/// difference is kept). `process` allocates nothing; the history is one preallocated buffer per source.
final class BinauralFIRRenderer {
    let sourceCount: Int
    /// Samples removed from the front of every filter: the common delay of the set. Reported as latency.
    let leadSamples: Int
    /// Taps per filter after the lead is removed.
    let filterLength: Int
    /// Non-finite input samples replaced by silence, counted.
    private(set) var rejectedSamples: UInt64 = 0

    private let leftFilters: UnsafeMutablePointer<Float>
    private let rightFilters: UnsafeMutablePointer<Float>
    private let history: UnsafeMutablePointer<Float>
    private var head = 0

    init(pairs: [HRIRPair]) {
        sourceCount = pairs.count
        let longest = pairs.map { max($0.left.count, $0.right.count) }.max() ?? 0
        let peak = pairs.flatMap { $0.left + $0.right }.map { abs($0) }.max() ?? 0
        let threshold = peak * 1e-3
        var lead = Int.max
        for pair in pairs {
            for response in [pair.left, pair.right] {
                if let first = response.firstIndex(where: { abs($0) > threshold }) {
                    lead = min(lead, first)
                }
            }
        }
        if lead == Int.max { lead = 0 }
        leadSamples = min(lead, max(longest - 1, 0))
        let length = max(longest - leadSamples, 1)
        filterLength = length

        let filterCount = max(sourceCount, 1) * length
        leftFilters = .allocate(capacity: filterCount)
        leftFilters.initialize(repeating: 0, count: filterCount)
        rightFilters = .allocate(capacity: filterCount)
        rightFilters.initialize(repeating: 0, count: filterCount)
        let historyCount = max(sourceCount, 1) * 2 * length
        history = .allocate(capacity: historyCount)
        history.initialize(repeating: 0, count: historyCount)
        for (source, pair) in pairs.enumerated() {
            for k in 0..<length {
                let index = k + leadSamples
                leftFilters[source * length + k] = index < pair.left.count ? pair.left[index] : 0
                rightFilters[source * length + k] = index < pair.right.count ? pair.right[index] : 0
            }
        }
    }

    deinit {
        leftFilters.deallocate()
        rightFilters.deallocate()
        history.deallocate()
    }

    /// Forgets the history, as a seek does. The filters stay.
    func reset() {
        history.update(repeating: 0, count: max(sourceCount, 1) * 2 * filterLength)
        head = 0
    }

    /// The prepared filter for a source and ear, for tests and diagnostics. Not for the render path.
    func filter(source: Int, leftEar: Bool) -> [Float] {
        let base = leftEar ? leftFilters : rightFilters
        return Array(UnsafeBufferPointer(start: base + source * filterLength, count: filterLength))
    }

    /// `sources` holds `sourceCount` planes of `count` samples each (source s, frame i at sources[s * count + i]).
    /// Output is written to `left` and `right`, `count` samples each.
    func process(sources: UnsafePointer<Float>, count: Int, left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>) {
        let taps = filterLength
        for frame in 0..<count {
            head = head + 1 == taps ? 0 : head + 1
            var outputLeft: Float = 0
            var outputRight: Float = 0
            for source in 0..<sourceCount {
                var sample = sources[source * count + frame]
                if !sample.isFinite {
                    sample = 0
                    rejectedSamples &+= 1
                }
                let line = history + source * 2 * taps
                line[head] = sample
                line[head + taps] = sample
                let leftFilter = leftFilters + source * taps
                let rightFilter = rightFilters + source * taps
                let newest = head + taps
                var sumL: Float = 0
                var sumR: Float = 0
                vDSP_dotpr(line + newest, -1, leftFilter, 1, &sumL, vDSP_Length(taps))
                vDSP_dotpr(line + newest, -1, rightFilter, 1, &sumR, vDSP_Length(taps))
                outputLeft += sumL
                outputRight += sumR
            }
            left[frame] = outputLeft
            right[frame] = outputRight
        }
    }
}
