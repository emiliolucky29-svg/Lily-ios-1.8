import SwiftUI
import YTMCore

struct BlockedArtistsScreen: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    var body: some View {
        SettingsPageView(title: "Blocked artists") {
            if app.blocked.isEmpty {
                empty
            } else {
                SettingsGroup {
                    ForEach(app.blocked, id: \.self) { artist in
                        SettingRow(label: artist.name) {
                            RowAction(title: "Unblock") { unblock(artist) }
                                .accessibilityLabel("Unblock \(artist.name)")
                        }
                    }
                }
            }
        }
    }

    private var empty: some View {
        VStack(spacing: 16) {
            Image(systemName: "person.crop.circle.badge.xmark")
                .font(.system(size: 30))
                .foregroundStyle(theme.textSecondary)
                .frame(width: 62, height: 62)
                .background(theme.menu, in: Circle())
            VStack(spacing: 6) {
                Text("No blocked artists")
                    .scaledFont(19, weight: .semibold)
                    .foregroundStyle(theme.text)
                Text("Artists you block from a song's or artist's menu are left out of what plays, and listed here.")
                    .scaledFont(14)
                    .foregroundStyle(theme.textSecondary)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 32)
        .padding(.top, 48)
    }

    /// No toast, which would show behind Settings; the row going says as much.
    private func unblock(_ artist: ArtistRef) {
        app.settings.value.blockedArtists.removeAll(where: artist.matches)
    }
}
