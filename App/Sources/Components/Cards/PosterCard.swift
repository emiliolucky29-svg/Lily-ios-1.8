import SwiftUI
import YTMCore

/// Home's lead shelf: the art filling a tall poster, deepened from its middle down, and what the card holds written
/// over that, as the references set their shelves.
struct PosterCard: View {
    let card: Card
    let width: CGFloat

    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        let height = width * Metrics.posterAspect
        let shape = RoundedRectangle(cornerRadius: Metrics.posterRadius, style: .continuous)
        Button { app.activate(card, displayScale: displayScale) } label: {
            ZStack(alignment: .bottomLeading) {
                ArtworkImage(url: card.thumbnail, edge: width, pixelEdge: Self.artPixels(width: width, scale: displayScale))
                    .frame(width: width, height: height)
                    .background(theme.highlight)
                    // Only the foot is deepened, so the art above it keeps its colour and the text reads on any cover.
                    .overlay {
                        LinearGradient(
                            stops: [
                                .init(color: .black.opacity(0), location: 0.42),
                                .init(color: .black.opacity(0.30), location: 0.66),
                                .init(color: .black.opacity(0.62), location: 0.86),
                                .init(color: .black.opacity(0.72), location: 1),
                            ],
                            startPoint: .top, endPoint: .bottom
                        )
                    }
                VStack(alignment: .leading, spacing: 3) {
                    if !card.subtitle.isEmpty {
                        Text(card.subtitle)
                            .scaledFont(13)
                            .foregroundStyle(theme.onColour.opacity(0.85))
                            .lineLimit(1)
                    }
                    Text(card.title)
                        .scaledFont(17, weight: .semibold)
                        .foregroundStyle(theme.onColour)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    if let artist {
                        Text(artist)
                            .scaledFont(13)
                            .foregroundStyle(theme.onColour.opacity(0.85))
                            .lineLimit(1)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 12)
            }
            .frame(width: width, height: height)
            .clipShape(shape)
            .contentShape(shape)
        }
        .buttonStyle(PressScale(scale: 0.97))
        .contextMenu { CardMenu(card: card) }
        .accessibilityLabel(Text(verbatim: "\(card.title), \(card.subtitle)"))
    }

    /// The song's artists under its title, as the references set a song's poster; none where the subtitle is them.
    private var artist: String? {
        guard let names = card.track?.artistNames, !names.isEmpty, names != card.subtitle else { return nil }
        return names
    }

    /// The decode is cut to the poster's height, which its narrower frame fills.
    static func artPixels(width: CGFloat, scale: CGFloat) -> Int {
        ArtworkImage.pixels(edge: width * Metrics.posterAspect, scale: scale)
    }
}

/// The posters scroll sideways, one full card at a time, with the next showing past the screen's edge.
struct PosterRow: View {
    let cards: [Card]
    let contentWidth: CGFloat

    var body: some View {
        let posterWidth = Metrics.posterWidth(in: contentWidth)
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: Metrics.cardGap) {
                ForEach(cards.indices, id: \.self) { index in
                    PosterCard(card: cards[index], width: posterWidth)
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.viewAligned)
        .scrollIndicators(.hidden)
        .contentMargins(.horizontal, Metrics.pagePadding, for: .scrollContent)
        .scrollClipDisabled()
    }
}
