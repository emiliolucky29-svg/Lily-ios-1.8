import AVFoundation
import Testing
@testable import YTMAudio

/// The exact production render callback, with an explicit input pull, without the host's missing player AU.
struct SoundUnitStereoTests {
    @Test(arguments: [44_100.0, 48_000.0])
    func neutralRenderKeepsIndependentChannels(rate: Double) throws {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2))
        let unit = try SoundUnit(componentDescription: SoundUnit.component)
        try unit.inputBusses[0].setFormat(format)
        try unit.outputBusses[0].setFormat(format)
        unit.maximumFramesToRender = 4_096
        try unit.allocateRenderResources()
        defer { unit.deallocateRenderResources() }
        let input = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4_096))
        let output = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4_096))
        input.frameLength = 4_096
        output.frameLength = 4_096
        let channels = try #require(input.floatChannelData)
        let result = try #require(output.floatChannelData)
        for kind in 0..<6 {
            unit.change { $0.resets &+= 1 }
            for frame in 0..<4_096 {
                let a = Float(sin(Double(frame) * 0.043)) * 0.1
                let b = Float(sin(Double(frame) * 0.079)) * 0.1
                switch kind {
                case 0: (channels[0][frame], channels[1][frame]) = (a, 0)
                case 1: (channels[0][frame], channels[1][frame]) = (0, b)
                case 2: (channels[0][frame], channels[1][frame]) = (a, b)
                case 3: (channels[0][frame], channels[1][frame]) = (frame == 257 ? 0.25 : 0, frame == 733 ? -0.25 : 0)
                case 4: (channels[0][frame], channels[1][frame]) = (a, a)
                default: (channels[0][frame], channels[1][frame]) = (a, -a)
                }
            }
            var flags = AudioUnitRenderActionFlags()
            var time = AudioTimeStamp()
            time.mFlags = .sampleTimeValid
            time.mSampleTime = Double(kind * 4_096)
            let status = unit.internalRenderBlock(&flags, &time, 4_096, 0, output.mutableAudioBufferList, nil) { _, _, frames, _, into in
                let source = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input.audioBufferList))
                let destination = UnsafeMutableAudioBufferListPointer(into)
                for channel in 0..<2 {
                    guard let from = source[channel].mData, let to = destination[channel].mData else { return kAudioUnitErr_NoConnection }
                    to.copyMemory(from: from, byteCount: Int(frames) * MemoryLayout<Float>.size)
                }
                return noErr
            }
            #expect(status == noErr)
            // The unit declares one output latency, the measured stage's: the dry is delayed by exactly those frames,
            // so the buffer holds the delay and the whole render after it.
            let delay = Int((unit.latency * rate).rounded())
            var modelL = [Float](repeating: 0, count: 4_096)
            var modelR = [Float](repeating: 0, count: 4_096)
            for frame in 0..<(4_096 - delay) {
                modelL[delay + frame] = channels[0][frame]
                modelR[delay + frame] = channels[1][frame]
            }
            var maximum: Float = 0
            for frame in 0..<4_096 {
                maximum = max(maximum, abs(modelL[frame] - result[0][frame]), abs(modelR[frame] - result[1][frame]))
            }
            #expect(maximum < 1e-6, "pattern \(kind), \(rate) Hz, max error \(maximum), declared latency \(delay) frames")
        }
    }

    @Test(arguments: [true, false])
    func rejectsUnsupportedBufferLayouts(interleaved: Bool) throws {
        let unit = try SoundUnit(componentDescription: SoundUnit.component)
        let format = try #require(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: interleaved ? 2 : 1, interleaved: interleaved))
        do {
            try unit.inputBusses[0].setFormat(format)
            try unit.outputBusses[0].setFormat(format)
            #expect(throws: (any Error).self) { try unit.allocateRenderResources() }
        } catch {
            // Refusal by the bus itself is equally valid; no unsupported format may reach the render block.
            #expect((error as NSError).code == Int(kAudioUnitErr_FormatNotSupported))
        }
    }
}
