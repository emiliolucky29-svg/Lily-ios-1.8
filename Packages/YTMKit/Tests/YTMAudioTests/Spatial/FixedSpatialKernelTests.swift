import AVFoundation
import Testing
@testable import YTMAudio

/// R5's portable kernel, and the production SoundUnit path that hosts it. No Apple response is measured here.
struct FixedSpatialKernelTests {
    private func process(_ kernel: FixedSpatialKernel, _ left: [Float], _ right: [Float], enabled: Bool = true)
        -> (left: [Float], right: [Float]) {
        var l = left
        var r = right
        let dry = left
        left.withUnsafeBufferPointer { a in right.withUnsafeBufferPointer { b in
            l.withUnsafeMutableBufferPointer { c in r.withUnsafeMutableBufferPointer { d in
                kernel.process(rawLeft: a, rawRight: b, left: c, right: d, enabled: enabled, balance: 0)
            } }
        } }
        _ = dry
        return (l, r)
    }

    private func warm(_ kernel: FixedSpatialKernel, rate: Double) {
        _ = process(kernel, [Float](repeating: 0, count: Int(rate / 10)), [Float](repeating: 0, count: Int(rate / 10)))
        kernel.reset()
    }

    @Test(arguments: [44_100.0, 48_000.0])
    func disabledPassesSamplesUntouched(rate: Double) {
        let kernel = FixedSpatialKernel(sampleRate: rate)
        let left = (0..<512).map { Float(sin(Double($0) * 0.05)) * 0.25 }
        let right = (0..<512).map { Float(cos(Double($0) * 0.03)) * 0.2 }
        let output = process(kernel, left, right, enabled: false)
        #expect(output.left == left)
        #expect(output.right == right)
        #expect(kernel.wetFrames == 0)
        #expect(kernel.latencyFrames == 0)
    }

    @Test func impulseOnOneSideReachesTheOtherEarLater() throws {
        let kernel = FixedSpatialKernel(sampleRate: 48_000)
        warm(kernel, rate: 48_000)
        let delay = kernel.interauralDelayFrames
        #expect(delay > 1 && delay < 20, "a ~±30° source implies a small interaural delay, got \(delay)")
        var left = [Float](repeating: 0, count: 2_048)
        left[128] = 0.25
        let output = process(kernel, left, [Float](repeating: 0, count: 2_048))
        let nearPeak = output.left.enumerated().max { abs($0.element) < abs($1.element) }
        let farPeak = output.right.enumerated().max { abs($0.element) < abs($1.element) }
        let a = try #require(nearPeak)
        let b = try #require(farPeak)
        #expect(a.offset < b.offset, "far ear must arrive later: near \(a.offset), far \(b.offset)")
        #expect(Double(b.offset - a.offset) == delay.rounded(), "integer delay matches the model")
        #expect(abs(b.element) < abs(a.element), "far ear must be quieter than the near ear")
        #expect(output.right.contains { abs($0) > 0 }, "no ear may be silently dropped")
    }

    @Test func monoInputStaysCentred() {
        let kernel = FixedSpatialKernel(sampleRate: 48_000)
        warm(kernel, rate: 48_000)
        let tone = (0..<4_800).map { Float(sin(2 * .pi * 440 * Double($0) / 48_000)) * 0.1 }
        let output = process(kernel, tone, tone)
        let difference = zip(output.left, output.right).map { abs($0 - $1) }.max() ?? 1
        #expect(difference < 1e-6, "identical channels must stay identical, max difference \(difference)")
    }

    @Test func boundedInputStaysUnderFullScale() {
        let kernel = FixedSpatialKernel(sampleRate: 48_000)
        warm(kernel, rate: 48_000)
        let loud = [Float](repeating: 1, count: 4_800)
        let inverted = loud.map { -$0 }
        #expect(process(kernel, loud, loud).left.map { abs($0) }.max() ?? 0 <= 1)
        #expect(process(kernel, loud, inverted).left.map { abs($0) }.max() ?? 0 <= 1)
    }

    @Test func nonFiniteInputIsRejectedWithoutContaminatingState() {
        let kernel = FixedSpatialKernel(sampleRate: 44_100)
        warm(kernel, rate: 44_100)
        var left = [Float](repeating: 0.1, count: 256)
        left[3] = .nan
        left[9] = .infinity
        let output = process(kernel, left, [Float](repeating: 0.1, count: 256))
        #expect(!output.left.contains { !$0.isFinite })
        #expect(!output.right.contains { !$0.isFinite })
        #expect(kernel.rejectedSamples == 2)
    }

    @Test func seekResetClearsHistory() {
        let kernel = FixedSpatialKernel(sampleRate: 48_000)
        warm(kernel, rate: 48_000)
        _ = process(kernel, [Float](repeating: 0.3, count: 512), [Float](repeating: 0.3, count: 512))
        kernel.reset()
        let silence = process(kernel, [Float](repeating: 0, count: 64), [Float](repeating: 0, count: 64))
        #expect(silence.left.map { abs($0) }.max() == 0)
        #expect(silence.right.map { abs($0) }.max() == 0)
    }

    @Test func noUpmixAndOneCommonGainForBothEars() {
        let kernel = FixedSpatialKernel(sampleRate: 48_000)
        let responses = kernel.impulseResponses()
        #expect(responses.count == 4)
        #expect(responses[0] == responses[3] && responses[1] == responses[2], "symmetric ears")
        #expect(kernel.taps >= 64)
        #expect(kernel.gain > 0 && kernel.gain <= 1)
    }

    /// The production render callback, with the preset engaged: raw samples are copied before the legacy branch.
    @Test func soundUnitRendersThroughTheKernelWhenEngaged() throws {
        let rate = 48_000.0
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2))
        let unit = try SoundUnit(componentDescription: SoundUnit.component)
        try unit.inputBusses[0].setFormat(format)
        try unit.outputBusses[0].setFormat(format)
        unit.maximumFramesToRender = 1_024
        try unit.allocateRenderResources()
        defer { unit.deallocateRenderResources() }
        unit.change { ($0.spatialRequested, $0.spatialRouteEligible) = (true, true) }
        let input = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1_024))
        let output = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1_024))
        input.frameLength = 1_024
        output.frameLength = 1_024
        let source = try #require(input.floatChannelData)
        let result = try #require(output.floatChannelData)
        for frame in 0..<1_024 {
            source[0][frame] = frame == 100 ? 0.25 : 0
            source[1][frame] = 0
        }
        var time = AudioTimeStamp()
        time.mFlags = .sampleTimeValid
        for block in 0..<6 {
            time.mSampleTime = Double(block * 1_024)
            var flags = AudioUnitRenderActionFlags()
            let status = unit.internalRenderBlock(&flags, &time, 1_024, 0, output.mutableAudioBufferList, nil) { _, _, frames, _, into in
                let from = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input.audioBufferList))
                let to = UnsafeMutableAudioBufferListPointer(into)
                for channel in 0..<2 {
                    guard let a = from[channel].mData, let b = to[channel].mData else { return kAudioUnitErr_NoConnection }
                    b.copyMemory(from: a, byteCount: Int(frames) * 4)
                }
                return noErr
            }
            #expect(status == noErr)
        }
        let right = (0..<1_024).map { abs(result[1][$0]) }.max() ?? 0
        #expect(right > 0, "engaged kernel must put the impulse into the other ear too")
        #expect(unit.spatialDescription.contains("spatial.state=processed"))
    }
}
