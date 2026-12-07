import CoreGraphics
import Foundation

/// Album-only colours. Analysis is independent of the device's appearance and of the playing song.
nonisolated struct AlbumColour: Equatable, Sendable {
    let r: Double
    let g: Double
    let b: Double

    static let black = Self(r: 0, g: 0, b: 0)
    static let white = Self(r: 1, g: 1, b: 1)

    static func linear(_ value: Double) -> Double {
        value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
    }

    static func encoded(_ value: Double) -> Double {
        let v = min(1, max(0, value))
        return v <= 0.0031308 ? 12.92 * v : 1.055 * pow(v, 1 / 2.4) - 0.055
    }

    var luminance: Double { 0.2126 * Self.linear(r) + 0.7152 * Self.linear(g) + 0.0722 * Self.linear(b) }

    func contrast(_ other: Self) -> Double {
        (max(luminance, other.luminance) + 0.05) / (min(luminance, other.luminance) + 0.05)
    }

    /// Interpolate light, not gamma-encoded channels, to avoid muddy colour in the diffusion.
    func mixed(_ other: Self, _ amount: Double) -> Self {
        let t = min(1, max(0, amount))
        func channel(_ a: Double, _ b: Double) -> Double {
            Self.encoded(Self.linear(a) * (1 - t) + Self.linear(b) * t)
        }
        return Self(r: channel(r, other.r), g: channel(g, other.g), b: channel(b, other.b))
    }

    /// OKLab for perceptual clustering; no hue-specific rules or album-specific colour tables.
    var lab: SIMD3<Double> {
        let red = Self.linear(r), green = Self.linear(g), blue = Self.linear(b)
        let l = cbrt(0.4122214708 * red + 0.5363325363 * green + 0.0514459929 * blue)
        let m = cbrt(0.2119034982 * red + 0.6806995451 * green + 0.1073969566 * blue)
        let s = cbrt(0.0883024619 * red + 0.2817188376 * green + 0.6299787005 * blue)
        return SIMD3(0.2104542553 * l + 0.793617785 * m - 0.0040720468 * s,
                     1.9779984951 * l - 2.428592205 * m + 0.4505937099 * s,
                     0.0259040371 * l + 0.7827717662 * m - 0.808675766 * s)
    }
}

nonisolated struct AlbumPalette: Equatable, Sendable {
    let background: AlbumColour
    /// Seven broad samples across the lower edge, not a stretched row of photographic pixels.
    let edge: [AlbumColour]
    /// Status/navigation contrast samples in 24 horizontal strips, independent of the list's ink.
    let bands: [AlbumColour]
    let primary: AlbumColour
    let secondary: AlbumColour
    let tertiary: AlbumColour
    let separator: AlbumColour
    let secondaryButton: AlbumColour

    var isLight: Bool { primary == .black }

    init(background: AlbumColour, edge: [AlbumColour], bands: [AlbumColour]) {
        self.background = background
        self.edge = edge
        self.bands = bands
        primary = background.contrast(.black) >= background.contrast(.white) ? .black : .white
        secondary = Self.ink(primary, on: background, ratio: 4.5, dilution: 0.38)
        tertiary = Self.ink(primary, on: background, ratio: 4.5, dilution: 0.47)
        separator = background.mixed(primary, 0.13)
        secondaryButton = background.mixed(primary, 0.085)
    }

    static let placeholder = Self(background: AlbumColour(r: 0.15, g: 0.15, b: 0.16), edge: [], bands: [])

    static func ink(_ ink: AlbumColour, on background: AlbumColour, ratio: Double, dilution: Double) -> AlbumColour {
        var amount = dilution
        while amount > 0 {
            let candidate = ink.mixed(background, amount)
            if candidate.contrast(background) >= ratio { return candidate }
            amount -= 0.02
        }
        return ink
    }

    static func smooth(_ value: Double) -> Double {
        let t = min(1, max(0, value))
        return t * t * t * (t * (t * 6 - 15) + 10)
    }

    /// A broad chromatic field, progressively losing horizontal variation. No objects are extrapolated.
    func field(x: Double, depth: Double) -> AlbumColour {
        guard !edge.isEmpty else { return background }
        let spread = 0.12 + 0.3 * Self.smooth((depth - 0.85) / 0.55)
        var red = 0.0, green = 0.0, blue = 0.0, total = 0.0
        for (index, colour) in edge.enumerated() {
            let dx = x - Double(index) / Double(max(1, edge.count - 1))
            let weight = exp(-dx * dx / (2 * spread * spread))
            red += AlbumColour.linear(colour.r) * weight
            green += AlbumColour.linear(colour.g) * weight
            blue += AlbumColour.linear(colour.b) * weight
            total += weight
        }
        var colour = AlbumColour(r: AlbumColour.encoded(red / total), g: AlbumColour.encoded(green / total), b: AlbumColour.encoded(blue / total))
            .mixed(background, Self.smooth((depth - 0.90) / 0.50))
        // Stabilise ink contrast only in the diffuse field behind metadata, never over the photograph.
        let protection = Self.smooth((depth - 0.92) / 0.12)
        if colour.contrast(secondary) < 4.5 || colour.contrast(primary) < 4.5 {
            // Solve in linear light instead of stepping between contrast buckets (which would create bands).
            let target = isLight ? 4.5 * (secondary.luminance + 0.05) - 0.05 : (secondary.luminance + 0.05) / 4.5 - 0.05
            let difference = background.luminance - colour.luminance
            let amount = abs(difference) > 0.000001 ? min(1, max(0, (target - colour.luminance) / difference)) : 1
            colour = colour.mixed(background, amount * protection)
        }
        return colour
    }
}

nonisolated enum AlbumPaletteExtractor {
    private struct Sample {
        let colour: AlbumColour
        let lab: SIMD3<Double>
        let x: Double
        let y: Double
        let weight: Double
    }

    static func extract(_ image: CGImage) -> AlbumPalette? {
        let size = 96
        var bytes = [UInt8](repeating: 0, count: size * size * 4)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: size, height: size, bitsPerComponent: 8,
                                          bytesPerRow: size * 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))
            return true
        }
        guard drawn else { return nil }
        var samples: [Sample] = []
        for y in 0..<size {
            for x in 0..<size {
                let i = (y * size + x) * 4
                let alpha = Double(bytes[i + 3]) / 255
                guard alpha > 0.5 else { continue }
                let colour = AlbumColour(r: Double(bytes[i]) / (255 * alpha), g: Double(bytes[i + 1]) / (255 * alpha), b: Double(bytes[i + 2]) / (255 * alpha))
                let nx = Double(x) / Double(size - 1), ny = Double(y) / Double(size - 1)
                let lower = AlbumPalette.smooth((ny - 0.45) / 0.55)
                let sides = abs(nx - 0.5) * 2
                samples.append(Sample(colour: colour, lab: colour.lab, x: nx, y: ny, weight: 0.18 + lower * (2.2 + sides)))
            }
        }
        guard let first = samples.first else { return nil }
        func distance(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> Double {
            let d = a - b
            return d.x * d.x + d.y * d.y + d.z * d.z
        }
        // Deterministic farthest-point seeds, followed by weighted k-means in OKLab.
        var centres = [first.lab]
        for _ in 1..<6 {
            guard let next = samples.max(by: { a, b in
                (centres.map { distance(a.lab, $0) }.min() ?? 0) < (centres.map { distance(b.lab, $0) }.min() ?? 0)
            }) else { return nil }
            centres.append(next.lab)
        }
        var assignments = [Int](repeating: 0, count: samples.count)
        var weights = [Double](repeating: 0, count: centres.count)
        for _ in 0..<8 {
            if Task.isCancelled { return nil }
            var sums = [SIMD3<Double>](repeating: .zero, count: centres.count)
            weights = [Double](repeating: 0, count: centres.count)
            for (index, sample) in samples.enumerated() {
                let cluster = centres.indices.min { distance(sample.lab, centres[$0]) < distance(sample.lab, centres[$1]) } ?? 0
                assignments[index] = cluster
                sums[cluster] += sample.lab * sample.weight
                weights[cluster] += sample.weight
            }
            for index in centres.indices where weights[index] > 0 { centres[index] = sums[index] / weights[index] }
        }
        guard let dominant = weights.indices.max(by: { weights[$0] < weights[$1] }) else { return nil }
        func average(_ weight: (Int, Sample) -> Double) -> AlbumColour {
            var sum = SIMD3<Double>.zero
            var total = 0.0
            for (index, sample) in samples.enumerated() {
                let w = weight(index, sample)
                sum += SIMD3(AlbumColour.linear(sample.colour.r), AlbumColour.linear(sample.colour.g), AlbumColour.linear(sample.colour.b)) * w
                total += w
            }
            guard total > 0 else { return first.colour }
            return AlbumColour(r: AlbumColour.encoded(sum.x / total), g: AlbumColour.encoded(sum.y / total), b: AlbumColour.encoded(sum.z / total))
        }
        let background = average { index, sample in
            let cluster = assignments[index]
            // Nearby secondary hues contribute, but a contrasting subject cannot wash out the dominant environment.
            let affinity = cluster == dominant ? 1.0 : (distance(centres[cluster], centres[dominant]) < 0.025 ? 0.25 : 0)
            return sample.weight * affinity
        }
        let edge = (0..<7).map { index in
            average { _, sample in
                let dx = sample.x - Double(index) / 6
                return sample.y > 0.78 ? exp(-dx * dx / 0.035) * (0.2 + sample.y - 0.78) : 0
            }
        }
        let bands = (0..<24).map { band in
            average { _, sample in
                Int(sample.y * 23.999) == band && (sample.x < 0.38 || sample.x > 0.65) ? 1 : 0
            }
        }
        return AlbumPalette(background: background, edge: edge, bands: bands)
    }
}
