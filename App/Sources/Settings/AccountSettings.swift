import SwiftUI
import YTMCore

struct AccountSettings: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var settings = app.settings
        SettingsGroup {
            AccountRow()
        }
        if app.isSignedIn {
            SettingsGroup(title: "YouTube", footer: "Songs you play count towards your history and recommendations.") {
                ToggleRow(label: "History", isOn: $settings.value.youtubeHistory)
                ToggleRow(label: "Like buttons", isOn: $settings.value.ratingButtons)
            }
        }
        SettingsGroup(title: "Scrobbling") {
            LastFMRow()
            ListenBrainzRow()
        }
        SettingsGroup(title: "Network", footer: "Follows the iOS proxy unless an address is given here. Applies from Lily's next start.") {
            ProxyRow()
        }
        if let version = AppRelease.version {
            SettingsGroup(title: "About") {
                VersionRow(version: version)
            }
        }
    }
}

private struct AccountRow: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 14) {
            AccountPhoto(size: 52)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(app.isSignedIn ? app.account?.name ?? "Signed in" : "Not signed in")
                    .scaledFont(19, weight: .semibold)
                    .foregroundStyle(theme.text)
                    .lineLimit(1)
                Text(app.isSignedIn ? "Your library and history come from YouTube." : "Sign in to see your library and history.")
                    .scaledFont(13)
                    .foregroundStyle(theme.textSecondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if app.isSignedIn {
                RowAction(title: "Sign out") { Task { await app.signOut() } }
            } else {
                RowAction(title: "Sign in") { app.sheet = .signIn }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(minHeight: 64)
        .background(theme.menu)
    }
}

/// Its own view, so the update check's answer redraws only this row.
private struct VersionRow: View {
    let version: String

    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @Environment(\.openURL) private var openURL

    var body: some View {
        SettingRow(label: "Lily \(version)", detail: app.hasUpdate ? "A new version is ready." : "") {
            if app.hasUpdate {
                update
            }
        }
    }

    /// iOS can't say which installer Lily came from, so it offers each one on the phone, or GitHub without any.
    @ViewBuilder private var update: some View {
        let installers = Installer.onPhone
        if installers.isEmpty {
            Button(action: openReleasePage) { label }
                .buttonStyle(SettingsPress())
        } else {
            Menu {
                ForEach(installers, id: \.name) { installer in
                    Button("Update with \(installer.name)") { openURL(installer.link) }
                }
                Button("Download from GitHub", action: openReleasePage)
            } label: {
                label
            }
        }
    }

    private var label: some View {
        Text("Update")
            .scaledFont(15, weight: .semibold)
            .foregroundStyle(theme.accent)
            .frame(minHeight: 44)
            .contentShape(.rect)
    }

    private func openReleasePage() {
        if let page = AppRelease.page { openURL(page) }
    }
}

/// Sideloading apps whose links install an IPA from its address.
private struct Installer {
    let name: String
    let link: URL

    /// Checked once, on first use, as each check asks the system; only schemes listed in Info.plist's
    /// LSApplicationQueriesSchemes can be checked.
    static let onPhone = [
        ("SideStore", "sidestore://install?url="),
        ("AltStore", "altstore://install?url="),
        // Feather takes the address as its path.
        ("Feather", "feather://install/"),
    ]
    .compactMap { name, prefix in URL(string: prefix + AppRelease.ipa).map { Installer(name: name, link: $0) } }
    .filter { UIApplication.shared.canOpenURL($0.link) }
}
