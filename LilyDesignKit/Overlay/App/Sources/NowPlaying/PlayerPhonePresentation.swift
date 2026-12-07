import SwiftUI
import YTMCore

/// One persistent lower deck and one persistent hero; the old layouts now supply only their exact destination anchors.
struct PlayerPhonePresentation: View {
    let track: Track
    @Binding var mode: PlayerPresentationMode
    @Binding var immersive: Bool
    let safeTop: CGFloat
    let handleTop: CGFloat
    let close: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(AppModel.self) private var app
    @State private var progress: CGFloat = 0
    @State private var morphing = false
    @State private var generation = 0
    /// The deck's own auto-hide while the lyrics are read. Deliberately not the presentation mode and not the
    /// reading immersion the lyrics' tap toggles: the mode alone says which page is open, this only moves the deck.
    @State private var hidden = false
    /// Bumped by every interaction with the deck, which restarts its four seconds; the wait is cancelled with it.
    @State private var idle = 0
    /// The deck's own height, so the tap that brings it back covers exactly where it sits and nothing else.
    @State private var deck: CGFloat = 0
    /// The progress bar's top, in this view's own space, which is where the pages' fade band ends.
    @State private var progressTop: CGFloat = 0
    /// The home indicator's room, near which the band ends once the deck is away.
    @State private var safeBottom: CGFloat = 0
    /// A finger on the deck, which suspends the wait rather than letting it run under a drag.
    @GestureState private var touching = false

    var body: some View {
        GeometryReader { geometry in
            PlayerFixedShell {
                ZStack {
                    largeArtworkDestination
                    compactContent(width: geometry.size.width, foot: geometry.size.height + max(safeBottom, 0))
                }
            } controls: {
                PlayerControls(
                    track: track, showsMeta: true, bottom: 12,
                    lyricsActive: mode == .lyrics, queueActive: mode == .queue,
                    showsMixing: mode == .queue, showsOutput: true, outputOverlaid: true, reportsGeometry: true,
                    metaLayoutOnly: true,
                    onLyrics: { select(.lyrics) }, onQueue: { select(.queue) }
                )
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { deck = $0 }
                // The deck's own surface, so a finger that lands between its rows goes nowhere. Both pages are drawn
                // on to the screen's foot under it, so a tap let through would reach a phrase or a row and seek. It
                // is a background: behind every button and slider, in front of the pages. It measures the deck, so it
                // can't change the deck's height, and it adds the strip the pages reach under the home indicator.
                .background(alignment: .top) {
                    Color.clear
                        .frame(height: PlayerPresentation.barrierHeight(deck: deck, safeBottom: safeBottom))
                        .contentShape(.interaction, Rectangle())
                        .onTapGesture {}
                        .accessibilityHidden(true)
                }
                // The auto-hide moves and fades the deck alone. It keeps its layout, so the lyrics viewport above it
                // never resizes — which would reset the stagger mid-song — and the controls return to the very same
                // frames. Immersion still hides them without moving them.
                .offset(y: hidden && !reduceMotion ? PlayerPresentation.controlsHiddenOffset : 0)
                .opacity(hidden ? 0 : 1)
                .opacity(immersive && mode == .lyrics ? 0 : 1)
                // The surface above is inside this, so it leaves with the deck: hidden, or given up for the words, the
                // page beneath takes every touch it covers again, and its first tap brings the deck back, not a seek.
                .allowsHitTesting(PlayerPresentation.deckTakesTouches(hidden: hidden, immersive: immersive, mode: mode))
                .accessibilityHidden(hidden || (immersive && mode == .lyrics))
                .animation(hidden ? PlayerPresentation.controlsHide : PlayerPresentation.controlsReveal, value: hidden)
                .animation(PlayerPresentation.fade, value: immersive)
                // A finger anywhere on the deck suspends the wait, so a drag of the bar or the volume never hides it
                // under the thumb. Nothing is consumed: every button and slider keeps its own gesture.
                .simultaneousGesture(
                    DragGesture(minimumDistance: 0)
                        .updating($touching) { _, touching, _ in touching = true }
                )
            }
            .overlayPreferenceValue(PlayerHeroAnchors.self) { anchors in
                GeometryReader { space in
                    let frames = anchors.mapValues { space[$0] }
                    PlayerSharedElements(track: track, mode: mode, progress: progress, morphing: morphing,
                        width: geometry.size.width, frames: frames, close: close)
                    // The bar's own top, which is where both pages' fade ends while the deck is here.
                    Color.clear
                        .onAppear { progressTop = frames[.progress]?.minY ?? 0 }
                        .onChange(of: frames[.progress]) { _, rect in progressTop = rect?.minY ?? 0 }
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            #if DEBUG
            .overlay {
                if app.settings.value.lyricsDiagnostics, mode != .artwork {
                    PlayerGeometryGuides(
                        screen: geometry.size.height, deck: deck, progressTop: progressTop,
                        fadeEnd: fadeEnd(foot: geometry.size.height + max(safeBottom, 0)), safeBottom: safeBottom
                    )
                }
            }
            #endif
        }
        .ignoresSafeArea(edges: .top)
        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.bottom } action: { safeBottom = $0 }
        .onAppear { progress = mode.compact ? 1 : 0 }
        .task(id: idle) { await rest() }
        // A finger lifts: the four seconds start again, measured from the release.
        .onChange(of: touching) { idle += 1 }
        .onChange(of: immersive) { idle += 1 }
        .onChange(of: app.player.lastSeek) { idle += 1 }
        .onChange(of: app.player.isPlaying) { idle += 1 }
        // A song that changes on its own does not bring the deck back: reading stays immersive, the wait just resets.
        .onChange(of: app.player.current?.id) { idle += 1 }
        .onChange(of: mode) { old, next in
            if next != .lyrics { immersive = false }
            // A page without a deck to rest on never keeps it away, and never waits for it to come back.
            if hidden { hidden = false }
            idle += 1
            guard old.compact != next.compact else { return }
            generation += 1
            let ticket = generation
            morphing = true
            withAnimation(reduceMotion ? nil : PlayerPresentation.spring, completionCriteria: .removed) {
                progress = next.compact ? 1 : 0
            } completion: {
                guard generation == ticket else { return }
                morphing = false
                // The wait starts once the morph has landed, not while the deck is still arriving.
                idle += 1
            }
        }
    }

    private func select(_ requested: PlayerPresentationMode) {
        mode = mode.selecting(requested)
        immersive = false
    }

    /// Four seconds of stillness in the lyrics, then the deck lowers away. Only the deck: the mode says which page is
    /// open, and this never changes it.
    private func rest() async {
        guard resting else { return }
        do {
            try await Task.sleep(for: PlayerPresentation.autoHideDelay)
            try Task.checkCancellation()
        } catch {
            return
        }
        guard resting else { return }
        withAnimation(reduceMotion ? nil : PlayerPresentation.controlsHide) { hidden = true }
    }

    /// Whether the deck may go: the lyrics are open, nothing is moving, and no finger or VoiceOver is on it.
    private var resting: Bool {
        mode == .lyrics && !hidden && !morphing && !immersive && !touching && !voiceOver
    }

    private func show() {
        guard hidden else { return }
        withAnimation(reduceMotion ? nil : PlayerPresentation.controlsReveal, completionCriteria: .removed) {
            hidden = false
        } completion: {
            // The four seconds start once the deck has landed, not while it is still coming up.
            guard !hidden else { return }
            idle += 1
        }
    }

    /// Exactly the room the old artwork page gave the cover: above the deck, whose metadata row keeps its height.
    private var largeArtworkDestination: some View {
        GeometryReader { space in
            let width = max(0, space.size.width - NowPlayingScreen.padding * 2)
            let height = max(0, space.size.height - safeTop)
            let edge = min(width, height)
            Color.clear
                .frame(width: edge, height: edge)
                .playerHeroAnchor(.largeArtwork)
                .position(x: space.size.width / 2, y: safeTop + height / 2)
        }
        .overlay(alignment: .top) {
            PlayerHandle(close: close)
                .playerHeroAnchor(.largeHandle)
                .hidden()
                .padding(.top, handleTop)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func compactContent(width: CGFloat, foot: CGFloat) -> some View {
        let scale = LyricsLayout.scale(for: width)
        // With the deck here the band is short and clears the words at the bar; with it away the band is long, ends
        // at the surface's foot and leaves the words at half strength. "Away" is the deck's own leaving, whether it
        // waited its four seconds out or was given up for the words: both leave the strip under it to the page, so the
        // words reach the foot rather than stopping where the bar was.
        let fade = PlayerPresentation.bottomFade(foot: foot, deck: deck, barTop: progressTop, hidden: deckAway)
        // While the deck is away every tap on the words brings it back, so the whole area it covers is live again
        // however many times it has gone — and no tap ever seeks underneath it.
        let reveal: (() -> Void)? = PlayerPresentation.revealsControls(hidden: hidden, mode: mode) ? { show() } : nil
        return VStack(spacing: 0) {
            VStack(spacing: 0) {
                PlayerHandle(close: close, quiet: true, scale: scale)
                    .frame(height: LyricsLayout.handleHeight * scale)
                    .playerHeroAnchor(.smallHandle)
                    .hidden()
                    .frame(maxWidth: .infinity)
                LyricsHeaderRow(track: track, width: width, layoutOnly: true)
                    .padding(.top, LyricsLayout.headerGap(for: width))
            }
            .padding(.top, safeTop + LyricsLayout.handleInset * scale)
            .padding(.horizontal, LyricsLayout.margin(for: width))
            .padding(.bottom, LyricsLayout.headerBottomGap * scale)
            // Both pages run on to the screen's foot, under the deck: it covers them while it is here, and their
            // masks stop just above the progress bar, so its departure reveals words rather than leaving the strip
            // empty. Their height never changes with the deck, so no lyrics viewport resizes and the auto-hide can
            // never restart the stagger.
            Color.clear
                .overlay(alignment: .top) {
                    GeometryReader { slot in
                        ZStack {
                            PlayerFadingPanel(active: mode == .lyrics) {
                                LyricsPanel(
                                    close: { mode = .artwork }, immersive: immersive,
                                    toggleControls: {
                                        guard mode == .lyrics else { return }
                                        // The words' band moves out with the deck that is leaving, not before it.
                                        withAnimation(reduceMotion ? nil : PlayerPresentation.fade) {
                                            immersive.toggle()
                                        }
                                    },
                                    fade: fade, reference: slot.size.height, reveal: reveal
                                )
                            }
                            PlayerFadingPanel(active: mode == .queue) {
                                QueuePanel(close: { mode = .artwork }, fadeEnd: fade.endInset)
                            }
                        }
                        // The pages reach the surface's own foot, under the home indicator too: the user asked for
                        // the words to run to the bottom edge, not to stop inside the safe area.
                        .frame(width: slot.size.width, height: slot.size.height + deck + max(safeBottom, 0), alignment: .top)
                    }
                }
        }
    }

    /// Whether the deck has left the page: auto-hidden after its four seconds, or given up for the words. The two
    /// ways are one for the page under it, so its band never stays where a deck no longer is.
    private var deckAway: Bool {
        hidden || (immersive && mode == .lyrics)
    }

    /// Points from the player surface's foot up to where a page's fade band ends: just above the progress bar while
    /// the deck is here, and at the surface's own foot once it has gone. Only its position moves; the page keeps its
    /// band's length.
    private func fadeEnd(foot: CGFloat) -> CGFloat {
        PlayerPresentation.fadeEnd(foot: foot, deck: deck, barTop: progressTop, hidden: deckAway)
    }
}

/// The artwork/video instance survives every mode change. Text styles crossfade along one shared trajectory,
/// without stretching glyphs or giving either of the marquee's internal copies its own geometry identity.
private struct PlayerSharedElements: View {
    let track: Track
    let mode: PlayerPresentationMode
    let progress: CGFloat
    let morphing: Bool
    let width: CGFloat
    let frames: [PlayerHeroSlot: CGRect]
    let close: () -> Void

    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    var body: some View {
        let scale = LyricsLayout.scale(for: width)
        ZStack {
            element(.largeArtwork, .smallArtwork) { p in
                LargeArtwork(track: track, moves: true,
                    cornerRadius: PlayerPresentation.mix(LargeArtwork.radius, LyricsLayout.artworkRadius * scale, p),
                    shadowOpacity: Double(1 - p), motionOpacity: Double(1 - p),
                    motionActive: mode == .artwork || morphing, swipeEnabled: mode == .artwork)
                    .accessibilityHidden(true)
            }
            element(.largeTitle, .smallTitle) { p in
                Button { app.openAlbum(of: track) } label: {
                    ZStack(alignment: .leading) {
                        PlayerMarqueeTitle(title: track.title, songID: track.id, isVisible: !morphing && !mode.compact)
                            .scaledFont(21, weight: .semibold).foregroundStyle(theme.text)
                            .opacity(1 - p)
                        PlayerMarqueeTitle(title: track.title, songID: track.id, isVisible: !morphing && mode.compact)
                            .scaledFont(LyricsLayout.titleSize * scale, weight: LyricsLayout.titleWeight)
                            .tracking(LyricsLayout.titleTracking * scale).foregroundStyle(theme.onColour)
                            .opacity(p)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(verbatim: track.title))
                }
                .buttonStyle(.plain)
                .disabled(track.album == nil)
            }
            element(.largeArtist, .smallArtist) { p in
                Button { app.openArtist(of: track) } label: {
                    ZStack(alignment: .leading) {
                        Text(track.artistNames).scaledFont(18).foregroundStyle(theme.textSecondary).opacity(1 - p)
                        Text(track.artistNames)
                            .scaledFont(LyricsLayout.artistSize * scale, weight: LyricsLayout.artistWeight)
                            .foregroundStyle(theme.onColour.opacity(LyricsLayout.artistOpacity)).opacity(p)
                    }
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(verbatim: track.artistNames))
                }
                .buttonStyle(.plain)
                .disabled(track.firstArtistId == nil)
            }
            element(.largeFavourite, .smallFavourite) { p in
                ZStack {
                    FavouriteButton(track: track).opacity(1 - p)
                        .allowsHitTesting(!mode.compact).accessibilityHidden(mode.compact)
                    FavouriteButton(track: track, compact: true, scale: scale).opacity(p)
                        .allowsHitTesting(mode.compact).accessibilityHidden(!mode.compact)
                }
            }
            element(.largeMore, .smallMore) { p in
                ZStack {
                    PlayerMoreButton(track: track).opacity(1 - p)
                        .allowsHitTesting(!mode.compact).accessibilityHidden(mode.compact)
                    PlayerMoreButton(track: track, compact: true, scale: scale).opacity(p)
                        .allowsHitTesting(mode.compact).accessibilityHidden(!mode.compact)
                }
            }
            element(.largeHandle, .smallHandle) { p in
                ZStack {
                    PlayerHandle(close: close).opacity(1 - p)
                        .allowsHitTesting(!mode.compact).accessibilityHidden(mode.compact)
                    PlayerHandle(close: close, quiet: true, scale: scale).opacity(p)
                        .allowsHitTesting(mode.compact).accessibilityHidden(!mode.compact)
                }
            }
        }
    }

    @ViewBuilder private func element<Content: View>(_ large: PlayerHeroSlot, _ small: PlayerHeroSlot,
        @ViewBuilder content: @escaping (CGFloat) -> Content) -> some View {
        if let from = frames[large], let to = frames[small], from.width > 0, to.width > 0 {
            PlayerHeroElement(progress: progress, large: from, compact: to, content: content)
        }
    }
}


#if DEBUG
/// Where each limit really is, drawn over the real pages, for the audit: the deck's top, the progress bar's top, the
/// band's end and start, and the safe foot. Shown only with Settings ▸ Playback's diagnostic switch, never in a release.
private struct PlayerGeometryGuides: View {
    let screen: CGFloat
    let deck: CGFloat
    let progressTop: CGFloat
    let fadeEnd: CGFloat
    let safeBottom: CGFloat

    var body: some View {
        ZStack(alignment: .topLeading) {
            line(screen - deck, .blue)
            line(progressTop, .red)
            line(screen + safeBottom - fadeEnd, .green)
            line(screen + safeBottom - fadeEnd - LyricsLayout.bottomFadeLength, .yellow)
            line(screen, .purple)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func line(_ y: CGFloat, _ colour: Color) -> some View {
        Rectangle()
            .fill(colour)
            .frame(height: 1)
            .offset(y: max(0, y))
    }
}
#endif
