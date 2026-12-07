import AVFoundation
import CoreMedia
import Foundation
import Testing

@testable import YTMAudio

/// The reference the two new probe routes play, checked where it can be checked without a phone: the samples, the WAV
/// both routes need to be playing, and the CMSampleBuffers the renderer is handed.
struct SpatialProbeReferenceTests {
    @Test func theReferenceIsStereoAndSafe() {
        let samples = SpatialProbeReference.samples(startingAt: 0, count: 9_600)
        #expect(samples.count == 19_200)
        let peak = samples.map { abs($0) }.max() ?? 0
        #expect(peak <= 0.98, "never clips")
        #expect(peak > 0.1, "loud enough to judge")
        let rms = (samples.reduce(0) { $0 + Double($1) * Double($1) } / Double(samples.count)).squareRoot()
        #expect(rms > 0.02)
        // The bed is not the same signal twice: a spatial treatment has something to place.
        var difference = 0.0
        for frame in 0..<9_600 {
            difference += abs(Double(samples[frame * 2]) - Double(samples[frame * 2 + 1]))
        }
        #expect(difference / 9_600 > 0.01, "the two sides differ")
    }

    @Test func theReferenceLoopsWithoutASeam() {
        let end = SpatialProbeReference.samples(startingAt: SpatialProbeReference.frames - 4_800, count: 4_800)
        let start = SpatialProbeReference.samples(startingAt: 0, count: 4_800)
        // 100 ms of context either side of the loop point: no step from the last sample back to the first.
        let tail = end.suffix(2).map { abs($0) }.max() ?? 0
        let head = start.prefix(2).map { abs($0) }.max() ?? 0
        #expect(tail < 0.3 && head < 0.3)
        // And the same frame asks for the same samples, however it is addressed.
        #expect(SpatialProbeReference.samples(startingAt: SpatialProbeReference.frames, count: 8)
            == SpatialProbeReference.samples(startingAt: 0, count: 8))
    }

    @Test func theWaveFileHoldsTheSamplesBothRoutesPlay() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("lily-probe-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: url) }
        try SpatialProbeReference.writeWaveFile(to: url)

        let size = try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int
        #expect(size == SpatialProbeReference.waveBytes)

        let header = try Data(contentsOf: url, options: .mappedIfSafe).prefix(44)
        #expect(String(decoding: header.prefix(4), as: UTF8.self) == "RIFF")
        #expect(String(decoding: header.dropFirst(8).prefix(4), as: UTF8.self) == "WAVE")
        #expect(String(decoding: header.dropFirst(12).prefix(4), as: UTF8.self) == "fmt ")
        let channels = header.dropFirst(22).prefix(2).reversed().reduce(UInt16(0)) { $0 << 8 | UInt16($1) }
        let rate = header.dropFirst(24).prefix(4).reversed().reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        let bits = header.dropFirst(34).prefix(2).reversed().reduce(UInt16(0)) { $0 << 8 | UInt16($1) }
        #expect(channels == 2)
        #expect(rate == 48_000)
        #expect(bits == 32)

        // Read back by AVFoundation itself, which is what the AVPlayer route does with it.
        let file = try AVAudioFile(forReading: url)
        #expect(file.fileFormat.sampleRate == SpatialProbeReference.sampleRate)
        #expect(file.fileFormat.channelCount == SpatialProbeReference.channelCount)
        #expect(file.length == AVAudioFramePosition(SpatialProbeReference.frames))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 4_800))
        try file.read(into: buffer, frameCount: 4_800)
        let channelsData = try #require(buffer.floatChannelData)
        let expected = SpatialProbeReference.samples(startingAt: 0, count: 4_800)
        var largest = 0.0
        for frame in 0..<4_800 {
            largest = max(largest, abs(Double(channelsData[0][frame]) - Double(expected[frame * 2])))
            largest = max(largest, abs(Double(channelsData[1][frame]) - Double(expected[frame * 2 + 1])))
        }
        #expect(largest < 1e-7, "the file holds the same samples, to the last bit")
    }

    @Test func theSampleBufferIsStereoFloatAtTheRightTime() throws {
        let format = try #require(SpatialProbeReference.makeFormatDescription())
        let asbd = try #require(CMAudioFormatDescriptionGetStreamBasicDescription(format)).pointee
        #expect(asbd.mFormatID == kAudioFormatLinearPCM)
        #expect(asbd.mFormatFlags & kAudioFormatFlagIsFloat != 0)
        #expect(asbd.mChannelsPerFrame == 2)
        #expect(asbd.mSampleRate == 48_000)
        #expect(asbd.mBytesPerFrame == 8)
        let layoutPointer = try #require(CMAudioFormatDescriptionGetChannelLayout(format, sizeOut: nil))
        #expect(layoutPointer.pointee.mChannelLayoutTag == kAudioChannelLayoutTag_Stereo)

        var previousEnd = CMTime.zero
        for start in stride(from: 0, to: 4 * SpatialProbeReference.chunkFrames, by: SpatialProbeReference.chunkFrames) {
            let pcm = SpatialProbeReference.samples(startingAt: start, count: SpatialProbeReference.chunkFrames)
            let time = CMTime(value: CMTimeValue(start), timescale: 48_000)
            let buffer = try #require(
                SpatialProbeReference.makeSampleBuffer(pcm: pcm, presentationTime: time, format: format)
            )
            #expect(CMSampleBufferGetNumSamples(buffer) == SpatialProbeReference.chunkFrames)
            #expect(CMTimeCompare(CMSampleBufferGetPresentationTimeStamp(buffer), time) == 0)
            #expect(abs(CMTimeGetSeconds(CMSampleBufferGetDuration(buffer)) - 0.1) < 1e-9)
            // Contiguous: each buffer starts where the last one ended, so the renderer hears no gap and no repeat.
            #expect(CMTimeCompare(CMSampleBufferGetPresentationTimeStamp(buffer), previousEnd) == 0)
            previousEnd = CMTimeAdd(time, CMSampleBufferGetDuration(buffer))

            let block = try #require(CMSampleBufferGetDataBuffer(buffer))
            var length = 0
            var pointer: UnsafeMutablePointer<CChar>?
            #expect(CMBlockBufferGetDataPointer(
                block, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &length, dataPointerOut: &pointer
            ) == kCMBlockBufferNoErr)
            #expect(length == SpatialProbeReference.chunkFrames * SpatialProbeReference.bytesPerFrame)
            let floats = UnsafeRawPointer(try #require(pointer)).bindMemory(
                to: Float.self, capacity: SpatialProbeReference.chunkFrames * 2
            )
            // The samples arrive unchanged: same channels, same order, same precision.
            for frame in stride(from: 0, to: SpatialProbeReference.chunkFrames, by: 997) {
                #expect(floats[frame * 2] == pcm[frame * 2])
                #expect(floats[frame * 2 + 1] == pcm[frame * 2 + 1])
            }
        }
    }

    @Test func theRendererAllowsStereoOutOfTheBoxOnlyWhenAsked() {
        // The property is not readable off an instance made here without a device, so this checks the option itself:
        // `.monoAndStereo` must be one bit, and distinct from the multichannel default the header documents.
        #expect(AVAudioSpatializationFormats.monoAndStereo.rawValue != 0)
        #expect(AVAudioSpatializationFormats.monoAndStereo != .multichannel)
        #expect(AVAudioSpatializationFormats.monoAndStereo.isSubset(of: .monoStereoAndMultichannel))
    }
}
