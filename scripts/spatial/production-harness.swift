import Foundation

@main struct ProductionSpatialHarness {
    static func main() throws {
        let root = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "build/spatial-production")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var rows: [[String: Any]] = []
        for rate in [44_100.0, 48_000.0] {
            for fixture in ["silence", "impulse", "mono", "antiphase", "left", "right", "noise", "sweep", "bass", "pan", "mixed", "crest"] {
                for enabled in [false, true] {
                    let result = try SpatialProductionProbe.run(rate: rate, enabled: enabled, fixture: fixture,
                                                                frames: Int(rate * 2), blocks: [64])
                    let mode = enabled ? "R6" : "R0"
                    let stem = "\(mode)-\(Int(rate))-\(fixture)"
                    try wave(result.output, rate: rate, to: root.appendingPathComponent(stem + ".wav"))
                    let sorted = result.callbackSeconds.sorted()
                    rows.append(["file": stem + ".wav", "backend": mode, "fixture": fixture, "rate": rate,
                        "latencyFrames": result.latency, "blockFrames": 64, "budgetSeconds": 64 / rate,
                        "meanSeconds": sorted.reduce(0, +) / Double(sorted.count),
                        "p95Seconds": sorted[Int(Double(sorted.count - 1) * 0.95)],
                        "p99Seconds": sorted[Int(Double(sorted.count - 1) * 0.99)], "maxSeconds": sorted.last ?? 0,
                        "snapshot": result.report, "profileSHA256": SADIEProfile.rawSHA256])
                }
            }
        }
        // Independent renderer comparison using exactly the same synthetic PCM, no parallel musical implementation.
        for mode in [SpatialSceneRenderer.Mode.stereoSpeakers, .upmixScene] {
            guard let renderer = SpatialSceneRenderer(mode: mode, sampleRate: 48_000) else { continue }
            let input = try SpatialProductionProbe.run(enabled: false, frames: 96_000).input
            var l = input[0], r = input[1]
            let frames = l.count
            input[0].withUnsafeBufferPointer { a in input[1].withUnsafeBufferPointer { b in
                l.withUnsafeMutableBufferPointer { c in r.withUnsafeMutableBufferPointer { d in
                    renderer.process(left: a.baseAddress!, right: b.baseAddress!, count: frames, outLeft: c.baseAddress!, outRight: d.baseAddress!)
                } }
            } }
            try wave([l, r], rate: 48_000, to: root.appendingPathComponent(mode == .stereoSpeakers ? "R5-advanced.wav" : "R6-core.wav"))
        }
        let json = try JSONSerialization.data(withJSONObject: ["os": ProcessInfo.processInfo.operatingSystemVersionString,
            "preset": SpatialProductionStage.presetID, "results": rows], options: [.prettyPrinted, .sortedKeys])
        try json.write(to: root.appendingPathComponent("render.json"))
        print("Exported \(rows.count) production fixtures to \(root.path)")
    }

    static func wave(_ planes: [[Float]], rate: Double, to url: URL) throws {
        var data = Data()
        func text(_ s: String) { data.append(contentsOf: s.utf8) }
        func u32(_ x: UInt32) { var v = x.littleEndian; withUnsafeBytes(of: &v) { data.append(contentsOf: $0) } }
        func u16(_ x: UInt16) { var v = x.littleEndian; withUnsafeBytes(of: &v) { data.append(contentsOf: $0) } }
        let bytes = planes[0].count * planes.count * 4
        text("RIFF"); u32(UInt32(36 + bytes)); text("WAVEfmt "); u32(16)
        u16(3); u16(UInt16(planes.count)); u32(UInt32(rate)); u32(UInt32(rate) * UInt32(planes.count * 4))
        u16(UInt16(planes.count * 4)); u16(32); text("data"); u32(UInt32(bytes))
        for n in planes[0].indices { for plane in planes { u32(plane[n].bitPattern) } }
        try data.write(to: url, options: .atomic)
    }
}
