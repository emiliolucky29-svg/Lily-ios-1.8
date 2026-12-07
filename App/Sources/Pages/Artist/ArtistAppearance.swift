import SwiftUI
import YTMCore

/// An artist page's colours. The page colour and the inks come from the photograph's own palette; the fill of Play
/// and the star is a separate accent, and stays the neutral high-contrast ink unless the provider gives an artist
/// colour of its own. Nothing here changes the extractor or the generated field.
nonisolated struct ArtistAppearance {
    let palette: AlbumPalette

    var background: Color { palette.background.color }
    var primary: Color { palette.primary.color }
    var secondary: Color { palette.secondary.color }
    var tertiary: Color { palette.tertiary.color }
    var separator: Color { palette.separator.color }

    /// White on a dark page, black on a light one: Apple Music's default personalised controls.
    var accent: Color { palette.primary.color }
    var playBackground: Color { accent }
    var playForeground: Color { palette.background.color }
    var buttonBackground: Color { palette.secondaryButton.color }
    var buttonForeground: Color { palette.primary.color }

    /// A surface above the page colour rather than a fixed white, black or grey card. A near-black page needs more
    /// lift than a mid-tone one to read as the same slightly raised surface.
    var cardBackground: Color {
        let lift = palette.isLight
            ? palette.background.mixed(.black, 0.06)
            : palette.background.mixed(.white, 0.15)
        return lift.color
    }

    /// One hair of the page's own separator, never a hard white line.
    var cardBorder: Color { palette.separator.color.opacity(0.55) }

    var scheme: ColorScheme { palette.isLight ? .light : .dark }
}
