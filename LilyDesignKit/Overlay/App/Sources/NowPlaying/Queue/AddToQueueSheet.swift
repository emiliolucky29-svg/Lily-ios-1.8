import SwiftUI
import YTMCore

/// The songs a queue can take, from YouTube's search and the account's liked songs, added where they will play
/// without interrupting the song playing or losing where it has got to.
struct AddToQueueSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.theme) private var theme
    @State private var query = ""
    @State private var found: [Track] = []
    @State private var liked: [Track] = []
    @State private var searching = false
    @State private var source = Source.search
    /// The songs added from here, which show a tick so a second tap is never a silent second copy.
    @State private var added: Set<String> = []
    @FocusState private var typing: Bool

    private enum Source: Hashable {
        case search, liked
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                field
                if app.isSignedIn, !liked.isEmpty, source == .liked || query.isEmpty { sources }
                list
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(theme.menu)
            .navigationTitle("Add to queue")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .cappedTypeSize()
        .task {
            typing = true
            await loadLiked()
        }
        .task(id: query) { await search() }
    }

    private var field: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(theme.textSecondary)
                .accessibilityHidden(true)
            TextField("Songs, albums or artists", text: $query)
                .font(.system(size: 17))
                .foregroundStyle(theme.text)
                .focused($typing)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .onChange(of: query) { _, text in
                    // Typing is searching again, whatever was open before.
                    if !text.isEmpty { source = .search }
                }
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(theme.textSecondary)
                }
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 38)
        .background(Capsule().fill(theme.ink.opacity(0.12)))
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 10)
    }

    private var sources: some View {
        HStack(spacing: 8) {
            Pill(title: "Liked songs", active: source == .liked) { source = .liked }
            Pill(title: "Search", active: source == .search) { source = .search }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 6)
    }

    @ViewBuilder private var list: some View {
        if searching, songs.isEmpty {
            HStack(spacing: 10) {
                Spinner(size: 16)
                Text("Searching…")
                    .scaledFont(13)
                    .foregroundStyle(theme.textDim)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .frame(height: 56)
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(songs, id: \.id) { track in
                        row(track)
                    }
                    if songs.isEmpty {
                        Text(message)
                            .scaledFont(14)
                            .foregroundStyle(theme.textSecondary)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity)
                            .padding(.horizontal, 24)
                            .padding(.top, 28)
                    }
                }
                .padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.immediately)
        }
    }

    private func row(_ track: Track) -> some View {
        Button {
            add(track)
        } label: {
            HStack(spacing: 12) {
                ArtworkView(url: track.thumbnail, size: 48, radius: 5)
                VStack(alignment: .leading, spacing: 2) {
                    Text(track.title)
                        .scaledFont(16)
                        .foregroundStyle(theme.text)
                    Text(track.artistNames)
                        .scaledFont(13)
                        .foregroundStyle(theme.textSecondary)
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: added.contains(track.id) ? "checkmark" : "plus")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(theme.textSecondary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 16)
            .frame(height: 60)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPress())
        .accessibilityLabel("\(track.title), \(track.artistNames)")
        .accessibilityHint(added.contains(track.id) ? "Added to the queue" : "Adds it to the queue")
    }

    private var songs: [Track] {
        source == .liked ? liked : found
    }

    private var message: String {
        if source == .liked { return "No liked songs to add yet." }
        if query.trimmingCharacters(in: .whitespaces).count < 2 {
            return "Search for a song to add it to the queue."
        }
        return searching ? "" : "Nothing found for “\(query)”."
    }

    private func add(_ track: Track) {
        guard added.insert(track.id).inserted else { return }
        app.player.addToQueue([track])
    }

    /// A pause in typing, so a word is not asked for letter by letter.
    private func search() async {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count >= 2 else {
            found = []
            return
        }
        try? await Task.sleep(for: .milliseconds(350))
        guard !Task.isCancelled else { return }
        searching = true
        if let page = try? await app.fetchPage(.search(text, .songs)) {
            found = Self.tracks(of: page)
        } else {
            found = []
        }
        searching = false
    }

    private func loadLiked() async {
        guard app.isSignedIn else { return }
        guard let page = try? await app.fetchPage(.likedSongs) else { return }
        liked = Self.tracks(of: page)
    }

    /// The page's songs in its order, each once, as a page may list one twice.
    private static func tracks(of page: Page) -> [Track] {
        var seen: Set<String> = []
        var tracks: [Track] = []
        for section in page.sections {
            let found: [Track] = switch section {
            case .tracks(let list): list.tracks
            case .cards(let cards): cards.cards.compactMap(\.track)
            }
            tracks += found.filter { seen.insert($0.id).inserted }
        }
        return tracks
    }
}
