import SwiftUI
import YTMCore

// Compiled inside the Lily app target, not in the package: it reads the app's own services and
// settings, which a package cannot import.
//
// It is one composition point, and it is the whole of what the design's views need from the host
// beside the services they already call: the design's colours, under the design's own environment
// key. Every official screen keeps reading `\.theme`, which is untouched in the host and still the
// app's own.

extension AppModel {
    /// The design's colours, from the app's own settings, artwork and the phone's appearance.
    ///
    /// Read per screen that asks, from the same settings the official theme reads, so the two can
    /// never disagree about the look, the accent or the artwork.
    var designTheme: DesignTheme {
        DesignTheme(settings: settings.value, artworkAccent: artwork?.vivid, system: appearance)
    }
}
