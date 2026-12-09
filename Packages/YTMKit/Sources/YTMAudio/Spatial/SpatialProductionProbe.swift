import AVFoundation
import Foundation

/// Allocating, offline-only laboratory. Calls the actual production AU callback, never a stand-in renderer.
/// No device output and no song/audio capture. Used by tests, command-line calibration and Advanced Diagnostics.
public enum SpatialProductionProbe {
    public struct Result {
        public let input: [[Float]]
        public let output: [[Float]]
        public let latency: Int
        public let callbackSeconds: [Double]
        public let report: String
    }

    public static func run(rate: Double = 48_000, enabled: Bool = true, fixture: String = "mixed",
                           frames: Int = 48_000, blocks: [Int] = [64, 17, 127, 512],
                           toggleEvery: Int = 0, resetAt: Int? = nil, mono: Bool = false,
                           balance: Float = 0, eligible: Bool = true) throws -> Result {
        guard frames > 0, !blocks.isEmpty, blocks.allSatisfy({ $0 > 0 && $0 <= 4096 }),
              let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2) else {
            throw NSError(domain: "Lily.SpatialProbe", code: 1)
        }
        let unit = try SoundUnit(componentDescription: SoundUnit.component)
        unit.maximumFramesToRender = 4096
        try unit.inputBusses[0].setFormat(format)
        try unit.outputBusses[0].setFormat(format)
        unit.change { $0.spatialRequested = enabled; $0.spatialRouteEligible = eligible; $0.mono = mono; $0.balance = balance }
        try unit.allocateRenderResources()
        defer { unit.deallocateRenderResources() }
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4096),
              let planes = buffer.floatChannelData else { throw NSError(domain: "Lily.SpatialProbe", code: 2) }
        let latency = Int((unit.latency * rate).rounded())
        var input = [[Float]](repeating: [Float](repeating: 0, count: frames), count: 2)
        var seed: UInt64 = 0x4c696c79
        func noise() -> Float {
            seed = seed &* 6364136223846793005 &+ 1
            return Float(Double(seed >> 40) / Double(1 << 24) * 2 - 1) * 0.08
        }
        for n in 0..<frames {
            let t = Double(n) / rate
            let a = noise(), b = noise()
            let tone = Float(sin(2 * Double.pi * 997 * t)) * 0.1
            switch fixture {
            case "silence": break
            case "impulse": input[0][n] = n == 128 ? 0.25 : 0
            case "mono": input[0][n] = a; input[1][n] = a
            case "antiphase": input[0][n] = a; input[1][n] = -a
            case "left": input[0][n] = a
            case "right": input[1][n] = b
            case "noise": input[0][n] = a; input[1][n] = b
            case "sweep":
                let phase = 2 * Double.pi * 20 * (exp(t * 7) - 1) / 7
                input[0][n] = Float(sin(phase)) * 0.1; input[1][n] = input[0][n]
            case "bass": input[0][n] = Float(sin(2 * Double.pi * 60 * t)) * 0.1; input[1][n] = input[0][n]
            case "pan":
                let angle = Double.pi * 0.25 * (1 + sin(2 * Double.pi * t))
                input[0][n] = tone * Float(cos(angle)); input[1][n] = tone * Float(sin(angle))
            case "nonfinite": input[0][n] = n == 700 ? .nan : a; input[1][n] = n == 900 ? .infinity : b
            case "crest": input[0][n] = n % 997 == 0 ? 2 : tone; input[1][n] = -input[0][n]
            default:
                let attack: Float = n % 8000 < 20 ? 0.25 : 0
                input[0][n] = tone + a + attack; input[1][n] = tone + b + attack
            }
        }
        var output = [[Float]](repeating: [Float](repeating: 0, count: frames), count: 2)
        var times: [Double] = []
        var offset = 0, block = 0
        var resetDone = false
        let callback = unit.internalRenderBlock
        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        let seconds = Double(timebase.numer) / Double(timebase.denom) / 1e9
        while offset < frames {
            let count = min(blocks[block % blocks.count], frames - offset)
            if toggleEvery > 0 { unit.change { $0.spatialRequested = (offset / toggleEvery).isMultiple(of: 2) } }
            if let resetAt, offset >= resetAt, !resetDone {
                unit.change { $0.resets &+= 1 }; resetDone = true
            }
            var flags = AudioUnitRenderActionFlags()
            var timestamp = AudioTimeStamp()
            timestamp.mFlags = .sampleTimeValid
            timestamp.mSampleTime = Double(offset)
            buffer.frameLength = AUAudioFrameCount(count)
            let start = mach_absolute_time()
            let status = callback(&flags, &timestamp, AUAudioFrameCount(count), 0, buffer.mutableAudioBufferList, nil) { _, _, size, _, into in
                let destination = UnsafeMutableAudioBufferListPointer(into)
                for channel in 0..<2 {
                    guard let data = destination[channel].mData?.assumingMemoryBound(to: Float.self) else {
                        return kAudioUnitErr_NoConnection
                    }
                    for n in 0..<Int(size) { data[n] = input[channel][offset + n] }
                }
                return noErr
            }
            times.append(Double(mach_absolute_time() - start) * seconds)
            guard status == noErr else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
            for n in 0..<count { output[0][offset + n] = planes[0][n]; output[1][offset + n] = planes[1][n] }
            offset += count; block += 1
        }
        return Result(input: input, output: output, latency: latency, callbackSeconds: times, report: unit.spatialDescription)
    }

    public static func summary() -> String {
        do {
            let result = try run()
            let sorted = result.callbackSeconds.sorted()
            let peak = result.output.flatMap { $0 }.reduce(Float(0)) { max($0, abs($1)) }
            return "R7 production callback PCM test (no hardware output)\n\(result.report)\nprobe.peak=\(peak) p95Seconds=\(sorted[Int(Double(sorted.count - 1) * 0.95)]) p99Seconds=\(sorted[Int(Double(sorted.count - 1) * 0.99)])\nNot an Apple equivalence or listening test."
        } catch { return "R6 production PCM test failed: \(error)" }
    }
}
