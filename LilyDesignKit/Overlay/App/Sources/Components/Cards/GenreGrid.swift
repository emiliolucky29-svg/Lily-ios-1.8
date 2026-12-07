import SwiftUI
import YTMCore

/// Moods and genres as tiles of two a row, one a row where the text is large, told apart by their names.
struct GenreGrid: View {
    let cards: [Card]
    let width: CGFloat

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let columns = typeSize.isAccessibilitySize ? 1 : Metrics.chipColumns(width: width).count
        let cell = max(0, (width - CGFloat(columns - 1) * Metrics.chipGap) / CGFloat(columns))
        LazyVGrid(
            columns: Array(repeating: GridItem(.fixed(cell), spacing: Metrics.chipGap), count: columns),
            spacing: Metrics.chipGap
        ) {
            ForEach(cards.indices, id: \.self) { index in
                GenreTile(card: cards[index])
            }
        }
        .padding(.horizontal, Metrics.pagePadding)
    }
}

struct GenreTile: View {
    let card: Card

    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        Button { app.activate(card, displayScale: displayScale) } label: {
            ZStack(alignment: .topLeading) {
                background
                Text(card.title)
                    .scaledFont(17, weight: .bold)
                    .foregroundStyle(theme.onColour)
                    .multilineTextAlignment(.leading)
                    // The fixed height holds two lines at the larger text sizes.
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
            }
            .frame(height: Metrics.chipHeight)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .contentShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(PressScale(scale: 0.97))
        .accessibilityLabel(card.title)
    }

    /// YouTube's own colour for the mood, deepened so white reads on it; a chip without one takes the look's.
    @ViewBuilder private var background: some View {
        if let hex = card.color {
            Color(rgb: RGB(hex: hex).darker(0.4))
        } else {
            theme.elevated
        }
    }
}
