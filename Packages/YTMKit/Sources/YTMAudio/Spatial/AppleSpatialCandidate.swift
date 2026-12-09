import AudioToolbox
import AVFoundation
import Foundation

/// R2 laboratory host of the public AUSpatialMixer. Never opens a device or changes the playback graph.
/// Its output is evidence about this host/OS, not proof of iPhone or Apple Music equivalence.
public final class AppleSpatialCandidate {
    public struct Failure: Error, CustomStringConvertible {
        public let operation: String
        public let status: OSStatus?
        public var description: String {
            if let status { return "\(operation): OSStatus \(status)" }
            return "\(operation): no OSStatus (host validation or component lookup)"
        }
    }

    private final class Input {
        let samples: UnsafeMutablePointer<Float>
        let capacity: Int
        let channels: Int
        var frames = 0
        init(capacity: Int, channels: Int) {
            self.capacity = capacity
            self.channels = channels
            samples = .allocate(capacity: capacity * channels)
            samples.initialize(repeating: 0, count: capacity * channels)
        }
        deinit { samples.deallocate() }
    }

    private let unit: AudioUnit
    private let input: Input
    private let output: UnsafeMutableAudioBufferListPointer
    private let storage: UnsafeMutablePointer<Float>
    private var sampleTime = 0.0
    private var initialized = false
    public private(set) var properties: [String: String] = [:]
    public let sampleRate: Double
    public let channels: Int
    public let capacity: Int

    private let diagnostic: ((String) -> Void)?

    public init(sampleRate: Double = 48_000, multichannel: Bool = false, capacity: Int = 2_048,
                diagnostic: ((String) -> Void)? = nil) throws {
        guard sampleRate.isFinite, sampleRate > 0, capacity > 0, capacity <= 65_536 else {
            throw Failure(operation: "invalid sampleRate/capacity", status: nil)
        }
        self.diagnostic = diagnostic
        self.sampleRate = sampleRate
        self.capacity = capacity
        channels = multichannel ? 6 : 2
        input = Input(capacity: capacity, channels: channels)
        output = AudioBufferList.allocate(maximumBuffers: 2)
        storage = .allocate(capacity: capacity * 2)
        storage.initialize(repeating: 0, count: capacity * 2)
        var description = AudioComponentDescription(componentType: kAudioUnitType_Mixer,
            componentSubType: kAudioUnitSubType_SpatialMixer, componentManufacturer: kAudioUnitManufacturer_Apple,
            componentFlags: 0, componentFlagsMask: 0)
        diagnostic?("lookup requested: \(Self.describe(description))")
        guard let component = AudioComponentFindNext(nil, &description) else {
            storage.deallocate()
            free(output.unsafeMutablePointer)
            throw Failure(operation: "AudioComponentFindNext returned nil for \(Self.describe(description))", status: nil)
        }
        diagnostic?("AudioComponentFindNext found component")
        var instance: AudioUnit?
        let created = AudioComponentInstanceNew(component, &instance)
        diagnostic?("AudioComponentInstanceNew: OSStatus \(created), instancePresent=\(instance != nil)")
        guard created == noErr, let instance else {
            storage.deallocate()
            free(output.unsafeMutablePointer)
            throw Failure(operation: "AudioComponentInstanceNew", status: created)
        }
        unit = instance
        do {
            try set(kAudioUnitProperty_ElementCount, scope: kAudioUnitScope_Input, value: UInt32(1))
            try format(channels: channels, scope: kAudioUnitScope_Input,
                       layout: multichannel ? kAudioChannelLayoutTag_MPEG_5_1_A : kAudioChannelLayoutTag_Stereo)
            try format(channels: 2, scope: kAudioUnitScope_Output, layout: kAudioChannelLayoutTag_Stereo)
            try set(kAudioUnitProperty_MaximumFramesPerSlice, value: UInt32(capacity))
            try set(kAudioUnitProperty_SpatializationAlgorithm, scope: kAudioUnitScope_Input,
                    value: AUSpatializationAlgorithm.spatializationAlgorithm_UseOutputType.rawValue)
            try set(kAudioUnitProperty_SpatialMixerSourceMode, scope: kAudioUnitScope_Input,
                    value: AUSpatialMixerSourceMode.spatialMixerSourceMode_AmbienceBed.rawValue)
            try set(kAudioUnitProperty_SpatialMixerOutputType,
                    value: AUSpatialMixerOutputType.spatialMixerOutputType_Headphones.rawValue)
            try set(kAudioUnitProperty_SpatialMixerEnableHeadTracking, value: UInt32(0))
            try set(kAudioUnitProperty_SpatialMixerPersonalizedHRTFMode,
                    value: AUSpatialMixerPersonalizedHRTFMode.off.rawValue)
            try set(kAudioUnitProperty_UsesInternalReverb, value: UInt32(0))
            for parameter in [kSpatialMixerParam_Azimuth, kSpatialMixerParam_Elevation] {
                try check(AudioUnitSetParameter(unit, parameter, kAudioUnitScope_Input, 0, 0, 0), "neutral orientation")
            }
            var callback = AURenderCallbackStruct(inputProc: { context, _, _, _, frames, data in
                let source = Unmanaged<Input>.fromOpaque(context).takeUnretainedValue()
                guard let data, frames <= source.frames else { return kAudioUnitErr_TooManyFramesToProcess }
                let buffers = UnsafeMutableAudioBufferListPointer(data)
                guard buffers.count == source.channels else { return kAudioUnitErr_FormatNotSupported }
                for channel in 0..<source.channels {
                    buffers[channel].mNumberChannels = 1
                    buffers[channel].mDataByteSize = frames * 4
                    let from = source.samples + channel * source.capacity
                    if let into = buffers[channel].mData {
                        into.copyMemory(from: from, byteCount: Int(frames) * 4)
                    } else {
                        buffers[channel].mData = UnsafeMutableRawPointer(from)
                    }
                }
                return noErr
            }, inputProcRefCon: Unmanaged.passUnretained(input).toOpaque())
            try check(AudioUnitSetProperty(unit, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input,
                                            0, &callback, UInt32(MemoryLayout.size(ofValue: callback))), "input callback")
            try check(AudioUnitInitialize(unit), "initialize")
            initialized = true
            for (name, id, scope) in [
                ("algorithm", kAudioUnitProperty_SpatializationAlgorithm, kAudioUnitScope_Input),
                ("sourceMode", kAudioUnitProperty_SpatialMixerSourceMode, kAudioUnitScope_Input),
                ("outputType", kAudioUnitProperty_SpatialMixerOutputType, kAudioUnitScope_Global),
                ("headTracking", kAudioUnitProperty_SpatialMixerEnableHeadTracking, kAudioUnitScope_Global),
                ("personalized", kAudioUnitProperty_SpatialMixerAnyInputIsUsingPersonalizedHRTF, kAudioUnitScope_Global),
                ("maxFrames", kAudioUnitProperty_MaximumFramesPerSlice, kAudioUnitScope_Global),
            ] {
                var value: UInt32 = 0
                var size = UInt32(MemoryLayout<UInt32>.size)
                let status = AudioUnitGetProperty(unit, id, scope, 0, &value, &size)
                properties[name] = status == noErr ? String(value) : "unknown (\(status))"
            }
        } catch {
            AudioComponentInstanceDispose(unit)
            storage.deallocate()
            free(output.unsafeMutablePointer)
            throw error
        }
    }

    deinit {
        if initialized { AudioUnitUninitialize(unit) }
        AudioComponentInstanceDispose(unit)
        storage.deallocate()
        free(output.unsafeMutablePointer)
    }

    /// Allocating convenience API for the offline harness, not a production render callback.
    public func render(_ planes: [[Float]]) throws -> [[Float]] {
        guard planes.count == channels, let count = planes.first?.count, count <= capacity,
              planes.allSatisfy({ $0.count == count }) else {
            throw Failure(operation: "input size", status: kAudioUnitErr_FormatNotSupported)
        }
        input.frames = count
        for channel in 0..<channels {
            planes[channel].withUnsafeBufferPointer { plane in
                if let base = plane.baseAddress { (input.samples + channel * capacity).update(from: base, count: count) }
            }
        }
        for channel in 0..<2 {
            output[channel] = AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(count * 4), mData: storage + channel * capacity)
        }
        var timestamp = AudioTimeStamp()
        timestamp.mFlags = .sampleTimeValid
        timestamp.mSampleTime = sampleTime
        var flags = AudioUnitRenderActionFlags()
        try check(AudioUnitRender(unit, &flags, &timestamp, 0, UInt32(count), output.unsafeMutablePointer), "render")
        sampleTime += Double(count)
        return (0..<2).map { Array(UnsafeBufferPointer(start: storage + $0 * capacity, count: count)) }
    }

    private func check(_ status: OSStatus, _ operation: String) throws {
        diagnostic?("\(operation): OSStatus \(status)")
        guard status == noErr else { throw Failure(operation: operation, status: status) }
    }

    private static func describe(_ value: AudioComponentDescription) -> String {
        "type=\(value.componentType) subtype=\(value.componentSubType) manufacturer=\(value.componentManufacturer) flags=\(value.componentFlags) mask=\(value.componentFlagsMask)"
    }

    /// Offline PCM test on the calling host, including iPhone. No hardware output or production graph changes.
    public static func diagnosticReport() -> String {
        var lines = ["AUSpatialMixer offline PCM probe", "OS: \(ProcessInfo.processInfo.operatingSystemVersionString)",
                     "Not a listening test. Production backend is unchanged; no fallback is used by this probe."]
        var query = AudioComponentDescription(componentType: kAudioUnitType_Mixer, componentSubType: 0,
            componentManufacturer: 0, componentFlags: 0, componentFlagsMask: 0)
        var previous: AudioComponent?
        while let component = AudioComponentFindNext(previous, &query) {
            var actual = AudioComponentDescription()
            let status = AudioComponentGetDescription(component, &actual)
            lines.append("registered mixer: \(describe(actual)); AudioComponentGetDescription OSStatus=\(status)")
            previous = component
        }
        for rate in [44_100.0, 48_000.0] {
            for multichannel in [false, true] {
                lines.append("BEGIN \(multichannel ? "5.1 layout probe (not upmix)" : "R2 stereo") rate=\(rate)")
                do {
                    let candidate = try AppleSpatialCandidate(sampleRate: rate, multichannel: multichannel,
                                                              diagnostic: { lines.append($0) })
                    lines.append("effective properties: \(candidate.properties.sorted { $0.key < $1.key })")
                    var energy = [Double](repeating: 0, count: 2)
                    var peak: Float = 0
                    var nonfinite = 0
                    for block in 0..<24 {
                        var pcm = [[Float]](repeating: [Float](repeating: 0, count: 512), count: candidate.channels)
                        // Separate impulses exercise every full-range channel; LFE intentionally silent.
                        let channel = block / 4
                        if block % 4 == 0, channel < candidate.channels, !multichannel || channel != 3 {
                            pcm[channel][0] = 0.25
                        }
                        let rendered = try candidate.render(pcm)
                        for ear in 0..<2 {
                            for sample in rendered[ear] {
                                if sample.isFinite {
                                    energy[ear] += Double(sample) * Double(sample)
                                    peak = max(peak, abs(sample))
                                } else { nonfinite += 1 }
                            }
                        }
                    }
                    lines.append("RENDERED engine=AUSpatialMixer frames=12288 peak=\(peak) energy=\(energy) nonfinite=\(nonfinite)")
                    lines.append("Rendering success is not acoustic validation or proof of Apple Music equivalence.")
                } catch { lines.append("FAILED: \(error)") }
            }
        }
        return lines.joined(separator: "\n")
    }

    private func set(_ id: AudioUnitPropertyID, scope: AudioUnitScope = kAudioUnitScope_Global, value: UInt32) throws {
        var size: UInt32 = 0
        var writable = DarwinBoolean(false)
        let context = "property=\(id) scope=\(scope) bus=0 requested=\(value)"
        try check(AudioUnitGetPropertyInfo(unit, id, scope, 0, &size, &writable), "AudioUnitGetPropertyInfo \(context)")
        diagnostic?("\(context) size=\(size) writable=\(writable.boolValue)")
        guard writable.boolValue, size == MemoryLayout<UInt32>.size else {
            throw Failure(operation: "host property size/access check \(context)", status: nil)
        }
        var value = value
        try check(AudioUnitSetProperty(unit, id, scope, 0, &value, UInt32(MemoryLayout<UInt32>.size)), "AudioUnitSetProperty \(context)")
        var effective: UInt32 = 0
        let status = AudioUnitGetProperty(unit, id, scope, 0, &effective, &size)
        diagnostic?("AudioUnitGetProperty \(context) effective=\(effective) bytes=\(size) OSStatus=\(status)")
    }

    private func format(channels: Int, scope: AudioUnitScope, layout: AudioChannelLayoutTag) throws {
        var asbd = AudioStreamBasicDescription(mSampleRate: sampleRate, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked | kAudioFormatFlagIsNonInterleaved,
            mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4, mChannelsPerFrame: UInt32(channels),
            mBitsPerChannel: 32, mReserved: 0)
        try check(AudioUnitSetProperty(unit, kAudioUnitProperty_StreamFormat, scope, 0, &asbd,
                                        UInt32(MemoryLayout.size(ofValue: asbd))), "AudioUnitSetProperty StreamFormat scope=\(scope) bus=0 rate=\(sampleRate) channels=\(channels) Float32 planar")
        var acl = AudioChannelLayout()
        acl.mChannelLayoutTag = layout
        try check(AudioUnitSetProperty(unit, kAudioUnitProperty_AudioChannelLayout, scope, 0, &acl,
                                        UInt32(MemoryLayout<AudioChannelLayout>.size)), "AudioUnitSetProperty AudioChannelLayout scope=\(scope) bus=0 tag=\(layout)")
    }
}
