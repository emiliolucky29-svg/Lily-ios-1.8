import SwiftUI
import YTMCore

/// A playlist's description at two lines, its second line fading out just before MORE rather than ending in an
/// ellipsis. Only that line is masked, so the first stays at full strength over whatever the cover's colour is.
struct PlaylistDescriptionView: View {
    let text: String
    let appearance: PlaylistAppearance

    /// One line, two lines and all of it, measured by the same layout that draws it.
    @State private var firstLine: CGFloat = 0
    @State private var twoLines: CGFloat = 0
    @State private var full: CGFloat = 0
    @State private var width: CGFloat = 0
    @State private var showingFull = false

    /// Points of the second line the fade runs over, before MORE's own space.
    private var feather: CGFloat { PlaylistMetrics.descriptionFeather }

    private var overflows: Bool { full > twoLines + 1 }
    private var secondLine: CGFloat { max(1, twoLines - firstLine) }

    var body: some View {
        HStack(alignment: .bottom, spacing: 5) {
            drawn
                .frame(maxWidth: .infinity, alignment: .leading)
            if overflows {
                more
            }
        }
        .scaledFont(PlaylistMetrics.descriptionSize, weight: .medium)
        .foregroundStyle(appearance.secondary)
        .sheet(isPresented: $showingFull) { sheet }
    }

    @ViewBuilder private var drawn: some View {
        let text = Text(text)
            .lineLimit(PlaylistMetrics.descriptionLines)
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .background { measurements }
        if overflows {
            text.mask { mask }
        } else {
            text
        }
    }

    /// The first line whole, the second fading to nothing at its own end: the real alpha, so the cover's colour and
    /// the background show through the letters themselves.
    private var mask: some View {
        let share = min(0.5, max(0.02, feather / max(width, 1)))
        return VStack(spacing: 0) {
            Color.black.frame(height: firstLine)
            LinearGradient(
                stops: [
                    .init(color: .black, location: 0),
                    .init(color: .black, location: 1 - share),
                    .init(color: .clear, location: 1),
                ],
                startPoint: .leading,
                endPoint: .trailing
            )
            .frame(height: secondLine)
        }
    }

    private var measurements: some View {
        VStack(spacing: 0) {
            Text(text).lineLimit(1).fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { firstLine = $0 }
            Text(text).lineLimit(PlaylistMetrics.descriptionLines).fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { twoLines = $0 }
            Text(text).fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { full = $0 }
        }
        .hidden()
        .accessibilityHidden(true)
    }

    private var more: some View {
        Button { showingFull = true } label: {
            Text("MORE")
                .scaledFont(PlaylistMetrics.moreSize, weight: .semibold)
                .foregroundStyle(appearance.primary)
                .padding(.vertical, 10)
                .padding(.bottom, -10)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Show full description")
    }

    private var sheet: some View {
        ScrollView {
            Text(text)
                .scaledFont(16)
                .foregroundStyle(appearance.primary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .background(appearance.background.ignoresSafeArea())
    }
}
