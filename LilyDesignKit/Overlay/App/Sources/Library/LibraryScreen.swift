import SwiftUI
import YTMCore

/// Signed in, YouTube's Library under a title of its own, the kinds it can list, and the places kept on the phone;
/// signed out, an invitation to sign in, with those places all the same.
struct LibraryScreen: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        Group {
            if app.isSignedIn {
                PageScreen(route: .library, lead: AnyView(LibraryLead()))
            } else {
                BringYourLibrary()
            }
        }
        // In the toolbar, so downloads stay reachable offline when the library page can't load.
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { app.open(.downloads) } label: { Image(systemName: "arrow.down.circle") }
                    .accessibilityLabel("Downloads")
            }
        }
    }
}

/// Library's own head: its title, then the kinds it lists in full and the two places it keeps, each in a card
/// of rows as iOS groups them.
private struct LibraryLead: View {
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: LibraryMetrics.cardGap) {
            Text("Library")
                .scaledFont(34, weight: .bold)
                .foregroundStyle(theme.text)
                .accessibilityAddTraits(.isHeader)
                .padding(.top, 2)
            LibraryCard {
                LibraryRow(title: "Playlists", route: .libraryPlaylists)
                LibraryRow(title: "Artists", route: .libraryArtists)
                LibraryRow(title: "Albums", route: .libraryAlbums)
                LibraryRow(title: "Songs", route: .librarySongs)
            }
            LibraryCard {
                LibraryRow(title: "History", route: .history)
                LibraryRow(title: "Downloads", route: .downloads)
            }
        }
        .padding(.horizontal, Metrics.pagePadding)
        .padding(.bottom, LibraryMetrics.cardGap)
    }
}

/// Its one button opens the same sign-in as everywhere else; History and Downloads work without an account.
private struct BringYourLibrary: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: LibraryMetrics.cardGap) {
                Text("Library")
                    .scaledFont(34, weight: .bold)
                    .foregroundStyle(theme.text)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.top, 2)
                invitation
                LibraryCard {
                    LibraryRow(title: "History", route: .history)
                    LibraryRow(title: "Downloads", route: .downloads)
                }
            }
            .padding(.horizontal, Metrics.pagePadding)
            .padding(.bottom, 24)
        }
        .background(alignment: .top) {
            PageTint(colour: Theme.routeTint(.library), top: 0)
                .ignoresSafeArea(edges: .top)
        }
        .background(theme.panel)
    }

    /// Said plainly, with the one button the page has: what signing in brings, and what this phone keeps anyway.
    private var invitation: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Bring your library")
                .scaledFont(20, weight: .semibold)
                .foregroundStyle(theme.text)
            Text("Sign in to see your playlists, albums and artists here. What you play on this phone stays on it either way.")
                .scaledFont(15)
                .foregroundStyle(theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            PillButton(title: "Sign in", primary: true, small: true) { app.sheet = .signIn }
                .padding(.top, 8)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous).fill(theme.elevated))
    }
}

/// Library's own geometry, in points.
nonisolated enum LibraryMetrics {
    /// Between the title, a card and the one below it.
    static let cardGap: CGFloat = 20
    /// A row's height, and where its text starts past the card's edge.
    static let row: CGFloat = 52
    static let inset: CGFloat = 16
}

/// A card of rows, as iOS groups them: one surface, a hairline between two rows and nowhere else.
struct LibraryCard<Content: View>: View {
    @ViewBuilder let content: Content

    @Environment(\.theme) private var theme
    @Environment(\.displayScale) private var scale

    var body: some View {
        // The surface shows through the hairline between two rows, so each row keeps its own colour.
        VStack(spacing: 1 / scale) {
            content
        }
        .background(theme.divider)
        .clipShape(RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous))
    }
}

/// A row of Library's own list: what it lists, or the place it opens, and the arrow iOS puts at its end.
struct LibraryRow: View {
    let title: String
    let route: Route

    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    var body: some View {
        Button { app.open(route) } label: {
            HStack(spacing: 12) {
                Text(title)
                    .scaledFont(17)
                    .foregroundStyle(theme.text)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Chevron()
            }
            .padding(.horizontal, LibraryMetrics.inset)
            .frame(minHeight: LibraryMetrics.row)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(theme.elevated)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPress())
    }
}
