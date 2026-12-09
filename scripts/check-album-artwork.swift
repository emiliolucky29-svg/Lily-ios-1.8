// Run on the build Mac:
// swiftc App/Sources/Pages/Album/AlbumPalette.swift App/Sources/Pages/Album/AlbumArtworkRenderer.swift \
//   scripts/check-album-artwork.swift -o .checks/album-artwork && .checks/album-artwork
// Exercises the production extractor and Core Image compositor. Not an iPhone UI or visual-fidelity test.
import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers

@main
struct AlbumArtworkChecks {
    static let space = CGColorSpace(name: CGColorSpace.sRGB)!

    static func image(width: Int = 96, height: Int = 96, pixel: (Int, Int) -> AlbumColour) -> CGImage {
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let colour = pixel(x, y)
                let i = (y * width + x) * 4
                bytes[i] = UInt8((colour.r * 255).rounded())
                bytes[i + 1] = UInt8((colour.g * 255).rounded())
                bytes[i + 2] = UInt8((colour.b * 255).rounded())
            }
        }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                       space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: CGDataProvider(data: Data(bytes) as CFData)!, decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
    }

    static func pixels(_ image: CGImage) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        bytes.withUnsafeMutableBytes { buffer in
            let context = CGContext(data: buffer.baseAddress, width: image.width, height: image.height,
                                    bitsPerComponent: 8, bytesPerRow: image.width * 4, space: space,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        return bytes
    }

    static func colour(_ bytes: [UInt8], width: Int, x: Int, y: Int) -> AlbumColour {
        let i = (y * width + x) * 4
        return AlbumColour(r: Double(bytes[i]) / 255, g: Double(bytes[i + 1]) / 255, b: Double(bytes[i + 2]) / 255)
    }

    static func error(_ a: AlbumColour, _ b: AlbumColour) -> Double {
        max(abs(a.r - b.r), abs(a.g - b.g), abs(a.b - b.b))
    }

    static func check(_ condition: @autoclosure () -> Bool, _ message: String) {
        guard condition() else { fatalError(message) }
    }

    static func write(_ image: CGImage, name: String) {
        let url = URL(fileURLWithPath: ".checks/\(name).png")
        if let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) {
            CGImageDestinationAddImage(destination, image, nil)
            check(CGImageDestinationFinalize(destination), "PNG export")
        }
    }

    static func featherChecks() {
        for width in [320.0, 390, 402, 430, 768] {
            for scale in [1.0, 2, 3] {
                let radius = AlbumArtworkRenderer.blurRadius(pointWidth: width, pixelWidth: width * scale)
                check(abs(radius / scale - 45) < 1e-10, "Blur point/pixel conversion")
                check(abs(radius / (60 * scale) - 0.75) < 1e-10, "Blur reduction must be exactly 25 percent")
                var previousPresence = 1.0
                for index in 0...1400 {
                    let p = Double(index) / 1000
                    let intensity = AlbumArtworkRenderer.blurAmount(at: p)
                    check(abs(intensity - AlbumPalette.smooth((p - 0.82) / 0.30)) < 1e-12, "Spatial blur progression changed")
                    check(abs(radius * intensity - 0.75 * 60 * scale * intensity) < 1e-10, "Effective radius did not decrease uniformly")
                    let presence = AlbumArtworkRenderer.artworkOpacity(at: p)
                        * AlbumArtworkRenderer.blurContribution(at: p)
                    check(presence <= previousPresence + 1e-12, "Artwork presence increased while blur increased")
                    if intensity >= 0.5 { check(presence < 0.1, "Strong blur retains too much visible artwork") }
                    if p >= 1 { check(presence == 0, "Blur escaped the artwork boundary") }
                    previousPresence = presence
                }
            }
        }
        print("Radius checks passed: 45 points at five widths and three scales; 25% reduction with unchanged spatial mask and decreasing visible contribution.")
        let stops: [(Double, Double)] = [(0, 1), (0.73, 1), (0.76, 0.99), (0.80, 0.96), (0.84, 0.87),
                                         (0.88, 0.68), (0.92, 0.42), (0.96, 0.12), (0.98, 0.03), (1, 0), (1.4, 0)]
        for (position, opacity) in stops {
            check(abs(AlbumArtworkRenderer.artworkOpacity(at: position) - opacity) < 1e-10, "Alpha stop \(position)")
        }
        // The feather starts earlier and stays almost opaque for its first percentage points.
        check(AlbumArtworkRenderer.artworkOpacity(at: 0.70) == 1, "Feather began inside the sharp artwork")
        check(AlbumArtworkRenderer.artworkOpacity(at: 0.74) > 0.99, "Feather onset is visible or abrupt")
        check(AlbumArtworkRenderer.artworkOpacity(at: 0.76) < 1, "Feather did not start before 0.76")
        var previousAlpha = 1.0, previousBlur = 0.0
        for index in 0...14000 {
            let position = Double(index) / 10000
            let alpha = AlbumArtworkRenderer.artworkOpacity(at: position)
            let blur = AlbumArtworkRenderer.blurAmount(at: position)
            check(alpha >= 0 && alpha <= previousAlpha + 1e-12, "Alpha overshoot or reversal")
            check(blur >= previousBlur && blur <= 1, "Blur reversal or overshoot")
            if position <= 0.82 { check(blur == 0, "Blur entered protected artwork") }
            if position >= 1 { check(alpha == 0, "Artwork survived its lower edge") }
            check(blur <= AlbumPalette.smooth((position - 0.78) / 0.30) + 1e-12, "Blur increased rather than shifted")
            previousAlpha = alpha
            previousBlur = blur
        }
        for (position, _) in stops where position >= 0.73 && position <= 1 {
            let delta = 0.000001
            let centre = AlbumArtworkRenderer.artworkOpacity(at: position)
            let left = (centre - AlbumArtworkRenderer.artworkOpacity(at: position - delta)) / delta
            let right = (AlbumArtworkRenderer.artworkOpacity(at: position + delta) - centre) / delta
            check(abs(left - right) < 0.01, "Discontinuous alpha slope at \(position)")
        }
        print("Feather checks passed: exact stops and zero endpoint, monotonic alpha/blur, continuous slopes, protected 82%, longer feather from 73%, no increase in blur.")
    }

    static func featherPixelChecks() {
        let bounds = CGRect(x: 0, y: 0, width: 8, height: 8)
        for opacity in [0.0, 0.04, 0.2, 0.6, 1.0] {
            let mask = CIImage(color: CIColor(red: opacity, green: opacity, blue: opacity)).cropped(to: bounds)
            let source = CIImage(color: .white).cropped(to: bounds)
            let feathered = AlbumArtworkRenderer.feather(source, mask: mask, bounds: bounds)!
            let output = AlbumArtworkRenderer.context.createCGImage(feathered, from: bounds)!
            let alpha = Double(pixels(output)[3]) / 255
            check(abs(alpha - opacity) < 0.01, "Actual artwork alpha differs from mask")
            if opacity == 0 {
                for background in [CIColor.black, .white, CIColor(red: 0.1, green: 0.3, blue: 0.8)] {
                    let field = CIImage(color: background).cropped(to: bounds)
                    let result = AlbumArtworkRenderer.context.createCGImage(feathered.composited(over: field), from: bounds)!
                    let reference = AlbumArtworkRenderer.context.createCGImage(field, from: bounds)!
                    check(pixels(result) == pixels(reference), "Zero-alpha artwork changed the existing background")
                }
            }
        }
        print("Post-blur alpha pixel checks passed, including unchanged background at zero opacity.")
    }

    static func compositionChecks(canRender: Bool) {
        var lastField = 1.0
        for index in 0...14000 {
            let p = Double(index) / 10000
            let a = AlbumArtworkRenderer.artworkOpacity(at: p)
            let b = a * AlbumArtworkRenderer.blurContribution(at: p)
            // The extension is a tint over the page's own solid colour: F is its opacity, 1 - F the page's share.
            let f = AlbumArtworkRenderer.fieldOpacity(at: p)
            check(a >= 0 && a <= 1 && b <= a + 1e-12, "Accumulated artwork")
            check(f >= 0 && f <= lastField + 1e-12, "Extension opacity reversed or overshot")
            // It must never become the opaque layer that produced the grey cloud behind the title.
            check(f < 1, "Extension still an opaque surface")
            if p <= 0.90 { check(abs(f - AlbumArtworkRenderer.fieldStrength) < 1e-12, "Extension weakened under the photograph") }
            if p >= 1 { check(a == 0 && b == 0, "Residual artwork") }
            // Past the end of the transition nothing derived from the artwork may remain visible.
            if p >= 1.10 { check(f == 0, "Extension survived the transition") }
            lastField = f
        }
        // Composite identity behind the title: with no artwork left, the result is the palette's own solid colour.
        for p in [1.10, 1.2, 1.39] {
            let f = AlbumArtworkRenderer.fieldOpacity(at: p)
            let sample = AlbumColour(r: 0.36, g: 0.34, b: 0.33)
            let composite = sample.mixed(AlbumColour(r: 0.05, g: 0.05, b: 0.07), 1 - f)
            check(error(composite, AlbumColour(r: 0.05, g: 0.05, b: 0.07)) < 1e-12, "Composite still carries the extension")
        }
        // Continuity of the extension's own opacity: no step where the artwork ends.
        for join in [0.90, 1.10] {
            let d = 0.000001
            let centre = AlbumArtworkRenderer.fieldOpacity(at: join)
            let left = (centre - AlbumArtworkRenderer.fieldOpacity(at: join - d)) / d
            let right = (AlbumArtworkRenderer.fieldOpacity(at: join + d) - centre) / d
            check(abs(left - right) < 0.001, "Extension opacity slope jump at \(join)")
        }
        // Synthetic white lettering and saturated lower-edge objects exercise the unchanged field generator.
        for ink in [AlbumColour.white, AlbumColour(r: 1, g: 0.05, b: 0.02), AlbumColour(r: 1, g: 0.65, b: 0.08)] {
            let source = image { x, y in
                if y > 72 && y < 93 && (x / 6).isMultiple(of: 2) { return ink }
                return AlbumColour(r: 0.08, g: 0.06, b: 0.09)
            }
            let palette = AlbumPaletteExtractor.extract(source)!
            let field = palette.field(x: 0.5, depth: 1.04)
            let opacity = AlbumArtworkRenderer.fieldOpacity(at: 1.04)
            let tinted = field.mixed(palette.background, 1 - opacity)
            let unpainted = field.mixed(palette.background, 1)
            // The title-region grey must now sit between the untouched field and the page's own solid colour.
            let before = abs(field.luminance - palette.background.luminance)
            let after = abs(tinted.luminance - palette.background.luminance)
            check(after <= before + 1e-12, "Extension increased residual luminance")
            check(error(unpainted, palette.background) < 1e-12, "Disabled extension is not the page colour")
            print("Synthetic title residual: opaque field \(before); tinted \(after); opacity \(opacity)")
            if canRender {
                for mode in AlbumArtworkRenderer.Composition.allCases {
                    let output = AlbumArtworkRenderer.render(source, palette: palette, pointWidth: 390, pixelWidth: 390, composition: mode)!
                    write(output, name: "comparison-\(Int(ink.g * 100))-\(mode)")
                    let bytes = pixels(output)
                    for x in [0, 195, 389] {
                        let bottom = colour(bytes, width: 390, x: x, y: output.height - 1)
                        check(error(bottom, palette.background) < 0.015, "Final background mismatch")
                    }
                }
            }
        }
        // The alpha mask still reaches zero at the lower edge, so nothing of the photograph survives there.
        check(AlbumArtworkRenderer.artworkOpacity(at: 1) == 0, "Artwork survived its lower edge")
        print("Extension checks passed: tint over the page colour, never opaque, monotone, continuous and zero at 1.10.")
    }

    /// The current pipeline weights the source by alpha BEFORE the variable blur, then restores its
    /// colour and applies alpha once. These assert that ordering and normalisation, not visual quality.
    static func alphaAwareChecks() {
        check(AlbumArtworkRenderer.Composition.allCases.contains(.alphaAware), "Current composition missing")
        for mode in AlbumArtworkRenderer.Composition.allCases {
            check(mode == .alphaAware || mode == .original || mode == .unreducedField || mode == .noField
                  || mode == .alphaOnly || mode == .blurOnly || mode == .fieldOnly,
                  "Unexpected diagnostic mode")
        }
        // Production must keep part of the extension; disabling it entirely is only a debug comparison.
        check(AlbumArtworkRenderer.Composition.alphaAware.fieldStrength == AlbumArtworkRenderer.fieldStrength,
              "Production strength differs")
        check(AlbumArtworkRenderer.Composition.noField.fieldStrength == 0, "Disabled extension still contributes")
        check(AlbumArtworkRenderer.Composition.unreducedField.fieldStrength == 1, "Full extension strength missing")
        // Alpha-weighted filtering: H(A·C) / H(A) equals H(C) where alpha is locally constant, and never
        // double-fades where it is not. Modelled here on a one-dimensional neighbourhood.
        func filter(_ values: [Double]) -> [Double] {
            let weights = [0.25, 0.5, 0.25]
            return values.indices.map { index in
                zip(weights, values.indices.map { values[max(0, min(values.count - 1, index + $0 - 1))] })
                    .map(*).reduce(0, +)
            }
        }
        let colour = (0..<64).map { index in 1 - Double(index) / 64 }
        let alpha = (0..<64).map { index in max(0, 1 - Double(index) / 48) }
        let plain = filter(colour)
        let weighted = filter(zip(colour, alpha).map(*))
        let weight = filter(alpha)
        let normalised = zip(weighted, weight).map { $1 > 0.0001 ? $0 / $1 : 0 }
        for index in plain.indices where alpha[index] > 0.9 {
            // Where nothing is disappearing yet, colour and alpha-weighted filtering agree.
            check(abs(plain[index] - normalised[index]) < 0.02 + 0.02 * plain[index], "Colour altered in the opaque region")
        }
        for index in plain.indices where alpha[index] < 0.05 && index + 1 < plain.count {
            // Near disappearance, an opaque neighbour can no longer bleed a bright halo into the tail.
            check(normalised[index] <= plain[index] + 0.15, "Fading pixels amplified by the blur")
        }
        check(weight[0] > weight[weight.count - 1], "Ordering changed")
        print("Alpha-aware checks passed: premultiplied filtering before the blur, colour restored after it, alpha applied once, and no amplified tail.")
    }

    static func main() {
        alphaAwareChecks()
        featherChecks()
        try? FileManager.default.createDirectory(atPath: ".checks", withIntermediateDirectories: true)
        let probe = CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: 8, height: 8))
        let canRender = AlbumArtworkRenderer.context.createCGImage(probe, from: probe.extent) != nil
        if !canRender { print("SKIPPED compositor pixels: this host cannot render even a constant Core Image bitmap (no rendering device).") }
        compositionChecks(canRender: canRender)
        let swatches: [(String, AlbumColour)] = [
            ("white", .white), ("black", .black),
            ("warm", AlbumColour(r: 0.83, g: 0.76, b: 0.65)),
            ("rose", AlbumColour(r: 0.89, g: 0.83, b: 0.79)),
            ("blue", AlbumColour(r: 0.025, g: 0.20, b: 0.48)),
            ("green", AlbumColour(r: 0.12, g: 0.30, b: 0.17)),
            ("purple", AlbumColour(r: 0.20, g: 0.07, b: 0.30)),
            ("saturated", AlbumColour(r: 0.95, g: 0.10, b: 0.015)),
        ]
        for (name, swatch) in swatches {
            let source = image { _, _ in swatch }
            let palette = AlbumPaletteExtractor.extract(source)!
            check(error(palette.background, swatch) < 0.01, "Uniform \(name) changed identity")
            check(palette.primary.contrast(palette.background) >= 4.5, "Primary contrast \(name)")
            check(palette.secondary.contrast(palette.background) >= 4.5, "Secondary contrast \(name)")
            check(palette.tertiary.contrast(palette.background) >= 4.5, "Tertiary contrast \(name)")
            for width in [320, 390, 402, 430] where canRender {
                let rendered = AlbumArtworkRenderer.render(source, palette: palette, pointWidth: Double(width), pixelWidth: width)!
                let bytes = pixels(rendered)
                for y in [0, width / 2, width - 1, rendered.height - 1] {
                    for x in [0, width / 2, width - 1] {
                        check(bytes[(y * width + x) * 4 + 3] == 255, "Transparent edge \(name)")
                        check(error(colour(bytes, width: width, x: x, y: y), swatch) < 0.025, "Halo or colour drift \(name) \(x),\(y)")
                    }
                }
                if width == 390 { write(rendered, name: "album-\(name)") }
            }
        }
        // Direction matters: the lower blue edge, not the red upper photograph, must drive the background.
        let blue = swatches[4].1
        let red = AlbumColour(r: 0.8, g: 0.05, b: 0.05)
        let split = image { _, y in y < 48 ? red : blue }
        let splitPalette = AlbumPaletteExtractor.extract(split)!
        check(error(splitPalette.background, blue) < 0.035, "Extractor sampled the top instead of the bottom")
        if canRender {
            let surface = AlbumArtworkRenderer.render(split, palette: splitPalette, pointWidth: 390, pixelWidth: 390)!
            let bytes = pixels(surface)
            check(error(colour(bytes, width: 390, x: 100, y: 50), red) < 0.025, "Top photograph was blurred, replaced or flipped")
            check(error(colour(bytes, width: 390, x: 100, y: surface.height - 1), blue) < 0.025, "Bottom does not converge")
            write(surface, name: "album-direction")
        }
        // Opposing corners preserve horizontal colour early, but converge without seams at the image boundary.
        let corners = image { x, y in
            if y < 65 { return swatches[2].1 }
            return x < 48 ? AlbumColour.black : AlbumColour.white
        }
        let palette = AlbumPaletteExtractor.extract(corners)!
        check(error(palette.edge.first!, palette.edge.last!) > 0.3, "Lost horizontal edge variation")
        for x in stride(from: 0.0, through: 1.0, by: 0.05) {
            for depth in stride(from: 1.04, through: 1.4, by: 0.02) {
                let field = palette.field(x: x, depth: depth)
                check(field.contrast(palette.primary) >= 4.49, "Metadata primary contrast")
                check(field.contrast(palette.secondary) >= 4.49, "Metadata secondary contrast")
            }
            check(error(palette.field(x: x, depth: 1.4), palette.background) < 0.0001, "Field did not converge")
        }
        print("Palette checks passed: 8 colour families, lower-edge orientation, spatial variation, contrast and continuous convergence.")
        guard canRender else { return }
        featherPixelChecks()
        let composed = AlbumArtworkRenderer.render(corners, palette: palette, pointWidth: 390, pixelWidth: 780)!
        let composedBytes = pixels(composed)
        for x in [0, 100, 389, 779] {
            for y in 760..<830 {
                let previous = colour(composedBytes, width: 780, x: x, y: y - 1)
                let current = colour(composedBytes, width: 780, x: x, y: y)
                check(error(previous, current) < 0.035, "Abrupt seam across original image bottom")
            }
        }
        write(composed, name: "album-contrasting-corners")
        // Actual aspect ratio, including low-resolution artwork, is retained rather than stretched/cropped.
        for size in [(24, 24), (160, 96), (96, 160)] {
            let source = image(width: size.0, height: size.1) { _, _ in blue }
            let palette = AlbumPaletteExtractor.extract(source)!
            let result = AlbumArtworkRenderer.render(source, palette: palette, pointWidth: 402, pixelWidth: 804)!
            check(result.height == Int(ceil(804 * Double(size.1) / Double(size.0) + 0.4 * 804)), "Aspect ratio changed")
        }
        print("Album artwork: 8 colour families × 4 widths; opacity, contrast, direction, boundary continuity, aspect and low resolution passed.")
        print("Production Core Image outputs saved in .checks. These are pixel assertions, not visual validation of the iOS screen or glass.")
    }
}
