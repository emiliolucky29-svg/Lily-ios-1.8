import SwiftUI
import YTMCore

struct PageHeaderView: View {
    let header: PageHeader
    /// The page's own route: an artist's name sits centred under its portrait, other pages' under their cover.
    let route: Route
    /// History's and Downloads' header: one line and its actions, with no artwork above them.
    var compact = false
    let canPlay: Bool
    let canShuffle: Bool
    let canRadio: Bool
    /// The artwork blurred, which a banner fades into towards its foot.
    let backdrop: PageBackdrop?
    /// The navigation bar's height, which a banner reaches up under.
    let topInset: CGFloat
    /// The banner's width in pixels, which its decode is cut to; nil until measured.
    let bannerPixelWidth: Int?
    /// Under iPhone Duo's column of tabs only; elsewhere it would mirror the banner into the pull to refresh's space.
    let extendsBanner: Bool
    /// Wider than tall, as iPhone Duo open.
    let isWide: Bool
    let download: DownloadButton?
    /// The page's address, which a menu at the end of the buttons copies and shares.
    let link: String?
    /// The page from YouTube, which saves and subscribes; nil for one held on the device.
    let model: PageModel?
    /// Opens the rename or delete dialog of the account's own playlist; nil for any other page.
    let edit: ((PlaylistDialog) -> Void)?
    let perform: (HeaderAction) -> Void

    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    /// The page samples its tint at this size (and a banner's width) too, so the decode is shared.
    static func artEdge(_ header: PageHeader, topInset: CGFloat) -> CGFloat {
        header.banner ? Metrics.bannerHeight + topInset : Metrics.headerArt
    }

    var body: some View {
        if compact {
            compactRow
        } else {
            VStack(alignment: .leading, spacing: 0) {
                if header.banner {
                    banner
                } else {
                    cover
                }
                if hasActions {
                    actionsRow
                }
            }
        }
    }

    private var isArtist: Bool {
        if case .artist = route { true } else { false }
    }

    // MARK: - History's and Downloads'

    /// The count it really has, with Play and Shuffle beside it, so the songs start at once.
    private var compactRow: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                if !header.label.isEmpty {
                    Text(header.label)
                        .scaledFont(12, weight: .bold)
                        .tracking(1.2)
                        .textCase(.uppercase)
                        .foregroundStyle(theme.textSecondary)
                }
                let details = Self.details(header)
                if !details.isEmpty {
                    Text(details)
                        .scaledFont(15, weight: .semibold)
                        .foregroundStyle(theme.textSecondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if canPlay {
                CircleAction(icon: .play, primary: true, label: "Play", feedback: .play) { perform(.play) }
            }
            if canShuffle {
                CircleAction(icon: .shuffle, label: "Shuffle") { perform(.shuffle) }
            }
        }
        .padding(.horizontal, Metrics.pagePadding)
        .padding(.top, 10)
        .padding(.bottom, 14)
        .frame(minHeight: 56)
    }

    /// "12 songs  •  43 min", as the header gives it, without either half's doubling.
    private static func details(_ header: PageHeader) -> String {
        [header.subtitle, header.meta].filter { !$0.isEmpty }.joined(separator: "  \u{2022}  ")
    }

    // MARK: - The portrait

    /// Edge to edge under the bar, centred under the face, and carried on by the page's tint below.
    private var banner: some View {
        let height = Self.artEdge(header, topInset: topInset)
        return ZStack(alignment: .bottom) {
            // Not loaded until the width is known, so an uncut decode never lands in the cache beside the cut one.
            ArtworkImage(url: bannerPixelWidth == nil ? nil : header.thumbnail, edge: height, placeholder: false, pixelWidth: bannerPixelWidth)
                .frame(height: height)
                // Sharp down to just above the text, then as if behind frosted glass, which the text sits
                // on. Laid out as the photograph, so the two line up.
                .overlay {
                    if let frosted = backdrop?.frosted {
                        FrostedGlass(frosted: frosted)
                            // The banner's size, so the fades are measured on it rather than on an image
                            // overhanging it.
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .mask(PageTint.fade(from: 0.2, to: 0.45, edge: .bottom))
                            .mask(besideText)
                            .transition(.opacity)
                    }
                }
                .animation(.easeOut(duration: 0.5), value: backdrop?.frosted == nil)
                // The page's colour behind the text, as the frost is set by the whole photograph, so a
                // bright or dark patch of it there would still show through.
                .overlay {
                    LinearGradient(colors: [theme.panel.opacity(0), theme.panel.opacity(0.55)], startPoint: .top, endPoint: .bottom)
                        .mask(PageTint.fade(from: 0.15, to: 0.45, edge: .bottom))
                        .mask(besideText)
                }
                .clipped()
                // Into the page's backdrop at the foot, so the songs below meet no edge.
                .mask(PageTint.fade(from: isWide ? 0.8 : 0.7))
                .backgroundExtensionEffect(isEnabled: extendsBanner)
            // An artist's name centred under its face, its Subscribe beside the count of subscribers; a label
            // page's still at the foot's leading edge.
            HeaderText(header: header, foreground: theme.text, secondary: theme.textSecondary, centred: isArtist) {
                subscribe(small: true)
            }
            .frame(maxWidth: .infinity, alignment: isArtist ? .center : .leading)
            .padding(.horizontal, Metrics.pagePadding)
            .padding(.bottom, 20)
        }
        .frame(height: height)
        .padding(.top, -topInset)
    }

    /// On a wide screen, the banner's frost and wash only behind the text: right across, they read as a wall of blur.
    private var besideText: LinearGradient {
        isWide ? PageTint.fade(from: 0.3, to: 0.6, edge: .leading) : LinearGradient(colors: [.black], startPoint: .top, endPoint: .bottom)
    }

    // MARK: - The cover

    /// An album's or playlist's cover whole, on the page's own colour, never stretched to fill the screen.
    private var cover: some View {
        let hasArt = header.thumbnail != nil || canPlay
        return VStack(spacing: 20) {
            if hasArt {
                ArtworkView(
                    url: header.thumbnail, size: Self.artEdge(header, topInset: topInset), radius: 12,
                    shadow: (theme.shadowDeep, 28, 14)
                )
            }
            HeaderText(header: header, foreground: theme.text, secondary: theme.textSecondary, centred: hasArt) {}
                .frame(maxWidth: .infinity, alignment: hasArt ? .center : .leading)
        }
        .padding(.horizontal, Metrics.pagePadding)
        .padding(.top, 16)
        .padding(.bottom, hasArt ? 4 : 24)
    }

    // MARK: - Actions

    private var canSave: Bool {
        model != nil && header.saved != nil && header.playlistId != nil && header.editable != true
    }

    private var canSubscribe: Bool {
        model != nil && header.subscribed != nil && header.channelId != nil
    }

    private var hasActions: Bool {
        canPlay || canShuffle || canRadio || link != nil || canSave || canSubscribe
    }

    /// A short row of round controls, as Apple Music's artist page has, with More at the far end.
    private var actionsRow: some View {
        HStack(spacing: 6) {
            if canPlay {
                CircleAction(icon: .play, primary: true, label: "Play", feedback: .play) { perform(.play) }
            }
            if canShuffle {
                CircleAction(icon: .shuffle, label: "Shuffle") { perform(.shuffle) }
            }
            if canRadio {
                CircleAction(icon: .radio, label: "Start radio") { perform(.radio) }
            }
            download
            if canSave, let model {
                let saved = header.saved == true
                CircleAction(
                    icon: saved ? .inLibrary : .saveToPlaylist, active: saved,
                    label: saved ? "Remove from library" : "Save to library"
                ) { app.toggleInLibrary(subscribe: false, in: model) }
            }
            Spacer(minLength: 0)
            // An artist's Subscribe is beside its count already.
            if !header.banner {
                subscribe(small: true)
            }
            if let link {
                menu(link)
            }
        }
        .padding(.horizontal, Metrics.pagePadding)
        .frame(height: Metrics.actionsHeight)
    }

    private func menu(_ link: String) -> some View {
        Menu {
            if let model, let card = Card(pinning: model.route, header) {
                PinItem(card: card)
                if let artist = card.artist { BlockItem(artist: artist) }
            }
            LinkItems(link: link, title: header.title)
            if let edit {
                Button("Rename") { edit(.rename) }
                Divider()
                Picker("Who can see it", selection: privacy) {
                    ForEach(PlaylistPrivacy.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.inline)
                Divider()
                Button("Delete playlist", role: .destructive) { edit(.delete) }
            }
        } label: {
            IconView(icon: .more, size: 22, colour: theme.text)
                .frame(width: 48, height: 48)
                .background(Circle().fill(theme.hover))
                .contentShape(Circle())
        }
        .accessibilityLabel("More")
    }

    @ViewBuilder private func subscribe(small: Bool) -> some View {
        if canSubscribe, let model {
            let subscribed = header.subscribed == true
            PillButton(title: subscribed ? "Subscribed" : "Subscribe", primary: !subscribed, small: small) {
                app.toggleInLibrary(subscribe: true, in: model)
            }
        }
    }

    /// Unknown shows as Private, as YouTube makes playlists.
    private var privacy: Binding<PlaylistPrivacy> {
        Binding(get: { header.privacy ?? .private }, set: { privacy in
            if let model { app.setPrivacy(privacy, in: model) }
        })
    }
}

private struct HeaderText<Trailing: View>: View {
    let header: PageHeader
    let foreground: Color
    let secondary: Color
    /// Under centred artwork.
    var centred = false
    /// After the details, on their line.
    @ViewBuilder let trailing: Trailing

    var body: some View {
        VStack(alignment: centred ? .center : .leading, spacing: 4) {
            if !header.label.isEmpty {
                Text(header.label)
                    .scaledFont(12, weight: .bold)
                    .tracking(1.2)
                    .textCase(.uppercase)
                    .foregroundStyle(secondary)
            }
            Text(header.title)
                .scaledFont(titleSize, weight: .heavy)
                .tracking(titleSize * -0.02)
                .lineLimit(2)
                .minimumScaleFactor(0.7)
                .accessibilityAddTraits(.isHeader)
            // Left out when empty, or the stack would space around nothing.
            if !header.subtitle.isEmpty || !header.meta.isEmpty || Trailing.self != EmptyView.self {
                HStack(spacing: 12) {
                    details
                        .scaledFont(14)
                        .lineLimit(2)
                    trailing
                }
                .padding(.top, 2)
            }
        }
        .multilineTextAlignment(centred ? .center : .leading)
        .foregroundStyle(foreground)
    }

    @ViewBuilder private var details: some View {
        let subtitle = Text(header.subtitle).fontWeight(.bold)
        let meta = Text(header.meta).foregroundStyle(secondary)
        switch (header.subtitle.isEmpty, header.meta.isEmpty) {
        case (false, false): Text("\(subtitle)  •  \(meta)")
        case (false, true): subtitle
        case (true, false): meta
        case (true, true): EmptyView()
        }
    }

    private var titleSize: CGFloat {
        switch header.title.count {
        case ...12: centred ? 34 : 48
        case ...18: centred ? 30 : 40
        case ...28: centred ? 26 : 34
        default: 28
        }
    }
}
