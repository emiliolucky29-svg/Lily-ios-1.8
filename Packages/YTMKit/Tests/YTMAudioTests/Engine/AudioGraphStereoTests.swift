import AVFoundation
import Testing
@testable import YTMAudio

/// Exercises the production graph without depending on an encoder being installed on the test Mac.
@Suite(.serialized) struct AudioGraphStereoTests {
    enum Signal: CaseIterable {
        case left
        case right
        case different
        case impulses
        case correlated
        case side
    }

    private func signal(_ kind: Signal, count: Int) -> (left: [Float], right: [Float]) {
        let tone = (0..<count).map { Float(sin(Double($0) * 0.043)) * 0.1 }
        let other = (0..<count).map { Float(sin(Double($0) * 0.079)) * 0.1 }
        let zero = [Float](repeating: 0, count: count)
        switch kind {
        case .left: return (tone, zero)
        case .right: return (zero, tone)
        case .different: return (tone, other)
        case .correlated: return (tone, tone)
        case .side: return (tone, tone.map { -$0 })
        case .impulses:
            var left = zero, right = zero
            left[257] = 0.25
            right[733] = -0.25
            return (left, right)
        }
    }

    private func render(_ input: (left: [Float], right: [Float]), mode: AudioDiagnosticGraph, rate: Double, block: Int = 512) throws -> (left: [Float], right: [Float]) {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2))
        let graph = AudioGraph(offlineFormat: format, diagnosticMode: mode)
        defer { graph.engine.stop() }
        #expect(graph.connectPlayer(format))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(input.left.count)))
        buffer.frameLength = buffer.frameCapacity
        let channels = try #require(buffer.floatChannelData)
        for frame in input.left.indices {
            channels[0][frame] = input.left[frame]
            channels[1][frame] = input.right[frame]
        }
        // B must be neutral even when the caller's saved settings are not.
        if mode == .neutral {
            graph.setEqualiser(enabled: true, gains: Array(repeating: 6, count: 10))
            graph.setStereo(crossfeed: true, widen: true, mono: true, balance: 1)
        }
        graph.player.scheduleBuffer(buffer)
        #expect(graph.start())
        #expect(graph.play())
        let out = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(block)))
        var left: [Float] = [], right: [Float] = []
        while left.count < input.left.count {
            let count = min(block, input.left.count - left.count)
            let status = try graph.engine.renderOffline(AVAudioFrameCount(count), to: out)
            try #require(status == .success)
            let data = try #require(out.floatChannelData)
            try #require(out.frameLength == count)
            left.append(contentsOf: UnsafeBufferPointer(start: data[0], count: count))
            right.append(contentsOf: UnsafeBufferPointer(start: data[1], count: count))
        }
        return (left, right)
    }

    private static var hasApplePlayer: Bool {
        var description = AudioComponentDescription(
            componentType: kAudioUnitType_Generator, componentSubType: kAudioUnitSubType_ScheduledSoundPlayer,
            componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0
        )
        return AudioComponentFindNext(nil, &description) != nil
    }

    @Test(.enabled(if: hasApplePlayer, "Apple scheduled-player Audio Unit unavailable on this host"), arguments: [44_100.0, 48_000.0], Signal.allCases)
    func neutralGraphPreservesStereo(rate: Double, signal kind: Signal) throws {
        let input = signal(kind, count: 4_096)
        for mode in AudioDiagnosticGraph.allCases {
            let output = try render(input, mode: mode, rate: rate)
            let error = zip(input.left, output.left).map { abs($0 - $1) }
                + zip(input.right, output.right).map { abs($0 - $1) }
            #expect((error.max() ?? 1) < 1e-6, "\(mode) rate=\(rate), no channel swap, leak or side loss below limiter threshold")
        }
    }

    @Test(.enabled(if: hasApplePlayer, "Apple scheduled-player Audio Unit unavailable on this host"))
    func blockSizeDoesNotChangeTheSignal() throws {
        let input = signal(.different, count: 4_096)
        let a = try render(input, mode: .standard, rate: 48_000, block: 127)
        let b = try render(input, mode: .standard, rate: 48_000, block: 512)
        #expect(a.left == b.left && a.right == b.right)
    }

    @Test func diagnosticLogIsBoundedAndOptIn() {
        AudioDiagnostics.start()
        for index in 0..<300 { AudioDiagnostics.record("event \(index)") }
        #expect(AudioDiagnostics.report().split(separator: "\n").count == 256)
        #expect(!AudioDiagnostics.report().contains("event 0\n"))
        AudioDiagnostics.stop()
        let stopped = AudioDiagnostics.report()
        AudioDiagnostics.record("must not be recorded")
        #expect(AudioDiagnostics.report() == stopped)
    }
}
