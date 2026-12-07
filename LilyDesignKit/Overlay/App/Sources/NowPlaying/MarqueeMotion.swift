import Foundation

/// UI time only. Distances are points, speed is points/second, durations are monotonic seconds.
nonisolated struct MarqueeMotion: Equatable {
    struct Configuration: Equatable {
        var holdDuration = 8.0
        var scrollSpeed = 28.0
        var repeatSpacing = 36.0
        var leadingFadeLength = 12.0
        var trailingFadeLength = 16.0
        var rampDuration = 0.15
    }

    struct Sample: Equatable {
        var distance = 0.0
        var leadingFade = 0.0
        var scrolling = false
        /// Absolute elapsed time of the next phase boundary; nil for static text.
        var nextBoundary: Double?
    }

    let textWidth: Double
    let viewportWidth: Double
    var displayScale = 1.0
    var configuration = Configuration()

    var overflows: Bool {
        textWidth.isFinite && viewportWidth.isFinite && textWidth > 0 && viewportWidth > 0
            && textWidth - viewportWidth > 1 / max(1, displayScale.isFinite ? displayScale : 1)
    }

    var distance: Double { textWidth + configuration.repeatSpacing }
    var ramp: Double { min(configuration.rampDuration, distance / configuration.scrollSpeed) }
    /// Two half-speed ramps add one ramp's duration to the constant-speed traversal.
    var movementDuration: Double { distance / configuration.scrollSpeed + ramp }
    var cycleDuration: Double { configuration.holdDuration + movementDuration }

    private var valid: Bool {
        let c = configuration
        return overflows && c.scrollSpeed.isFinite && c.scrollSpeed > 0
            && c.holdDuration.isFinite && c.holdDuration >= 0
            && c.repeatSpacing.isFinite && c.repeatSpacing >= 0
            && c.rampDuration.isFinite && c.rampDuration >= 0
            && cycleDuration.isFinite && cycleDuration > 0
    }

    func sample(at elapsed: Double) -> Sample {
        guard valid, elapsed.isFinite else { return Sample() }
        let time = max(0, elapsed)
        let remainder = time.truncatingRemainder(dividingBy: cycleDuration)
        // Floating-point modulo can put an exact multiple just below the previous cycle's end.
        let phase = cycleDuration - remainder < 1e-9 ? 0 : remainder
        let base = time - phase
        let hold = configuration.holdDuration
        guard phase >= hold else { return Sample(nextBoundary: base + hold) }
        let travel = phase - hold
        let remaining = max(0, movementDuration - travel)
        let position: Double
        if ramp > 0, travel < ramp {
            position = configuration.scrollSpeed * travel * travel / (2 * ramp)
        } else if ramp > 0, remaining < ramp {
            position = distance - configuration.scrollSpeed * remaining * remaining / (2 * ramp)
        } else {
            position = configuration.scrollSpeed * (travel - ramp / 2)
        }
        let moved = min(distance, max(0, position))
        let feather = max(0.001, configuration.leadingFadeLength)
        // The same alpha at both ends of the cycle. No fade jump when the second copy becomes the first.
        let fade = Self.smooth(moved / feather) * Self.smooth((distance - moved) / feather)
        return Sample(distance: moved, leadingFade: fade, scrolling: true, nextBoundary: base + cycleDuration)
    }

    private static func smooth(_ fraction: Double) -> Double {
        let value = min(1, max(0, fraction))
        return value * value * (3 - 2 * value)
    }
}
