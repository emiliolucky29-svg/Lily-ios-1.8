import SwiftUI
import YTMCore

struct DownloadSettings: View {
    @Environment(AppModel.self) private var app
    @State private var confirming = false

    var body: some View {
        @Bindable var settings = app.settings
        let downloads = app.player.downloads
        SettingsGroup(title: "Downloads", footer: "High is 256 kbps Opus with YouTube Premium; songs already downloaded keep their quality.") {
            SettingsPicker(label: "Quality", choices: Self.qualities, selection: $settings.value.downloadQuality)
            ToggleRow(label: "Wi-Fi only", isOn: $settings.value.downloadOnWiFiOnly)
            ToggleRow(label: "Smart downloads", isOn: $settings.value.smartDownloads)
            if settings.value.smartDownloads {
                SettingsPicker(label: "Keep", choices: Self.counts, selection: $settings.value.smartDownloadCount)
            }
        }
        SettingsGroup(title: "On this phone") {
            SettingsValue(
                label: "Downloaded",
                value: downloads.isEmpty
                    ? "None"
                    : "\(Formatting.songs(downloads.songCount)) · \(downloads.bytes.formatted(.byteCount(style: .file)))"
            )
            SettingsButton(title: "Remove all", destructive: true, enabled: !downloads.isEmpty) { confirming = true }
        }
        .confirmationDialog("Remove all downloads?", isPresented: $confirming, titleVisibility: .visible) {
            Button("Remove all", role: .destructive) { downloads.removeAll() }
        }
    }

    private static let qualities: [(value: AudioQuality, title: String)] = [
        (value: .low, title: "Low"),
        (value: .normal, title: "Normal"),
        (value: .high, title: "High"),
    ]
    private static let counts: [(value: Int, title: String)] = [25, 50, 100, 200].map {
        (value: $0, title: "\($0) songs")
    }
}
