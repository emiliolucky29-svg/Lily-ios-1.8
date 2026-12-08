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

// The official screens and controls the design's own pages do not draw, given a way in from the page nearest
// to them. Every one of them is the host's own implementation, called through the host's own route or its own
// view: nothing here reimplements a capability, and nothing here is a copy of one. The design's views are not
// edited to reach them — `Integration/profiles.json` inserts this one view into the design's Library lead, and
// that insertion is the whole of the connection.

struct DesignHostEntries: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        VStack(alignment: .leading, spacing: DesignLibraryMetrics.cardGap) {
            // The account's folders, each opening the host's own FolderScreen.
            if !app.folders.isEmpty {
                DesignLibraryCard {
                    ForEach(app.folders) { folder in
                        DesignLibraryRow(title: folder.name, route: .folder(folder.id))
                    }
                }
            }
            // Replay draws the host's own ReplayScreen, which carries its history import with it; Your files is
            // the host's file list and importer; Release Radar is its own screen. All three are routes the host
            // already declares and already builds.
            DesignLibraryCard {
                DesignLibraryRow(title: String(localized: "Replay"), route: .replay)
                DesignLibraryRow(title: String(localized: "Your files"), route: .yourFiles)
                DesignLibraryRow(title: String(localized: "Release Radar"), route: .releaseRadar)
            }
            // The host's own import button: a CSV from Files, or a Spotify playlist.
            ImportPlaylistButton()
        }
    }
}

