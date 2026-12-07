import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation

/// A single opaque, precomposited surface. The sharp image keeps its aspect ratio and full width.
nonisolated enum AlbumArtworkRenderer {
    static let context = CIContext(options: [
        .workingColorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB) ?? CGColorSpaceCreateDeviceRGB(),
        .outputColorSpace: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
        .workingFormat: NSNumber(value: CIFormat.RGBAh.rawValue),
        .cacheIntermediates: false,
    ])

    /// Bumped whenever the composited surface changes, so a cached surface is never reused by another pipeline.
    static let revision = 2

    /// Alpha does the dissolving; blur only softens the remaining detail. Reduced from 60 to 45 points
    /// to limit bright lettering's spatial spread without moving or steepening the intensity mask.
    static func blurRadius(pointWidth: Double, pixelWidth: Double) -> Double {
        45 * pixelWidth / pointWidth
    }

    /// Independent of the chromatic field: positions are fractions of the rendered photograph's height.
    /// Shift the existing blur four percentage points down without increasing its radius or ramp steepness.
    static func blurAmount(at position: Double) -> Double {
        AlbumPalette.smooth((position - 0.82) / 0.30)
    }

    /// The dissolve starts just after the sharp three quarters, so the same opacity loss spreads over
    /// more of the photograph and its onset is almost imperceptible.
    private static let alphaStops: [(position: Double, opacity: Double)] = [
        (0.73, 1), (0.76, 0.99), (0.80, 0.96), (0.84, 0.87),
        (0.88, 0.68), (0.92, 0.42), (0.96, 0.12), (0.98, 0.03), (1, 0),
    ]

    /// Monotone cubic Hermite slopes: continuous first derivative, no overshoot and no plateau at each stop.
    /// Zero endpoint slopes join the fully opaque and fully transparent regions without a visible onset.
    private static let alphaSlopes: [Double] = {
        var slopes = [Double](repeating: 0, count: alphaStops.count)
        for index in 1..<(alphaStops.count - 1) {
            let previous = alphaStops[index - 1], current = alphaStops[index], next = alphaStops[index + 1]
            let left = current.position - previous.position
            let right = next.position - current.position
            let before = (current.opacity - previous.opacity) / left
            let after = (next.opacity - current.opacity) / right
            let first = 2 * right + left, second = right + 2 * left
            slopes[index] = (first + second) / (first / before + second / after)
        }
        return slopes
    }()

    static func artworkOpacity(at position: Double) -> Double {
        guard position > 0.73 else { return 1 }
        guard position < 1 else { return 0 }
        for index in 0..<(alphaStops.count - 1) {
            let start = alphaStops[index], end = alphaStops[index + 1]
            guard position <= end.position else { continue }
            let length = end.position - start.position
            let t = (position - start.position) / length
            let t2 = t * t, t3 = t2 * t
            let opacity = (2 * t3 - 3 * t2 + 1) * start.opacity
                + (t3 - 2 * t2 + t) * length * alphaSlopes[index]
                + (-2 * t3 + 3 * t2) * end.opacity
                + (t3 - t2) * length * alphaSlopes[index + 1]
            return min(1, max(0, opacity))
        }
        return 0
    }

    /// Alpha applies to the complete blurred source BEFORE it is composited over the unchanged colour field.
    /// There is no second, unmasked artwork copy. The final page surface itself remains opaque.
    static func feather(_ artwork: CIImage, mask: CIImage, bounds: CGRect) -> CIImage? {
        let blend = CIFilter.blendWithMask()
        blend.inputImage = artwork
        blend.backgroundImage = CIImage(color: .clear).cropped(to: bounds)
        blend.maskImage = mask
        return blend.outputImage?.cropped(to: bounds)
    }

    /// Internal comparisons for the renderer checks and the Debug comparison sheet; never a UI setting.
    enum Composition: CaseIterable {
        /// The previous pipeline, kept only to compare against.
        case original
        /// Alpha feathering, no blur.
        case alphaOnly
        /// Blur without the opacity masks, to see what the filter alone spreads.
        case blurOnly
        /// Complete composition with the extension at full strength.
        case unreducedField
        /// Complete composition with the extension disabled.
        case noField
        /// The chromatic extension alone.
        case fieldOnly
        /// Production.
        case alphaAware

        var fieldStrength: Double {
            switch self {
            case .noField, .alphaOnly, .blurOnly: 0
            case .unreducedField, .fieldOnly, .original: 1
            case .alphaAware: AlbumArtworkRenderer.fieldStrength
            }
        }
    }

    /// Keep radius and visibility independent. Only the increasingly blurred tail loses extra weight.
    static func blurContribution(at position: Double) -> Double {
        1 - 0.25 * AlbumPalette.smooth((position - 0.86) / 0.14)
    }

    /// The extension's own opacity, NOT a change to palette.field or its generated colours. As an opaque layer
    /// the field outlived the artwork, and its wide lower-edge average stayed behind the title as a grey cloud.
    /// It now contributes as a tint over the page's own solid colour and reaches exactly zero where the artwork's
    /// colours no longer belong: before the title, not behind it.
    static let fieldStrength = 0.7

    static func fieldOpacity(at position: Double, strength: Double = AlbumArtworkRenderer.fieldStrength) -> Double {
        strength * AlbumPalette.smooth((1.10 - position) / 0.20)
    }

    static func render(_ image: CGImage, palette: AlbumPalette, pointWidth: Double, pixelWidth: Int,
                       composition: Composition = .alphaAware) -> CGImage? {
        guard pointWidth > 0, pixelWidth > 0, !Task.isCancelled else { return nil }
        let width = Double(pixelWidth)
        let artHeight = width * Double(image.height) / Double(image.width)
        let height = ceil(artHeight + 0.4 * width)
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        // All masks use distance down from the original photograph's top. CI coordinates increase upwards.
        let maskHeight = Int(height)
        let radius = blurRadius(pointWidth: pointWidth, pixelWidth: width)
        let paddedBounds = bounds.insetBy(dx: -radius * 3, dy: -radius * 3)
        func mask(_ value: (Double) -> Double) -> CIImage? {
            var samples = [UInt16](repeating: 0, count: maskHeight)
            for row in 0..<maskHeight {
                let position = Double(row) / artHeight
                samples[row] = UInt16((min(1, max(0, value(position))) * 65535).rounded())
            }
            let data = samples.withUnsafeBytes { Data($0) }
            guard let provider = CGDataProvider(data: data as CFData),
                  let bitmap = CGImage(width: 1, height: maskHeight, bitsPerComponent: 16, bitsPerPixel: 16,
                                       bytesPerRow: 2, space: CGColorSpace(name: CGColorSpace.linearGray) ?? CGColorSpaceCreateDeviceGray(),
                                       bitmapInfo: .byteOrder16Little,
                                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
            else { return nil }
            return CIImage(cgImage: bitmap).transformed(by: CGAffineTransform(scaleX: width, y: 1))
                .clampedToExtent().cropped(to: paddedBounds)
        }
        // Low-frequency field: horizontal Gaussian sampling plus linear-light convergence, never stretched objects.
        let fieldWidth = 96, fieldHeight = max(1, Int(ceil(height / width * 96)))
        var pixels = [UInt8](repeating: 255, count: fieldWidth * fieldHeight * 4)
        for y in 0..<fieldHeight {
            if Task.isCancelled { return nil }
            let down = Double(y) / Double(max(1, fieldHeight - 1)) * height
            let depth = (down - artHeight + width) / width
            for x in 0..<fieldWidth {
                let colour = palette.field(x: Double(x) / Double(fieldWidth - 1), depth: depth)
                let index = (y * fieldWidth + x) * 4
                pixels[index] = UInt8((colour.r * 255).rounded())
                pixels[index + 1] = UInt8((colour.g * 255).rounded())
                pixels[index + 2] = UInt8((colour.b * 255).rounded())
            }
        }
        guard let outputSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let blurMask = mask(blurAmount(at:)),
              let alphaMask = mask({ position in
                  artworkOpacity(at: position)
                      * (composition == .original || composition == .alphaOnly ? 1 : blurContribution(at: position))
              }),
              let fieldMask = mask({ position in
                  fieldOpacity(at: position, strength: composition.fieldStrength)
              }),
              let provider = CGDataProvider(data: Data(pixels) as CFData),
              let fieldImage = CGImage(width: fieldWidth, height: fieldHeight, bitsPerComponent: 8, bitsPerPixel: 32,
                                       bytesPerRow: fieldWidth * 4, space: outputSpace,
                                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { return nil }
        let field = CIImage(cgImage: fieldImage)
            .transformed(by: CGAffineTransform(scaleX: width / Double(fieldWidth), y: height / Double(fieldHeight)))
            .clampedToExtent()
            .applyingGaussianBlur(sigma: width / 96)
            .cropped(to: bounds)
        let factor = width / Double(image.width)
        let original = CIImage(cgImage: image)
            .transformed(by: CGAffineTransform(scaleX: factor, y: factor))
            .transformed(by: CGAffineTransform(translationX: 0, y: height - artHeight))
        let variable = CIFilter.maskedVariableBlur()
        // Keep filter work finite. Clamp first, then retain three radii of opaque overscan.
        let paddedSource = original.clampedToExtent().cropped(to: paddedBounds)
        // Every complete composition filters alpha-weighted colour, not the opaque photograph.
        let weighted = composition == .noField || composition == .unreducedField || composition == .alphaAware
        if weighted {
            // Filter premultiplied (A*C, A), not opaque C. Lower-edge samples with A=0 cannot seed reflections.
            guard let weighted = feather(paddedSource, mask: alphaMask, bounds: paddedBounds) else { return nil }
            variable.inputImage = weighted
        } else {
            variable.inputImage = paddedSource
        }
        variable.mask = blurMask
        // 45 screen points, converted into this render's pixel coordinate system, NOT the device's scale.
        variable.radius = Float(radius)
        guard let blurred = variable.outputImage, !Task.isCancelled else { return nil }
        // Clamp is sampling overscan only: never publish repeated lower-edge pixels outside the photograph.
        let sourceBounds = CGRect(x: 0, y: height - artHeight, width: width, height: artHeight)
        let source: CIImage
        if weighted {
            // H(A*C) / H(A): restore colour, not opacity. The alpha floor (0.08) bounds the division
            // where the weighted alpha nears zero, so no dark or noisy pixel is amplified by it.
            let safe = blurred.applyingFilter("CIColorClamp", parameters: [
                "inputMinComponents": CIVector(x: 0, y: 0, z: 0, w: 0.08),
                "inputMaxComponents": CIVector(x: 16, y: 16, z: 16, w: 1),
            ])
            source = safe.unpremultiplyingAlpha().settingAlphaOne(in: sourceBounds)
        } else if composition == .alphaOnly {
            source = original
        } else {
            source = composition == .original ? blurred : blurred.cropped(to: sourceBounds)
        }
        guard let feathered = feather(source, mask: alphaMask, bounds: bounds) else { return nil }
        // The extension is a tint over the page's own unchanged solid colour, never an opaque surface of its own.
        let colour = palette.background
        let solid = CIImage(color: CIColor(red: colour.r, green: colour.g, blue: colour.b)).cropped(to: bounds)
        let backdrop: CIImage
        if composition == .noField {
            backdrop = solid
        } else if composition == .fieldOnly {
            backdrop = field
        } else {
            guard let tinted = feather(field, mask: fieldMask, bounds: bounds) else { return nil }
            backdrop = tinted.composited(over: solid)
        }
        var result = (composition == .blurOnly ? source : feathered).composited(over: backdrop)
        if composition == .fieldOnly { result = field }
        return context.createCGImage(result.cropped(to: bounds), from: bounds, format: .RGBA8,
                                     colorSpace: outputSpace)
    }
}
