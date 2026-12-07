import Foundation

/// Timestamp arithmetic shared by the text renderer and its deterministic checks. No wall-clock interpolation:
/// a paused playback position gives exactly the same sweep, and a seek can move it in either direction.
nonisolated enum LyricsSweep {
    static func fraction(time: Double, start: Double, end: Double) -> Double {
        end > start ? min(max((time - start) / (end - start), 0), 1) : time >= start ? 1 : 0
    }

    /// A word can span several glyph runs or wrapped lines. Consume its combined width once, in reading order.
    static func width(total: CGFloat, consumed: CGFloat, run: CGFloat, fraction: Double) -> CGFloat {
        min(max(total * fraction - consumed, 0), run)
    }

    /// Where the fill's soft edge begins and ends, in points from a run's leading edge. It is centred on the filled
    /// width but never wider than the run: at either end of a word it shrinks instead of stepping.
    struct Feather: Equatable {
        let start: CGFloat
        let end: CGFloat
    }

    static func feather(lit: CGFloat, run: CGFloat, feather: CGFloat) -> Feather {
        // Centred on the front, shortened only by the run's own end. Before it, the ramp reaches back before the
        // run's first point and is clipped there, so a word starts dim instead of jumping to white.
        let end = min(run, lit + feather / 2)
        return Feather(start: end - feather, end: max(0, end))
    }

    /// The fill's alpha `offset` points from the run's leading edge: a smoothstep, so no level of the fade is
    /// visible as a step, and nothing of the pending side is touched before the ramp begins.
    static func alpha(at offset: CGFloat, _ feather: Feather) -> Double {
        guard feather.end > feather.start else { return offset < feather.end ? 1 : 0 }
        let t = min(max((offset - feather.start) / (feather.end - feather.start), 0), 1)
        return 1 - t * t * (3 - 2 * t)
    }
}
