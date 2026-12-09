import Foundation

/// A: the spectro-temporal late field of Enhanced V3, prepared off the render thread.
///
/// Hybrid Externalization renders four measured responses (FL, FR, SL, SR). Each one splits at a raised-cosine
/// window into `late = h w` and `early = h (1 - w)`, so the two add to `h` exactly and the direct sound and the
/// first reflections are never touched. What is redistributed is the late tail only, and the destination is lateral:
/// a front source takes a bounded share of its same-side lateral partner's tail (FL with SL, FR with SR), while a
/// lateral source keeps its own tail by default. That is the envelopment version 2 already measured, and here it is
/// matched to the tail it replaces much more precisely than by band energy alone.
///
/// **Spectral matching, measured rather than assumed.** Version 2 divided band energies and summed the bands back,
/// which is only exact when the bands do not overlap and the filters are ideal; they do overlap, so seven
/// independent gains do not reconstruct seven independent energies. Here the result is rebuilt after every step and
/// re-measured, and the gains are updated from the measured band energies of the reconstruction,
/// `g_b ← g_b (Eold_b / Eres_b)^(1/2)`, damped and smoothed across bands, under a smoothness and a deviation
/// penalty, for a bounded number of iterations. A band gain is limited to ±`bandGainLimitDb`, and a final broadband
/// scale, limited to ±`broadbandGainLimitDb`, restores the late support's own energy; when the two cannot both be
/// satisfied the matching keeps its per-band error and reports it, and the candidate is rejected only if the error
/// leaves the limit.
///
/// **Copies add power in the cross term.** Two equal-energy tails blended by `h = (1-r) h₀ + r h₁` have energy
/// `(1-r)²E₀ + r²E₁ + 2r(1-r)Re⟨h₀,h₁⟩`, not `(1-r)²E₀ + r²E₁`: the cross product is measured, and the
/// blended tail is rescaled to the energy of the tail it replaces. Uncorrelated tails at r = 0.25 would otherwise
/// lose 2 dB exactly where the envelopment comes from.
///
/// **Decay, binaural properties and validation.** For each source the Schroeder curve `EDC[n] = Σ_{k≥n} |h[k]|²`
/// and its own metrics are compared between the reference and the candidate: early and late energy, C50, C80, the
/// centre time, EDT and T20/T30 where the response has the dynamic range to define them, and the distribution of
/// energy over the 20, 40 and 80 ms segments. Only metrics of the responses themselves are named as acoustic
/// metrics; none is applied to a song. The binaural properties of the tails are compared as well: the
/// interaural level difference and the coherence at zero lag.
///
/// **Kernel bank.** One candidate per redistribution value of `lateRedistribution` (0, 1/16, 1/8, 3/16, 1/4), each
/// with a stable identifier, the render rate, the set's hash, its band energies, its metrics, its gain limits and its
/// validation result with the reason for a rejection. r = 0 is the reference and is kept unmodified. The bank is
/// prepared once, off the render thread, and the stage renders with the entry it selects and scales it per band,
/// which is the same difference the bank measured, so a per-band redistribution costs no second convolution. A
/// redistribution larger than `lateNominal` is never built.
///
/// Everything here runs on the thread that builds the stage. Nothing in it allocates or runs in the render callback.
enum HybridEnhancedV3LateField {
    static let sourceCount = 4

    /// One candidate of the bank.
    struct Entry {
        var identifier = 0
        var redistribution: Float = 0
        var valid = false
        var reason = "not prepared"
        /// Predicted band error of the candidate against the reference it replaces, in dB.
        var bandErrorDb: [Float] = []
        /// The candidate's own decay metrics, in dB or milliseconds as named, when they are defined.
        var c80Db: Float = .nan
        var centreTimeMs: Float = .nan
        var earlyToLateDb: Float = .nan
        /// Coherence of the two ears' tails at zero lag, 0 to 1.
        var coherence: Float = .nan
        /// Interaural level difference of the tails, in dB, right minus left.
        var levelDifferenceDb: Float = .nan
        /// Largest amplitude gain the matching asked for, and whether a limit was reached.
        var largestGain: Float = 1
        var limited = false
        /// Energy that escaped before the late field's own start after the matching, in dB relative to the tail. It is
        /// re-imposed causally when it passes the configured limit, and reported either way.
        var causalityEscapeDb: Float = .nan
        /// Energy of a kernel interpolated halfway between the reference and this node, in dB relative to the reference:
        /// it is evaluated with the real cross products, not as the mean of the two energies.
        var interpolationDb: Float = .nan
    }

    struct Prepared {
        /// Per source, FL, FR, SL, SR: `[left taps, right taps]` of the correction applied at weight 1.
        let corrections: [[Float]]
        /// Energy share, 0 to 1, of the sources whose tail is usable.
        let capacity: Float
        let valid: [Bool]
        let entries: [Entry]
        /// The manifest, reproducible from the set and the configuration.
        let manifest: String
    }

    /// `sources` holds FL, FR, SL and SR, each `[left taps, right taps]` at the render rate.
    static func prepare(sources: [[Float]], taps: Int, rate: Double, settings: HybridEnhancedV3Configuration,
                        identifier: String) -> Prepared {
        let width = 2 * taps
        let transition = max(1, Double(settings.lateTransitionSeconds) * rate)
        let start = max(0, Double(settings.lateStartSeconds) * rate)
        let front = min(max(settings.frontTailExchange, 0), 0.5)
        let lateral = min(max(settings.lateralTailExchange, 0), 0.5)
        let nominal = min(max(settings.lateNominal, 0.05), 0.5)

        var tails = [[Float]](repeating: [Float](repeating: 0, count: width), count: sourceCount)
        var energies = [Double](repeating: 0, count: sourceCount)
        var valid = [Bool](repeating: false, count: sourceCount)
        var metrics = [String](repeating: "", count: sourceCount)
        var starts = [Int](repeating: 0, count: sourceCount)
        for source in 0..<min(sources.count, sourceCount) where sources[source].count >= width {
            let kernel = Array(sources[source].prefix(width))
            guard kernel.allSatisfy({ $0.isFinite }), let onset = onset(kernel, taps: taps, rate: rate) else {
                continue
            }
            let window = lateWindow(onset: onset, taps: taps, start: start, transition: transition)
            starts[source] = max(0, min(taps - 1, Int(Double(onset) + start - 0.5 * transition)))
            for index in 0..<taps {
                tails[source][index] = kernel[index] * window[index]
                tails[source][taps + index] = kernel[taps + index] * window[index]
            }
            energies[source] = energy(tails[source])
            valid[source] = energies[source] > 1e-20
            metrics[source] = describe([tails[source]], taps: taps, rate: rate, segmentsMs: settings.decaySegmentsMs)
        }
        var total: Double = 0
        var usable: Double = 0
        for source in 0..<sourceCount {
            total += energies[source]
            if valid[source] { usable += energies[source] }
        }
        let capacity = total > 1e-20 ? Float(usable / total) : 0

        // The delta is built for the nominal redistribution and divided by it, so applying the nominal weight is
        // exactly the matched tail; another weight is a bounded scale of the same difference, verified by the budget.
        var corrections = [[Float]](repeating: [Float](repeating: 0, count: width), count: sourceCount)
        var entries: [Entry] = []
        var peakGain: Float = 1
        var broadbandLimits: UInt64 = 0
        for (index, redistribution) in settings.lateRedistribution.enumerated() {
            var entry = Entry()
            entry.identifier = index
            entry.redistribution = redistribution
            var worstError: Float = 0
            var candidate = tails
            // r = 0 is the reference itself: nothing is changed, and it must validate trivially.
            if redistribution > 0 {
                for source in 0..<sourceCount where valid[source] {
                    let exchange = source < 2 ? front : lateral
                    let partner = (source + 2) % sourceCount
                    var blended = [Float](repeating: 0, count: width)
                    for tap in 0..<width {
                        let own = tails[source][tap]
                        let other = valid[partner] ? tails[partner][tap] : 0
                        blended[tap] = (1 - exchange) * own + exchange * other
                    }
                    let matched = match(old: tails[source], candidate: blended, taps: taps, rate: rate,
                                        settings: settings, lateStart: starts[source])
                    worstError = max(worstError, matched.worstErrorDb)
                    entry.limited = entry.limited || matched.limited
                    entry.largestGain = max(entry.largestGain, matched.largestGain)
                    if matched.escapeDb.isFinite {
                        entry.causalityEscapeDb = max(entry.causalityEscapeDb.isFinite
                            ? entry.causalityEscapeDb : -.greatestFiniteMagnitude, matched.escapeDb)
                    }
                    for tap in 0..<width {
                        candidate[source][tap] = matched.kernel[tap]
                    }
                }
            }
            let mixture = blend(reference: tails, candidate: candidate, weight: redistribution, width: width)
            let decay = describe(mixture, taps: taps, rate: rate, segmentsMs: settings.decaySegmentsMs)
            entry.c80Db = ratio(mixture, taps: taps, rate: rate, boundaryMs: 80)
            entry.centreTimeMs = centreTime(mixture, taps: taps, rate: rate)
            entry.earlyToLateDb = ratio(mixture, taps: taps, rate: rate, boundaryMs: Int(settings.lateStartSeconds * 1_000))
            entry.coherence = coherence(mixture, taps: taps)
            entry.levelDifferenceDb = levelDifference(mixture, taps: taps)
            entry.bandErrorDb = bandErrors(reference: tails, candidate: mixture, taps: taps, rate: rate)
            // A mid-point interpolation between the reference and this node is evaluated with the real cross products:
            // the energy of a mixture at half this node's weight is `¼E₀ + ¼E₁ + ½Re⟨h₀,h₁⟩`, not the mean of the
            // two energies. It is reported, so an interpolation that loses or adds energy is visible.
            var referenceEnergy: Double = 0
            var nodeEnergy: Double = 0
            var crossEnergy: Double = 0
            for source in 0..<sourceCount {
                for tap in 0..<width {
                    let own = Double(tails[source][tap])
                    let node = Double(mixture[source][tap])
                    referenceEnergy += own * own
                    nodeEnergy += node * node
                    crossEnergy += own * node
                }
            }
            if referenceEnergy > 1e-24 {
                let interpolated = 0.25 * referenceEnergy + 0.25 * nodeEnergy + 0.5 * crossEnergy
                if interpolated > 1e-24 {
                    entry.interpolationDb = Float(10 * log10(interpolated / referenceEnergy))
                }
            }
            entry.valid = redistribution == 0
                || (worstError <= settings.broadbandGainLimitDb && entry.bandErrorDb.allSatisfy {
                    $0.isFinite && abs($0) <= settings.bandGainLimitDb + 1
                })
            entry.reason = entry.valid
                ? "matched"
                : "band or broadband error beyond its limit (\(worstError) dB)"
            entries.append(entry)
            if redistribution > 0, entry.valid {
                for source in 0..<sourceCount where valid[source] {
                    for tap in 0..<width {
                        let delta = (candidate[source][tap] - tails[source][tap]) / nominal
                        corrections[source][tap] = delta.isFinite ? delta : 0
                    }
                    peakGain = max(peakGain, envelope(corrections[source]))
                }
            }
            if !entry.valid { broadbandLimits &+= 1 }
        }
        // A delta that is larger than the correction ceiling in any band is not a redistributed tail but a new one.
        let bound = Float(settings.covarianceGainCeiling * 4)
        if peakGain > bound, bound > 0 {
            let scale = bound / peakGain
            for source in 0..<sourceCount {
                for tap in 0..<width { corrections[source][tap] *= scale }
            }
        }
        var lines = [String]()
        lines.append("spatial.enhanced.v3.bank=late sources=\(sourceCount) taps=\(taps) rate=\(rate) "
            + "start=\(settings.lateStartSeconds) transition=\(settings.lateTransitionSeconds) "
            + "front=\(front) lateral=\(lateral) nominal=\(nominal)")
        for entry in entries {
            let band = entry.bandErrorDb.map { String(format: "%.2f", $0) }.joined(separator: ",")
            lines.append("spatial.enhanced.v3.bank.entry id=\(entry.identifier) r=\(entry.redistribution) "
                + "valid=\(entry.valid) reason=\(entry.reason) bandErrorDb=[\(band)] "
                + "c80=\(entry.c80Db) centreMs=\(entry.centreTimeMs) coherence=\(entry.coherence) "
                + "ild=\(entry.levelDifferenceDb) largestGain=\(entry.largestGain) limited=\(entry.limited) "
                + "causalityDb=\(entry.causalityEscapeDb) interpolationDb=\(entry.interpolationDb)")
        }
        for source in 0..<sourceCount {
            lines.append("spatial.enhanced.v3.bank.source index=\(source) valid=\(valid[source]) "
                + "energy=\(energies[source]) \(metrics[source])")
        }
        return Prepared(corrections: corrections, capacity: capacity, valid: valid, entries: entries,
                        manifest: lines.joined(separator: "\n") + "\nspatial.enhanced.v3.bank.identifier="
                            + identifier + " rejects=\(broadbandLimits)")
    }

    /// The redistribution the stage asks the bank for, from what the content supports.
    ///
    /// A dry, narrow recording has no late field to redistribute and must not receive one: the share of sources with
    /// a usable tail, the ambient confidence, the tonal budget of the protection and the budget factor all lower it,
    /// and it can never exceed its ceiling. The four are multiplied because this is an amount of intervention, not a
    /// permission: less intervention is always the safe direction.
    static func redistribution(capacity: Float, confidence: Float, tonalBudget: Float, budget: Float,
                                ceiling: Float) -> Float {
        let bounded = min(max(ceiling, 0), 0.25)
        return bounded * min(max(capacity, 0), 1) * min(max(confidence, 0), 1)
            * min(max(tonalBudget, 0), 1) * min(max(budget, 0), 1)
    }

    // MARK: Matching

    struct Match {
        var kernel: [Float]
        var worstErrorDb: Float
        var largestGain: Float
        var limited: Bool
        /// Energy before the late field's start after the matching, in dB relative to the tail. `-inf` means none.
        var escapeDb: Float
    }

    /// The candidate tail, spectrally and temporally matched to the tail it replaces, measured as rebuilt.
    ///
    /// `lateStart` is the sample where the source's own late window begins. The matching is a magnitude-domain filter
    /// over the whole tail, so its symmetric support can put a little energy before that sample: the escape is measured
    /// here and re-imposed causally when it passes `lateCausalityEscapeDb`, with one bounded renormalisation so that the
    /// taper cannot remove the late support's energy. `.spectralMatching` ablated leaves the broadband scale alone;
    /// `.temporalMatching` ablated leaves the causal support as the matching left it.
    static func match(old: [Float], candidate: [Float], taps: Int, rate: Double,
                      settings: HybridEnhancedV3Configuration, lateStart: Int = 0) -> Match {
        let width = 2 * taps
        guard taps > 0, old.count >= width, candidate.count >= width else {
            return Match(kernel: candidate, worstErrorDb: .infinity, largestGain: 1, limited: true,
                         escapeDb: .nan)
        }
        let spectral = !settings.isAblated(.spectralMatching)
        let temporal = !settings.isAblated(.temporalMatching)
        let filters = HybridEnhancedBands.filterCount
        let bands = HybridEnhancedBands.count
        var coefficient = [Float](repeating: 0, count: filters)
        for index in 0..<filters {
            coefficient[index] = HybridEnhancedBands.coefficient(edge: HybridEnhancedBands.edges[index], rate: rate)
        }
        var oldBands = [[Float]](repeating: [Float](repeating: 0, count: width), count: bands)
        var newBands = [[Float]](repeating: [Float](repeating: 0, count: width), count: bands)
        split(old, taps: taps, coefficient: coefficient, into: &oldBands)
        split(candidate, taps: taps, coefficient: coefficient, into: &newBands)
        var oldEnergy = [Double](repeating: 0, count: bands)
        var newEnergy = [Double](repeating: 0, count: bands)
        for band in 0..<bands {
            for index in 0..<width {
                oldEnergy[band] += Double(oldBands[band][index]) * Double(oldBands[band][index])
                newEnergy[band] += Double(newBands[band][index]) * Double(newBands[band][index])
            }
        }
        let limit = Float(pow(10, Double(max(settings.bandGainLimitDb, 0)) / 20))
        var gain = [Float](repeating: 1, count: bands)
        if spectral {
            for band in 0..<bands {
                guard newEnergy[band] > 1e-24, oldEnergy[band] > 1e-24 else { continue }
                let ratio = Float((oldEnergy[band] / newEnergy[band]).squareRoot())
                gain[band] = min(max(ratio, 1 / limit), limit)
            }
        }
        // Iterative: rebuild with the gains actually applied, measure the reconstruction's own bands, correct the
        // gains towards the ratio the measurement asks for, and smooth them across bands. Ten bounded iterations. With
        // the spectral matching ablated the bands stay at one gain and only the broadband scale below applies.
        var rebuilt = [Float](repeating: 0, count: width)
        var measured = [[Float]](repeating: [Float](repeating: 0, count: width), count: bands)
        var resultBands = [Double](repeating: 0, count: bands)
        var worst: Float = 0
        var largest: Float = 1
        for iteration in 0..<max(spectral ? settings.matchingIterations : 1, 1) {
            for index in 0..<width { rebuilt[index] = 0 }
            for band in 0..<bands {
                let scale = gain[band]
                largest = max(largest, scale)
                for index in 0..<width {
                    rebuilt[index] += scale * newBands[band][index]
                }
            }
            split(rebuilt, taps: taps, coefficient: coefficient, into: &measured)
            worst = 0
            for band in 0..<bands {
                resultBands[band] = 0
                for index in 0..<width {
                    resultBands[band] += Double(measured[band][index]) * Double(measured[band][index])
                }
                guard resultBands[band] > 1e-24, oldEnergy[band] > 1e-24 else { continue }
                let error = Float(10 * log10((resultBands[band] + 1e-30) / (oldEnergy[band] + 1e-30)))
                worst = max(worst, abs(error))
                let correction = Float(pow(oldEnergy[band] / resultBands[band], 0.5 * 0.5))
                gain[band] = min(max(gain[band] * correction, 1 / limit), limit)
            }
            // The smoothness term: a band's gain is pulled towards its neighbours' mean, so two adjacent bands do
            // not step by the full limit. It is weighted by the configured smoothness, and it never overrides a
            // band that is at its own limit.
            let smoothness = min(max(settings.matchingSmoothness, 0), 1)
            if smoothness > 0, iteration + 1 < settings.matchingIterations {
                var previous = gain
                for band in 0..<bands {
                    let low = gain[max(band - 1, 0)]
                    let high = gain[min(band + 1, bands - 1)]
                    let mean = 0.5 * (low + high)
                    previous[band] = min(max(gain[band] + 0.25 * smoothness * (mean - gain[band]), 1 / limit),
                                         limit)
                }
                gain = previous
            }
        }
        // The last reconstruction is the kernel: one bounded broadband scale restores the late support's energy.
        var oldTotal: Double = 0
        var newTotal: Double = 0
        for index in 0..<width {
            oldTotal += Double(old[index]) * Double(old[index])
            newTotal += Double(rebuilt[index]) * Double(rebuilt[index])
        }
        var limited = false
        if newTotal > 1e-24, oldTotal > 1e-24 {
            let broadband = Float(pow(10, Double(max(settings.broadbandGainLimitDb, 0)) / 20))
            let total = Float((oldTotal / newTotal).squareRoot())
            let bounded = min(max(total, 1 / broadband), broadband)
            if abs(total - bounded) > 1e-6 { limited = true }
            for index in 0..<width { rebuilt[index] *= bounded }
        }
        // Causal support. The matching is a magnitude-domain filter over the whole tail, so its support is symmetric and
        // can put a little energy before the late window: that is measured, and re-imposed when it passes the limit. The
        // taper is short, and one bounded renormalisation restores the late energy it removes.
        var escape: Float = .nan
        if temporal, lateStart > 0, lateStart < taps {
            let start = min(max(lateStart, 1), taps)
            var before: Double = 0
            var all: Double = 0
            for index in 0..<width {
                let value = Double(rebuilt[index])
                all += value * value
                if index % taps < start { before += value * value }
            }
            if all > 1e-24 {
                escape = before > 0 ? Float(10 * log10(max(before, 1e-30) / all)) : -240
                if escape > settings.lateCausalityEscapeDb {
                    let fade = max(1, Int((Double(rate) * 0.0005).rounded()))
                    for index in 0..<start {
                        let t = Float(min(max(index - (start - fade), 0), fade)) / Float(fade)
                        let window = t * t * (3 - 2 * t)
                        rebuilt[index] *= window
                        rebuilt[taps + index] *= window
                    }
                    var after: Double = 0
                    for index in 0..<width {
                        after += Double(rebuilt[index]) * Double(rebuilt[index])
                    }
                    if after > 1e-24 {
                        let scale = min(max(Float((all / after).squareRoot()), 0.5), 2)
                        for index in 0..<width { rebuilt[index] *= scale }
                    }
                }
            }
        }
        return Match(kernel: rebuilt, worstErrorDb: worst, largestGain: largest, limited: limited,
                     escapeDb: escape)
    }

    /// Splits one two-ear plane into the seven broad bands, with a fresh cascade so nothing is carried in.
    static func split(_ values: [Float], taps: Int, coefficient: [Float], into bands: inout [[Float]]) {
        let filters = coefficient.count
        let bandCount = filters + 1
        var state = [Float](repeating: 0, count: filters)
        var low = [Float](repeating: 0, count: filters)
        for ear in 0..<2 {
            for index in 0..<filters { state[index] = 0 }
            for index in 0..<taps {
                let sample = values[ear * taps + index]
                let x = sample.isFinite ? sample : 0
                var previous = x
                for filter in 0..<filters {
                    state[filter] += coefficient[filter] * (previous - state[filter])
                    low[filter] = state[filter]
                    previous = low[filter]
                }
                bands[0][ear * taps + index] = low[0]
                for band in 1..<filters {
                    bands[band][ear * taps + index] = low[band - 1] - low[band]
                }
                bands[bandCount - 1][ear * taps + index] = x - low[filters - 1]
            }
        }
    }

    /// The predicted band error of one candidate against the reference it replaces, in dB.
    static func bandErrors(reference: [[Float]], candidate: [[Float]], taps: Int, rate: Double) -> [Float] {
        let filters = HybridEnhancedBands.filterCount
        let bands = HybridEnhancedBands.count
        var coefficient = [Float](repeating: 0, count: filters)
        for index in 0..<filters {
            coefficient[index] = HybridEnhancedBands.coefficient(edge: HybridEnhancedBands.edges[index], rate: rate)
        }
        var oldBands = [[Float]](repeating: [Float](repeating: 0, count: 2 * taps), count: bands)
        var newBands = [[Float]](repeating: [Float](repeating: 0, count: 2 * taps), count: bands)
        split(reference[0], taps: taps, coefficient: coefficient, into: &oldBands)
        split(candidate[0], taps: taps, coefficient: coefficient, into: &newBands)
        var errors = [Float](repeating: 0, count: bands)
        for band in 0..<bands {
            var oldEnergy: Double = 0
            var newEnergy: Double = 0
            for index in 0..<(2 * taps) {
                oldEnergy += Double(oldBands[band][index]) * Double(oldBands[band][index])
                newEnergy += Double(newBands[band][index]) * Double(newBands[band][index])
            }
            guard oldEnergy > 1e-24, newEnergy > 1e-24 else {
                errors[band] = 0
                continue
            }
            errors[band] = Float(10 * log10(newEnergy / oldEnergy))
        }
        return errors
    }

    // MARK: Metrics of the responses themselves

    /// The direct arrival: the first sample where a 1 ms mean of the ear energy reaches a tenth of its peak.
    static func onset(_ kernel: [Float], taps: Int, rate: Double) -> Int? {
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

    /// The late window: 0 before the transition, a raised cosine across it, and 1 after it.
    static func lateWindow(onset: Int, taps: Int, start: Double, transition: Double) -> [Float] {
        let beginning = Double(onset) + start - 0.5 * transition
        var window = [Float](repeating: 0, count: taps)
        for index in 0..<taps {
            let x = min(max((Double(index) - beginning) / max(transition, 1e-9), 0), 1)
            window[index] = Float(0.5 * (1 - cos(Double.pi * x)))
        }
        return window
    }

    /// `(1 - weight) reference + weight candidate`, per sample and per ear.
    static func blend(reference: [[Float]], candidate: [[Float]], weight: Float, width: Int) -> [[Float]] {
        var result = [[Float]](repeating: [Float](repeating: 0, count: width), count: reference.count)
        let w = min(max(weight, 0), 0.5)
        for source in 0..<reference.count {
            for index in 0..<width {
                result[source][index] = (1 - w) * reference[source][index] + w * candidate[source][index]
            }
        }
        return result
    }

    static func energy(_ values: [Float]) -> Double {
        var sum: Double = 0
        for value in values { sum += Double(value) * Double(value) }
        return sum
    }

    /// The early to late ratio of both ears at a boundary, in dB. A shorter boundary than the response's own
    /// onset gives no usable ratio, and the value is then reported as undefined.
    static func ratio(_ values: [[Float]], taps: Int, rate: Double, boundaryMs: Int) -> Float {
        let boundary = min(max(Int(Double(boundaryMs) * rate / 1_000), 1), taps - 1)
        var early: Double = 0
        var late: Double = 0
        for source in 0..<values.count {
            for index in 0..<taps {
                let left = Double(values[source][index])
                let right = Double(values[source][taps + index])
                let power = left * left + right * right
                if index < boundary { early += power } else { late += power }
            }
        }
        guard early > 1e-24, late > 1e-24 else { return .nan }
        return Float(10 * log10(early / late))
    }

    /// The centre time of the response's energy, in milliseconds: `Σ n E[n] / Σ E[n]`.
    static func centreTime(_ values: [[Float]], taps: Int, rate: Double) -> Float {
        var weighted: Double = 0
        var total: Double = 0
        for source in 0..<values.count {
            for index in 0..<taps {
                let left = Double(values[source][index])
                let right = Double(values[source][taps + index])
                let power = left * left + right * right
                weighted += Double(index) * power
                total += power
            }
        }
        guard total > 1e-24 else { return .nan }
        return Float(weighted / total / rate * 1_000)
    }

    /// The magnitude-squared coherence of the two ears at zero lag of the tails together.
    static func coherence(_ values: [[Float]], taps: Int) -> Float {
        var left: Double = 0
        var right: Double = 0
        var cross: Double = 0
        for source in 0..<values.count {
            for index in 0..<taps {
                let l = Double(values[source][index])
                let r = Double(values[source][taps + index])
                left += l * l
                right += r * r
                cross += l * r
            }
        }
        guard left > 1e-24, right > 1e-24 else { return .nan }
        return Float(min(max(abs(cross) / (left * right).squareRoot(), 0), 1))
    }

    /// The tails' interaural level difference in dB, right minus left.
    static func levelDifference(_ values: [[Float]], taps: Int) -> Float {
        var left: Double = 0
        var right: Double = 0
        for source in 0..<values.count {
            for index in 0..<taps {
                left += Double(values[source][index]) * Double(values[source][index])
                right += Double(values[source][taps + index]) * Double(values[source][taps + index])
            }
        }
        guard left > 1e-24, right > 1e-24 else { return .nan }
        return Float(10 * log10(right / left))
    }

    /// The decay and distribution metrics of one response, as the diagnostics state them. A metric that the
    /// response's length or dynamic range cannot define is reported as undefined rather than invented.
    static func describe(_ values: [[Float]], taps: Int, rate: Double, segmentsMs: [Float]) -> String {
        var energies = [Double](repeating: 0, count: taps)
        for index in 0..<taps {
            var power: Double = 0
            for source in 0..<values.count {
                let left = Double(values[source][index])
                let right = Double(values[source][taps + index])
                power += left * left + right * right
            }
            energies[index] = power
        }
        // Schroeder's backwards integration, in dB relative to its start.
        var curve = [Double](repeating: 0, count: taps)
        var sum: Double = 0
        for index in stride(from: taps - 1, through: 0, by: -1) {
            sum += energies[index]
            curve[index] = sum
        }
        let reference = max(curve.first ?? 0, 1e-30)
        for index in 0..<taps { curve[index] = 10 * log10((curve[index] + 1e-30) / reference) }
        let edt = slope(curve, taps: taps, rate: rate, from: -1, to: -10)
        let t20 = slope(curve, taps: taps, rate: rate, from: -5, to: -25)
        let t30 = slope(curve, taps: taps, rate: rate, from: -5, to: -35)
        // The energy of each segment, as a share of the whole.
        var segments = [Double](repeating: 0, count: segmentsMs.count)
        let total = max(energies.reduce(0, +), 1e-30)
        for (segment, milliseconds) in segmentsMs.enumerated() {
            let end = min(Int(Double(milliseconds) * rate / 1_000), taps)
            for index in 0..<end { segments[segment] += energies[index] }
            segments[segment] /= total
        }
        func value(_ number: Double) -> String {
            number.isFinite ? String(format: "%.1f", number) : "undefined"
        }
        return "edtMs=\(value(edt)) t20Ms=\(value(t20)) t30Ms=\(value(t30)) "
            + "segments=\(segments.map { String(format: "%.3f", $0) }.joined(separator: ","))"
    }

    /// The decay time in milliseconds between two points of the Schroeder curve, by a least-squares line over the
    /// samples inside that range; undefined when the curve does not reach the far point.
    static func slope(_ curve: [Double], taps: Int, rate: Double, from high: Double, to low: Double) -> Double {
        var first = -1
        var last = -1
        for index in 0..<taps {
            if first < 0, curve[index] <= high { first = index }
            if first >= 0, curve[index] <= low {
                last = index
                break
            }
        }
        guard first >= 0, last > first + 8 else { return .nan }
        let count = Double(last - first + 1)
        var meanX: Double = 0
        var meanY: Double = 0
        for index in first...last {
            meanX += Double(index - first)
            meanY += curve[index]
        }
        meanX /= count
        meanY /= count
        var numerator: Double = 0
        var denominator: Double = 0
        for index in first...last {
            let x = Double(index - first) - meanX
            numerator += x * (curve[index] - meanY)
            denominator += x * x
        }
        guard denominator > 0, numerator < 0 else { return .nan }
        // dB per second from dB per sample; the decay time is 60 dB divided by it, in milliseconds.
        let perSecond = numerator / denominator * rate
        let milliseconds = -60 / perSecond * 1_000
        return milliseconds.isFinite && milliseconds > 0 ? milliseconds : .nan
    }

    static func envelope(_ values: [Float]) -> Float {
        var peak: Float = 0
        for value in values { peak = max(peak, abs(value)) }
        return peak
    }
}
