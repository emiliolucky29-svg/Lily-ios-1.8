import Foundation

/// The perceptual protection of Enhanced V3: what may be modified, per bin, before anything acts on A or B.
///
/// The protection never acts on H's wet. It produces one continuous mask in [0, 1] that scales the two corrections,
/// so a passage the ear would hear as degraded keeps its own signal. Five independent pieces of evidence are combined:
///
/// * **Transients.** Positive spectral flux per band, `Σ max(0, log(|X_t| + ε) - log(|X_{t-1}| + ε))`, compared with
///   a threshold that is relative to the band's own slow power, so a louder master does not fire it constantly. The
///   protection closes in one hop (10.7 ms at 2048/512, which is the resolution the transform actually has), is held
///   for `transientHoldSeconds` and withdraws over `transientReleaseSeconds`. No lookahead is used: the stage has none.
/// * **Primary and voice.** High coherence with a low interchannel level difference, a centred component in the vocal
///   band and a stable lateral component are all evidence of a primary source. Each of them lowers the mask, so a
///   panned guitar, a lateral percussion hit, a secondary voice or an intended stereo effect is not turned into a cloud.
///   These are indicators, not a stem classifier: no separation of voice or instrument is claimed.
/// * **Bass.** The bass reference is applied as a smooth amplitude contour around 120 Hz, so nothing below it is
///   processed and the transition cannot step between two neighbouring bins. Sub-bass and coherent bass keep their own
///   balance, phase and attack, and no intentional stereo bass is ever pushed towards mono.
/// * **Tonal components.** A spectral peak that survives a hundred milliseconds is a tone, not a room: its mask falls,
///   so a sustained synth or a panned instrument is never modulated into a diffuse signal by its duration alone.
/// * **Ambient confidence.** A bin whose extraction is not confident is not processed.
///
/// The five are combined with a smooth minimum with a temperature, not with a product: a product of five factors below
/// one is what made version 2's field inaudible, and a hard minimum switches between two masks at a boundary. A floor
/// keeps a small amount of processing even when every protection acts at once, so the mask can never close the field
/// permanently; the field's own budget still decides how much of it is used.
///
/// Real-time: every array is allocated in `init`. Nothing here allocates, locks, logs or waits.
final class HybridEnhancedV3Protection {
    let bins: Int
    let bandCount: Int
    /// The permission of each bin, in [0, 1]: 0 leaves the bin exactly as Hybrid Externalization renders it.
    let permission: UnsafeMutablePointer<Float>
    /// The band masks, for the diagnostics.
    let bandPermission: UnsafeMutablePointer<Float>
    let bandTransient: UnsafeMutablePointer<Float>
    let bandPrimary: UnsafeMutablePointer<Float>
    let bandTonal: UnsafeMutablePointer<Float>
    let bandConfidence: UnsafeMutablePointer<Float>
    /// The band that limited the mask, or -1.
    private(set) var limitingBand = -1

    /// The bass contour, per bin: 0 below the reference, 1 above it, with a smooth transition between.
    let bassMask: UnsafeMutablePointer<Float>
    private let transientGain: UnsafeMutablePointer<Float>
    private let transientHold: UnsafeMutablePointer<Float>
    private let layout: HybridEnhancedV3BandLayout
    private let coherence: UnsafeMutablePointer<Float>
    private let centred: UnsafeMutablePointer<Float>
    private let flux: UnsafeMutablePointer<Float>
    private let tonality: UnsafeMutablePointer<Float>
    private let lateral: UnsafeMutablePointer<Float>
    private let confidence: UnsafeMutablePointer<Float>
    private let power: UnsafeMutablePointer<Float>
    private let riseDb: Float
    private let holdHops: Float
    private let releaseStep: Float
    private let temperature: Float
    private let floor: Float
    private let vocalLow: Float
    private let vocalHigh: Float
    private let ablateTransients: Bool
    private let ablatePrimary: Bool

    init?(bins: Int, sampleRate: Double, fftSize: Int, hop: Int, layout: HybridEnhancedV3BandLayout,
          configuration: HybridEnhancedV3Configuration) {
        guard bins > 8, hop > 0, sampleRate > 0, layout.count > 0, layout.bins == bins else { return nil }
        self.bins = bins
        bandCount = layout.count
        self.layout = layout
        permission = .allocate(capacity: bins)
        bandPermission = .allocate(capacity: layout.count)
        bandTransient = .allocate(capacity: layout.count)
        bandPrimary = .allocate(capacity: layout.count)
        bandTonal = .allocate(capacity: layout.count)
        bandConfidence = .allocate(capacity: layout.count)
        bassMask = .allocate(capacity: bins)
        transientGain = .allocate(capacity: layout.count)
        transientHold = .allocate(capacity: layout.count)
        coherence = .allocate(capacity: layout.count)
        centred = .allocate(capacity: layout.count)
        flux = .allocate(capacity: layout.count)
        tonality = .allocate(capacity: layout.count)
        lateral = .allocate(capacity: layout.count)
        confidence = .allocate(capacity: layout.count)
        power = .allocate(capacity: layout.count)
        permission.update(repeating: 0, count: bins)
        bandPermission.update(repeating: 1, count: layout.count)
        bandTransient.update(repeating: 1, count: layout.count)
        bandPrimary.update(repeating: 1, count: layout.count)
        bandTonal.update(repeating: 1, count: layout.count)
        bandConfidence.update(repeating: 1, count: layout.count)
        transientGain.update(repeating: 1, count: layout.count)
        transientHold.update(repeating: 0, count: layout.count)
        for pointer in [coherence, centred, flux, tonality, lateral, confidence, power] {
            pointer.update(repeating: 0, count: layout.count)
        }
        // The bass contour: one below `bassHz` and one above it, across a smooth transition. It is a per-bin curve
        // because a band at 120 Hz is wider than the transition itself, and a per-band decision there would step.
        let reference = Double(max(configuration.bassHz, 20))
        let width = Double(max(configuration.bassTransition, 0.05))
        let low = max(reference * (1 - 0.5 * width), 1)
        let high = reference * (1 + 0.5 * width)
        for bin in 0..<bins {
            let frequency = Double(bin) * sampleRate / Double(fftSize)
            let t = min(max((frequency - low) / max(high - low, 1e-9), 0), 1)
            bassMask[bin] = Float(t * t * (3 - 2 * t))
        }
        riseDb = configuration.transientRiseDb
        let hopSeconds = Float(Double(hop) / sampleRate)
        holdHops = max(configuration.transientHoldSeconds / max(hopSeconds, 1e-6), 0)
        releaseStep = max(hopSeconds / max(configuration.transientReleaseSeconds, 1e-6), 1e-6)
        temperature = max(configuration.permissionTemperature, 0.01)
        floor = min(max(configuration.permissionFloor, 0), 0.5)
        vocalLow = configuration.vocalLowHz
        vocalHigh = configuration.vocalHighHz
        ablateTransients = configuration.isAblated(.transients)
        ablatePrimary = configuration.isAblated(.primary)
    }

    deinit {
        for pointer in [permission, bandPermission, bandTransient, bandPrimary, bandTonal, bandConfidence,
                        bassMask, transientGain, transientHold, coherence, centred, flux, tonality, lateral,
                        confidence, power] {
            pointer.deallocate()
        }
    }

    /// Forgets the attack history, as a seek or a new item does.
    func reset() {
        permission.update(repeating: 0, count: bins)
        bandPermission.update(repeating: 1, count: bandCount)
        bandTransient.update(repeating: 1, count: bandCount)
        bandPrimary.update(repeating: 1, count: bandCount)
        bandTonal.update(repeating: 1, count: bandCount)
        bandConfidence.update(repeating: 1, count: bandCount)
        transientGain.update(repeating: 1, count: bandCount)
        transientHold.update(repeating: 0, count: bandCount)
        limitingBand = -1
    }

    /// One frame. The six per-bin measures are reduced to bands, the five protections are evaluated, and the mask is
    /// written per bin. `isSilent` closes the mask: silence stays silence.
    func process(coherence coherenceValues: UnsafePointer<Float>, centred centredValues: UnsafePointer<Float>,
                 flux fluxValues: UnsafePointer<Float>, tonality tonalityValues: UnsafePointer<Float>,
                 lateral lateralValues: UnsafePointer<Float>, confidence confidenceValues: UnsafePointer<Float>,
                 power powerValues: UnsafePointer<Float>, isSilent: Bool) {
        layout.reduce(coherenceValues, into: coherence)
        layout.reduce(centredValues, into: centred)
        layout.reduce(fluxValues, into: flux)
        layout.reduce(tonalityValues, into: tonality)
        layout.reduce(lateralValues, into: lateral)
        layout.reduce(confidenceValues, into: confidence)
        layout.reduce(powerValues, into: power)

        let counts = bandCount
        var tightest: Float = 1
        var tightestBand = -1
        for band in 0..<counts {
            // Transients: one hop to close, a hold, and a bounded withdrawal afterwards.
            var transient: Float = 1
            if !ablateTransients {
                if flux[band] >= riseDb {
                    transientGain[band] = 0
                    transientHold[band] = holdHops
                } else if transientHold[band] > 0 {
                    transientHold[band] = max(transientHold[band] - 1, 0)
                    transientGain[band] = 0
                } else if transientGain[band] < 1 {
                    transientGain[band] = min(transientGain[band] + releaseStep, 1)
                }
                transient = transientGain[band]
            } else {
                transientGain[band] = 1
            }
            bandTransient[band] = transient

            // Primary sources: a coherent bin, a coherent lateral component and a centred voice all protect it.
            var primary: Float = 1
            if !ablatePrimary {
                let coherent = 1 - smoothstep(coherence[band], 0.50, 0.92)
                let lateralGuard = 1 - 0.7 * min(max(lateral[band], 0), 1)
                let frequency = layout.centres[band]
                let inVocalBand = smoothstep(frequency, vocalLow * 0.5, vocalLow)
                    * (1 - smoothstep(frequency, vocalHigh, vocalHigh * 2))
                // A voice, its harmonies and its reverb all live in this band, so the guard follows the centred and
                // coherent component rather than the band's whole energy: a decorrelated choir or a vocal reverb keeps
                // its own opportunity, and only a focused, centred source reduces the processing.
                let centredness = smoothstep(centred[band], 0.45, 0.95)
                let coherenceGuard = smoothstep(coherence[band], 0.35, 0.85)
                let vocal = 1 - 0.5 * inVocalBand * centredness * coherenceGuard
                primary = min(coherent, min(lateralGuard, vocal))
            }
            bandPrimary[band] = primary

            // A stable tone is a source, not a room.
            let tonal = 1 - 0.85 * min(max(tonality[band], 0), 1)
            bandTonal[band] = tonal

            // A bin whose extraction is not confident is not processed.
            let confidenceMask = smoothstep(confidence[band], 0.04, 0.35)
            bandConfidence[band] = confidenceMask

            // A band with no energy carries no decision: it neither closes the field nor is heard.
            let silentBand = power[band] <= 1e-20

            var value = min(max(transient, 0), 1)
            value = softMinimum(value, min(max(primary, 0), 1))
            value = softMinimum(value, min(max(tonal, 0), 1))
            value = softMinimum(value, min(max(confidenceMask, 0), 1))
            if isSilent || silentBand { value = 0 }
            let bounded = max(min(value, 1), floor)
            bandPermission[band] = bounded
            if bounded < tightest {
                tightest = bounded
                tightestBand = band
            }
        }
        limitingBand = tightestBand

        // Back to bins: the band masks are interpolated with the same weights the reduction used, so no bin steps
        // between two bands, and the bass contour is applied per bin.
        layout.expand(bandPermission, into: permission)
        if isSilent {
            permission.update(repeating: 0, count: bins)
        } else {
            for bin in 0..<bins {
                let value = permission[bin] * bassMask[bin]
                permission[bin] = value.isFinite ? min(max(value, 0), 1) : 0
            }
        }
    }

    /// A smooth minimum: `-T log(mean(exp(-a/T), exp(-b/T)))`, which is never above `min(a, b)` and never below
    /// `min(a, b) - T log 2`, so two masks that meet at a boundary change continuously instead of one taking over.
    private func softMinimum(_ first: Float, _ second: Float) -> Float {
        let t = temperature
        let a = Double(first)
        let b = Double(second)
        // The larger one is factored out, so neither exponential can overflow.
        let base = min(a, b)
        let sum = exp(-(max(a, b) - base) / Double(t)) + 1
        let value = base - Double(t) * log(sum / 2)
        return value.isFinite ? Float(value) : first
    }

    private func smoothstep(_ value: Float, _ low: Float, _ high: Float) -> Float {
        let t = min(max((value - low) / max(high - low, 1e-12), 0), 1)
        return t * t * (3 - 2 * t)
    }

    var description: String {
        "spatial.enhanced.v3.protection floor=\(floor) temperature=\(temperature) limitingBand=\(limitingBand)"
    }
}
