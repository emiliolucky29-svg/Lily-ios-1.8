import SwiftUI

/// YouTube's history when the account keeps one, else the songs this phone played, which is here signed out too.
/// Both open as a playlist does, from the songs' own collage and rows.
struct HistoryScreen: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        if app.isSignedIn && app.settings.value.youtubeHistory {
            PageScreen(route: .history)
        } else {
            LocalHistoryScreen()
        }
    }
}

private struct LocalHistoryScreen: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        if let page = app.history.page, let header = page.header {
            TrackCollectionScreen(page: page, header: header, route: .history)
        } else {
            PageStatus(phase: .empty("Songs you play will show up here."), tint: Theme.routeTint(.history))
                .navigationTitle("History")
                .navigationBarTitleDisplayMode(.inline)
        }
    }
}
