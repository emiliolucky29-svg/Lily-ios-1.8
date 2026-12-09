import SwiftUI
import YTMCore

/// Every setting, as Apple sets its own: the account at the top, then a card of the app's own pages.
struct SettingsScreen: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.theme) private var theme
    @State private var audioDiagnostics = false

    var body: some View {
        NavigationStack {
            SettingsPageView(title: "Settings", largeTitle: true) {
                SettingsGroup {
                    ProfileRow()
                }
                SettingsGroup {
                    SettingsLink(
                        label: "Playback", symbol: "play.fill", tile: .indigo, page: SettingsPage.playback
                    )
                    SettingsLink(
                        label: "Sound", symbol: "speaker.wave.2.fill", tile: .pink, page: SettingsPage.sound
                    )
                    .highPriorityGesture(LongPressGesture(minimumDuration: 2).onEnded { _ in audioDiagnostics = true })
                    SettingsLink(
                        label: "Downloads", symbol: "arrow.down.circle.fill", tile: .green,
                        page: SettingsPage.downloads
                    )
                    SettingsLink(
                        label: "Appearance", symbol: "paintpalette.fill", tile: .orange,
                        page: SettingsPage.appearance
                    )
                }
            }
            .navigationDestination(for: SettingsPage.self) { SettingsDetail(page: $0) }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(role: .close) { dismiss() }
                        .tint(theme.text)
                }
            }
        }
        .tint(theme.accent)
        .sheet(isPresented: $audioDiagnostics) { AudioDiagnosticsScreen() }
    }
}

/// The account, at the top of Settings as Apple puts it: its photo, who it is, and the page behind it.
private struct ProfileRow: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    var body: some View {
        NavigationLink(value: SettingsPage.account) {
            HStack(spacing: 14) {
                AccountPhoto(size: 52)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .scaledFont(19, weight: .semibold)
                        .foregroundStyle(theme.text)
                        .lineLimit(1)
                    Text(detail)
                        .scaledFont(13)
                        .foregroundStyle(theme.textSecondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Chevron()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .background(theme.menu)
            .contentShape(Rectangle())
        }
        .buttonStyle(SettingsPress())
        .accessibilityLabel(app.isSignedIn ? "Account, \(app.account?.name ?? "")" : "Account, not signed in")
    }

    private var title: String {
        app.isSignedIn ? app.account?.name ?? "Signed in" : "Sign in"
    }

    private var detail: String {
        app.isSignedIn
            ? "Your library and history come from YouTube."
            : "See your library and history from YouTube."
    }
}

private struct SettingsDetail: View {
    let page: SettingsPage

    var body: some View {
        switch page {
        // Each keeps its own page, and the title over it.
        case .equaliser:
            EqualiserScreen()
        case .blockedArtists:
            BlockedArtistsScreen()
        case .playback, .sound, .downloads, .appearance, .account:
            SettingsPageView(title: page.title) {
                switch page {
                case .playback: PlaybackSettings()
                case .sound: SoundSettings()
                case .downloads: DownloadSettings()
                case .appearance: AppearanceSettings()
                case .account: AccountSettings()
                default: EmptyView()
                }
            }
        }
    }
}

enum SettingsPage: Hashable {
    case playback, sound, downloads, appearance, account
    case equaliser
    case blockedArtists

    var title: String {
        switch self {
        case .playback: "Playback"
        case .sound: "Sound"
        case .downloads: "Downloads"
        case .appearance: "Appearance"
        case .account: "Account"
        case .equaliser: "Equaliser"
        case .blockedArtists: "Blocked artists"
        }
    }
}
