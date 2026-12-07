import SwiftUI

/// Settings' own geometry, as Apple insets its groups: one card per group, a tile before a row's label.
nonisolated enum SettingsMetrics {
    /// The page's margin, and so the card's.
    static let margin: CGFloat = 16
    /// The card's corner, as iOS rounds a group.
    static let radius: CGFloat = Metrics.cardRadius
    /// The least height of a row, and the tile before its label.
    static let row: CGFloat = 52
    static let icon: CGFloat = 29
    static let iconRadius: CGFloat = 7.5
    static let iconGlyph: CGFloat = 15
    /// Between one group and the next.
    static let groupGap: CGFloat = 24
    /// Between a group's title, its card and its footer.
    static let labelGap: CGFloat = 8
}

/// A titled group of rows in one card, as iOS draws its settings: a hairline between the rows, the title above
/// and the footer below.
struct SettingsGroup<Content: View>: View {
    var title = ""
    var footer = ""
    @ViewBuilder let content: Content

    @Environment(\.theme) private var theme
    @Environment(\.displayScale) private var scale

    var body: some View {
        VStack(alignment: .leading, spacing: SettingsMetrics.labelGap) {
            if !title.isEmpty {
                Text(title)
                    .scaledFont(13, weight: .semibold)
                    .foregroundStyle(theme.textSecondary)
                    .padding(.horizontal, 4)
                    .accessibilityAddTraits(.isHeader)
            }
            // The card's colour shows through the hairline between two rows, and nowhere else.
            VStack(spacing: 1 / scale) {
                content
            }
            .background(theme.divider)
            .clipShape(RoundedRectangle(cornerRadius: SettingsMetrics.radius, style: .continuous))
            if !footer.isEmpty {
                Text(footer)
                    .scaledFont(13)
                    .foregroundStyle(theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
            }
        }
    }
}

/// A page of settings: its groups down one scrolling page, on the grouped background.
struct SettingsPageView<Content: View>: View {
    let title: String
    /// Whether the page names itself in a title that scrolls away, as Apple's main Settings page does.
    var largeTitle = false
    @ViewBuilder let content: Content

    @Environment(\.theme) private var theme

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SettingsMetrics.groupGap) {
                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, SettingsMetrics.margin)
            .padding(.top, 14)
            .padding(.bottom, 40)
        }
        .scrollBounceBehavior(.basedOnSize)
        .background { theme.elevated.ignoresSafeArea() }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(largeTitle ? .large : .inline)
    }
}

/// A row's icon, as Settings draws them: a white SF Symbol on a coloured tile.
struct SettingIcon: View {
    let symbol: String
    var tile: Color = .blue

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: SettingsMetrics.iconGlyph, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: SettingsMetrics.icon, height: SettingsMetrics.icon)
            .background(tile, in: RoundedRectangle(cornerRadius: SettingsMetrics.iconRadius, style: .continuous))
    }
}

/// One row: what it sets on the left, its control at the other end.
struct SettingRow<Control: View>: View {
    let label: String
    /// A second line, kept short: what the row does, or how it stands.
    var detail = ""
    /// A tile before the label, as the main Settings page has.
    var symbol: String? = nil
    /// The tile's colour, with its symbol on it in white.
    var tile: Color = .blue
    /// Whether the control takes the row's own width beneath the label, as a slider or a field does.
    var stacked = false
    @ViewBuilder let control: Control

    @Environment(\.theme) private var theme

    var body: some View {
        let layout = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            : AnyLayout(HStackLayout(spacing: 12))
        layout {
            labelView
            control
        }
        .padding(.horizontal, 16)
        .padding(.vertical, stacked ? 14 : 0)
        .frame(minHeight: SettingsMetrics.row)
        .background(theme.menu)
    }

    private var labelView: some View {
        HStack(spacing: 12) {
            if let symbol {
                SettingIcon(symbol: symbol, tile: tile)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .scaledFont(17)
                    .foregroundStyle(theme.text)
                if !detail.isEmpty {
                    Text(detail)
                        .scaledFont(13)
                        .foregroundStyle(theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct ToggleRow: View {
    let label: String
    var detail = ""
    @Binding var isOn: Bool

    @Environment(\.theme) private var theme

    var body: some View {
        SettingRow(label: label, detail: detail) {
            Toggle(label, isOn: $isOn)
                .labelsHidden()
                .tint(theme.accent)
        }
    }
}

/// A row whose value opens a list of choices, ticked as iOS ticks them; the value alone sits at its end, as
/// Settings shows a choice made in place.
struct SettingsPicker<Value: Hashable>: View {
    let label: String
    var detail = ""
    let choices: [(value: Value, title: String)]
    @Binding var selection: Value

    @Environment(\.theme) private var theme

    var body: some View {
        Menu {
            Picker(label, selection: $selection) {
                ForEach(choices.indices, id: \.self) { index in
                    Text(choices[index].title).tag(choices[index].value)
                }
            }
        } label: {
            SettingRow(label: label, detail: detail) {
                Text(selectedTitle)
                    .scaledFont(17)
                    .foregroundStyle(theme.textSecondary)
                    .lineLimit(1)
            }
        }
        .accessibilityLabel(label)
        .accessibilityValue(selectedTitle)
    }

    private var selectedTitle: String {
        choices.first { $0.value == selection }?.title ?? ""
    }
}

/// A row that opens another page of settings, its value at the right.
struct SettingsLink<Value: Hashable>: View {
    let label: String
    var detail = ""
    /// How the page stands now, as the equaliser's preset.
    var value = ""
    var symbol: String? = nil
    var tile: Color = .blue
    let page: Value

    @Environment(\.theme) private var theme

    var body: some View {
        NavigationLink(value: page) {
            SettingRow(label: label, detail: detail, symbol: symbol, tile: tile) {
                HStack(spacing: 6) {
                    if !value.isEmpty {
                        Text(value)
                            .scaledFont(17)
                            .foregroundStyle(theme.textSecondary)
                            .lineLimit(1)
                    }
                    Chevron()
                }
            }
        }
        .buttonStyle(SettingsPress())
    }
}

/// The arrow a row shows when it opens another page, as Settings draws it.
struct Chevron: View {
    @Environment(\.theme) private var theme

    var body: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(theme.textDim)
            .accessibilityHidden(true)
    }
}

/// A row that acts at once, as clearing the cache does; what removes is written in red, as Apple writes it.
struct SettingsButton: View {
    let title: String
    var destructive = false
    var enabled = true
    let action: () -> Void

    @Environment(\.theme) private var theme

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Text(title)
                    .scaledFont(17)
                    .foregroundStyle(destructive ? Color.red : theme.accent)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .frame(minHeight: SettingsMetrics.row)
            .background(theme.menu)
            .contentShape(Rectangle())
            .opacity(enabled ? 1 : 0.4)
        }
        .buttonStyle(SettingsPress())
        .disabled(!enabled)
    }
}

/// A row that only says something, as how much is downloaded.
struct SettingsValue: View {
    let label: String
    let value: String

    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 12) {
            Text(label)
                .scaledFont(17)
                .foregroundStyle(theme.text)
            Spacer(minLength: 8)
            Text(value)
                .scaledFont(17)
                .foregroundStyle(theme.textSecondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 16)
        .frame(minHeight: SettingsMetrics.row)
        .background(theme.menu)
    }
}

/// A small button at a row's end, as Connect or Sign in.
struct RowAction: View {
    let title: String
    var action: () -> Void

    @Environment(\.theme) private var theme

    var body: some View {
        Button(action: action) {
            Text(title)
                .scaledFont(17, weight: .medium)
                .foregroundStyle(theme.accent)
                .lineLimit(1)
        }
        .buttonStyle(SettingsPress())
    }
}

/// A row dims while the finger is on it.
struct SettingsPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Pressed(configuration: configuration)
    }

    private struct Pressed: View {
        let configuration: Configuration

        var body: some View {
            configuration.label
                .opacity(configuration.isPressed ? 0.55 : 1)
                .animation(Theme.fast, value: configuration.isPressed)
        }
    }
}

extension View {
    /// A text field's look in Settings.
    func settingField() -> some View {
        modifier(SettingField())
    }
}

private struct SettingField: ViewModifier {
    @Environment(\.theme) private var theme

    func body(content: Content) -> some View {
        content
            .scaledFont(15)
            .foregroundStyle(theme.text)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .submitLabel(.done)
            .padding(.horizontal, 12)
            .frame(height: 36)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(theme.hover))
    }
}
