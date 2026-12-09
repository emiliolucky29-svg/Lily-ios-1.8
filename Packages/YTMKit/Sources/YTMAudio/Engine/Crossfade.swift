import Accelerate
import Foundation

/// Worked out once both items' silences are known; `start` is a frame of the item fading out.
struct FadePlan {
    let from: Track
    let start: Int64
    let length: Int64
    let trade: Automix.Trade?
    /// The incoming item's tempo at the start of the blend and at its end, in source frames for each frame of it:
    /// moved to the outgoing item's while both drums are heard, then back to its own.
    let rate: Double
    let rateEnd: Double
    /// How the equal-power curves lean: 1 even, above 1 keeping the outgoing item loud the longer.
    let lean: Double
}

struct Fade {
    let from: Track
    let length: Int64
    /// Automix's bass trade; nil for a plain crossfade.
    let trade: Automix.Trade?
    let rate: Double
    let rateEnd: Double
    let lean: Double
    var mixed: Int64 = 0

    var remaining: Int64 { length - mixed }

    /// The incoming item's tempo at `frame` into the blend.
    func rate(atFrame frame: Int64) -> Double {
        Automix.tempo(from: rate, to: rateEnd, through: Double(frame) / Double(max(length, 1)))
    }

    /// Its tempo over the frames `filled` to `filled + count`: what its progress is put back with.
    func tempo(over count: Int) -> Double {
        guard rate != 1 || rateEnd != 1 else { return 1 }
        var total = 0.0
        for frame in 0..<max(count, 1) {
            total += rate(atFrame: mixed + Int64(frame))
        }
        return total / Double(max(count, 1))
    }
}

enum Crossfade {
    /// About -60 dBFS: quieter than this, a frame counts as silence.
    static let silence: Float = 0.001

    /// A stereo run of samples; a mono source gives the same channel twice.
    typealias Channels = (left: UnsafePointer<Float>, right: UnsafePointer<Float>)

    static func isSilent(_ channels: Channels, at frame: Int) -> Bool {
        abs(channels.left[frame]) < silence && abs(channels.right[frame]) < silence
    }

    static func leadingSilence(_ channels: Channels, count: Int) -> Int {
        (0..<count).first { !isSilent(channels, at: $0) } ?? count
    }

    /// The frame after the last that is not silent, or 0.
    static func soundEnd(_ channels: Channels, count: Int) -> Int {
        ((0..<count).last { !isSilent(channels, at: $0) }).map { $0 + 1 } ?? 0
    }

    /// Across a buffer, so a change of normalisation is heard as a glide, never a click.
    struct Ramp {
        let from: Float
        let to: Float
        let length: Int

        func at(_ frame: Int) -> Float {
            from + step * Float(min(frame, length))
        }

        var step: Float { (to - from) / Float(max(length, 1)) }
    }

    /// `offset` is both the frame of `out` and the frame of the ramp.
    static func copy(_ channels: Channels, gain: Ramp, count: Int, into out: UnsafePointer<UnsafeMutablePointer<Float>>, at offset: Int) {
        var step = gain.step
        // Each call moves `start` on, so it is set afresh for the second channel.
        var start = gain.at(offset)
        vDSP_vrampmul(channels.left, 1, &start, &step, out[0] + offset, 1, vDSP_Length(count))
        start = gain.at(offset)
        vDSP_vrampmul(channels.right, 1, &start, &step, out[1] + offset, 1, vDSP_Length(count))
    }

    /// Equal-power curves keep the loudness steady through the overlap, where linear ones dip midway. `lean` above
    /// 1 keeps the outgoing item loud the longer without the sum ever leaving equal power: only the angle moves.
    /// A nil side has ended and counts as silence; `offset` is also each side's frame of its ramp.
    static func mix(
        incoming: (channels: Channels, gain: Ramp)?,
        outgoing: (channels: Channels, gain: Ramp)?,
        count: Int,
        at position: Int64,
        of length: Int64,
        trade: Automix.Trade?,
        lean: Double = 1,
        into out: UnsafePointer<UnsafeMutablePointer<Float>>,
        offset: Int
    ) {
        for frame in 0..<count {
            let at = position + Int64(frame)
            let through = min(max(Double(at) / Double(max(length, 1)), 0), 1)
            let angle = pow(through, lean) * .pi / 2
            let fadeIn = Float(sin(angle))
            let fadeOut = Float(cos(angle))
            var left: Float = 0
            var right: Float = 0
            if let incoming {
                var sample = (incoming.channels.left[frame], incoming.channels.right[frame])
                if let trade { sample = trade.incoming(sample, at: at) }
                let gain = incoming.gain.at(offset + frame) * fadeIn
                left += sample.0 * gain
                right += sample.1 * gain
            }
            if let outgoing {
                var sample = (outgoing.channels.left[frame], outgoing.channels.right[frame])
                if let trade { sample = trade.outgoing(sample, at: at) }
                let gain = outgoing.gain.at(offset + frame) * fadeOut
                var heard = (sample.0 * gain, sample.1 * gain)
                // After its curve, so the echo rings on as the item itself steps back.
                if let trade { heard = trade.echoed(heard, at: at) }
                left += heard.0
                right += heard.1
            }
            out[0][offset + frame] = left
            out[1][offset + frame] = right
        }
    }

    /// The sound after a start, seek or stall would otherwise step in and click.
    static func fadeIn(_ out: UnsafePointer<UnsafeMutablePointer<Float>>, count: Int, over length: Int) {
        let frames = min(count, length)
        for frame in 0..<frames {
            let gain = Float(frame + 1) / Float(length)
            out[0][frame] *= gain
            out[1][frame] *= gain
        }
    }
}
