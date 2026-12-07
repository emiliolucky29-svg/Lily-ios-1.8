import AVFoundation
import CoreMedia
import Foundation

public enum SpatialProbeFailure: Error, Sendable {
    case pcmFormat
    case referenceFile
}

/// The stereo signal the new probe routes play. Both of them are handed the same samples, generated here rather than
/// taken from a song: comparing a renderer with a player on different audio would answer nothing, and a stream's own
/// format may be Opus in WebM, which neither route takes.
///
/// It is made to make a spatial treatment audible: a wide bed whose two sides differ, and a short ping that alternates
/// left and right, so a fixed or head-tracked rendering has something to place. Everything is a whole number of cycles
/// over the file, so it loops with no click at the seam.
public enum SpatialProbeReference {
    public static let sampleRate = 48_000.0
    public static let durationSeconds = 16.0
    /// Whole frames, so the loop point falls on a sample.
    public static let frames = Int(sampleRate * durationSeconds)
    public static let channelCount: AVAudioChannelCount = 2
    public static let bytesPerFrame = MemoryLayout<Float>.size * Int(channelCount)
    /// 100 ms, the unit both routes hand over: long enough for the renderer, short enough to keep its queue tight.
    public static let chunkFrames = 4_800
    /// 56 bytes of header: RIFF, fmt, fact and the data chunk's own header.
    public static let waveHeaderBytes = 56
    public static let waveBytes = waveHeaderBytes + frames * bytesPerFrame

    /// Interleaved left/right, `count` frames from `start`, wrapping at the end of the file.
    public static func samples(startingAt start: Int, count: Int) -> [Float] {
        guard count > 0 else { return [] }
        var output = [Float](repeating: 0, count: count * Int(channelCount))
        let twoPi = 2 * Double.pi
        let start = ((start % frames) + frames) % frames
        for index in 0..<count {
            let time = Double((start + index) % frames) / sampleRate
            var left = 0.0
            var right = 0.0
            for partial in partials {
                let swell = 0.55 + 0.45 * sin(twoPi * partial.swell * time + partial.swellPhase)
                let value = partial.level * swell * sin(twoPi * partial.frequency * time + partial.phase)
                left += value * partial.left
                right += value * partial.right
            }
            // The ping moves from side to side every two seconds; the clave stays in front, for the head's own turn.
            let ping = pulse(at: time, offset: 1, spacing: 2, length: 0.45, frequency: 1_500, alternate: true, level: 0.55)
            let clave = pulse(at: time, offset: 2, spacing: 4, length: 0.3, frequency: 750, alternate: false, level: 0.35)
            let angle = (ping.pan + 1) * .pi / 4
            left += ping.value * cos(angle) + clave.value * cos(.pi / 4)
            right += ping.value * sin(angle) + clave.value * sin(.pi / 4)
            // 0.42 leaves a peak around -6 dBFS: loud enough to judge, with no limiter in the way.
            output[index * 2] = Float(min(max(left * 0.42, -0.98), 0.98))
            output[index * 2 + 1] = Float(min(max(right * 0.42, -0.98), 0.98))
        }
        return output
    }

    /// One pulse train: a decaying tone every `spacing` seconds from `offset`, panned by slot when `alternate`.
    private static func pulse(
        at time: Double, offset: Double, spacing: Double, length: Double, frequency: Double, alternate: Bool, level: Double
    ) -> (value: Double, pan: Double) {
        let shifted = time - offset
        guard shifted >= 0, shifted < durationSeconds else { return (0, 0) }
        let slot = Int(shifted / spacing)
        let since = shifted - Double(slot) * spacing
        guard since < length else { return (0, 0) }
        let envelope = min(1, since / 0.006) * exp(-9 * since)
        let pan = alternate ? (slot % 2 == 0 ? -0.86 : 0.86) : 0
        return (level * envelope * sin(2 * .pi * frequency * since), pan)
    }

    private struct Partial {
        let frequency: Double
        let level: Double
        /// The gain each side gives it, which is what makes the bed wider than two mono copies.
        let left: Double
        let right: Double
        /// Whole cycles over the file, so the loop is seamless.
        let swell: Double
        let swellPhase: Double
        let phase: Double
    }

    /// A minor nine: every frequency and swell is a multiple of 1/16 Hz, so 16 s holds whole cycles of each.
    private static let partials: [Partial] = [
        .init(frequency: 110, level: 0.19, left: 0.95, right: 0.55, swell: 0.0625, swellPhase: 0, phase: 0),
        .init(frequency: 164.8125, level: 0.16, left: 0.45, right: 0.95, swell: 0.125, swellPhase: 1.1, phase: 0.7),
        .init(frequency: 220, level: 0.13, left: 0.7, right: 0.7, swell: 0.0625, swellPhase: 2.2, phase: 1.9),
        .init(frequency: 329.625, level: 0.09, left: 0.9, right: 0.25, swell: 0.125, swellPhase: 3.0, phase: 2.6),
    ]

    // MARK: - The buffer a renderer takes

    /// Interleaved 32-bit float stereo at 48 kHz, tagged `Stereo`: the two channels and the layout a renderer needs to
    /// treat the content as stereo rather than as unknown two-channel audio.
    public static func makeFormatDescription() -> CMAudioFormatDescription? {
        var asbd = AudioStreamBasicDescription(
            mSampleRate: sampleRate,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
            mBytesPerPacket: UInt32(bytesPerFrame),
            mFramesPerPacket: 1,
            mBytesPerFrame: UInt32(bytesPerFrame),
            mChannelsPerFrame: channelCount,
            mBitsPerChannel: 32,
            mReserved: 0
        )
        var layout = AudioChannelLayout()
        layout.mChannelLayoutTag = kAudioChannelLayoutTag_Stereo
        return withUnsafePointer(to: &asbd) { asbd in
            withUnsafePointer(to: &layout) { layout in
                var description: CMAudioFormatDescription?
                let status = CMAudioFormatDescriptionCreate(
                    allocator: kCFAllocatorDefault, asbd: asbd,
                    layoutSize: MemoryLayout<AudioChannelLayout>.size, layout: layout,
                    magicCookieSize: 0, magicCookie: nil, extensions: nil,
                    formatDescriptionOut: &description
                )
                return status == noErr ? description : nil
            }
        }
    }

    /// A CMSampleBuffer holding `pcm` at `presentationTime`. CoreMedia copies the samples into its own block, so the
    /// caller's array is free the moment this returns.
    public static func makeSampleBuffer(
        pcm: [Float], presentationTime: CMTime, format: CMAudioFormatDescription
    ) -> CMSampleBuffer? {
        let byteCount = pcm.count * MemoryLayout<Float>.size
        guard byteCount > 0, pcm.count % Int(channelCount) == 0 else { return nil }
        var block: CMBlockBuffer?
        let created = CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: byteCount,
            blockAllocator: kCFAllocatorDefault, customBlockSource: nil, offsetToData: 0,
            dataLength: byteCount, flags: 0, blockBufferOut: &block
        )
        guard created == kCMBlockBufferNoErr, let block else { return nil }
        let copied = pcm.withUnsafeBytes { raw -> OSStatus in
            guard let base = raw.baseAddress else { return kCMBlockBufferBadPointerParameterErr }
            return CMBlockBufferReplaceDataBytes(
                with: base, blockBuffer: block, offsetIntoDestination: 0, dataLength: byteCount
            )
        }
        guard copied == kCMBlockBufferNoErr else { return nil }
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: CMTimeScale(sampleRate)),
            presentationTimeStamp: presentationTime,
            decodeTimeStamp: .invalid
        )
        var sampleSize = bytesPerFrame
        var sampleBuffer: CMSampleBuffer?
        let made = CMSampleBufferCreate(
            allocator: kCFAllocatorDefault, dataBuffer: block, dataReady: true,
            makeDataReadyCallback: nil, refcon: nil, formatDescription: format,
            sampleCount: pcm.count / Int(channelCount),
            sampleTimingEntryCount: 1, sampleTimingArray: &timing,
            sampleSizeEntryCount: 1, sampleSizeArray: &sampleSize,
            sampleBufferOut: &sampleBuffer
        )
        return made == noErr ? sampleBuffer : nil
    }

    // MARK: - The same audio as a file, for AVPlayer

    /// 32-bit float stereo WAV, the file format that holds exactly the samples handed to the renderer.
    public static func writeWaveFile(to url: URL) throws {
        var header = Data()
        header.append(contentsOf: Array("RIFF".utf8))
        header.appendLittleEndian(UInt32(48 + frames * bytesPerFrame))
        header.append(contentsOf: Array("WAVE".utf8))
        header.append(contentsOf: Array("fmt ".utf8))
        header.appendLittleEndian(UInt32(16))
        header.appendLittleEndian(UInt16(3)) // WAVE_FORMAT_IEEE_FLOAT
        header.appendLittleEndian(UInt16(channelCount))
        header.appendLittleEndian(UInt32(sampleRate))
        header.appendLittleEndian(UInt32(sampleRate) * UInt32(bytesPerFrame))
        header.appendLittleEndian(UInt16(bytesPerFrame))
        header.appendLittleEndian(UInt16(32))
        // Non-PCM formats carry their sample count in a fact chunk; players are happier with it there.
        header.append(contentsOf: Array("fact".utf8))
        header.appendLittleEndian(UInt32(4))
        header.appendLittleEndian(UInt32(frames))
        header.append(contentsOf: Array("data".utf8))
        header.appendLittleEndian(UInt32(frames * bytesPerFrame))

        FileManager.default.createFile(atPath: url.path, contents: nil)
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.write(contentsOf: header)
        var frame = 0
        while frame < frames {
            let count = min(sampleRate > 0 ? Int(sampleRate) : chunkFrames, frames - frame)
            let block = samples(startingAt: frame, count: count)
            try block.withUnsafeBytes { raw in
                try handle.write(contentsOf: Data(raw))
            }
            frame += count
        }
    }

    /// Written once into the app's caches and kept: a route is started more than once per test.
    public static func makeWaveFile() throws -> URL {
        let directory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SpatialProbe", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("stereo-reference-16s.wav")
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? nil
        if size == waveBytes { return url }
        try writeWaveFile(to: url)
        return url
    }
}

private extension Data {
    mutating func appendLittleEndian<T: FixedWidthInteger>(_ value: T) {
        var value = value.littleEndian
        Swift.withUnsafeBytes(of: &value) { append(contentsOf: $0) }
    }
}
