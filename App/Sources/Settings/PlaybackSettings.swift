import SwiftUI
import YTMAudio
import YTMCore

struct PlaybackSettings: View {
    @Environment(AppModel.self) private var app
    @AppStorage("lyricsPlainMotion") private var plainMotion = false
    @AppStorage("lyricsStateDiagnostics") private var stateDiagnostics = false

    var body: some View {
        @Bindable var settings = app.settings
        SettingsGroup(title: "Audio") {
            SettingsPicker(label: "Quality", choices: Self.qualities, selection: $settings.value.quality)
            SettingsPicker(label: "Speed", choices: Self.speeds, selection: $settings.value.speed)
        }
        SettingsGroup(title: "Mixing", footer: "Automix blends each track into the next on the beat: one bass at a time, and two voices kept from masking each other.") {
            ToggleRow(label: "Automix", isOn: $settings.value.automix)
            // Automix blends in its place.
            if !settings.value.automix {
                ToggleRow(label: "Crossfade", isOn: $settings.value.crossfade)
                if settings.value.crossfade {
                    SettingsPicker(label: "Length", choices: Self.lengths, selection: $settings.value.crossfadeSeconds)
                }
            }
        }
        SettingsGroup(title: "Playback") {
            ToggleRow(label: "Pause when unplugged", isOn: $settings.value.pauseOnUnplug)
            ToggleRow(label: "Autoplay", isOn: $settings.value.autoplay)
            if app.hasHinge {
                ToggleRow(label: "Fold to scrub", isOn: $settings.value.foldToScrub)
            }
        }
        SettingsGroup(title: "Lyrics", footer: "Plain motion compares word timing without the fill and colour.") {
            ToggleRow(label: "Plain lyrics motion", isOn: $plainMotion)
        }
        SettingsGroup(
            title: "Diagnostics",
            footer: "Show word timing's state and target values, not measured screen pixels, and exaggerate the wave."
        ) {
            ToggleRow(label: "Lyrics state diagnostics", isOn: $stateDiagnostics)
            ToggleRow(label: "Exaggerate the wave", isOn: $settings.value.lyricsDiagnostics)
        }
        SettingsGroup(title: "Library") {
            SettingsLink(
                label: "Blocked artists", value: app.blocked.isEmpty ? "None" : "\(app.blocked.count)",
                page: SettingsPage.blockedArtists
            )
        }
        StorageGroup()
    }

    private static let qualities: [(value: AudioQuality, title: String)] = [
        (value: .low, title: "Low"),
        (value: .normal, title: "Normal"),
        (value: .high, title: "High"),
    ]
    private static let speeds: [(value: Double, title: String)] = Settings.speeds.map { (value: $0, title: "\($0.formatted())×") }
    private static let lengths: [(value: Double, title: String)] = Settings.crossfadeLengths.map { (value: $0, title: "\($0.formatted()) s") }
}

/// The songs kept on the phone, which play again without the network.
private struct StorageGroup: View {
    @Environment(AppModel.self) private var app
    @State private var size: Int64?

    var body: some View {
        let limit = app.settings.value.audioCacheBytes
        SettingsGroup(title: "Storage", footer: footer) {
            SettingsPicker(
                label: "Cache size",
                choices: Self.sizes,
                selection: Binding { limit } set: { setLimit($0) }
            )
            SettingsButton(title: "Clear cache", destructive: true, enabled: (size ?? 0) > 0) {
                Task {
                    await app.audio.clearCache()
                    size = await app.audio.cacheSizeBytes
                }
            }
        }
        .task { size = await app.audio.cacheSizeBytes }
    }

    private static let sizes: [(value: Int64, title: String)] = Settings.audioCacheSizes.map {
        (value: $0, title: $0.formatted(.byteCount(style: .file)))
    }

    private var footer: String {
        guard let size else { return "Songs played lately, kept for when there's no network." }
        return "\(size.formatted(.byteCount(style: .file))) of songs played lately, kept for when there's no network."
    }

    private func setLimit(_ bytes: Int64) {
        app.settings.value.audioCacheBytes = bytes
        // Set here as well as by the player, so the trim is queued ahead of the size read.
        app.audio.cacheLimitBytes = bytes
        Task { size = await app.audio.cacheSizeBytes }
    }
}
