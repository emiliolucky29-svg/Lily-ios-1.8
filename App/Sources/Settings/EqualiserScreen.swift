import SwiftUI
import YTMAudio
import YTMCore

struct EqualiserScreen: View {
    @Environment(AppModel.self) private var app

    static func summary(_ settings: Settings) -> String {
        settings.equaliserEnabled ? preset(matching: settings.equaliserGains) ?? "Custom" : "Off"
    }

    private static func preset(matching gains: [Float]) -> String? {
        EqualiserBands.presets.first { $0.gains == gains }?.name
    }

    var body: some View {
        @Bindable var settings = app.settings
        let gains = settings.value.equaliserGains
        SettingsPageView(title: "Equaliser") {
            SettingsGroup {
                ToggleRow(label: "Equaliser", isOn: $settings.value.equaliserEnabled)
                PresetRow()
            }
            SettingsGroup(title: "Bands") {
                ForEach(EqualiserBands.frequencies.indices, id: \.self) { band in
                    BandRow(
                        label: Self.label(EqualiserBands.frequencies[band]),
                        gain: gains.indices.contains(band) ? gains[band] : 0,
                        enabled: settings.value.equaliserEnabled
                    ) { set(band, to: $0) }
                }
            }
        }
    }

    /// A drag reports every move, most within the same dB, which change nothing.
    private func set(_ band: Int, to fraction: Double) {
        // Adding 0 turns the -0 just left of centre into 0.
        let gain = ((Float(fraction) * 2 - 1) * EqualiserBands.maxGain).rounded() + 0
        guard app.settings.value.equaliserGains.indices.contains(band),
              app.settings.value.equaliserGains[band] != gain else { return }
        app.settings.value.equaliserGains[band] = gain
    }

    private static func label(_ hz: Float) -> String {
        hz >= 1_000 ? "\((hz / 1_000).formatted()) kHz" : "\(hz.formatted()) Hz"
    }
}

private struct PresetRow: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    var body: some View {
        Menu {
            // A preset turns the equaliser on too, in one change.
            ForEach(EqualiserBands.presets.indices, id: \.self) { index in
                Button(EqualiserBands.presets[index].name) { choose(index) }
            }
        } label: {
            SettingRow(label: "Preset") {
                Text(EqualiserScreen.summary(app.settings.value))
                    .scaledFont(17)
                    .foregroundStyle(theme.textSecondary)
                    .lineLimit(1)
            }
        }
        .accessibilityLabel("Preset")
        .accessibilityValue(EqualiserScreen.summary(app.settings.value))
    }

    private func choose(_ index: Int) {
        var value = app.settings.value
        value.equaliserEnabled = true
        value.equaliserGains = EqualiserBands.presets[index].gains
        app.settings.value = value
    }
}

private struct BandRow: View {
    let label: String
    let gain: Float
    let enabled: Bool
    let set: (Double) -> Void

    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 14) {
            Text(label)
                .foregroundStyle(theme.textSecondary)
                .frame(width: 58, alignment: .leading)
            BarSlider(value: Double(gain / EqualiserBands.maxGain + 1) / 2, changed: set, committed: set)
                .disabled(!enabled)
                .accessibilityLabel(label)
            Text("\(gain > 0 ? "+" : "")\(Int(gain.rounded())) dB")
                .monospacedDigit()
                .foregroundStyle(enabled ? theme.text : theme.textDim)
                .frame(width: 46, alignment: .trailing)
        }
        .scaledFont(13)
        // The fixed columns keep the sliders lined up, so larger text shrinks to fit them.
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
        .frame(minHeight: 48)
        .background(theme.menu)
    }
}
