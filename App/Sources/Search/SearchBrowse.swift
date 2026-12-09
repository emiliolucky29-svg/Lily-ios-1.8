import SwiftUI
import YTMCore

/// What an empty search field shows: Explore's categories, so there is something to browse rather than a blank page,
/// with the searches made lately above them. Typing a query replaces them with its results.
struct SearchBrowse: View {
    /// The searches this phone made lately, offered above the categories.
    let choices: [String]
    let pick: (String) -> Void

    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @State private var model: PageModel

    init(choices: [String], pick: @escaping (String) -> Void, app: AppModel) {
        self.choices = choices
        self.pick = pick
        // The moods and genres alone, as Explore's own See all page lists them, and kept by the same cache.
        _model = State(initialValue: PageModel(route: .moodsAndGenres, app: app))
    }

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width - 2 * Metrics.pagePadding
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if !choices.isEmpty {
                        SearchChoices(choices: choices, pick: pick)
                    }
                    if let page = model.page {
                        ForEach(page.sections.indices, id: \.self) { index in
                            SectionRows(section: page.sections[index], width: width)
                        }
                    } else if case .failed(let message) = model.phase {
                        failure(message)
                    } else {
                        SectionBones(layouts: [.chips])
                            .skeleton()
                    }
                }
                .padding(.bottom, Metrics.pageBottom)
            }
            // Scrolling the categories puts the field's keyboard away, as weighing the results does.
            .scrollDismissesKeyboard(.immediately)
            .refreshable { await model.refresh(in: app) }
            .task(id: app.accountGeneration) { await model.appear(in: app, returning: false) }
        }
    }

    /// Signed out, or with no connection, there is nothing to browse yet, so the field says why.
    private func failure(_ message: String) -> some View {
        VStack(spacing: 18) {
            Text(message)
                .scaledFont(18, weight: .semibold)
                .foregroundStyle(theme.text)
                .multilineTextAlignment(.center)
            PillButton(title: "Try again", primary: true) {
                Task { await model.retry(in: app) }
            }
        }
        .padding(.horizontal, Metrics.pagePadding)
        .padding(.top, 40)
        .frame(maxWidth: .infinity)
    }
}
