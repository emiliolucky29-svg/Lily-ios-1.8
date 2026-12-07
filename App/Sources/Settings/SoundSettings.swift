import SwiftUI
import YTMCore

struct SoundSettings: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var settings = app.settings
        SettingsGroup(title: "Level", footer: "Turns quiet songs up and loud ones down, as a record does.") {
            SettingsPicker(label: "Normalise", choices: Self.normalise, selection: $settings.value.normalise)
        }
        SettingsGroup(title: "Equaliser") {
            SettingsLink(label: "Preset", value: EqualiserScreen.summary(settings.value), page: SettingsPage.equaliser)
        }
        SettingsGroup(title: "Headphones") {
            ToggleRow(label: "Crossfeed", isOn: $settings.value.crossfeed)
                .disabled(settings.value.spatializeStereo)
            ToggleRow(label: "Wide stereo", isOn: $settings.value.widen)
                .disabled(settings.value.spatializeStereo)
            ToggleRow(
                label: String(localized: "spatial.title", table: "Spatial"), detail: spatialDetail, isOn: $settings.value.spatializeStereo
            )
            ToggleRow(
                label: "Mono",
                detail: settings.value.mono && settings.value.spatializeStereo
                    ? String(localized: "spatial.mono", table: "Spatial") : "",
                isOn: $settings.value.mono
            )
            // Its own line, its slider under the name, as the name says where it stands.
            SettingRow(label: "Balance", detail: balance, stacked: true) {
                BarSlider(
                    value: Double(settings.value.balance + 1) / 2, valueText: balance,
                    changed: setBalance, committed: setBalance
                )
                .accessibilityLabel("Balance")
            }
        }
    }

    private static let normalise: [(value: Normalise, title: String)] = [
        (value: .off, title: "Off"),
        (value: .quiet, title: "Quiet"),
        (value: .normal, title: "Normal"),
    ]

    private var balance: String {
        Self.balanceDetail(app.settings.value.balance)
    }

    /// The requested preference, not a claim that the renderer is active on this route.
    private var spatialDetail: String {
        app.settings.value.spatializeStereo
            ? String(localized: "spatial.enabled", table: "Spatial")
            : String(localized: "spatial.description", table: "Spatial")
    }

    /// Whole percents, snapping to centre near the middle. A drag reports every move, most within the same
    /// percent, which change nothing.
    private func setBalance(_ fraction: Double) {
        let balance = ((Float(fraction) * 2 - 1) * 100).rounded() / 100
        let snapped: Float = abs(balance) < 0.05 ? 0 : balance
        guard app.settings.value.balance != snapped else { return }
        app.settings.value.balance = snapped
    }

    private static func balanceDetail(_ balance: Float) -> String {
        guard balance != 0 else { return "Centre" }
        return "\(balance < 0 ? "Left" : "Right") \(Int((abs(balance) * 100).rounded()))%"
    }
}
