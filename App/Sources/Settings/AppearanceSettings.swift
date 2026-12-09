import SwiftUI
import YTMCore

struct AppearanceSettings: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var settings = app.settings
        SettingsGroup(title: "Appearance", footer: "System follows the iPhone's own appearance.") {
            SettingsPicker(label: "Theme", choices: Self.looks, selection: $settings.value.look)
        }
        SettingsGroup(title: "Accent") {
            SettingRow(label: "Colour", stacked: true) {
                Swatches()
            }
        }
        SettingsGroup(title: "Artwork", footer: "A Canvas is shown ahead of an album's cover where a song has one.") {
            SettingsPicker(label: "Moving art", choices: Self.animatedArt, selection: $settings.value.animatedArt)
            SpotifyRow()
        }
        SettingsGroup(title: "Library") {
            ToggleRow(label: "Albums by artist", isOn: $settings.value.albumsByArtist)
        }
    }

    private static let looks: [(value: Look, title: String)] = [
        (value: .system, title: "System"),
        (value: .light, title: "Light"),
        (value: .dark, title: "Dark"),
        (value: .black, title: "Black"),
    ]
    private static let animatedArt: [(value: AnimatedArt, title: String)] = [
        (value: .on, title: "On"),
        (value: .wifi, title: "Wi-Fi only"),
        (value: .off, title: "Off"),
    ]
}

/// The accents, one under the finger at a time, as Settings offers them.
private struct Swatches: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    private static let size: CGFloat = 34
    private static let fill: CGFloat = 26

    var body: some View {
        @Bindable var settings = app.settings
        HStack(spacing: 0) {
            ForEach(Accent.allCases, id: \.self) { accent in
                let active = settings.value.accent == accent
                Button { settings.value.accent = accent } label: {
                    ZStack {
                        Circle()
                            .strokeBorder(active ? theme.text : .clear, lineWidth: 2)
                        Group {
                            if let rgb = accent.rgb {
                                Circle().fill(Color(rgb: RGB(hex: rgb)))
                            } else {
                                Circle().fill(Self.artwork)
                            }
                        }
                        .frame(width: Self.fill, height: Self.fill)
                    }
                    .frame(width: Self.size, height: Self.size)
                    .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(accent.name)
                .accessibilityAddTraits(active ? .isSelected : [])
                .frame(maxWidth: .infinity)
            }
        }
    }

    private static let artwork = LinearGradient(
        colors: [Accent.red, .purple, .teal].compactMap(\.rgb).map { Color(rgb: RGB(hex: $0)) },
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )
}

private struct SpotifyRow: View {
    @Environment(AppModel.self) private var app
    /// Nil while it is read.
    @State private var signedIn: Bool?

    var body: some View {
        SettingRow(label: "Spotify Canvas", detail: signedIn == true ? "Signed in: songs show their Canvas." : "") {
            switch signedIn {
            case true?:
                RowAction(title: "Sign out") {
                    Task {
                        await MotionArtwork.shared.signOutOfSpotify()
                        app.player.refreshMotion()
                        await refresh()
                    }
                }
                .accessibilityLabel("Sign out of Spotify")
            case false?:
                RowAction(title: "Sign in") { app.sheet = .spotifySignIn }
                    .accessibilityLabel("Sign in to Spotify")
            case nil:
                EmptyView()
            }
        }
        .task { await refresh() }
    }

    private func refresh() async {
        signedIn = await MotionArtwork.shared.isSignedInToSpotify
    }
}
