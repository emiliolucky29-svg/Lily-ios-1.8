import SwiftUI
import YTMCore

/// The only presentation for Route.album, including EPs and singles. Services and models remain shared.
struct AlbumDetailView: View {
    let page: Page
    let header: PageHeader
    let route: Route
    let model: PageModel

    @Environment(AppModel.self) private var app
    @Environment(\.displayScale) private var scale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var prepared: AlbumArtworkStore.Prepared?
    @State private var loaded = false
    @State private var chrome = AlbumChrome()
    @State private var retry = 0

    private var palette: AlbumPalette { prepared?.palette ?? .placeholder }
    private var appearance: AlbumAppearance { AlbumAppearance(palette: palette) }

    var body: some View {
        GeometryReader { geometry in
            let width = max(1, geometry.size.width)
            let artHeight = width * (prepared?.aspect ?? 1)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    Color.clear.frame(height: artHeight + 0.04 * width)
                        .accessibilityHidden(true)
                    AlbumMetadataView(header: header, tracks: page.headerTracks, appearance: appearance)
                    AlbumPlaybackControls(page: page, header: header, model: model, appearance: appearance)
                        .padding(.top, 16)
                        .padding(.bottom, 16)
                    if let description = header.description, !description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        AlbumDescription(text: description, appearance: appearance)
                            .padding(.horizontal, 20)
                            .padding(.bottom, 16)
                    }
                    ForEach(page.sections.indices, id: \.self) { index in
                        if case .tracks(let section) = page.sections[index], section.numbered {
                            AlbumTrackSection(section: section, appearance: appearance)
                            if index == 0 {
                                AlbumFooterView(header: header, appearance: appearance)
                            }
                        } else {
                            SectionRows(section: page.sections[index], width: width - 40)
                        }
                    }
                    if page.more != nil {
                        ProgressView().frame(maxWidth: .infinity).padding()
                            .task(id: model.step) { await model.loadMore(in: app) }
                    }
                    if loaded, prepared == nil, header.thumbnail != nil {
                        Button("Retry artwork") { retry += 1 }
                            .frame(maxWidth: .infinity).padding()
                    }
                }
                .padding(.bottom, 32)
                .background(alignment: .top) {
                    if let prepared {
                        Image(decorative: prepared.image, scale: 1)
                            .resizable()
                            .interpolation(.high)
                            .contentTransition(.opacity)
                            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: prepared.image.width)
                            .frame(width: width, height: width * Double(prepared.image.height) / Double(prepared.image.width))
                            .accessibilityHidden(true)
                    }
                }
                // Artwork, palette and text arrive together; there is no white/black ink inversion on visible text.
                .opacity(loaded ? 1 : 0)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: loaded)
            }
            .refreshable { await model.refresh(in: app) }
            .contentMargins(.top, 0, for: .scrollContent)
            .scrollEdgeEffectStyle(.soft, for: .bottom)
            .scrollEdgeEffectHidden(true, for: .top)
            .ignoresSafeArea(.container, edges: .top)
            .onScrollGeometryChange(for: Int.self) { scroll in
                let offset = max(0, scroll.contentOffset.y + scroll.contentInsets.top)
                return min(24, max(0, Int((offset + 0.055 * width) / artHeight * 24)))
            } action: { _, value in chrome.band = value }
            .overlay {
                if !loaded { ProgressView().tint(.white).accessibilityLabel("Preparing album artwork") }
            }
            .task(id: ArtworkRequest(url: header.thumbnail, width: Int(width.rounded()), pixels: min(1440, Int((width * scale).rounded())), retry: retry)) {
                guard let url = header.thumbnail else { loaded = true; return }
                let key = AlbumArtworkStore.Key(url: url, points: Int(width.rounded()), pixels: min(1440, Int((width * scale).rounded())))
                if prepared == nil, let cached = ArtworkImage.cachedAnySize(url, preferring: key.pixels, scale: scale),
                   let preview = await AlbumArtworkStore.shared.preview(key, image: cached), !Task.isCancelled {
                    prepared = preview
                    loaded = true
                }
                let result = await AlbumArtworkStore.shared.prepare(key)
                guard !Task.isCancelled else { return }
                // Retain the old prepared surface during rotation; never expose a second palette mid-load.
                if let result { prepared = result }
                loaded = true
            }
            // Debug only: a long press on the page renders the pipeline comparisons for this album.
            .modifier(AlbumArtworkComparison(url: header.thumbnail, palette: palette, width: width, scale: scale))
        }
        .background(appearance.background.ignoresSafeArea())
        .environment(\.theme, Theme(album: palette))
        .environment(\.colorScheme, appearance.scheme)
        .modifier(AlbumNavigation(page: page, header: header, route: route, model: model,
                                  palette: palette, aspect: prepared?.aspect ?? 1, chrome: chrome))
        .modifier(AlbumDynamicType())
        .preference(key: AlbumSurfacePreference.self, value: [AlbumSurface(route: route, palette: palette)])
        .task {
            for await _ in NotificationCenter.default.notifications(named: UIApplication.didReceiveMemoryWarningNotification) {
                await AlbumArtworkStore.shared.purge()
            }
        }
    }

    private struct ArtworkRequest: Hashable {
        let url: String?
        let width: Int
        let pixels: Int
        let retry: Int
    }
}

struct AlbumMetadataView: View {
    let header: PageHeader
    let tracks: [Track]
    let appearance: AlbumAppearance

    @Environment(AppModel.self) private var app

    var body: some View {
        VStack(spacing: 6) {
            Text(header.title)
                .scaledFont(22, weight: .bold)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            if !header.subtitle.isEmpty {
                if let artist = tracks.first?.artists.first(where: { $0.id != nil && $0.name == header.subtitle }), let id = artist.id {
                    Button { app.open(.artist(id)) } label: {
                        Text(header.subtitle).scaledFont(20)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Opens artist")
                } else {
                    Text(header.subtitle).scaledFont(20)
                }
            }
            let year = header.meta.components(separatedBy: " • ").first(where: { $0.count == 4 && $0.allSatisfy(\.isNumber) })
            let metadata = [year, header.label.isEmpty ? nil : header.label].compactMap { $0 }.joined(separator: " · ")
            if !metadata.isEmpty {
                Text(metadata)
                    .scaledFont(11.5, weight: .medium)
                    .foregroundStyle(appearance.secondary)
                    .padding(.top, 1)
            }
        }
        .multilineTextAlignment(.center)
        .foregroundStyle(appearance.primary)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 20)
    }
}

private struct AlbumDescription: View {
    let text: String
    let appearance: AlbumAppearance
    @State private var expanded = false
    @State private var fullHeight: CGFloat = 0
    @State private var shownHeight: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(alignment: .bottom, spacing: 5) {
            Text(text)
                .lineLimit(expanded ? nil : 2)
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { shownHeight = $0 }
                .background {
                    Text(text).fixedSize(horizontal: false, vertical: true)
                        .hidden()
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { fullHeight = $0 }
                }
            if !expanded, fullHeight > shownHeight + 1 {
                Button("MORE") {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { expanded = true }
                }
                .scaledFont(12, weight: .semibold)
                .foregroundStyle(appearance.primary)
                .padding(.vertical, 10)
                .padding(.bottom, -10)
                .accessibilityLabel("Show full album description")
            }
        }
        .scaledFont(15)
        .foregroundStyle(appearance.secondary)
        .buttonStyle(.plain)
    }
}

struct AlbumFooterView: View {
    let header: PageHeader
    let appearance: AlbumAppearance

    var body: some View {
        if !header.meta.isEmpty {
            Text(header.meta.replacingOccurrences(of: " • ", with: " · "))
                .scaledFont(12)
                .foregroundStyle(appearance.secondary)
                .padding(.horizontal, 20)
                .padding(.top, 16)
                .padding(.bottom, 24)
        }
    }
}
