import SwiftUI
import YTMCore

/// Built from what the phone holds, so it opens offline. It opens as a playlist does, from the songs' collage, with
/// the albums and playlists under them.
struct DownloadsScreen: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        if let page = app.player.downloads.page, let header = page.header {
            TrackCollectionScreen(page: page, header: header, route: .downloads)
        } else {
            PageStatus(phase: .empty("Songs, albums and playlists you download show up here."), tint: Theme.routeTint(.downloads))
                .navigationTitle("Downloads")
        }
    }
}
