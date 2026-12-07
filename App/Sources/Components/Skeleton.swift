import SwiftUI
import YTMCore

/// A wash in the shape of something still loading.
struct Bone: View {
    var width: CGFloat?
    var height: CGFloat?
    var radius: CGFloat = 4

    @Environment(\.theme) private var theme

    var body: some View {
        RoundedRectangle(cornerRadius: radius)
            .fill(theme.ink.opacity(0.1))
            .frame(width: width, height: height)
    }

    /// Ragged, so lines read as text.
    private static let lengths: [CGFloat] = [170, 120, 150, 100, 140, 180, 130]

    static func length(_ index: Int) -> CGFloat {
        lengths[index % lengths.count]
    }
}

extension View {
    /// Shown after 250 ms, so a quick load never flashes it, then pulsing.
    func skeleton() -> some View {
        modifier(SkeletonPulse())
    }
}

private struct SkeletonPulse: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var due = false

    func body(content: Content) -> some View {
        content
            .phaseAnimator(reduceMotion ? [1] : [1, 0.5]) { bones, opacity in
                // The pulse starts with the first layout, which would otherwise slide the bones in from the corner.
                bones.transaction { $0.animation = nil }.opacity(opacity)
            } animation: { _ in
                .easeInOut(duration: 0.8)
            }
            .opacity(due ? 1 : 0)
            .task {
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled else { return }
                withAnimation(Theme.normal) { due = true }
            }
            .allowsHitTesting(false)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Loading")
    }
}

/// Shaped as the route's page builder lays it out, so the page lands in place.
struct PageSkeleton: View {
    let route: Route

    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var isWide = false

    var body: some View {
        ZStack {
            if #available(iOS 27.1, *), isSplit {
                // `PageContent`'s halves: the header at the foot of its own, the tracks beside it.
                ArrangementView {
                    VStack(alignment: .leading, spacing: 0) {
                        HeaderBones(art: true)
                    }
                    .frame(maxHeight: .infinity, alignment: .bottom)
                } secondary: {
                    VStack(alignment: .leading, spacing: 0) {
                        tracks
                    }
                    .frame(maxHeight: .infinity, alignment: .top)
                    .clipped()
                }
                .arrangementViewStyle(.split)
                .skeleton()
            } else {
                column
            }
        }
        .onGeometryChange(for: Bool.self) { $0.size.width > $0.size.height } action: { isWide = $0 }
    }

    /// Albums' and playlists', whose header has art, the real page puts beside its tracks.
    private var isSplit: Bool {
        switch route {
        case .album, .playlist: Fold.isSplit(sizeClass, isWide: isWide)
        default: false
        }
    }

    @ViewBuilder private var tracks: some View {
        // Its space only.
        TrackColumns()
            .hidden()
            .padding(.horizontal, Metrics.pagePadding)
        TrackBones(count: 10, art: !isAlbum)
    }

    private var column: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                switch route {
                case .album, .playlist, .librarySongs:
                    HeaderBones(art: true)
                    tracks
                case .history, .downloads:
                    CompactHeaderBones()
                    tracks
                case .artist:
                    BannerBones()
                    SectionBones(layouts: [nil])
                case .libraryPlaylists, .libraryAlbums, .libraryArtists:
                    HeaderBones(art: false)
                    GridBones()
                case .browse, .newReleases:
                    // Grids: a discography, most often, or new releases.
                    HeaderBones(art: false, label: false)
                    GridBones()
                case .library:
                    LibraryBones()
                case .explore:
                    SectionBones(layouts: [.chips, .chips])
                case .moodsAndGenres:
                    HeaderBones(art: false, label: false)
                    SectionBones(layouts: [.chips])
                case .search:
                    SearchBones()
                case .genre:
                    HeaderBones(art: false)
                    SectionBones(layouts: [.carousel, .carousel])
                case .charts:
                    HeaderBones(art: false, label: false)
                    SectionBones(layouts: [.carousel, .carousel])
                case .home:
                    // Its title and account button, then the two shelves Home shows.
                    HStack {
                        Bone(width: 220, height: 34)
                        Spacer()
                        AccountButton(edge: 44, size: 32)
                    }
                    .padding(.horizontal, Metrics.pagePadding)
                    .frame(height: Metrics.greetingHeight)
                    SectionTitleBone(compact: true)
                    PosterBones()
                    SectionTitleBone(compact: true)
                    CarouselBones()
                }
            }
        }
        .scrollDisabled(true)
        .skeleton()
    }

    private var isAlbum: Bool {
        if case .album = route { true } else { false }
    }
}

/// Only a header with art has songs, so details and actions.
private struct HeaderBones: View {
    let art: Bool
    var label = true

    var body: some View {
        VStack(spacing: 20) {
            if art {
                Bone(width: Metrics.headerArt, height: Metrics.headerArt, radius: 10)
            }
            HeaderTextBones(label: label, details: art, centred: art)
                .frame(maxWidth: .infinity, alignment: art ? .center : .leading)
        }
        .padding(.horizontal, Metrics.pagePadding)
        .padding(.top, 16)
        .padding(.bottom, art ? 4 : 24)
        if art {
            ActionBones()
        }
    }
}

/// Stops at the bar; the real banner reaches under it.
private struct BannerBones: View {
    var body: some View {
        Bone(height: Metrics.bannerHeight, radius: 0)
            .overlay(alignment: .bottomLeading) {
                HeaderTextBones(label: true, details: true)
                    .padding(.horizontal, Metrics.pagePadding)
                    .padding(.bottom, 20)
            }
        ActionBones()
    }
}

/// `HeaderText`'s lines, at their heights; it leaves out an empty label or details.
private struct HeaderTextBones: View {
    let label: Bool
    let details: Bool
    var centred = false

    var body: some View {
        VStack(alignment: centred ? .center : .leading, spacing: 4) {
            if label {
                Bone(width: 60, height: 10)
                    .frame(height: 14)
            }
            Bone(width: 220, height: 44)
                .frame(height: 57)
            if details {
                Bone(width: 160, height: 12)
                    .frame(height: 17)
                    .padding(.top, 2)
            }
        }
    }
}

private struct ActionBones: View {
    var body: some View {
        HStack(spacing: 10) {
            Bone(width: 104, height: 48, radius: 24)
            Bone(width: 128, height: 48, radius: 24)
        }
        .padding(.horizontal, Metrics.pagePadding)
        .frame(height: Metrics.actionsHeight)
    }
}

/// History's and Downloads': one line and its two round actions, with no art above them.
private struct CompactHeaderBones: View {
    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Bone(width: 90, height: 10)
                Bone(width: 140, height: 12)
            }
            Spacer(minLength: 12)
            Bone(width: 48, height: 48, radius: 24)
            Bone(width: 48, height: 48, radius: 24)
        }
        .padding(.horizontal, Metrics.pagePadding)
        .padding(.vertical, 12)
        .frame(minHeight: 56)
    }
}

/// Library's own head: its title, the kinds it lists and its two shortcuts.
private struct LibraryBones: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Bone(width: 150, height: 32)
            HStack(spacing: 8) {
                ForEach(0..<4, id: \.self) { index in
                    Bone(width: index == 0 ? 70 : 88, height: 34, radius: 17)
                }
            }
            Bone(height: 104, radius: 12)
        }
        .padding(.horizontal, Metrics.pagePadding)
        .padding(.bottom, 16)
        SectionBones(layouts: [.grid])
    }
}
