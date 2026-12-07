import SwiftUI
import YTMCore

/// A shelf's title, with its chevron and the whole row tappable where the section has a page of its own.
struct SectionHeader: View {
    let title: String
    let more: Route?
    /// Home's shelves sit closer to one another than a page's own do to its first.
    var compact = false

    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    var body: some View {
        Group {
            if let more {
                Button { app.open(more) } label: { row(showsChevron: true) }
                    .buttonStyle(PressScale(scale: 0.98))
                    .accessibilityLabel("See all \(title)")
            } else {
                row(showsChevron: false)
            }
        }
        .padding(.horizontal, Metrics.pagePadding)
        .padding(.top, compact ? 22 : 28)
        .padding(.bottom, compact ? 20 : 12)
        .frame(minHeight: compact ? 0 : Metrics.titleHeight, alignment: .bottom)
    }

    private func row(showsChevron: Bool) -> some View {
        HStack(spacing: 6) {
            Text(title)
                .scaledFont(22, weight: .bold)
                .foregroundStyle(theme.text)
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)
            if showsChevron {
                IconView(icon: .chevron, size: 17, colour: theme.textSecondary)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}
