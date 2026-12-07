import SwiftUI
import YTMCore

/// Search as Apple Music sets it: the field in the tab bar, the scopes along the top and the results in one list.
struct SearchScreen: View {
    /// Waits out a pause in typing, so a query is asked for once rather than letter by letter.
    private static let searchDelay: Duration = .milliseconds(350)
    /// Shorter queries match too much to be worth asking for.
    private static let searchFrom = 2
    /// In Apple Music's order, with videos last as only YouTube Music lists them.
    private static let scopes: [(title: String, kind: SearchKind?)] = [
        (title: "Top Results", kind: nil),
        (title: "Artists", kind: .artists),
        (title: "Albums", kind: .albums),
        (title: "Songs", kind: .songs),
        (title: "Playlists", kind: .playlists),
        (title: "Videos", kind: .videos),
    ]

    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    /// An index into `scopes`; each new search starts on Top Results.
    @State private var filter = 0
    @State private var shown: String?

    var body: some View {
        let recents = app.history.searches.queries
        VStack(spacing: 0) {
            if shown != nil {
                SearchScopes(selection: $filter, titles: Self.scopes.map(\.title))
            }
            ZStack {
                if let shown {
                    let route = Route.search(shown, Self.scopes[filter].kind)
                    PageScreen(route: route)
                        // A page of its own for each kind, which loads as it arrives.
                        .id(route)
                }
                if self.shown == nil {
                    // An empty field browses Explore's shelves rather than a blank page, as Apple Music offers
                    // its categories under the field.
                    SearchBrowse(choices: recents, pick: pick, app: app)
                }
            }
        }
        .background(theme.panel)
        .toolbar(.hidden, for: .navigationBar)
        .task(id: searchKey) { await search(searchKey) }
        .onSubmit(of: .search) {
            if let key = searchKey { app.history.recordSearch(key) }
            app.isSearching = false
        }
        .onChange(of: app.isSearching) { _, active in
            // Cancelled, the field names the results under it again.
            guard !active, let shown else { return }
            app.searchQuery = shown
        }
    }

    /// The query to search for, or nil while it is too short to be worth asking for.
    private var searchKey: String? {
        let trimmed = app.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.count >= Self.searchFrom ? trimmed : nil
    }

    /// Waits out a pause in typing, then asks for the query's results.
    private func search(_ query: String?) async {
        guard let query else {
            if shown != nil { shown = nil }
            return
        }
        guard query != shown else { return }
        try? await Task.sleep(for: Self.searchDelay)
        guard !Task.isCancelled, query == searchKey else { return }
        filter = 0
        shown = query
    }

    /// A recent search, which the field names as it opens its results.
    private func pick(_ choice: String) {
        app.searchQuery = choice
        app.isSearching = false
        app.history.recordSearch(choice)
        filter = 0
        shown = choice
    }
}

/// The kinds a search can be narrowed to, the first filled with the accent as the reference fills it.
private struct SearchScopes: View {
    @Binding var selection: Int
    let titles: [String]

    @Environment(\.theme) private var theme

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 6) {
                ForEach(titles.indices, id: \.self) { index in
                    let active = selection == index
                    Button { selection = index } label: {
                        Text(titles[index])
                            .scaledFont(16, weight: .semibold)
                            .foregroundStyle(active ? theme.onColour : theme.text)
                            .lineLimit(1)
                            .padding(.horizontal, 14)
                            .frame(height: 34)
                            .background {
                                if active { Capsule().fill(theme.accent) }
                            }
                            .contentShape(Capsule())
                    }
                    .buttonStyle(PressScale(scale: 0.96))
                    .accessibilityAddTraits(active ? .isSelected : [])
                }
            }
            .padding(.horizontal, Metrics.pagePadding)
        }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
        .padding(.top, 10)
        .padding(.bottom, 6)
    }
}

/// The searches this phone made lately, offered above Explore's shelves while the field is empty. Its rows are part
/// of the browse's own scroll, so it doesn't scroll them itself.
struct SearchChoices: View {
    let choices: [String]
    let pick: (String) -> Void

    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: 0) {
            ForEach(choices, id: \.self) { choice in
                HStack(spacing: 0) {
                    Button { pick(choice) } label: {
                        HStack(spacing: 14) {
                            IconView(icon: .history, size: 18, colour: theme.textSecondary)
                            Text(choice)
                                .scaledFont(16)
                                .foregroundStyle(theme.text)
                                .lineLimit(1)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.leading, Metrics.pagePadding)
                        .frame(minHeight: 52)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(RowPress())
                    IconButton(icon: .close, iconSize: 15) { remove(choice) }
                        .accessibilityLabel("Remove \u{201C}\(choice)\u{201D}")
                        .padding(.trailing, 8)
                }
                theme.divider
                    .frame(height: 1)
                    .padding(.leading, Metrics.pagePadding + 32)
            }
        }
    }

    /// Animated, so rows slide out rather than snap.
    private func remove(_ choice: String) {
        withAnimation { app.history.removeSearch(choice) }
    }
}
