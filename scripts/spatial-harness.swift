import Foundation

/// Offline only. Compiled with the actual YTMAudio kernels by run-spatial-harness.sh.
@main struct SpatialHarness {
    static func main() throws {
        let destination = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "build/spatial")
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        try AppleSpatialCandidate.diagnosticReport().write(
            to: destination.appendingPathComponent("apple-component-probe.txt"), atomically: true, encoding: .utf8)
        var reports: [[String: Any]] = []
        for rate in [44_100.0, 48_000.0] {
            for kind in ["impulseL", "impulseR", "mono", "antiphase", "noise"] {
                let length = Int(rate)
                var left = [Float](repeating: 0, count: length)
                var right = left
                var seed: UInt64 = 0x4c696c79
                for n in 0..<length {
                    seed = seed &* 6_364_136_223_846_793_005 &+ 1
                    let noise = Float(Double(seed >> 40) / Double(1 << 24) * 2 - 1) * 0.1
                    let tone = Float(sin(2 * .pi * 997 * Double(n) / rate)) * 0.1
                    switch kind {
                    case "impulseL": left[n] = n == 4_096 ? 0.25 : 0
                    case "impulseR": right[n] = n == 4_096 ? 0.25 : 0
                    case "mono": left[n] = tone; right[n] = tone
                    case "antiphase": left[n] = tone; right[n] = -tone
                    default: left[n] = noise; right[n] = tone
                    }
                }
                let stem = "\(Int(rate))-\(kind)"
                try wave([left, right], rate: rate, to: destination.appendingPathComponent("R0-\(stem).wav"))
                let kernel = FixedSpatialKernel(sampleRate: rate)
                // Warm the crossfade with silence; measured fixtures start with the preset fully engaged.
                let zero = [Float](repeating: 0, count: Int(rate / 5))
                var warmL = zero
                var warmR = zero
                process(kernel, zero, zero, &warmL, &warmR)
                kernel.reset()
                var l = left
                var r = right
                let start = Date()
                process(kernel, left, right, &l, &r)
                let elapsed = Date().timeIntervalSince(start)
                try wave([l, r], rate: rate, to: destination.appendingPathComponent("R5-\(stem).wav"))
                reports.append(["backend": "R5", "fixture": kind, "sampleRate": rate,
                    "preset": FixedSpatialKernel.presetID, "latencyFrames": kernel.latencyFrames,
                    "itdFrames": kernel.interauralDelayFrames, "taps": kernel.taps,
                    "gain": kernel.gain, "peak": kernel.peak, "wetFrames": kernel.wetFrames,
                    "renderWallSeconds": elapsed, "rmsL": rms(l), "rmsR": rms(r), "lufs": NSNull(),
                    "appleReferenceAvailable": false])
                do {
                    let apple = try AppleSpatialCandidate(sampleRate: rate)
                    var a: [[Float]] = [[], []]
                    var index = 0
                    while index < length {
                        let end = min(index + 512, length)
                        let block = try apple.render([Array(left[index..<end]), Array(right[index..<end])])
                        a[0].append(contentsOf: block[0]); a[1].append(contentsOf: block[1])
                        index = end
                    }
                    try wave(a, rate: rate, to: destination.appendingPathComponent("R2-\(stem).wav"))
                    reports.append(["backend": "R2", "fixture": kind, "sampleRate": rate,
                        "properties": apple.properties, "rmsL": rms(a[0]), "rmsR": rms(a[1]),
                        "peak": a.flatMap { $0 }.map { abs($0) }.max() ?? 0, "status": "rendered",
                        "appleMusicEquivalence": "not measured"])
                } catch {
                    reports.append(["backend": "R2", "fixture": kind, "sampleRate": rate, "status": "failed", "error": "\(error)"])
                }
            }
        }
        // Channel-map exercise, not an upmix: explicit MPEG 5.1 A = L R C LFE Ls Rs.
        for channel in [0, 1, 2, 4, 5] {
            do {
                let candidate = try AppleSpatialCandidate(multichannel: true)
                var output: [[Float]] = [[], []]
                for block in 0..<32 {
                    var planes = [[Float]](repeating: [Float](repeating: 0, count: 512), count: 6)
                    if block == 2 { planes[channel][0] = 0.25 }
                    let rendered = try candidate.render(planes)
                    output[0].append(contentsOf: rendered[0]); output[1].append(contentsOf: rendered[1])
                }
                try wave(output, rate: 48_000, to: destination.appendingPathComponent("Apple-5.1-channel\(channel).wav"))
                reports.append(["backend": "Apple 5.1 layout probe, no upmix", "channel": channel,
                    "rmsL": rms(output[0]), "rmsR": rms(output[1]), "properties": candidate.properties])
            } catch {
                reports.append(["backend": "Apple 5.1 layout probe, no upmix", "channel": channel, "error": "\(error)"])
            }
        }
        let json = try JSONSerialization.data(withJSONObject: ["os": ProcessInfo.processInfo.operatingSystemVersionString,
            "results": reports], options: [.prettyPrinted, .sortedKeys])
        try json.write(to: destination.appendingPathComponent("report.json"), options: .atomic)
        print(String(decoding: json, as: UTF8.self))
    }

    static func process(_ kernel: FixedSpatialKernel, _ l: [Float], _ r: [Float], _ outL: inout [Float], _ outR: inout [Float]) {
        l.withUnsafeBufferPointer { a in r.withUnsafeBufferPointer { b in
            outL.withUnsafeMutableBufferPointer { c in outR.withUnsafeMutableBufferPointer { d in
                kernel.process(rawLeft: a, rawRight: b, left: c, right: d, enabled: true, balance: 0)
            } }
        } }
    }
    static func rms(_ values: [Float]) -> Double {
        sqrt(values.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(max(values.count, 1)))
    }
    static func wave(_ planes: [[Float]], rate: Double, to url: URL) throws {
        var data = Data()
        func text(_ value: String) { data.append(contentsOf: value.utf8) }
        func u32(_ value: UInt32) { var v = value.littleEndian; withUnsafeBytes(of: &v) { data.append(contentsOf: $0) } }
        func u16(_ value: UInt16) { var v = value.littleEndian; withUnsafeBytes(of: &v) { data.append(contentsOf: $0) } }
        let frames = planes[0].count
        text("RIFF"); u32(UInt32(36 + frames * 8)); text("WAVEfmt "); u32(16)
        u16(3); u16(2); u32(UInt32(rate)); u32(UInt32(rate) * 8); u16(8); u16(32)
        text("data"); u32(UInt32(frames * 8))
        for i in 0..<frames { u32(planes[0][i].bitPattern); u32(planes[1][i].bitPattern) }
        try data.write(to: url, options: .atomic)
    }
}
