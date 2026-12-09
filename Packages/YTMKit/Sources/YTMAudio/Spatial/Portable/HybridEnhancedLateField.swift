import Foundation

/// Hybrid Externalization Enhanced, path A: the late field of the measured set, redistributed.
///
/// Each source s of Hybrid Externalization's four buses (FL, FR, SL, SR) splits into an early and a late part with a
/// raised-cosine window w that is 0 before the transition and 1 after it: late = h * w and early = h - late, so
/// early + late reconstructs h exactly. The early part is never touched.
///
/// The late destination is lateral, from the measured data only: a front source takes a share of its same-side lateral
/// partner's tail (FL with SL, FR with SR), and a lateral source keeps its own tail. A full reciprocal swap is not used: a
/// binaural response does not carry the direction of each reflection, and exchanging both ways with two similar tails can
/// cancel rather than widen.
///
/// Energy. Equal energy of two tails does not make their blend energy preserving: for u, v of equal energy and blend
/// factor x the energy is (1 - x)^2 Eu + x^2 Ev + 2 x (1 - x) Re<u,v>. With uncorrelated tails at x = 0.25 that is
/// 0.625 Eu, -2.0 dB, so the late field would shrink exactly where the envelopment should come from. The blended tail
/// is therefore scaled back to the energy of the tail it replaces, and the delta is built for the nominal weight r0 and
/// divided by it, so applying r = r0 is exactly energy preserving. The scale is bounded and each delta tap is bounded, so
/// a nearly cancelled blend cannot request an unbounded boost. The residual error at other weights is left to the stage
/// budget.
enum HybridEnhancedLateField {
    static let sourceCount = 4

    struct Prepared {
        /// Per source, FL, FR, SL, SR: `[left taps, right taps]` of the delta applied at weight 1, zero if invalid.
        let corrections: [[Float]]
        /// Energy share, 0 to 1, of the sources whose tail is usable: A's capacity, weighted by energy, not by count.
        let capacity: Float
        /// Whether each source had a finite response with a usable late tail.
        let valid: [Bool]
    }

    /// `sources` holds FL, FR, SL and SR, each `[left taps, right taps]` at the render rate, in the renderer's order.
    static func prepare(sources: [[Float]], taps: Int, rate: Double,
                        settings: HybridEnhancedConfiguration) -> Prepared {
        let width = 2 * taps
        let transition = max(1, Double(settings.lateTransitionSeconds) * rate)
        let start = max(0, Double(settings.lateStartSeconds) * rate)
        let front = min(max(settings.frontTailExchange, 0), 0.5)
        let lateral = min(max(settings.lateralTailExchange, 0), 0.5)
        let nominal = min(max(settings.lateNominal, 0.05), 0.5)

        var tails = [[Float]](repeating: [Float](repeating: 0, count: width), count: sourceCount)
        var energies = [Double](repeating: 0, count: sourceCount)
        var valid = [Bool](repeating: false, count: sourceCount)
        for source in 0..<min(sources.count, sourceCount) where sources[source].count >= width {
            let kernel = Array(sources[source].prefix(width))
            guard kernel.allSatisfy({ $0.isFinite }), let onset = onsetIndex(kernel, taps: taps, rate: rate)
            else { continue }
            let window = lateWindow(onset: onset, taps: taps, start: start, transition: transition)
            for index in 0..<taps {
                tails[source][index] = kernel[index] * window[index]
                tails[source][taps + index] = kernel[taps + index] * window[index]
            }
            energies[source] = energy(tails[source])
            valid[source] = energies[source] > 1e-20
        }

        var total: Double = 0
        var usable: Double = 0
        for source in 0..<sourceCount {
            total += energies[source]
            if valid[source] { usable += energies[source] }
        }
        let capacity = total > 1e-20 ? Float(usable / total) : 0

        var corrections = [[Float]](repeating: [Float](repeating: 0, count: width), count: sourceCount)
        for source in 0..<sourceCount where valid[source] {
            let exchange = source < 2 ? front : lateral
            let partner = (source + 2) % sourceCount
            var blended = [Float](repeating: 0, count: width)
            var limit: Float = 0
            for index in 0..<width {
                let own = tails[source][index]
                let other = valid[partner] ? tails[partner][index] : 0
                blended[index] = (1 - exchange) * own + exchange * other
                limit = max(limit, abs(own))
            }
            guard limit > 0 else { continue }
            // Per band, the derived tail takes the energy of the tail it replaces, then one bounded broadband scale.
            let matched = HybridEnhancedTailMatcher.match(
                old: tails[source], candidate: blended, taps: taps, rate: rate,
                bandLimitDb: settings.bandGainLimitDb, broadbandLimitDb: settings.broadbandGainLimitDb
            )
            // Built for the nominal weight and divided by it, so applying r = r0 gives the matched tail.
            let bound = 4 * limit / nominal
            for index in 0..<width {
                let delta = (matched[index] - tails[source][index]) / nominal
                corrections[source][index] = min(max(delta, -bound), bound)
            }
        }
        return Prepared(corrections: corrections, capacity: capacity, valid: valid)
    }

    /// The direct arrival: the first sample where a 1 ms running mean of the ear energy reaches a tenth of its peak.
    static func onsetIndex(_ kernel: [Float], taps: Int, rate: Double) -> Int? {
        var energies = [Double](repeating: 0, count: taps)
        for index in 0..<taps {
            let left = Double(kernel[index])
            let right = Double(kernel[taps + index])
            energies[index] = left * left + right * right
        }
        let span = max(1, Int((rate * 0.001).rounded()))
        var means = [Double](repeating: 0, count: taps)
        var sum: Double = 0
        for index in 0..<taps {
            sum += energies[index]
            if index >= span { sum -= energies[index - span] }
            means[index] = sum / Double(min(index + 1, span))
        }
        guard let peak = means.max(), peak > 1e-20 else { return nil }
        return means.firstIndex { $0 >= 0.1 * peak }
    }

    /// The late window: 0 up to the start of the transition, a raised cosine across it, and 1 after it. The early window
    /// is `1 - window`, so the two always add to one.
    static func lateWindow(onset: Int, taps: Int, start: Double, transition: Double) -> [Float] {
        let beginning = Double(onset) + start - 0.5 * transition
        var window = [Float](repeating: 0, count: taps)
        for index in 0..<taps {
            let x = min(max((Double(index) - beginning) / transition, 0), 1)
            window[index] = Float(0.5 * (1 - cos(Double.pi * x)))
        }
        return window
    }

    static func energy(_ values: [Float]) -> Double {
        var sum: Double = 0
        for value in values {
            sum += Double(value) * Double(value)
        }
        return sum
    }
}
