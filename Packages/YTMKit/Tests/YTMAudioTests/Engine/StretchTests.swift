import Foundation
import Testing
@testable import YTMAudio

private let rate = 48_000.0

/// Stereo clicks at `bpm` from `offset` seconds: a burst of full-scale samples, as a drum's attack reads to the
/// beat detector.
private func clicks(_ bpm: Double, from offset: Double, for length: Double) -> (left: [Float], right: [Float]) {
    let frames = Int(length * rate)
    let period = 60 / bpm * rate
    var samples = [Float](repeating: 0, count: frames)
    var at = offset * rate
    while Int(at) < frames {
        let start = Int(at)
        for frame in start..<min(start + 240, frames) {
            samples[frame] = 0.8
        }
        at += period
    }
    return (samples, samples)
}

/// A sine at `hz`, `gain`, in both channels.
private func sine(_ hz: Double, _ length: Double, _ gain: Float, rate: Double = rate) -> (left: [Float], right: [Float]) {
    let samples = (0..<Int(length * rate)).map { frame in
        gain * Float(sin(2 * Double.pi * hz * Double(frame) / rate))
    }
    return (samples, samples)
}

/// Runs `samples` through the stretcher at `tempo`, giving the first `count` frames it makes, and what it says of
/// where they are in the item.
private func stretched(
    _ samples: (left: [Float], right: [Float]), count: Int, tempo: Double
) -> (left: [Float], right: [Float], sources: [Double]) {
    let stretch = Stretch(rate: rate)
    samples.left.withUnsafeBufferPointer { left in
        samples.right.withUnsafeBufferPointer { right in
            if let left = left.baseAddress, let right = right.baseAddress {
                stretch.push((left, right), count: samples.left.count)
            }
        }
    }
    var out = (left: [Float](), right: [Float]())
    var sources = [Double]()
    // A buffer at a time, as the engine asks, so the position is read as it would be played.
    while out.left.count < count {
        let wanted = min(4_096, count - out.left.count)
        let made = stretch.fill(wanted, rate: tempo)
        guard made > 0 else { break }
        sources.append(stretch.sourcePosition)
        let channels = stretch.channels
        out.left += Array(UnsafeBufferPointer(start: channels.left, count: made))
        out.right += Array(UnsafeBufferPointer(start: channels.right, count: made))
        stretch.consume(made)
    }
    return (out.left, out.right, sources)
}

/// Where the sound rises past `threshold`.
private func onsets(_ samples: [Float], above threshold: Float) -> [Int] {
    var found = [Int]()
    for index in 1..<samples.count where abs(samples[index]) >= threshold && abs(samples[index - 1]) < threshold {
        found.append(index)
    }
    return found
}

/// The mean distance between the onsets found, in seconds.
private func period(_ onsets: [Int]) -> Double? {
    guard onsets.count >= 3 else { return nil }
    let gaps = zip(onsets.dropFirst(), onsets).map { Double($0 - $1) }
    return gaps.reduce(0, +) / Double(gaps.count) / rate
}

/// How many times `samples` crosses zero upwards in `length` seconds from `from`.
private func zeroCrossings(_ samples: [Float], from: Int, length: Int) -> Int {
    var count = 0
    for index in (from + 1)..<min(from + length, samples.count) where samples[index - 1] < 0 && samples[index] >= 0 {
        count += 1
    }
    return count
}

struct StretchTests {
    /// At its own tempo a copy carries on the last exactly, so the sound is what came in.
    @Test func givesTheSoundBackAsItWasAtItsOwnTempo() {
        let input = sine(440, 3, 0.5)
        let output = stretched(input, count: input.left.count - 4_096, tempo: 1)
        let error = zip(output.left, input.left).map { abs($0 - $1) }.max() ?? .infinity
        #expect(error < 1e-4, "\(error) at its own tempo")
        let channels = zip(output.left, output.right).map { abs($0 - $1) }.max() ?? .infinity
        #expect(channels < 1e-6, "the same in both channels")
    }
    /// A note held while the tempo moves is still that note: the pitch is the item's, not the stretch's.
    @Test func holdsThePitchWhileItMovesTheTempo() {
        for tempo in [0.94, 0.967_742, 1.06] {
            let input = sine(440, 3, 0.5)
            let output = stretched(input, count: input.left.count - 8_192, tempo: tempo)
            let heard = Double(zeroCrossings(output.left, from: 4_800, length: 48_000))
            #expect(abs(heard - 440) < 3, "\(tempo): \(heard) Hz")
        }
    }

    /// A click track comes out at the tempo it was given, and on the item's own beat where the tempo is its own.
    @Test func movesAClickTrackToTheTempoItIsGiven() throws {
        let input = clicks(124, from: 0.11, for: 8)
        for tempo in [1.0, 120.0 / 124, 124.0 / 120] {
            let output = stretched(input, count: input.left.count - 8_192, tempo: tempo)
            let found = try #require(period(onsets(output.left, above: 0.3)))
            let expected = 60 / 124 / tempo
            #expect(abs(found - expected) / expected < 0.004, "\(tempo): \(found) s a beat, wanted \(expected)")
        }
    }

    /// A repeat at its own tempo finds the same sounds at the same frames, so nothing is gained or lost.
    @Test func keepsEveryFrameAtItsOwnTempo() {
        let input = clicks(120, from: 0.13, for: 4)
        let count = input.left.count - 8_192
        let output = stretched(input, count: count, tempo: 1)
        #expect(output.left.count == count)
        #expect(output.sources.first.map { $0 < 1_000 } ?? false, "\(output.sources.prefix(3))")
    }

    /// A sound in the middle stays in the middle: the same offset is taken for both channels.
    @Test func keepsACentredSoundCentred() {
        var left = clicks(120, from: 0.13, for: 6).left
        var right = left
        left[0] = 0.001
        right[0] = 0.001
        let output = stretched((left, right), count: left.count - 8_192, tempo: 0.95)
        let apart = zip(output.left, output.right).map { abs($0 - $1) }.max() ?? .infinity
        #expect(apart < 1e-6, "\(apart)")
    }

    /// A file at another rate is stretched by the same share of its own frames.
    @Test func movesTheTempoAtAnotherRate() throws {
        let other = 44_100.0
        let samples: [Float] = (0..<Int(8 * other)).map { frame in
            let position = Double(frame).truncatingRemainder(dividingBy: 24_000)
            return position < 240 ? 0.8 : 0
        }
        let stretch = Stretch(rate: other)
        samples.withUnsafeBufferPointer { buffer in
            if let base = buffer.baseAddress { stretch.push((base, base), count: samples.count) }
        }
        let made = stretch.fill(Int(3 * other), rate: 0.967_742)
        let output = Array(UnsafeBufferPointer(start: stretch.channels.left, count: made))
        let found = try #require(period(onsets(output, above: 0.3)))
        #expect(abs(found - 0.5 / 0.967_742) < 0.004, "\(found) s a beat at 44.1 kHz")
    }
}
