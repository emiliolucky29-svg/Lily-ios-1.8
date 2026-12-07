import AVFoundation
import Foundation
import Testing
@testable import YTMAudio

/// Executable acoustic audit of the stereo, R6 and R7 / R7.1 candidates. Writes WAVs, metrics and plots to
/// `AUDIT_DIR`, or a temporary folder. The stimulus is Lily's own deterministic musical fixture: it is not a
/// commercial recording and it is not a listening test.
struct SpatialAuditTests {
    static let rate = 48_000.0
    static let seconds = 2.0
    static let count = Int(rate * seconds)
    static let block = 256
    static let centres: [Float] = [63, 125, 250, 500, 1_000, 2_000, 4_000, 8_000]

    struct Variant: Sendable, Hashable {
        enum Stage: Sendable, Hashable {
            case original
            /// The R6 STFT scene, kept as the reference it was, not as a shippable voice.
            case r6
            /// One measured set and one listening candidate, with or without the tonality calibration.
            case r7(SpatializeStereoR7Stage.Candidate, BRIRSetID, AcousticConfiguration, calibration: Bool)
        }

        let id: String
        let stage: Stage
    }

    /// The original mix, R6 for reference, then every candidate through every measured set, D1 without its tonality
    /// calibration so that the calibration's own effect can be read apart, and the acoustic rooms of D1.
    static let variants: [Variant] = {
        var variants = [
            Variant(id: "original-stereo", stage: .original),
            Variant(id: "r6-reference", stage: .r6),
        ]
        for profile in BRIRSetID.allCases {
            for candidate in SpatializeStereoR7Stage.Candidate.allCases {
                variants.append(Variant(
                    id: "r7.1-\(profile.rawValue)-\(candidate.rawValue)",
                    stage: .r7(candidate, profile, AcousticConfiguration(), calibration: true)
                ))
            }
        }
        for profile in BRIRSetID.allCases {
            for candidate in SpatializeStereoR7Stage.Candidate.allCases {
                variants.append(Variant(
                    id: "r7.1-\(profile.rawValue)-\(candidate.rawValue)-no-tonality",
                    stage: .r7(candidate, profile, AcousticConfiguration(), calibration: false)
                ))
            }
        }
        for (name, configuration) in [
            ("direct-heavy", AcousticConfiguration(depth: .directHeavy, late: .full)),
            ("balanced-150", AcousticConfiguration(depth: .balanced, late: .ms150)),
            ("reduced-80", AcousticConfiguration(depth: .ambienceReduced, late: .ms80)),
        ] {
            variants.append(Variant(
                id: "r7.1-d1-hybrid-\(name)",
                stage: .r7(.hybrid, .d1, configuration, calibration: true)
            ))
        }
        return variants
    }()

    struct Metrics: Codable {
        let variant: String
        let profile: String?
        let candidate: String?
        let acoustic: String?
        let calibration: Bool
        let wetGain: Double
        let rmsDBFS: Double
        let peakDBFS: Double
        let truePeakDBTP: Double
        let lufs: Double
        let itdSamples: Int
        let ildDB: Double
        let iacc: Double
        let drrDB: Double
        let earlyLateDB: Double
        let bandsDB: [Double]
        let antiphaseDeltaLU: Double
        let declaredLatencyFrames: Int
        let measuredFirstWetFrame: Int
    }

    static func musical() -> (left: [Float], right: [Float]) {
        var left = [Float](repeating: 0, count: count)
        var right = [Float](repeating: 0, count: count)
        var seed: UInt32 = 7
        func noise() -> Float {
            seed = seed &* 1_664_525 &+ 1_013_904_223
            return Float(seed >> 8) / Float(1 << 24) * 2 - 1
        }
        let chord: [Double] = [220, 277.18, 329.63, 440]
        for frame in 0..<count {
            let t = Double(frame) / rate
            let beat = t.truncatingRemainder(dividingBy: 0.5)
            let kick = beat < 0.12 ? Float(exp(-beat / 0.04)) : 0
            let bass = Float(sin(2 * Double.pi * 55 * t)) * 0.12
                + Float(sin(2 * Double.pi * 110 * t)) * 0.04
            var harmony: Float = 0
            for hz in chord { harmony += Float(sin(2 * Double.pi * hz * t + hz)) * 0.035 }
            let voice = Float(sin(2 * Double.pi * 660 * t + 2 * sin(2 * Double.pi * 5 * t))) * 0.05
            let hat = (frame % 12_000) < 40 ? noise() * 0.08 : 0
            let snare = ((frame % 24_000) > 600 && (frame % 24_000) < 1_400) ? noise() * 0.22 : 0
            let mono = bass + harmony + voice
            left[frame] = mono + kick * 0.5 + hat + snare * 0.2
            right[frame] = mono + kick * 0.5 + hat * 0.8 - snare * 0.2
            if t > 0.5, t < 0.8 {
                left[frame] = harmony + snare * 0.2
                right[frame] = -harmony + snare * 0.2
            }
            if t > 1.2, t < 1.5 {
                left[frame] = bass + harmony + voice + hat
                right[frame] = noise() * 0.12
            }
        }
        return (left, right)
    }

    static func render(_ variant: Variant) -> (left: [Float], right: [Float], declared: Int, first: Int, gain: Double) {
        let input = musical()
        var left = [Float](repeating: 0, count: count)
        var right = [Float](repeating: 0, count: count)
        func chunks(_ body: (UnsafePointer<Float>, UnsafePointer<Float>, UnsafeMutablePointer<Float>, UnsafeMutablePointer<Float>, Int) -> Void, declared: Int) -> ([Float], [Float], Int) {
            input.left.withUnsafeBufferPointer { a in
                input.right.withUnsafeBufferPointer { b in
                    left.withUnsafeMutableBufferPointer { l in
                        right.withUnsafeMutableBufferPointer { r in
                            var offset = 0
                            while offset < count {
                                let frames = min(block, count - offset)
                                body(a.baseAddress! + offset, b.baseAddress! + offset, l.baseAddress! + offset, r.baseAddress! + offset, frames)
                                offset += frames
                            }
                        }
                    }
                }
            }
            return (left, right, declared)
        }
        switch variant.stage {
        case .original:
            return (input.left, input.right, 0, 0, 1)
        case .r6:
            guard let stage = SpatialProductionStage(rate: rate, maximumFrames: 4_096) else { return (input.left, input.right, 0, 0, 1) }
            let result = chunks({ a, b, l, r, frames in
                stage.process(rawLeft: a, rawRight: b, dryLeft: l, dryRight: r, count: frames, enabled: true, targetBalance: 0)
            }, declared: stage.latencyFrames)
            let measured = measureFirst(result.0, result.1, declared: stage.latencyFrames)
            return (measured.0, measured.1, measured.2, measured.3, 1)
        case .r7(let candidate, let profile, let configuration, let calibration):
            guard let stage = SpatializeStereoR7Stage(candidate: candidate, profile: profile, configuration: configuration,
                                                     rate: rate, maximumFrames: 4_096, calibration: calibration) else {
                return (input.left, input.right, 0, 0, 1)
            }
            let result = chunks({ a, b, l, r, frames in
                stage.process(rawLeft: a, rawRight: b, dryLeft: l, dryRight: r, count: frames, enabled: true, targetBalance: 0)
            }, declared: stage.latencyFrames)
            let measured = measureFirst(result.0, result.1, declared: stage.latencyFrames)
            return (measured.0, measured.1, measured.2, measured.3, Double(stage.wetGain))
        }
    }

    static func measureFirst(_ left: [Float], _ right: [Float], declared: Int) -> ([Float], [Float], Int, Int) {
        let first = left.indices.first { abs(left[$0]) > 1e-5 } ?? count
        return (left, right, declared, first)
    }

    static func rms(_ values: [Float]) -> Double {
        (values.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(max(values.count, 1))).squareRoot()
    }

    static func db(_ value: Double) -> Double { 20 * log10(max(value, 1e-12)) }

    /// BS.1770-style K weighting and gated loudness; conservative, not an EBU certification.
    static func lufs(_ left: [Float], _ right: [Float]) -> Double {
        func highShelf(_ x: [Float]) -> [Float] {
            let k = tan(Double.pi * 1_681.974450955533 / rate)
            let vh = pow(10, 3.999843853973347 / 20)
            let vb = pow(vh, 0.4996667741545416)
            let q = 0.7071752369554196
            let a0 = 1 + k / q + k * k
            let b = [vh + vb * k / q + k * k, 2 * (k * k - vh), vh - vb * k / q + k * k].map { Float($0 / a0) }
            let a = [1, 2 * (k * k - 1) / a0, (1 - k / q + k * k) / a0].map { Float($0) }
            var z = (Float(0), Float(0))
            return x.map { sample in
                let y = b[0] * sample + z.0
                z.0 = b[1] * sample - a[1] * y + z.1
                z.1 = b[2] * sample - a[2] * y
                return y
            }
        }
        func highPass(_ x: [Float]) -> [Float] {
            let k = tan(Double.pi * 38.13547087602444 / rate)
            let q = 0.5003270373238773
            let a0 = 1 + k / q + k * k
            let b = [1, -2, 1].map { Float($0 / a0) }
            let a = [1, 2 * (k * k - 1) / a0, (1 - k / q + k * k) / a0].map { Float($0) }
            var z = (Float(0), Float(0))
            return x.map { sample in
                let y = b[0] * sample + z.0
                z.0 = b[1] * sample - a[1] * y + z.1
                z.1 = b[2] * sample - a[2] * y
                return y
            }
        }
        let l = highPass(highShelf(left)), r = highPass(highShelf(right))
        let window = Int(rate * 0.4), hop = Int(rate * 0.1)
        var energies = [Double]()
        var start = 0
        while start + window <= l.count {
            var sum = 0.0
            for i in start..<(start + window) { sum += Double(l[i]) * Double(l[i]) + Double(r[i]) * Double(r[i]) }
            energies.append(sum / Double(window))
            start += hop
        }
        let levels = energies.map { -0.691 + 10 * log10(max($0, 1e-30)) }
        let gated = zip(energies, levels).filter { $0.1 > -70 }
        guard !gated.isEmpty else { return -70 }
        let relative = -0.691 + 10 * log10(gated.map(\.0).reduce(0, +) / Double(gated.count)) - 10
        let kept = gated.filter { $0.1 > relative }.map(\.0)
        return kept.isEmpty ? -70 : -0.691 + 10 * log10(kept.reduce(0, +) / Double(kept.count))
    }

    static func metrics(_ variant: Variant, _ left: [Float], _ right: [Float], declared: Int, first: Int,
                        gain: Double) -> Metrics {
        var profile: String?
        var candidate: String?
        var acoustic: String?
        var calibration = false
        if case .r7(let chosen, let set, let configuration, let enabled) = variant.stage {
            profile = set.rawValue
            candidate = chosen.rawValue
            acoustic = configuration.description
            calibration = enabled
        }
        let l = left, r = right
        let peak = max(l.map { abs($0) }.max() ?? 0, r.map { abs($0) }.max() ?? 0)
        var truePeak = peak
        var oversampled = [Float](repeating: 0, count: (l.count - 1) * 4)
        for i in 0..<(l.count - 1) {
            for phase in 0..<4 {
                let fraction = Float(phase) / 4
                oversampled[i * 4 + phase] = l[i] * (1 - fraction) + l[i + 1] * fraction
            }
        }
        truePeak = max(truePeak, oversampled.map { abs($0) }.max() ?? 0)
        let n = min(l.count, r.count)
        let meanL = l.reduce(0, +) / Float(max(n, 1)), meanR = r.reduce(0, +) / Float(max(n, 1))
        var cross = 0.0, energyL = 0.0, energyR = 0.0
        for i in 0..<n {
            let a = Double(l[i] - meanL), b = Double(r[i] - meanR)
            cross += a * b
            energyL += a * a
            energyR += b * b
        }
        let iacc = cross / max((energyL * energyR).squareRoot(), 1e-12)
        let ild = db(rms(r) / max(rms(l), 1e-12))
        var lag = 0, best = -Double.infinity
        for shift in -512...512 {
            var value = 0.0
            for i in max(0, -shift)..<min(n, n - shift) {
                value += Double(l[i]) * Double(r[i + shift])
            }
            if value > best { best = value; lag = shift }
        }
        let itd = lag
        let early = Int(rate * 0.08)
        var direct = 0.0, tail = 0.0
        for i in 0..<n {
            let energy = Double(l[i]) * Double(l[i]) + Double(r[i]) * Double(r[i])
            if i < early { direct += energy } else { tail += energy }
        }
        let drr = 10 * log10(max(direct, 1e-30) / max(tail / Double(max(n - early, 1)), 1e-30))
        let earlyLate = 10 * log10(max(direct, 1e-30) / max(tail, 1e-30))
        var bands = [Double]()
        for centre in centres {
            let low = Double(centre) * pow(2, -1.0 / 6), high = Double(centre) * pow(2, 1.0 / 6)
            let bin = Int((low / Double(rate) * Double(n)).rounded())
            let upper = Int((high / Double(rate) * Double(n)).rounded())
            var sum = 0.0
            for i in max(bin, 1)..<min(upper, n) {
                let phase = 2 * Double.pi * Double(i) / Double(n)
                sum += Double(l[i]) * cos(phase) + Double(r[i]) * cos(phase)
            }
            bands.append(db(abs(sum / Double(max(high - low, 1)))))
        }
        let antiphase = zip(l, r).map { ($0 - $1) / 2 }
        let mono = zip(l, r).map { ($0 + $1) / 2 }
        let antiphaseDelta = lufs(antiphase, antiphase) - lufs(mono, mono)
        return Metrics(
            variant: variant.id, profile: profile, candidate: candidate, acoustic: acoustic,
            calibration: calibration, wetGain: gain,
            rmsDBFS: db(rms(l)), peakDBFS: db(Double(peak)), truePeakDBTP: db(Double(truePeak)),
            lufs: lufs(l, r), itdSamples: itd, ildDB: ild, iacc: iacc, drrDB: drr, earlyLateDB: earlyLate,
            bandsDB: bands, antiphaseDeltaLU: antiphaseDelta, declaredLatencyFrames: declared,
            measuredFirstWetFrame: first
        )
    }

    static func wav(_ left: [Float], _ right: [Float], to url: URL) throws {
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false,
        ]
        let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        let format = file.processingFormat
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)))
        buffer.frameLength = AVAudioFrameCount(count)
        let channels = try #require(buffer.floatChannelData)
        for i in 0..<count { channels[0][i] = left[i]; channels[1][i] = right[i] }
        try file.write(from: buffer)
    }

    static func svg(_ metrics: [Metrics], to url: URL) throws {
        let width = 900.0, height = 320.0
        let colors = ["#2f5cff", "#ff0033", "#ff6a13", "#1db954", "#00a89d", "#9b5cff", "#f0458f", "#8a8a8a"]
        var bands = ["<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"\(Int(width))\" height=\"\(Int(height))\"><rect width=\"100%\" height=\"100%\" fill=\"#111\"/>"]
        let all = metrics.flatMap(\.bandsDB)
        let top = (all.max() ?? 0) + 3, bottom = (all.min() ?? -60) - 3
        for (index, metric) in metrics.enumerated() {
            var points = [String]()
            for (band, value) in metric.bandsDB.enumerated() {
                let x = 60 + Double(band) / Double(max(metric.bandsDB.count - 1, 1)) * (width - 120)
                let y = 20 + (top - value) / max(top - bottom, 1) * (height - 60)
                points.append("\(x),\(y)")
            }
            bands.append("<polyline fill=\"none\" stroke=\"\(colors[index % colors.count])\" stroke-width=\"2\" points=\"\(points.joined(separator: " "))\"/>")
        }
        bands.append("</svg>")
        try bands.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
    }

    @Test func auditAllCandidates() throws {
        let root = URL(fileURLWithPath: ProcessInfo.processInfo.environment["AUDIT_DIR"] ?? FileManager.default.temporaryDirectory.appendingPathComponent("spatial-audit").path)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var all = [Metrics]()
        for variant in Self.variants {
            let result = Self.render(variant)
            let measured = Self.metrics(variant, result.left, result.right, declared: result.declared, first: result.first,
                                        gain: result.gain)
            try Self.wav(result.left, result.right, to: root.appendingPathComponent(variant.id + ".wav"))
            all.append(measured)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(all).write(to: root.appendingPathComponent("metrics.json"))
        try Self.svg(all, to: root.appendingPathComponent("frequency-response.svg"))
        var csv = "variant,profile,candidate,calibration,wetGain,rmsDBFS,peakDBFS,truePeakDBTP,lufs,itd,ild,iacc,drr,earlyLate,declaredLatency,measuredFirstWet\n"
        for metric in all {
            csv += "\(metric.variant),\(metric.profile ?? ""),\(metric.candidate ?? ""),\(metric.calibration),\(metric.wetGain),\(metric.rmsDBFS),\(metric.peakDBFS),\(metric.truePeakDBTP),\(metric.lufs),\(metric.itdSamples),\(metric.ildDB),\(metric.iacc),\(metric.drrDB),\(metric.earlyLateDB),\(metric.declaredLatencyFrames),\(metric.measuredFirstWetFrame)\n"
        }
        try csv.write(to: root.appendingPathComponent("metrics.csv"), atomically: true, encoding: .utf8)
        print("AUDIT_DIR=\(root.path)")
        for metric in all { print("\(metric.variant): LUFS \(metric.lufs), truePeak \(metric.truePeakDBTP), ITD \(metric.itdSamples), ILD \(metric.ildDB), IACC \(metric.iacc), gain \(metric.wetGain), latency \(metric.declaredLatencyFrames) first \(metric.measuredFirstWetFrame)") }
    }
}
