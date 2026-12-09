import SwiftUI

/// The selected utility closes its own page. Reading immersion is deliberately not a presentation mode.
nonisolated enum PlayerPresentationMode: Hashable, CaseIterable {
    case artwork, lyrics, queue

    var compact: Bool { self != .artwork }

    func selecting(_ requested: Self) -> Self {
        self == requested ? .artwork : requested
    }
}

nonisolated enum PlayerPresentation {
    static let duration = 0.45
    static let backgroundDuration = 0.4
    static let contentDuration = 0.3
    static var spring: Animation { .spring(duration: duration, bounce: 0) }
    static var fade: Animation { .easeInOut(duration: contentDuration) }

    /// The lower deck's own auto-hide while the lyrics are read: four seconds of stillness, then it lowers away.
    static let autoHideDelay = Duration.seconds(4)
    /// How far the deck drops as it goes. It keeps its layout, so nothing above it reflows and no lyrics viewport
    /// can resize — a resize would restart the stagger mid-song.
    static let controlsHiddenOffset: CGFloat = 40
    static var controlsReveal: Animation { .smooth(duration: 0.45) }
    /// Leaving a touch slower than returning, so the deck goes more gently than it comes back.
    static var controlsHide: Animation { .smooth(duration: 0.5) }

    /// Where a page's fade band ends while the deck is here: this far below the progress bar's own top, so the words
    /// and the songs read down to the bar rather than stopping short of it. The bar's own touch box is taller than
    /// the line it draws, so reaching into it leaves the bar itself uncovered.
    static let fadeBarReach: CGFloat = 4
    /// The deck's height up to its progress bar, for a first frame before the bar reports its own frame.
    static let progressBarLead: CGFloat = 78

    /// Points from the player surface's foot up to a page's fade end. While the deck is here the band stops at the
    /// progress bar; while it is away the band ends at the surface's own foot, with nothing reserved under it and
    /// the safe area not counted a second time, so no empty strip is left below the words.
    static func fadeEnd(foot: CGFloat, deck: CGFloat, barTop: CGFloat, hidden: Bool) -> CGFloat {
        bottomFade(foot: foot, deck: deck, barTop: barTop, hidden: hidden).endInset
    }

    /// The pages' band. With the deck here it is short and clears the words at the bar; with it away it is long,
    /// ends at the surface's foot, and leaves the words at half strength — a partial fade, never a hidden line.
    static func bottomFade(foot: CGFloat, deck: CGFloat, barTop: CGFloat, hidden: Bool) -> LyricsLayout.BottomFade {
        guard !hidden else { return .away }
        let top = barTop > 0 ? barTop : foot - deck + progressBarLead
        return LyricsLayout.BottomFade(
            endInset: max(foot - top - fadeBarReach, 0), length: LyricsLayout.bottomFadeLength, endAlpha: 0
        )
    }

    /// Whether a tap on the words should bring the deck back instead of seeking: only while it is away, in the lyrics.
    /// Read from the deck's own state, so it is live on every cycle and can never be left behind by a stale flag.
    static func revealsControls(hidden: Bool, mode: PlayerPresentationMode) -> Bool {
        hidden && mode == .lyrics
    }

    /// Whether the deck's own surface takes touches: every gap in it, its margins and the strip under the home
    /// indicator, so nothing reaches the page drawn on beneath it. One predicate for the barrier and for the deck's
    /// own hit-testing, so the two can never disagree; with the deck hidden or given up for the words it is off, and
    /// the page behind is live again at full size.
    static func deckTakesTouches(hidden: Bool, immersive: Bool, mode: PlayerPresentationMode) -> Bool {
        !hidden && (!immersive || mode != .lyrics)
    }

    /// How tall that barrier is: the deck, and the room below it to the screen's foot, which the pages reach too.
    static func barrierHeight(deck: CGFloat, safeBottom: CGFloat) -> CGFloat {
        max(deck, 0) + max(safeBottom, 0)
    }

    static func mix(_ a: CGFloat, _ b: CGFloat, _ progress: CGFloat) -> CGFloat {
        a + (b - a) * progress
    }

    static func frame(_ large: CGRect, _ compact: CGRect, progress: CGFloat) -> CGRect {
        CGRect(x: mix(large.minX, compact.minX, progress), y: mix(large.minY, compact.minY, progress),
            width: mix(large.width, compact.width, progress), height: mix(large.height, compact.height, progress))
    }
}

/// The player's two bars, as Apple Music draws them: one thin translucent capsule at rest that a finger thickens,
/// widens and brightens, with no thumb, no shadow and no accent colour at any point. The numbers live here, apart
/// from the view, so they can be checked without a screen.
nonisolated enum PlayerSlider {
    /// As thick again under a finger: 2.3 to 2.5 times, as the reference's 6 pt becoming 14 does.
    static let thicknessScale: CGFloat = 2.33
    /// A twentieth wider, half of it off each end.
    static let widthScale: CGFloat = 1.05
    /// The fill, all but pure white once held; the track keeps its own strength either way.
    static let fillRest: Double = 0.85
    static let fillActive: Double = 1
    static let track: Double = 0.22
    /// What is downloaded and not yet heard, a shade under the track.
    static let buffered: Double = 0.18
    /// Quick to start and easing into place, with barely a trace of bounce, and interruptible mid-flight.
    static let response = 0.30
    static let damping = 0.86
    static let blend = 0.10
    static var spring: Animation { .spring(response: response, dampingFraction: damping, blendDuration: blend) }

    /// The capsule's own thickness, expanding from its centre, so nothing around it moves.
    static func height(rest: CGFloat, active: Bool) -> CGFloat {
        active ? rest * thicknessScale : rest
    }

    /// The capsule's own width, the growth split evenly between the two ends.
    static func drawnWidth(container: CGFloat, active: Bool) -> CGFloat {
        container * (active ? widthScale : 1)
    }

    static func fillOpacity(active: Bool) -> Double {
        active ? fillActive : fillRest
    }

    /// Where a finger at `x` points, always read against the resting width: the expansion can never move the value
    /// under the finger, and the track's own ends are exactly none and all of it.
    static func fraction(at x: CGFloat, container: CGFloat) -> Double {
        guard container.isFinite, container > 0, x.isFinite else { return 0 }
        return clamp(Double(x / container))
    }

    /// Clamped, and finite above all: a value can arrive as NaN or infinity, from a byte source that has not
    /// reported yet or a playhead with no length, and either one reaching a frame or a transform traps in
    /// CoreGraphics — a zeroed bar is the only answer a control can give.
    static func clamp(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        return min(max(value, 0), 1)
    }
}

/// Content only receives the space left by the controls. Its intrinsic size can never push the controls down.
struct PlayerFixedShell<Content: View, Controls: View>: View {
    @ViewBuilder var content: Content
    @ViewBuilder var controls: Controls

    var body: some View {
        VStack(spacing: 0) {
            Color.clear.overlay { content }
            controls.fixedSize(horizontal: false, vertical: true)
        }
    }
}

nonisolated enum PlayerHeroSlot: Hashable, CaseIterable {
    case largeArtwork, smallArtwork, largeTitle, smallTitle, largeArtist, smallArtist
    case largeFavourite, smallFavourite, largeMore, smallMore, largeHandle, smallHandle
    case progress, transport, volume, utilities
}

struct PlayerHeroAnchors: PreferenceKey {
    static let defaultValue: [PlayerHeroSlot: Anchor<CGRect>] = [:]
    static func reduce(value: inout [PlayerHeroSlot: Anchor<CGRect>], nextValue: () -> [PlayerHeroSlot: Anchor<CGRect>]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

extension View {
    func playerHeroAnchor(_ slot: PlayerHeroSlot, enabled: Bool = true) -> some View {
        anchorPreference(key: PlayerHeroAnchors.self, value: .bounds) { enabled ? [slot: $0] : [:] }
    }
}

/// A single persistent drawing, not two images with competing matched-geometry sources. Anchors are layout;
/// this Animatable value is presentation. Retargeting the native spring preserves its presented position/velocity.
struct PlayerHeroElement<Content: View>: View, Animatable {
    var progress: CGFloat
    let large: CGRect
    let compact: CGRect
    @ViewBuilder var content: (CGFloat) -> Content

    nonisolated var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        let rect = PlayerPresentation.frame(large, compact, progress: progress)
        content(progress)
            .frame(width: max(0, rect.width), height: max(0, rect.height), alignment: .leading)
            .position(x: rect.midX, y: rect.midY)
    }
}

/// Keeps a departing panel only for its fade. No delayed tasks, no stale completion can remove a reopened panel.
struct PlayerFadingPanel<Content: View>: View {
    let active: Bool
    @ViewBuilder var content: Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var mounted: Bool
    @State private var opacity: Double
    @State private var generation = 0

    init(active: Bool, @ViewBuilder content: () -> Content) {
        self.active = active
        self.content = content()
        _mounted = State(initialValue: active)
        _opacity = State(initialValue: active ? 1 : 0)
    }

    var body: some View {
        // A ZStack, not an empty Group: the container that carries `onChange` must exist before the page does.
        ZStack {
            if mounted {
                content
                    .opacity(opacity)
                    .allowsHitTesting(active)
                    .accessibilityHidden(!active)
                    .transition(.identity)
            }
        }
        .onChange(of: active) { _, next in
            generation += 1
            let ticket = generation
            if next { mounted = true }
            withAnimation(.easeInOut(duration: reduceMotion ? 0.15 : PlayerPresentation.contentDuration), completionCriteria: .removed) {
                opacity = next ? 1 : 0
            } completion: {
                guard generation == ticket, !active else { return }
                mounted = false
            }
        }
    }
}

/// Full-coverage crossfade: the normal layer stays opaque below lyrics until the latter covers it completely.
/// Both use the existing renderer and share its one drift transform; the unused mesh is removed after settling.
struct PlayerBackdropBlend<Normal: View, Lyrics: View>: View {
    let showsLyrics: Bool
    @ViewBuilder var normal: Normal
    @ViewBuilder var lyrics: Lyrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drawNormal: Bool
    @State private var drawLyrics: Bool
    @State private var opacity: Double
    @State private var generation = 0

    init(showsLyrics: Bool, @ViewBuilder normal: () -> Normal, @ViewBuilder lyrics: () -> Lyrics) {
        self.showsLyrics = showsLyrics
        self.normal = normal()
        self.lyrics = lyrics()
        _drawNormal = State(initialValue: !showsLyrics)
        _drawLyrics = State(initialValue: showsLyrics)
        _opacity = State(initialValue: showsLyrics ? 1 : 0)
    }

    var body: some View {
        ZStack {
            if drawNormal { normal.transition(.identity) }
            if drawLyrics { lyrics.opacity(opacity).transition(.identity) }
        }
        .onChange(of: showsLyrics) { _, next in
            generation += 1
            let ticket = generation
            drawNormal = true
            drawLyrics = true
            withAnimation(.easeInOut(duration: reduceMotion ? 0.15 : PlayerPresentation.backgroundDuration), completionCriteria: .removed) {
                opacity = next ? 1 : 0
            } completion: {
                guard generation == ticket else { return }
                drawNormal = !showsLyrics
                drawLyrics = showsLyrics
            }
        }
    }
}
