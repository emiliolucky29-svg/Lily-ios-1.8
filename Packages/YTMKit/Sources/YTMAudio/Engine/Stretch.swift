import Accelerate
import Foundation

/// Re-times an item's sound without moving its pitch: what makes the incoming item's beat land on the outgoing
/// one's and stay there. WSOLA, a copy at a time: each is taken near where the tempo asks for it, at the offset
/// that best carries on the last, so a stretched drum keeps one attack instead of smearing into two.
///
/// It keeps its own buffer of the source, fed as its decoder has bytes, so a copy always has the frames it
/// overlaps with; and its own buffer of what it has made, given a step at a time.
final class Stretch {
    /// The copy's length, its step, and how far either side the step is looked for: a few tens of milliseconds,
    /// short enough that a syllable's attack stays one attack.
    let window: Int
    let hop: Int
    let search: Int    /// The step the phase is first looked for at, every few samples, then refined about the best.
    private static let coarseStep = 8
    private static let coarseLength = 4
    /// A copy's weight is the Hann curve halved, so four of them over a step sum to one.
    private static let overlap = 4

    private let weights: [Float]
    /// Its sound as it decodes, and the mono mix the phase is looked for in.
    private var left: [Float] = []
    private var right: [Float] = []
    private var mono: [Float] = []
    /// The source frame the buffer starts at.
    private var base = 0
    /// Where the next copy is taken from, before its phase is sought, and where the last one went.
    private var readPos: Double = 0
    private var lastStart: Double = 0
    private var first = true
    /// The copies still overlapping, the next step's worth of which is the output.
    private var accumulated: (left: [Float], right: [Float])
    /// The frames made but not yet heard, from `offset` on.
    private var made: (left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>)
    private var capacity: Int
    private var offset = 0
    private var ready = 0
    /// Where each step's copy starts, so a frame heard can be put back into the item.
    private var steps: [(at: Int, source: Double)] = []
    /// Its source has ended, so what it holds is the last it will have.
    private var ended = false
    /// Its source has ended and everything it held has been given.
    private(set) var exhausted = false
    /// Where the sound heard is in the item, in frames.
    private(set) var sourcePosition: Double = 0

    init(rate: Double) {
        let window = (max(Int((0.0427 * rate).rounded()), Stretch.overlap * 8) / Stretch.overlap) * Stretch.overlap
        let hop = window / Stretch.overlap
        self.window = window
        self.hop = hop
        search = max(Int((0.008 * rate).rounded()), Stretch.coarseLength)
        weights = (0..<window).map { frame in
            0.5 * (0.5 - 0.5 * cos(2 * Float.pi * Float(frame) / Float(window)))
        }
        accumulated = (Array(repeating: 0, count: window), Array(repeating: 0, count: window))
        capacity = max(Int(1.2 * rate), 8_192) + 4 * hop
        made = (.allocate(capacity: capacity), .allocate(capacity: capacity))
        made.left.initialize(repeating: 0, count: capacity)
        made.right.initialize(repeating: 0, count: capacity)
        left.reserveCapacity(capacity / 2)
        right.reserveCapacity(capacity / 2)
        mono.reserveCapacity(capacity / 2)
    }

    deinit {
        made.left.deallocate()
        made.right.deallocate()
    }

    // MARK: Its source

    /// How many source frames it holds.
    var held: Int { left.count }

    /// The frames it still must be given to produce `count` more at `rate`, its lookahead included.
    func wanted(_ count: Int, rate: Double) -> Int {
        let missing = max(count - ready, 0)
        guard missing > 0 else { return 0 }
        let steps = (missing + hop - 1) / hop
        let reach = readPos + Double(steps) * Double(hop) * rate + Double(search + window)
        return max(Int((reach - Double(base + left.count)).rounded(.up)), 0)
    }

    /// Adds the frames as they decode.
    func push(_ channels: Crossfade.Channels, count: Int) {
        guard count > 0 else { return }
        left.append(contentsOf: UnsafeBufferPointer(start: channels.left, count: count))
        right.append(contentsOf: UnsafeBufferPointer(start: channels.right, count: count))
        mono.append(contentsOf: UnsafeBufferPointer(start: channels.left, count: count))
        let from = left.count - count
        for frame in 0..<count {
            mono[from + frame] = (left[from + frame] + right[from + frame]) / 2
        }
        exhausted = false
    }

    /// Its source has ended, so what it holds is the last it will have.
    func finish() {
        ended = true
    }

    /// Starts again from its source, as a seek does.
    func reset() {
        left.removeAll(keepingCapacity: true)
        right.removeAll(keepingCapacity: true)
        mono.removeAll(keepingCapacity: true)
        base = 0
        readPos = 0
        lastStart = 0
        first = true
        accumulated = (Array(repeating: 0, count: window), Array(repeating: 0, count: window))
        offset = 0
        ready = 0
        steps.removeAll()
        ended = false
        exhausted = false
        sourcePosition = 0
    }

    // MARK: Its sound

    /// How many frames it can give now.
    var available: Int { ready }

    /// Gives up to `count` frames at `rate`, at most what its source allows; its channels hold them until heard.
    @discardableResult
    func fill(_ count: Int, rate: Double) -> Int {
        compact()
        reserve(count)
        while ready < count, readPos + Double(search + window) <= Double(base + left.count) {
            step(rate: rate)
        }
        trim()
        exhausted = ended && ready == 0 && readPos + Double(search + window) > Double(base + left.count)
        return ready
    }

    /// Its buffer holds a second and a bit, which is more than the engine ever asks for in one call; a caller that
    /// asks for more has it grown, rather than the copies written past its end.
    private func reserve(_ count: Int) {
        guard count > capacity else { return }
        let grown = max(count, capacity) * 2
        let left = UnsafeMutablePointer<Float>.allocate(capacity: grown)
        let right = UnsafeMutablePointer<Float>.allocate(capacity: grown)
        left.initialize(repeating: 0, count: grown)
        right.initialize(repeating: 0, count: grown)
        if ready > 0 {
            left.update(from: made.left + offset, count: ready)
            right.update(from: made.right + offset, count: ready)
        }
        made.left.deallocate()
        made.right.deallocate()
        made = (left, right)
        steps = steps.compactMap { step in
            step.at + hop > offset ? (at: step.at - offset, source: step.source) : nil
        }
        offset = 0
        capacity = grown
    }

    var channels: Crossfade.Channels {
        (UnsafePointer(made.left + offset), UnsafePointer(made.right + offset))
    }

    /// Its frames have been heard, and its position moves on with them.
    func consume(_ count: Int) {
        let taken = min(count, ready)
        offset += taken
        ready -= taken
        prune()
        sourcePosition = source(at: offset)
    }

    // MARK: A copy

    /// Takes one copy, at the phase that best carries on the last, and gives its first step.
    private func step(rate: Double) {
        let start = aligned(near: readPos, rate: rate)
        // The first copy is the item's first frame, so the three that would have come before it are taken from
        // its own sound rather than left missing, which would fade its first step in.
        if first { prime(at: start) }
        copy(at: start)
        let at = offset + ready
        for frame in 0..<hop {
            made.left[at + frame] = accumulated.left[frame]
            made.right[at + frame] = accumulated.right[frame]
        }
        steps.append((at: at, source: start))
        ready += hop
        shift()
        lastStart = start
        readPos += Double(hop) * rate
        first = false
    }

    /// Fills the overlap under the first copy as the copies before it would have, assuming the item carried on
    /// before its start as it begins, which only the first twenty milliseconds of a blend ever hear.
    private func prime(at start: Double) {
        let at = Int(start.rounded()) - base
        guard at >= 0, at + window <= left.count else { return }
        for back in 1..<Stretch.overlap {
            let shift = back * hop
            for frame in 0..<(window - shift) {
                let weight = weights[frame + shift]
                accumulated.left[frame] += left[at + frame] * weight
                accumulated.right[frame] += right[at + frame] * weight
            }
        }
    }

    /// Where this copy starts: the ideal position, unless one near it carries on the last copy better.
    private func aligned(near ideal: Double, rate: Double) -> Double {
        let least = Double(base)
        let most = Double(base + max(left.count - window, 0))
        guard most >= least else { return max(ideal, least) }
        let clamped = { (value: Double) in min(max(value, least), most) }
        // At its own tempo the ideal carries on the last copy exactly, and nothing could improve on that.
        if rate == 1, !first, abs(lastStart + Double(hop) - ideal) < 1 {
            return clamped(lastStart + Double(hop))
        }
        guard !first else { return clamped(ideal) }
        let target = Int(lastStart) + hop
        guard target >= base, target + hop <= base + left.count else { return clamped(ideal) }
        let centre = Int(ideal.rounded())
        var best = (start: clamped(ideal), score: -Float.greatestFiniteMagnitude)
        // Outwards from the ideal, so where nothing tells one offset from another the ideal keeps the copy.
        var distance = 0
        while distance <= search {
            for looked in distance == 0 ? [0] : [-distance, distance] {
                let start = Double(centre + looked)
                guard start >= least, start <= most else { continue }
                let score = match(Int(start), target, stride: Stretch.coarseLength, length: hop / Stretch.coarseLength)
                if score > best.score { best = (start, score) }
            }
            distance += Stretch.coarseStep
        }
        let coarse = best.start.rounded()
        for looked in -Stretch.coarseStep...Stretch.coarseStep {
            let start = coarse + Double(looked)
            guard start >= least, start <= most else { continue }
            let score = match(Int(start), target, stride: 1, length: hop)
            if score > best.score { best = (start, score) }
        }
        return clamped(best.start)
    }

    /// How well the sound at `start` carries on from `target`, as a correlation from -1 to 1.
    private func match(_ start: Int, _ target: Int, stride: Int, length: Int) -> Float {
        guard length > 0 else { return -1 }
        let (a, b) = (start - base, target - base)
        guard a >= 0, b >= 0, a + stride * (length - 1) < mono.count, b + stride * (length - 1) < mono.count else {
            return -1
        }
        return mono.withUnsafeBufferPointer { buffer in
            guard let base = buffer.baseAddress else { return -1 }
            var dot: Float = 0
            var (energyA, energyB): (Float, Float) = (0, 0)
            vDSP_dotpr(base + a, stride, base + b, stride, &dot, vDSP_Length(length))
            vDSP_dotpr(base + a, stride, base + a, stride, &energyA, vDSP_Length(length))
            vDSP_dotpr(base + b, stride, base + b, stride, &energyB, vDSP_Length(length))
            let scale = (energyA * energyB).squareRoot()
            guard scale > 1e-9 else { return 0 }
            return dot / scale
        }
    }

    /// Adds the copy at `start` to what is still overlapping, weighted so four copies sum to one.
    private func copy(at start: Double) {
        let at = Int(start.rounded()) - base
        guard at >= 0, at + window <= left.count else { return }
        for frame in 0..<window {
            let weight = weights[frame]
            accumulated.left[frame] += left[at + frame] * weight
            accumulated.right[frame] += right[at + frame] * weight
        }
    }

    /// Moves the overlap on by a step, and clears what the next copies will add to.
    private func shift() {
        let kept = window - hop
        for frame in 0..<kept {
            accumulated.left[frame] = accumulated.left[frame + hop]
            accumulated.right[frame] = accumulated.right[frame + hop]
        }
        for frame in kept..<window {
            accumulated.left[frame] = 0
            accumulated.right[frame] = 0
        }
    }

    // MARK: Bookkeeping

    /// The item's frame of the sound at `index` of what it has made.
    private func source(at index: Int) -> Double {
        guard let step = steps.last(where: { $0.at <= index }) else { return steps.first?.source ?? 0 }
        return step.source + Double(min(max(index - step.at, 0), hop))
    }

    /// Drops the steps wholly behind what has been heard.
    private func prune() {
        guard let index = steps.lastIndex(where: { $0.at <= offset }) else { return }
        if index > 0 { steps.removeFirst(index) }
    }

    /// Drops what can no longer be needed: everything before the next copy or its target could reach.
    private func trim() {
        let keep = min(max(min(Int(readPos) - search, Int(lastStart) + hop) - base - 1, 0), left.count)
        guard keep > 0 else { return }
        left.removeFirst(keep)
        right.removeFirst(keep)
        mono.removeFirst(keep)
        base += keep
    }

    /// Moves what has not been heard to the front of its own buffer, once the offset has grown past half of it.
    private func compact() {
        guard offset > capacity / 2 else { return }
        if ready > 0 {
            made.left.update(from: made.left + offset, count: ready)
            made.right.update(from: made.right + offset, count: ready)
        }
        steps = steps.compactMap { step in
            step.at + hop > offset ? (at: step.at - offset, source: step.source) : nil
        }
        offset = 0
    }
}
