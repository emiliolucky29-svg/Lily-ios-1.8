import SwiftUI
import UIKit
import YTMCore

/// Geometry and materials belong to this experience, not to Settings or the audio system.
nonisolated enum DiagnosticLayout {
    static let margin: CGFloat = 26
    static let title: CGFloat = 34
    static let stepTitle: CGFloat = 30
    static let body: CGFloat = 17
    static let caption: CGFloat = 14
    static let label: CGFloat = 13
    static let icon: CGFloat = 20
    static let sectionGap: CGFloat = 24
    static let itemGap: CGFloat = 16
    static let touch: CGFloat = 44
    static let button: CGFloat = 54
    static let column: CGFloat = 460
}

/// Desaturated light is local to the sculpture. Text and selection retain Lily's theme and accent.
nonisolated struct DiagnosticPalette {
    let theme: Theme
    private func tone(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(rgb: RGB(hex: theme.isLight ? light : dark))
    }
    var surface: Color { tone(0xf7f7fa, 0x101115) }
    var pearl: Color { tone(0xffffff, 0xbfc8d8) }
    var silver: Color { tone(0xe4e7ef, 0x434d60) }
    var shade: Color { tone(0xa6afc0, 0x171b25) }
    var mist: Color { tone(0xc4cce1, 0x6a779a) }
    var line: Color { tone(0x48566e, 0xc5cfe3) }
    var action: Color { tone(0xe6e8ee, 0x292e39) }
}

extension EnvironmentValues {
    @Entry var diagnosticHeroHeight: CGFloat = 224
    @Entry var diagnosticIllustrationsAnimate = true
}

struct DiagnosticScreen<Content: View>: View {
    private let close: (() -> Void)?
    private let back: (() -> Void)?
    private let label: String?
    private let topInset: CGFloat
    private let content: Content

    @Environment(\.theme) private var theme

    init(close: (() -> Void)? = nil, back: (() -> Void)? = nil, label: String? = nil,
         topInset: CGFloat = 8, @ViewBuilder content: () -> Content) {
        self.close = close
        self.back = back
        self.label = label
        self.topInset = topInset
        self.content = content()
    }

    var body: some View {
        GeometryReader { space in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) { content }
                    .frame(maxWidth: DiagnosticLayout.column, alignment: .leading)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, DiagnosticLayout.margin)
                    .padding(.top, topInset)
                    .padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
            .environment(\.diagnosticHeroHeight, min(240, max(200, space.size.height * 0.39)))
        }
        .background { DiagnosticPalette(theme: theme).surface.ignoresSafeArea() }
        .safeAreaInset(edge: .top, spacing: 0) {
            if close != nil || back != nil || label != nil {
                HStack(spacing: 12) {
                    if let back { navigationButton("Back", symbol: "chevron.left", action: back) }
                    Text(label ?? "Audio Diagnostics")
                        .scaledFont(13, weight: .medium)
                        .foregroundStyle(theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if let close { navigationButton("Close", symbol: "xmark", action: close) }
                }
                .padding(.horizontal, DiagnosticLayout.margin)
                .padding(.vertical, 8)
            }
        }
    }

    private func navigationButton(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(theme.text)
                .frame(width: 24, height: 24)
        }
        .buttonStyle(.glass)
        .buttonBorderShape(.circle)
        .controlSize(.regular)
        .frame(minWidth: 44, minHeight: 44)
        .accessibilityLabel(title)
    }
}

struct DiagnosticEditorialHeader: View {
    let title: String
    let message: String
    var editorial = false
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .scaledFont(editorial ? DiagnosticLayout.title : DiagnosticLayout.stepTitle, weight: .semibold)
                .tracking(-0.65)
                .foregroundStyle(theme.text)
                .accessibilityAddTraits(.isHeader)
            if !message.isEmpty {
                Text(message)
                    .scaledFont(DiagnosticLayout.body)
                    .foregroundStyle(theme.textSecondary)
                    .lineSpacing(2)
            }
        }
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// An automatic state, never a radio button. An hourglass denotes a pending requirement.
struct DiagnosticStatusRow: View {
    let symbol: String
    let title: String
    var message = ""
    var state = DiagnosticState.none
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            Image(systemName: symbol)
                .font(.system(size: DiagnosticLayout.icon, weight: .regular))
                .foregroundStyle(theme.textSecondary)
                .frame(width: 24, height: 26)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .scaledFont(16, weight: .medium)
                    .foregroundStyle(theme.text)
                if !message.isEmpty {
                    Text(message)
                        .scaledFont(14)
                        .foregroundStyle(theme.textSecondary)
                        .lineSpacing(2)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            state.indicator(theme: theme).frame(width: 18, height: 26)
        }
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
    }
}

enum DiagnosticState {
    case ready, pending, none
    @ViewBuilder func indicator(theme: Theme) -> some View {
        switch self {
        case .ready:
            Image(systemName: "checkmark")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(theme.textSecondary)
                .accessibilityLabel("Ready")
        case .pending:
            Image(systemName: "hourglass")
                .font(.system(size: 13, weight: .regular))
                .foregroundStyle(theme.textSecondary)
                .accessibilityLabel("Waiting")
        case .none:
            EmptyView()
        }
    }
}

struct DiagnosticPrimaryLabel: View {
    let title: String
    var symbol = "arrow.right"
    @Environment(\.theme) private var theme
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        HStack(spacing: 12) {
            Text(title)
                .scaledFont(17, weight: .semibold)
                .fixedSize(horizontal: false, vertical: true)
            Image(systemName: symbol).font(.system(size: 15, weight: .medium)).accessibilityHidden(true)
        }
        .foregroundStyle(theme.text)
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, minHeight: DiagnosticLayout.button)
        .background(DiagnosticPalette(theme: theme).action, in: Capsule())
        .overlay {
            Capsule().strokeBorder(theme.ink.opacity(contrast == .increased ? 0.45 : 0.08), lineWidth: 0.75)
        }
        .contentShape(Capsule())
    }
}

struct DiagnosticPrimaryButton: View {
    let title: String
    var enabled = true
    let action: () -> Void

    var body: some View {
        FeedbackButton(feedback: .impact(weight: .light), action: action) {
            DiagnosticPrimaryLabel(title: title).opacity(enabled ? 1 : 0.45)
        }
        .buttonStyle(DiagnosticPress())
        .disabled(!enabled)
    }
}

struct DiagnosticTextLink: View {
    let title: String
    let action: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        Button(action: action) {
            Text(title)
                .scaledFont(14, weight: .medium)
                .foregroundStyle(theme.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 8)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(DiagnosticPress())
    }
}

/// One unbroken surface under the inset; no separate footer card or stacked translucent materials.
struct DiagnosticActionDock<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(\.theme) private var theme
    var body: some View {
        VStack(spacing: 4) { content }
            .frame(maxWidth: DiagnosticLayout.column)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, DiagnosticLayout.margin)
            .padding(.top, 12)
            .padding(.bottom, 8)
            .background { DiagnosticPalette(theme: theme).surface.ignoresSafeArea(edges: .bottom) }
    }
}

struct DiagnosticActionRow: View {
    let symbol: String
    let title: String
    var value = ""
    let action: () -> Void
    @Environment(\.theme) private var theme
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Image(systemName: symbol)
                    .font(.system(size: 16)).frame(width: 24)
                    .foregroundStyle(theme.textSecondary).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).scaledFont(15, weight: .medium).foregroundStyle(theme.text)
                    if typeSize.isAccessibilitySize && !value.isEmpty { detail }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if !typeSize.isAccessibilitySize && !value.isEmpty { detail }
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, 8)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(DiagnosticPress())
    }

    private var detail: some View {
        Text(value).font(.system(.caption, design: .monospaced)).foregroundStyle(theme.textSecondary)
    }
}

struct DiagnosticProgressIndicator: View {
    let completed: Int
    let total: Int
    let label: String
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(label).frame(maxWidth: .infinity, alignment: .leading)
                Text("\(completed + 1) / \(total)").monospacedDigit()
            }
            .scaledFont(13, weight: .medium)
            .foregroundStyle(theme.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            GeometryReader { space in
                ZStack(alignment: .leading) {
                    Capsule().fill(theme.ink.opacity(0.09))
                    Capsule().fill(theme.textSecondary)
                        .frame(width: space.size.width * CGFloat(min(completed + 1, total)) / CGFloat(max(total, 1)))
                }
            }
            .frame(height: 2)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.3), value: completed)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue("Step \(completed + 1) of \(total)")
    }
}

struct DiagnosticAnswerRow: View {
    let title: String
    let selected: Bool
    let action: () -> Void
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        FeedbackButton(feedback: .selection, action: action) {
            HStack(spacing: 16) {
                Text(title).scaledFont(16).foregroundStyle(theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 18, weight: .regular))
                    .foregroundStyle(selected ? theme.accent : theme.textSecondary.opacity(0.5))
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .frame(minHeight: 50)
            .background(selected ? theme.ink.opacity(0.055) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 16))
            .overlay {
                RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(theme.ink.opacity(selected || contrast == .increased ? 0.15 : 0.06), lineWidth: 0.75)
            }
            .contentShape(RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(DiagnosticPress())
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: selected)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct DiagnosticNotice: View {
    let text: String
    var symbol = "info.circle"
    @Environment(\.theme) private var theme
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol).font(.system(size: 14)).padding(.top, 2).accessibilityHidden(true)
            Text(text).scaledFont(14).fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(theme.textSecondary)
        .accessibilityElement(children: .combine)
    }
}

struct DiagnosticKeyValueRow: View {
    let label: String
    let value: String
    @Environment(\.theme) private var theme
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !label.isEmpty {
                Text(label).scaledFont(13, weight: .medium).foregroundStyle(theme.textSecondary)
            }
            Text(value).font(.system(.caption, design: .monospaced)).foregroundStyle(theme.text)
                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct DiagnosticPress: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.65 : 1)
            .animation(reduceMotion ? nil : Theme.fast, value: configuration.isPressed)
    }
}

enum DiagnosticSymbol {
    static func device(_ name: String?) -> String {
        let name = name ?? ""
        var candidates = ["headphones"]
        if name.localizedCaseInsensitiveContains("airpods") {
            if name.localizedCaseInsensitiveContains("max") {
                candidates = ["airpodsmax", "airpods", "headphones"]
            } else if name.localizedCaseInsensitiveContains("pro") {
                candidates = ["airpodspro", "airpods", "headphones"]
            } else {
                candidates = ["airpods", "headphones"]
            }
        }
        return candidates.first { UIImage(systemName: $0) != nil } ?? "headphones"
    }
}
