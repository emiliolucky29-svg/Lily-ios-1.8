import Foundation

// The design's own colour maths, moved here from the app unchanged so `Theme` can be built without the host. The
// numbers and the algorithm are the app's: the readable range is what keeps white text at 4.5:1 over any artwork.

extension RGB {
    public static let white = RGB(r: 1, g: 1, b: 1)
    public static let black = RGB(r: 0, g: 0, b: 0)

    /// `weight` of this colour, the rest of `other`.
    public func mixed(with other: RGB, weight: Double) -> RGB {
        RGB(r: r * weight + other.r * (1 - weight), g: g * weight + other.g * (1 - weight), b: b * weight + other.b * (1 - weight))
    }

    /// The HSV value divided by 1 + `factor`, which scales every sRGB channel alike.
    public func darker(_ factor: Double) -> RGB {
        RGB(r: r / (1 + factor), g: g / (1 + factor), b: b / (1 + factor))
    }
}

public enum ArtworkPalette {
    /// The least saturation an accent gives, which greyish artwork gets.
    private static let minSaturation = 0.25
    /// How much colour, summed over the 256 pixels sampled, makes a hue worth following.
    private static let colourfulWeight = 2.0

    /// A saturated take on an `accent`, for controls drawn in it rather than backgrounds behind white text; nil when
    /// it is greyish.
    public static func vivid(_ accent: RGB) -> RGB? {
        let (h, s, _) = hsl(accent)
        // A little above the floor, as the colour went through 8-bit channels.
        return s > minSaturation + 0.05 ? fromHSL(h, max(s, 0.5), 0.5) : nil
    }

    /// Just light or dark enough to read as text on the look's background, and in the dark looks behind white icons
    /// (WCAG 4.5:1, 3:1).
    public static func readable(_ colour: RGB, look: DesignLook) -> RGB {
        readable(colour, light: look == .light)
    }

    public static func readable(_ colour: RGB, light: Bool) -> RGB {
        let range = light ? 0.0...0.18 : 0.175...0.3
        let lum = luminance(colour)
        if range.contains(lum) { return colour }
        // A little inside the range, which rounding to 8-bit channels could otherwise step out of.
        let target = lum > range.upperBound ? range.upperBound - 0.01 : range.lowerBound + 0.01
        // Luminance rises with lightness, so halve the range towards the target.
        let (h, s, _) = hsl(colour)
        var (low, high) = (0.0, 1.0)
        for _ in 0..<20 {
            let mid = (low + high) / 2
            if luminance(rgb(h, s, mid)) < target { low = mid } else { high = mid }
        }
        return fromHSL(h, s, (low + high) / 2)
    }

    /// WCAG's.
    public static func luminance(_ colour: RGB) -> Double {
        func linear(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(colour.r) + 0.7152 * linear(colour.g) + 0.0722 * linear(colour.b)
    }

    /// Rounded through 8-bit channels, which `vivid`'s threshold allows for.
    static func fromHSL(_ h: Double, _ s: Double, _ l: Double) -> RGB {
        func byte(_ c: Double) -> Double { min(max((c * 255).rounded(), 0), 255) / 255 }
        let colour = rgb(h, s, l)
        return RGB(r: byte(colour.r), g: byte(colour.g), b: byte(colour.b))
    }

    static func hsl(_ colour: RGB) -> (h: Double, s: Double, l: Double) {
        let (r, g, b) = (colour.r, colour.g, colour.b)
        let high = max(r, g, b)
        let low = min(r, g, b)
        let l = (high + low) / 2
        let d = high - low
        if d < 1e-6 { return (0, 0, l) }
        let s = d / (1 - abs(2 * l - 1))
        let h = if high == r {
            ((g - b) / d).euclideanRemainder(6)
        } else if high == g {
            (b - r) / d + 2
        } else {
            (r - g) / d + 4
        }
        return (h * 60, s, l)
    }

    static func rgb(_ h: Double, _ s: Double, _ l: Double) -> RGB {
        let c = (1 - abs(2 * l - 1)) * s
        let x = c * (1 - abs((h / 60).euclideanRemainder(2) - 1))
        let m = l - c / 2
        let (r, g, b): (Double, Double, Double) = switch Int(h / 60) {
        case 0: (c, x, 0)
        case 1: (x, c, 0)
        case 2: (0, c, x)
        case 3: (0, x, c)
        case 4: (x, 0, c)
        default: (c, 0, x)
        }
        return RGB(r: r + m, g: g + m, b: b + m)
    }
}

private extension Double {
    func euclideanRemainder(_ divisor: Double) -> Double {
        let remainder = truncatingRemainder(dividingBy: divisor)
        return remainder < 0 ? remainder + divisor : remainder
    }
}

/// Never System, which is resolved to the look it shows before it reaches the design.
public enum DesignLook: String, Codable, CaseIterable, Sendable {
    case dark, light, black, system
}

/// The look and accent the design draws with. The host resolves System against the phone's appearance first, so
/// the design never has to ask.
public struct ThemeInput: Equatable, Sendable {
    public var look: DesignLook
    /// The accent as the host has it; nil for "from the artwork", which the artwork snapshot supplies.
    public var accent: RGB?
    /// Whether the look follows the phone, which keeps the window's own scheme.
    public var followsSystem: Bool

    public init(look: DesignLook = .black, accent: RGB? = nil, followsSystem: Bool = false) {
        self.look = look
        self.accent = accent
        self.followsSystem = followsSystem
    }

    /// What Now Playing draws with: Black, always, whatever the app's own look is.
    public static func player(accent: RGB?) -> ThemeInput {
        ThemeInput(look: .black, accent: accent)
    }
}
