import SwiftUI
import YTMCore

nonisolated extension AlbumColour {
    var color: Color { Color(.sRGB, red: r, green: g, blue: b) }
}

/// Propagated only from an album destination to its own tab's floating mini player.
struct AlbumSurface: Equatable {
    let route: Route
    let palette: AlbumPalette
}

struct AlbumSurfacePreference: PreferenceKey {
    static var defaultValue: [AlbumSurface] { [] }

    static func reduce(value: inout [AlbumSurface], nextValue: () -> [AlbumSurface]) {
        value.append(contentsOf: nextValue())
    }
}

struct AlbumAppearance {
    let palette: AlbumPalette

    var background: Color { palette.background.color }
    var primary: Color { palette.primary.color }
    var secondary: Color { palette.secondary.color }
    var tertiary: Color { palette.tertiary.color }
    var separator: Color { palette.separator.color }
    var primaryButtonBackground: Color { primary }
    var primaryButtonForeground: Color { background }
    var secondaryButtonBackground: Color { palette.secondaryButton.color }
    var scheme: ColorScheme { palette.isLight ? .light : .dark }
}
