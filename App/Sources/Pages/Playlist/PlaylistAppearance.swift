import SwiftUI
import YTMCore

/// A playlist's colours, taken from its cover by the album extractor: one surface behind everything, from the status
/// bar to the last row, with ink chosen for contrast on it rather than for the phone's appearance.
nonisolated struct PlaylistAppearance {
    let palette: AlbumPalette

    var background: Color { palette.background.color }
    /// The surface's foot, six per cent toward black: atmospheric, and far too slight to band.
    var backgroundBottom: Color { palette.background.mixed(.black, 0.06).color }
    var primary: Color { palette.primary.color }
    var secondary: Color { palette.secondary.color }
    var tertiary: Color { palette.tertiary.color }
    var separator: Color { palette.separator.color }
    /// A wash over the surface, for the buttons either side of Play.
    var secondaryButtonFill: Color { palette.secondaryButton.color }
    var primaryButtonFill: Color { palette.primary.color }
    var primaryButtonForeground: Color { palette.background.color }
    var scheme: ColorScheme { palette.isLight ? .light : .dark }
    var isLight: Bool { palette.isLight }

    static let placeholder = PlaylistAppearance(palette: .placeholder)

    var gradient: LinearGradient {
        LinearGradient(colors: [background, backgroundBottom], startPoint: .top, endPoint: .bottom)
    }
}
