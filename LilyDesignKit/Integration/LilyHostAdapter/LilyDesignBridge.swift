import SwiftUI
import YTMCore

// Compiled inside the Lily app target, not in the package: it reads the app's own services and
// settings, which a package cannot import.
//
// This is the whole of what the design needs from the host beside the services it already calls, and
// each piece is here for a stated reason.

extension AppModel {
    /// The design's colours, from the app's own settings, artwork and the phone's appearance.
    ///
    /// Read per screen that asks, from the same settings the official theme reads, so the two can
    /// never disagree about the look, the accent or the artwork. The official `\.theme` is untouched
    /// and every official screen keeps reading it.
    var designTheme: DesignTheme {
        DesignTheme(settings: settings.value, artworkAccent: artwork?.vivid, system: appearance)
    }
}

extension Route {
    /// Whether this route lists albums, for the design's page view to reorder them by artist.
    ///
    /// The design declared this beside its own `PageModel`, which is not installed: the host builds one
    /// `PageModel` per screen and the design's views read it, so the design's older copy is not in the
    /// build. The three members it declared that the host also has — `listsPlaylists`, `showsPinBadges`
    /// and `pagesOnScroll` — come from the host's own `PageModel.swift`. This one the host has never
    /// had, and the design's `PageScreen` reads it, so it is declared here: the design's own definition,
    /// unchanged, in the adapter rather than in a second model.
    var listsAlbums: Bool { self == .library || self == .libraryAlbums }
}
