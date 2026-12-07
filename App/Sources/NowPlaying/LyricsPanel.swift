import SwiftUI
import YTMCore

/// The real player's lyrics and timestamps. Only the musical neighbourhood observes the word clock.
struct LyricsPanel: View {
    let close: () -> Void
    var immersive = false
    var toggleControls: (() -> Void)?
    /// The viewport's bottom band: where it ends, how long it is, and whether it leaves the words readable at the
    /// foot. Interpolated by the mask as the deck moves.
    var fade: LyricsLayout.BottomFade?
    /// The height the spatial ramp and the prediction were sized for, when the panel is drawn taller than they were.
    var reference: CGFloat?
    /// While the deck is away: a tap anywhere on the words brings it back, and never seeks. Derived from the deck's
    /// own state by its presenter, so it is live on every cycle rather than set once by an appearance.
    var reveal: (() -> Void)?

    @Environment(AppModel.self) private var app
    // The rest of the app caps type for its controls. Reading lyrics still honours accessibility text sizes.
    @State private var readingSize = DynamicTypeSize(UIApplication.shared.preferredContentSizeCategory) ?? .large

    var body: some View {
        let player = app.player
        Group {
            switch player.lyrics {
            case .loading:
                GeometryReader { geometry in
                    VStack(alignment: .leading, spacing: LyricsLayout.blockSpacing) {
                        ForEach(0..<6, id: \.self) { Bone(width: Bone.length($0) * 1.4, height: 26) }
                    }
                    .padding(.horizontal, LyricsLayout.margin(for: geometry.size.width))
                    .padding(.top, 20)
                    .skeleton()
                }
            case .loaded(let lyrics) where !lyrics.lines.isEmpty:
                LyricsLines(
                    lyrics: lyrics, close: close, immersive: immersive, toggleControls: toggleControls,
                    time: player.currentTime, fade: fade, reference: reference, reveal: reveal
                )
            case .idle, .unavailable, .failed, .loaded:
                // No phrases to read: the sentence alone, centred in the room they would have taken.
                LyricsMessage(
                    text: player.lyrics.message ?? "Lyrics aren't available for this song.",
                    close: close, toggleControls: toggleControls, reveal: reveal
                )
            }
        }
        .id(player.current?.id)
        .dynamicTypeSize(readingSize)
        .onReceive(NotificationCenter.default.publisher(for: UIContentSizeCategory.didChangeNotification)) { _ in
            readingSize = DynamicTypeSize(UIApplication.shared.preferredContentSizeCategory) ?? .large
        }
    }
}

private nonisolated struct PhraseStart: Hashable {
    let index: Int
}

/// A song with nothing to read: its sentence sits in the middle of the same viewport the phrases would use, in the
/// reading font rather than the phrases' heavy one. Pulling it down still closes the player.
private struct LyricsMessage: View {
    let text: String
    let close: () -> Void
    var toggleControls: (() -> Void)?
    /// While the deck is away, a tap brings it back rather than toggling the reading immersion.
    var reveal: (() -> Void)?

    @Environment(\.theme) private var theme

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                Text(text)
                    .scaledFont(LyricsLayout.messageSize, weight: .semibold)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(theme.onColour.opacity(LyricsLayout.messageOpacity))
                    .padding(.horizontal, LyricsLayout.margin(for: geometry.size.width))
                    .frame(maxWidth: .infinity)
                    // As tall as the viewport, so the sentence lands at its centre rather than under the header.
                    .containerRelativeFrame(.vertical)
            }
            .scrollIndicators(.hidden)
            // Nothing overflows the viewport here, so the pull that closes the player needs the bounce itself.
            .scrollBounceBehavior(.always, axes: .vertical)
            .background {
                Color.clear.contentShape(Rectangle()).onTapGesture {
                    if let reveal { reveal() } else { toggleControls?() }
                }
            }
            .onScrollPhaseChange { old, new, context in
                if pulledPastTop(old, new, context.geometry) { close() }
            }
        }
    }
}

private nonisolated enum LyricsCoordinates: Hashable {
    case content
}

/// The viewport's alpha mask: the header's ramp, the words at full strength, then a fixed band at its foot. Its
/// `endInset` is animatable, so the band follows the deck's own transition — the words below reveal themselves as the
/// deck leaves — while the viewport keeps its height, so no lyrics resize ever restarts the stagger.
private struct LyricsFadeMask: View, Animatable {
    var height: CGFloat
    var band: LyricsLayout.BottomFade
    var top: CGFloat

    nonisolated var animatableData: AnimatablePair<CGFloat, AnimatablePair<CGFloat, AnimatablePair<CGFloat, CGFloat>>> {
        get { AnimatablePair(height, AnimatablePair(band.endInset, AnimatablePair(band.length, band.endAlpha))) }
        set {
            height = newValue.first
            band.endInset = newValue.second.first
            band.length = newValue.second.second.first
            band.endAlpha = newValue.second.second.second
        }
    }

    var body: some View {
        let height = max(height, 1)
        let end = min(max((height - band.endInset) / height, 0), 1)
        let start = min(max(end - band.length / height, 0), end)
        let top = min(max(self.top, 0), start)
        let span = max(end - start, 0.001)
        // One band, two profiles, blended by how far the deck has gone. Where it covers the strip under the band the
        // words clear completely before the bar; where it does not, they start untouched, give 95 %, 82 % and 65 % at
        // the quarters, and still keep half at the surface's own foot. Nothing on that curve ever reaches zero.
        let p = min(max(Double(band.endAlpha) / Double(LyricsLayout.hiddenFadeAlpha), 0), 1)
        var stops: [Gradient.Stop] = [
            .init(color: .clear, location: 0),
            .init(color: .black.opacity(LyricsLayout.topFadeMidOpacity), location: top / 2),
            .init(color: .black, location: top),
            .init(color: .black, location: start),
        ]
        for sample in LyricsLayout.fadeSamples {
            let alpha = sample.deck + (sample.away - sample.deck) * p
            stops.append(.init(color: .black.opacity(alpha), location: start + span * sample.location))
        }
        stops.append(.init(color: .black.opacity(p * Double(LyricsLayout.hiddenFadeAlpha)), location: end))
        // Only the strip under the band belongs to the deck, and only while it is there: with it away the band ends
        // at the surface's foot, so nothing is drawn beyond it and the words keep their strength to the last point.
        if end < 0.999 {
            stops.append(.init(color: .clear, location: end))
            stops.append(.init(color: .clear, location: 1))
        }
        return LinearGradient(stops: stops, startPoint: .top, endPoint: .bottom)
    }
}

private struct LyricFrames: PreferenceKey {
    static let defaultValue: [Int: CGRect] = [:]
    static func reduce(value: inout [Int: CGRect], nextValue: () -> [Int: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

private struct LyricsLines: View {
    let lyrics: Lyrics
    let close: () -> Void
    let immersive: Bool
    var toggleControls: (() -> Void)?
    /// The viewport's bottom band; nil for its own short, complete fade.
    var fade: LyricsLayout.BottomFade?
    /// The height the spatial ramp and the prediction were sized for, when the viewport is taller than they were.
    var reference: CGFloat?
    /// While the deck is away: a tap on any phrase brings it back, and never seeks.
    var reveal: (() -> Void)?

    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.dynamicTypeSize) private var typeSize
    /// The phrase the word clock fills. Only a real word timestamp moves it.
    @State private var current: Int?
    /// The phrase the field holds: ahead of `current` while a word-timed move is under way, never ahead of a fill.
    @State private var visual: Int?
    /// One clock for the whole panel, counting the moves it has made. Every block's own trajectory is drawn from
    /// it, and it is the only thing a move animates: the blocks read its fraction while it runs.
    @State private var journey: CGFloat = 0
    /// The distance the move under way carries, which the blocks' own trajectories are worth a share of.
    @State private var distance: CGFloat = 0
    /// How long the slowest block of the move under way is still travelling.
    @State private var span: Double = 0.42
    /// The phrase whose top is at the anchor, so the next move knows how far it has to carry the blocks.
    @State private var anchored: Int?
    @State private var prediction: LyricsPredictionState
    @State private var phase = ScrollPhase.idle
    @State private var following = true
    @State private var released = 0
    @State private var placed = false
    // Layout state is independent of the playhead and unchanged by scrolling or word-by-word fill.
    @State private var frames: [Int: CGRect] = [:]
    @State private var lastPlacement: Placement?
    @AppStorage("lyricsPlainMotion") private var plainMotion = false
    @AppStorage("lyricsStateDiagnostics") private var stateDiagnostics = false

    private struct Placement: Equatable {
        let index: Int
        let height: CGFloat
        let lead: CGFloat
    }

    /// One word-timed move: how long it lasts, and the room the blocks behind the arrival have to follow in.
    private struct Move: Equatable {
        let window: Double
        let room: Double
    }

    init(
        lyrics: Lyrics, close: @escaping () -> Void, immersive: Bool, toggleControls: (() -> Void)?,
        time: Double = 0, fade: LyricsLayout.BottomFade? = nil, reference: CGFloat? = nil,
        reveal: (() -> Void)? = nil
    ) {
        self.lyrics = lyrics
        self.close = close
        self.immersive = immersive
        self.toggleControls = toggleControls
        self.fade = fade
        self.reference = reference
        self.reveal = reveal
        let prediction = LyricsPredictionState(lyrics)
        let initial = lyrics.isWordSynced ? prediction.model.musicalIndex(at: time) : lyrics.lineIndex(at: time)
        _current = State(initialValue: initial)
        _visual = State(initialValue: initial)
        _prediction = State(initialValue: prediction)
    }

    private static let resumeAfter = Duration.seconds(LyricsLayout.resumeSeconds)

    /// Reading by hand, without word timing, or with VoiceOver: everything stays legible and nothing anticipates.
    private var reading: Bool { !following || !lyrics.isSynced || voiceOver }

    var body: some View {
        let romanise = app.settings.value.lyricsRomanisation && lyrics.isRomanised
        let translate = app.settings.value.lyricsTranslation && lyrics.hasTranslations
        GeometryReader { geometry in
            let scale = LyricsLayout.scale(for: geometry.size.width)
            let lead = LyricsLayout.readingLead(
                height: geometry.size.height, scale: scale, inkInset: LyricsLayout.inkInset(scale: scale, typeSize: typeSize)
            )
            // Every word-timed move is planned from the measured frames; the clock below is what starts them.
            // The ramp and the prediction keep the height they were sized for when the panel draws on under the deck.
            let viewport = reference ?? geometry.size.height
            let plans = prediction.model.plans(
                frames: frames, viewport: viewport, speed: app.settings.value.speed
            )
            let focus = lyrics.isSynced ? visual ?? current ?? 0 : nil
            let motion = wave(focus: focus, plans: plans)
            ScrollViewReader { proxy in
                lines(size: geometry.size, scale: scale, lead: lead, focus: focus, move: motion,
                    viewport: viewport, plans: plans, romanise: romanise, translate: translate,
                    reveal: reveal) { index in
                    app.player.seek(to: lyrics.starts[index])
                    current = index
                    visual = index
                    following = true
                    settle(proxy, size: geometry.size, lead: lead, to: index)
                }
                .onChange(of: current, initial: true) { _, line in
                    // The word clock alone decides which phrase fills. The field only follows when no move reached
                    // the phrase first, and a phrase already in place never starts a second spring.
                    if visual != line { visual = line }
                    // A line that arrived without a word-timed plan still moves the blocks: the wave must never
                    // depend on the prediction, which an unusual provider can leave without a plan. The panel's own
                    // first placement is not a move: it opens where the song is, drawn still.
                    if let line, placed, motion != nil, following, app.player.isPlaying,
                        lastPlacement?.index != line {
                        start(index: line, window: startWindow(to: line, plans: plans))
                    }
                    // The panel's spring and the blocks' clock are the same move, so a line that reaches the anchor
                    // without a plan still travels on the move's own spring, not on a second one. Line-only lyrics
                    // keep the scroll they always had, and the wave never says otherwise.
                    let arriving: Double? = motion == nil ? nil : line.map { startWindow(to: $0, plans: plans) }
                    settle(
                        proxy, size: geometry.size, lead: lead, to: line ?? 0,
                        animation: arriving.map { LyricsLayout.transitionAnimation(window: $0) }
                            ?? LyricsLayout.scrollAnimation
                    )
                }
                .onChange(of: geometry.size) {
                    resetWordMotion()
                    settle(proxy, size: geometry.size, lead: lead, to: current ?? 0, force: true)
                }
                .onChange(of: romanise) {
                    resetWordMotion()
                    settle(proxy, size: geometry.size, lead: lead, to: current ?? 0, force: true)
                }
                .onChange(of: translate) {
                    resetWordMotion()
                    settle(proxy, size: geometry.size, lead: lead, to: current ?? 0, force: true)
                }
                .onChange(of: typeSize) {
                    resetWordMotion()
                    settle(proxy, size: geometry.size, lead: lead, to: current ?? 0, force: true)
                }
                .onChange(of: reduceMotion) { resetWordMotion() }
                .onChange(of: voiceOver) { resetWordMotion() }
                .onChange(of: plainMotion) { resetWordMotion() }
                .onChange(of: lyrics) {
                    // A provider can upgrade line timing to word timing without changing the song.
                    prediction.replace(lyrics)
                    current = musicalIndex(at: app.player.currentTime)
                    visual = current
                    rest()
                    settle(proxy, size: geometry.size, lead: lead, to: current ?? 0, force: true)
                }
                .onChange(of: app.player.lastSeek) { _, seek in
                    // A seek cancels the move it jumped over: no queued wait of the old place survives it. Across
                    // more than a screen the content is placed outright, as a transition flown through a whole song
                    // is not a transition anyone asked to see.
                    current = musicalIndex(at: seek.to)
                    visual = current
                    rest()
                    following = true
                    settle(
                        proxy, size: geometry.size, lead: lead, to: current ?? 0,
                        direct: distant(geometry.size)
                    )
                }
                .task(id: released) {
                    guard released > 0, !following, phase == .idle, !voiceOver else { return }
                    try? await Task.sleep(for: Self.resumeAfter)
                    guard !Task.isCancelled, phase == .idle else { return }
                    following = true
                    settle(proxy, size: geometry.size, lead: lead, to: current ?? 0)
                }
                .accessibilityAction(named: "Follow current lyrics") {
                    following = true
                    settle(proxy, size: geometry.size, lead: lead, to: current ?? 0)
                }
                .background {
                    // One ticker for the whole panel, and only while the words run. It starts a move early; it never
                    // moves the content itself, so there is only ever one engine scrolling and one spring in flight.
                    if !reading, !reduceMotion, app.player.isPlaying, !plans.isEmpty {
                        Playhead(interval: 1.0 / 60) { time in
                            Color.clear.onChange(of: LyricsPrediction.anticipation(at: time, plans: plans, musical: current), initial: true) { _, target in
                                guard let target else { return }
                                advance(to: target, proxy: proxy, size: geometry.size, lead: lead)
                            }
                        }
                    }
                }
            }
        }
        .background {
            if lyrics.isSynced {
                LyricClock(lyrics: lyrics, wordModel: lyrics.isWordSynced ? prediction.model : nil) { current = $0 }
            }
        }
    }

    private func lines(
        size: CGSize, scale: CGFloat, lead: CGFloat, focus: Int?, move: Move?, viewport: CGFloat,
        plans: [LyricsPrediction.Plan], romanise: Bool, translate: Bool, reveal: (() -> Void)?,
        seek: @escaping (Int) -> Void
    ) -> some View {
        let activeFrame = focus.flatMap { frames[$0] }
        return ScrollView {
            // Stable markers and real frames are available even for distant seeks. Background readers never
            // propose a text size; only layout changes publish new frames. Word clocks stay local to nearby rows.
            VStack(alignment: .leading, spacing: LyricsLayout.blockSpacing * scale) {
                ForEach(lyrics.lines.indices, id: \.self) { index in
                    // The block's own trajectory sits inside the marker and the measuring reader, which keep the
                    // layout's own place: the move is visual, so no phrase's frame, wrapping or the content's size
                    // ever changes, and a block's resting place is never displaced.
                    block(index: index, move: move, size: size, scale: scale) {
                        LyricRow(
                            text: lyrics.lines[index], words: lyrics.isWordSynced ? lyrics.words[index] : [],
                            romanised: romanise ? lyrics.romanised[index] : "",
                            translation: translate ? lyrics.translations[index] : "",
                            // The row the words are on stays sharp until its own line is over, so nothing dims a
                            // phrase that is still being sung; the arriving phrase holds the field with it.
                            sharp: focus == index || current == index, filling: current == index,
                            focused: focus == index,
                            frame: frames[index], activeFrame: activeFrame,
                            viewportHeight: viewport, reading: reading, scale: scale,
                            timing: wordTiming(index),
                            observesTime: observesTime(index),
                            preparation: !reading && !reduceMotion ? plans.first(where: { $0.target == index }) : nil,
                            entrance: LyricsLayout.emphasis(
                                frame: frames[index], activeFrame: index > 0 ? frames[index - 1] : nil,
                                active: false, viewportHeight: viewport
                            ),
                            speed: playbackRate, index: index, diagnostics: stateDiagnostics,
                            movement: Int(journey), destination: lastPlacement?.index,
                            transition: appearance(index: index, move: move)
                        )
                    }
                    .overlay(alignment: .top) {
                        Color.clear.frame(height: 1).id(PhraseStart(index: index)).allowsHitTesting(false).accessibilityHidden(true)
                    }
                    .background {
                        GeometryReader { geometry in
                            Color.clear.preference(
                                key: LyricFrames.self, value: [index: geometry.frame(in: .named(LyricsCoordinates.content))]
                            )
                        }
                    }
                    .onTapGesture {
                        // While the deck is away the whole surface it covers is live again: one tap, and it only
                        // brings the controls back — never a seek underneath it.
                        if let reveal { reveal() } else if lyrics.isSynced { seek(index) }
                    }
                    .accessibilityAddTraits(lyrics.isSynced ? .isButton : [])
                    .accessibilityAddTraits(focus == index ? .isSelected : [])
                }
                if !lyrics.source.isEmpty {
                    Text(lyrics.source)
                        .scaledFont(12)
                        .foregroundStyle(theme.onColour.opacity(0.6))
                }
            }
            .coordinateSpace(name: LyricsCoordinates.content)
            .padding(.horizontal, LyricsLayout.margin(for: size.width))
            // Real scrollable room lets both the first and the last phrase reach the very same marker position.
            .padding(.top, lyrics.isSynced ? lead : 20)
            .padding(.bottom, lyrics.isSynced ? max(size.height - lead, 28) : 28)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                Color.clear.contentShape(Rectangle()).onTapGesture {
                    if let reveal { reveal() } else { toggleControls?() }
                }
            }
        }
        .onPreferenceChange(LyricFrames.self) { measured in
            if frames != measured { frames = measured }
        }
        .scrollIndicators(.hidden)
        // Let each Gaussian finish before applying the viewport's alpha mask; no pre-clipped fuzzy edges.
        .scrollClipDisabled()
        .onScrollPhaseChange { old, new, context in
            scrolled(new)
            if pulledPastTop(old, new, context.geometry) { close() }
        }
        .mask {
            LyricsFadeMask(
                height: size.height, band: fade ?? .deck,
                top: topRamp(height: size.height, lead: lead, scale: scale, reading: reading)
            )
        }
    }

    /// Where the header's ramp reaches full opacity, as a share of the viewport: a fixed handful of points under the
    /// header, whatever the viewport's height.
    private func topRamp(height: CGFloat, lead: CGFloat, scale: CGFloat, reading: Bool) -> CGFloat {
        let height = max(height, 1)
        return reading ? 0.05 : max(0.01, min(LyricsLayout.topFadeLength * scale, lead - 10 * scale) / height)
    }

    private func scrolled(_ new: ScrollPhase) {
        let byHand = phase == .tracking || phase == .interacting || phase == .decelerating
        phase = new
        switch new {
        case .tracking, .interacting:
            // The field goes back to the phrase playing, and a wave still in flight is left to finish where it is:
            // it is a few points at most by then, and cutting it dead under the finger would read as a jump. Only new
            // moves are suspended, by `following`, so the spring never fights the finger.
            visual = current
            following = false
            lastPlacement = nil
            released += 1
        case .idle where byHand:
            released += 1
        default:
            break
        }
    }

    private func musicalIndex(at time: Double) -> Int? {
        lyrics.isWordSynced ? prediction.model.musicalIndex(at: time) : lyrics.lineIndex(at: time)
    }

    private func wordTiming(_ index: Int) -> LyricsPrediction.Timing? {
        guard lyrics.isWordSynced, prediction.model.wordTimings.indices.contains(index) else { return nil }
        return prediction.model.wordTimings[index]
    }

    private func observesTime(_ index: Int) -> Bool {
        guard let timing = wordTiming(index) else { return false }
        let focus = current ?? 0
        return index == focus || index == focus + 1 || index == visual
            || (index < focus && timing.end + LyricsLayout.blurDuration >= lyrics.starts[focus])
    }

    /// How long this block waits before its own trajectory starts: none at all for the phrase at the anchor, which is
    /// the one arriving. It counts from the anchor the move was started from, not from the field: the field can move
    /// while a clock is still flying — a finger, a resume, VoiceOver — and a wait that changed then would displace
    /// every block at once.
    private func wait(index: Int, window: Double, room: Double) -> Double {
        guard let anchored else { return 0 }
        return LyricsLayout.stagger(rows: index - anchored, window: window, room: room, wave: style)
    }

    /// Whether a block is near enough the anchored phrase to be worth a spring of its own. The rest of the song stays
    /// out of the move, which is what keeps a hundred rows from being animated for one phrase's transition.
    private func onStage(_ index: Int, size: CGSize) -> Bool {
        guard let anchored, let here = frames[anchored], let there = frames[index] else { return false }
        return abs(there.minY - here.minY) <= size.height * style.reach
    }

    /// The block in its own trajectory, or the bare row when there is nothing to stagger: static lyrics, Reduce
    /// Motion, or a block off the stage. The move is the panel's own, and every phrase of timed lyrics takes part in
    /// it whether its words are timed or only its line: a phrase's words decide how it fills, never whether it travels.
    @ViewBuilder
    private func block<Content: View>(
        index: Int, move: Move?, size: CGSize, scale: CGFloat, @ViewBuilder row: () -> Content
    ) -> some View {
        if lyrics.isSynced {
            // Stable structural identity even when motion is disabled or the row leaves the viewport.
            let enabled = move != nil && !plainMotion && onStage(index, size: size)
            let window = move?.window ?? LyricsLayout.predictionLead
            BlockMotion(
                // Plain/off-stage rows never subscribe to the animated clock; their text stays out of its frame loop.
                journey: enabled ? journey : 0, distance: enabled ? distance : 0,
                wait: enabled ? wait(index: index, window: window, room: move?.room ?? 0) : 0,
                response: LyricsLayout.transitionResponse(window: window), span: span,
                depth: style.depth, limit: LyricsLayout.blockSpacing * scale * style.gapShare,
                readout: style == .diagnostic, content: row()
            )
        } else {
            row()
        }
    }

    /// Blur and opacity follow the same wait as the block's own trajectory, so a phrase's appearance changes when it
    /// moves, not before it. Static lyrics get none, and keep the curves they always had.
    private func appearance(index: Int, move: Move?) -> Animation? {
        guard let move else { return nil }
        let wait = wait(index: index, window: move.window, room: move.room)
        return LyricsLayout.motionAnimation(window: move.window, delay: wait)
    }

    /// The move the field is making: its length, and the room the blocks behind the arrival have to follow. Static
    /// lyrics get none, so their rows stay still and keep the curves they always had; every phrase of timed lyrics
    /// takes part, its own words timed or only its line. The move is one thing and when it begins is another, which
    /// lives in its two callers: `advance`, which only a word-timed phrase with an unambiguous onset can reach, and
    /// the line clock's own change, which is the timestamp itself. Reading by hand suspends new moves through
    /// `following` rather than here, so a wave already under way finishes where it is instead of vanishing.
    private func wave(focus: Int?, plans: [LyricsPrediction.Plan]) -> Move? {
        guard !reduceMotion, !voiceOver, lyrics.isSynced, let focus,
              prediction.model.starts.indices.contains(focus) else { return nil }
        let window = startWindow(to: focus, plans: plans)
        // The deadline is the phrase's first word when the prediction has one, and the line's own timestamp when it
        // does not; either way it is the moment the next move may begin.
        let deadline = plans.first(where: { $0.target == focus })?.end ?? prediction.model.starts[focus]
        // Whatever room the next move leaves after this one's deadline, and never more than the wave is worth.
        let next = plans.first(where: { $0.start >= deadline })
        let room = next.map { max(0, ($0.start - deadline) / playbackRate) } ?? window * style.roomShare
        return Move(window: window, room: min(room, window * style.roomShare))
    }

    /// The wall seconds a move from the phrase at `index` is given: its own plan's window when the prediction has a
    /// deadline for it, and otherwise the reactive one the gap to the phrase after it leaves. The panel's spring,
    /// every block's wait and its trajectory are sized from this one number, so a move is always over before the next
    /// one restarts the clock — which for a line-timed move is the next phrase's own timestamp.
    private func startWindow(to index: Int, plans: [LyricsPrediction.Plan]) -> Double {
        if let plan = plans.first(where: { $0.target == index }) { return window(plan) }
        return LyricsLayout.reactiveWindow(gap: gapToNextPhrase(after: index))
    }

    /// Wall seconds from the phrase at `index` to the one after it, read from the only clock these lyrics have: a
    /// word-timed phrase's first word when the prediction places one, and the line's own timestamp otherwise. It sizes
    /// a move already under way; it never makes one begin earlier than its own time.
    private func gapToNextPhrase(after index: Int) -> Double? {
        let starts = prediction.model.starts
        guard starts.indices.contains(index), starts.indices.contains(index + 1) else { return nil }
        let timings = prediction.model.timings
        let from = timings.indices.contains(index) ? (timings[index]?.first ?? starts[index]) : starts[index]
        let to = timings[index + 1]?.first ?? starts[index + 1]
        guard to > from else { return nil }
        return (to - from) / playbackRate
    }

    /// A plan's window in wall seconds: the strings run in engine seconds, which a change of speed rescales.
    private func window(_ plan: LyricsPrediction.Plan) -> Double {
        max(plan.end - plan.start, 0) / playbackRate
    }

    private var playbackRate: Double {
        let speed = app.settings.value.speed
        return speed.isFinite && speed > 0 ? speed : 1
    }

    /// How far this move carries the content: the arriving phrase's top against the one at the anchor now. When that
    /// geometry is not there yet, one measured line step stands in for it: the wave is never silently zero.
    private func shift(to index: Int, scale: CGFloat) -> CGFloat {
        if let next = frames[index], let here = anchored.flatMap({ frames[$0] }) {
            let carried = next.minY - here.minY
            if carried > 1 { return carried }
        }
        let height = anchored.flatMap { frames[$0] }?.height ?? 0
        return max(height, LyricsLayout.baselineStep * scale) + LyricsLayout.blockSpacing * scale
    }

    /// The share of its own response at which a critically damped spring is 99.5 % of the way there, so a move's
    /// window and the spring that makes it are sized from one number.
    private var style: LyricsLayout.Wave {
        app.settings.value.lyricsDiagnostics ? .diagnostic : .standard
    }

    /// Puts every block near the viewport on its own trajectory for a move of `window` seconds: the values are read
    /// while the clock runs, so nothing is captured when a row first appears.
    private func start(index: Int, window: Double, scale: CGFloat = 1) {
        distance = shift(to: index, scale: scale)
        let room = window * style.roomShare
        let longest = (0...style.steps).reduce(0.0) { longest, rows in
            max(longest, LyricsLayout.stagger(rows: rows, window: window, room: room, wave: style))
        }
        span = max(longest + LyricsLayout.transitionResponse(window: window), 0.12)
        anchored = index
        withAnimation(.linear(duration: span)) { journey += 1 }
    }

    /// Puts every block back on its own place at once. A seek, a new song or a fresh layout has no move to show, and
    /// nothing of the move it interrupted may be left pending: the clock jumps to a whole move, unanimated.
    private func resetWordMotion() {
        guard lyrics.isSynced else { return }
        rest()
        visual = current
        lastPlacement = nil
    }

    private func rest() {
        withTransaction(Transaction(animation: nil)) {
            journey = journey.rounded(.up)
            distance = 0
            span = LyricsLayout.predictionLead
        }
    }

    /// Starts a word-timed move early: the field takes the incoming phrase, and the content is at that phrase's place
    /// on the panel's own spring before its first word. The blocks near the viewport are then drawn at the lag their
    /// own, later trajectory has on the panel's, so each of them travels the path its own wait would have given it.
    /// The fill is untouched, and a phrase already in place starts nothing.
    private func advance(to index: Int, proxy: ScrollViewProxy, size: CGSize, lead: CGFloat) {
        guard following, !reduceMotion, !voiceOver, app.player.isPlaying, index != visual else { return }
        visual = index
        guard lyrics.isSynced, !lyrics.lines.isEmpty, size.height > 1 else { return }
        let placement = Placement(index: index, height: size.height, lead: lead)
        guard lastPlacement != placement else { return }
        lastPlacement = placement
        let plans = prediction.model.plans(
            frames: frames, viewport: size.height, speed: app.settings.value.speed
        )
        let window = startWindow(to: index, plans: plans)
        // The panel's own first placement is not a move: nothing is in flight for it to stagger, and it opens still.
        // `start` reads the anchor the content is leaving, so it is set only where there is no move to make.
        if placed {
            start(index: index, window: window)
        } else {
            anchored = index
        }
        withAnimation(placed ? LyricsLayout.transitionAnimation(window: window) : nil) {
            proxy.scrollTo(
                PhraseStart(index: index),
                anchor: UnitPoint(x: 0, y: LyricsLayout.anchor(height: size.height, lead: lead))
            )
        }
        placed = true
    }

    /// Whether the phrase playing is more than a screen and a half from the one at the anchor: a jump that size is
    /// placed outright rather than flown through.
    private func distant(_ size: CGSize) -> Bool {
        guard let current, let target = frames[current], let here = anchored.flatMap({ frames[$0] }) else {
            return false
        }
        return abs(target.minY - here.minY) > size.height * 1.5
    }

    /// The one place the content moves: the spring it has always moved on, or the transition's own while a word-timed
    /// move is under way. Critically damped, so it settles without overshoot and no tick ever restarts it.
    private func settle(
        _ proxy: ScrollViewProxy, size: CGSize, lead: CGFloat, to index: Int,
        animation: Animation = LyricsLayout.scrollAnimation, force: Bool = false, direct: Bool = false
    ) {
        guard following, lyrics.isSynced, !lyrics.lines.isEmpty, size.height > 1 else { return }
        let placement = Placement(index: index, height: size.height, lead: lead)
        guard force || lastPlacement != placement else { return }
        lastPlacement = placement
        anchored = index
        let anchor = UnitPoint(x: 0, y: LyricsLayout.anchor(height: size.height, lead: lead))
        withAnimation(placed && !reduceMotion && !direct ? animation : nil) {
            proxy.scrollTo(PhraseStart(index: index), anchor: anchor)
        }
        placed = true
    }
}

    /// Each block's own trajectory: one linear clock, and a lag computed from it every frame, from the block's own
    /// wait and the move's own distance. Nothing is captured when the row first appears.
    private struct BlockMotion<Content: View>: View, Animatable {
        /// The panel's clock, counting its moves. Its fraction is this move's progress.
        var journey: CGFloat
        /// The distance this move carries, in points.
        let distance: CGFloat
        /// How long this block waits before its own trajectory starts.
        let wait: Double
        /// The panel's spring for this move, which the block's own trajectory is delayed from.
        let response: Double
        /// How long the slowest block of this move is still travelling.
        let span: Double
        /// The most this block's own trajectory is worth, as a share of the distance.
        let depth: CGFloat
        /// The most it may ever trail, so two blocks never close on each other.
        let limit: CGFloat
        /// Draws the offset on the phrase, which is what the screen actually shows. Diagnostic only.
        let readout: Bool
        let content: Content

        var animatableData: CGFloat {
            get { journey }
            set { journey = newValue }
        }

        var body: some View {
            content
                .offset(y: lag)
                .overlay(alignment: .topLeading) {
                    if readout, wait > 0 {
                        Text(verbatim: "\(Int(lag.rounded()))")
                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                            .foregroundStyle(.red)
                            .allowsHitTesting(false)
                    }
                }
        }

        /// How far behind its own place the block is drawn right now, in points.
        private var lag: CGFloat {
            guard wait > 0, distance > 0, limit > 0 else { return 0 }
            let fraction = Double(journey - journey.rounded(.down))
            let time = min(max(fraction, 0), 1) * span
            let raw = distance * depth * CGFloat(LyricsLayout.lag(time: time, delay: wait, response: response))
            // A smooth limit rather than a hard cap: the wave never closes the gap between two blocks, and a long move
            // still grades by distance instead of flattening at the top.
            return limit * CGFloat(tanh(Double(raw / limit)))
        }
    }

/// Reports only phrase changes, so the header and rows do not observe every word tick. Playhead also handles seeks
/// while paused. The engine and providers remain the source of truth.
private struct LyricClock: View {
    let lyrics: Lyrics
    var wordModel: LyricsPrediction?
    let changed: (Int?) -> Void

    var body: some View {
        // The phrase the words are on changes on the frame its first word begins: at 0.05 s the field could be
        // told a phrase late, and the fill then appeared already part way through its first word.
        Playhead(interval: LyricsLayout.fillInterval) { time in
            Color.clear.onChange(of: wordModel.map { $0.musicalIndex(at: time) } ?? lyrics.lineIndex(at: time), initial: true) { _, line in changed(line) }
        }
    }
}

private struct LyricRow: View {
    let text: String
    let words: [Lyrics.Word]
    let romanised: String, translation: String
    /// Holds the field: no blur, and the brightness the phrase carries until its own words begin.
    let sharp: Bool
    /// Holds the word clock: the fill, and nothing else. Only the musically active phrase.
    let filling: Bool
    var focused = false
    let frame: CGRect?, activeFrame: CGRect?
    let viewportHeight: CGFloat
    let reading: Bool
    let scale: CGFloat
    var timing: LyricsPrediction.Timing?
    var observesTime = false
    var preparation: LyricsPrediction.Plan?
    var entrance = LyricsLayout.Emphasis(opacity: LyricsLayout.nearOpacity, blur: LyricsLayout.minimumBlur)
    var speed = 1.0
    var index = 0
    var diagnostics = false
    var movement = 0
    var destination: Int?
    /// This block's own channel of a word-timed move: its spring and its wait, blur and opacity on the same one. The
    /// rows line-only lyrics build keep their own curves and get none.
    var transition: Animation?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        if let timing {
            // Build attributed glyph content outside the frame ticker, as in the original fill implementation.
            let tagged = LyricLine.taggedText(words)
            Playhead(interval: LyricsLayout.fillInterval, held: !observesTime) { time in
                predicted(at: time, timing: timing, tagged: tagged)
            }
        } else {
            legacy
        }
    }

    /// Everything this row's blur and opacity are a function of. A change here animates; anything else, the fill's
    /// own switch above all, must not, so no frame flashes a phrase brighter or darker than it already was.
    private struct Field: Equatable {
        let sharp: Bool
        let frame: CGRect?
        let activeFrame: CGRect?
        let viewport: CGFloat
        let reading: Bool
    }

    private var field: Field {
        Field(sharp: sharp, frame: frame, activeFrame: activeFrame, viewport: viewportHeight, reading: reading)
    }

    private func blurAnimation(clear: Bool) -> Animation? {
        guard !reduceMotion else { return nil }
        if clear { return .easeInOut(duration: LyricsLayout.readingDuration) }
        return transition ?? .easeInOut(duration: LyricsLayout.blurDuration)
    }

    private func opacityAnimation(clear: Bool) -> Animation? {
        guard !reduceMotion else { return nil }
        if clear { return .easeInOut(duration: LyricsLayout.readingDuration) }
        return transition ?? .easeInOut(duration: LyricsLayout.opacityDuration)
    }

    private var legacy: some View {
        let clear = reading || contrast == .increased
        let emphasis = LyricsLayout.emphasis(
            frame: frame, activeFrame: activeFrame, active: sharp, viewportHeight: viewportHeight, reading: clear
        )
        return LyricLine(text: text, words: words, romanised: romanised, translation: translation, active: sharp, scale: scale)
            // Scoped to these two effects and to the field alone: the fill's own switch never animates, and the text
            // renderer and the scroll spring are never in this transaction.
            .blur(radius: emphasis.blur)
            .animation(blurAnimation(clear: clear), value: field)
            .opacity(emphasis.opacity)
            .animation(opacityAnimation(clear: clear), value: field)
    }

    private func predicted(at time: Double, timing: LyricsPrediction.Timing, tagged: Text) -> some View {
        let clear = reading || contrast == .increased
        let spatial = LyricsLayout.emphasis(
            frame: frame, activeFrame: activeFrame, active: false, viewportHeight: viewportHeight, reading: clear
        )
        let state = LyricsWordState(
            time: time, timing: timing, current: filling, visual: focused,
            spatial: spatial, entrance: entrance, plan: preparation, speed: speed,
            reading: clear, reduceMotion: reduceMotion
        )
        // Musical protection has precedence over every visual transition, including overlapping tails.
        // Preparation samples a monotonic plan interval, never the repeating fractional part of journey.
        let immediate = state.protected || state.preparing || reduceMotion
        return LyricLine(
            text: text, words: words, romanised: romanised, translation: translation,
            active: true, scale: scale, fillTime: state.fillTime, tagged: tagged
        )
        .animation(immediate ? nil : blurAnimation(clear: clear)) { $0.blur(radius: state.appearance.blur) }
        .animation(immediate ? nil : opacityAnimation(clear: clear)) { $0.opacity(state.appearance.opacity) }
        .overlay(alignment: .topLeading) {
            if diagnostics {
                LyricsStateReadout(
                    index: index, timing: timing, time: time, current: filling, visual: focused,
                    state: state, spatial: spatial, words: words, movement: movement,
                    destination: destination, targetY: frame?.minY
                )
            }
        }
    }
}

private struct LyricLine: View {
    let text: String
    let words: [Lyrics.Word]
    let romanised: String, translation: String
    let active: Bool
    let scale: CGFloat
    /// Supplied by the predictive row's own timeline; legacy rows keep their existing 30 Hz word clock.
    var fillTime: Double?
    var tagged: Text?

    static func taggedText(_ words: [Lyrics.Word]) -> Text {
        words.enumerated().reduce(Text(verbatim: "")) { line, item in
            let word = Text(verbatim: item.element.text)
                .customAttribute(SungWord(id: item.offset, start: item.element.start, end: item.element.end))
            return Text("\(line)\(word)")
        }
    }

    @Environment(\.theme) private var theme
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Group {
                if words.isEmpty {
                    Text(text)
                } else {
                    let sung = tagged ?? Self.taggedText(words)
                    if active {
                        let end = fillTime ?? words.reduce(0.0) { max($0, $1.start, $1.end) }
                        let edge = LyricsLayout.fillFeather(scale: scale, typeSize: typeSize)
                        Group {
                            if let fillTime {
                                sung.textRenderer(SungFill(time: min(fillTime, end), edge: edge))
                            } else {
                                Playhead(interval: LyricsLayout.fillInterval) { time in
                                    sung.textRenderer(SungFill(time: min(time, end), edge: edge))
                                }
                            }
                        }
                        .accessibilityLabel(text)
                    } else {
                        // Identical attributed text keeps wrapping and kerning stable when a phrase becomes active.
                        sung.textRenderer(SungFill(time: .infinity, edge: 0)).accessibilityLabel(text)
                    }
                }
            }
            .transition(.identity)
            // The fill is the word clock's alone. No spring from the move, the blur or the opacity may reach the
            // renderer: a phrase's position changes, its words keep their own smooth front and feather regardless.
            .transaction { $0.animation = nil }
            .font(.system(
                size: LyricsLayout.lyricFont(scale: scale, typeSize: typeSize).pointSize,
                weight: LyricsLayout.lyricWeight, design: .default
            ))
            .tracking(LyricsLayout.tracking * scale)
            .multilineTextAlignment(.leading)
            .lineSpacing(LyricsLayout.lineSpacing(scale: scale, typeSize: typeSize))
            .foregroundStyle(theme.onColour)
            if !romanised.isEmpty { extra(romanised) }
            if !translation.isEmpty { extra(translation) }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func extra(_ text: String) -> some View {
        Text(verbatim: text)
            .scaledFont(20 * scale, weight: .semibold)
            // Inactive blocks receive opacity once, at the row. Preserve the active translation's original style.
            .foregroundStyle(theme.onColour.opacity(active ? LyricsLayout.artistOpacity : 1))
    }
}

private nonisolated struct SungWord: TextAttribute {
    let id: Int
    let start: Double
    let end: Double

    func fraction(at time: Double) -> Double {
        LyricsSweep.fraction(time: time, start: start, end: end)
    }
}

/// Two draws of the same glyph runs: pending at 45%, then white shown through an alpha ramp whose soft edge
/// follows the timestamps. The ramp only changes how much of the lit copy shows, so every glyph keeps its own sharp
/// edges throughout. A word split by wrapping or font fallback shares one continuous sweep instead of restarting it.
private nonisolated struct SungFill: TextRenderer {
    static let dim = LyricsLayout.pendingOpacity
    /// Smoothstep across the ramp: full on the sung side, nothing on the pending one, and no visible step between.
    static let gradient = Gradient(stops: [
        .init(color: .white, location: 0),
        .init(color: .white.opacity(0.844), location: 0.25),
        .init(color: .white.opacity(0.5), location: 0.5),
        .init(color: .white.opacity(0.156), location: 0.75),
        .init(color: .white.opacity(0), location: 1),
    ])
    let time: Double
    /// Width of the fill's soft leading edge, in points of the rendered text; unused on a fully lit phrase.
    let edge: CGFloat

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        var widths: [Int: CGFloat] = [:]
        for line in layout {
            for run in line {
                if let word = run[SungWord.self] { widths[word.id, default: 0] += run.typographicBounds.rect.width }
            }
        }
        var consumed: [Int: CGFloat] = [:]
        for line in layout {
            for run in line {
                guard let word = run[SungWord.self] else {
                    context.draw(run)
                    continue
                }
                let bounds = run.typographicBounds.rect
                let litWidth = LyricsSweep.width(
                    total: widths[word.id] ?? bounds.width, consumed: consumed[word.id, default: 0],
                    run: bounds.width, fraction: word.fraction(at: time)
                )
                consumed[word.id, default: 0] += bounds.width
                guard litWidth < bounds.width else {
                    context.draw(run)
                    continue
                }
                var unsung = context
                unsung.opacity *= Self.dim
                unsung.draw(run)
                guard litWidth > 0 else { continue }
                draw(lit: litWidth, of: run, bounds: bounds, in: context)
            }
        }
    }

    /// The lit part of a run: solid up to the ramp, then the same glyphs through a horizontal alpha gradient, so
    /// the fill flows across a letter instead of cutting it. Nothing is blurred and nothing is scaled.
    private func draw(lit litWidth: CGFloat, of run: Text.Layout.Run, bounds: CGRect, in context: GraphicsContext) {
        let rightToLeft = run.layoutDirection == .rightToLeft
        let feather = LyricsSweep.feather(lit: litWidth, run: bounds.width, feather: edge)
        /// A run's own slice, `start` to `end` off its leading edge, tall enough for accents and descenders.
        func rect(from start: CGFloat, to end: CGFloat) -> CGRect {
            CGRect(
                x: rightToLeft ? bounds.maxX - end : bounds.minX + start,
                y: bounds.minY - bounds.height, width: end - start, height: bounds.height * 3
            )
        }
        if feather.start > 0 {
            var solid = context
            solid.clip(to: Path(rect(from: 0, to: feather.start)))
            solid.draw(run)
        }
        guard feather.end > feather.start else { return }
        // The ramp is drawn where it falls inside the run; its shading keeps the front's own position, so a word
        // that starts or ends within one feather still follows the same curve.
        let visible = LyricsSweep.Feather(start: max(0, feather.start), end: feather.end)
        guard visible.end > visible.start else { return }
        let ramp = rect(from: visible.start, to: visible.end)
        var feathered = context
        // The layer's alpha is the gradient, and the lit glyphs are clipped to it: a moving front, no hard line.
        feathered.clipToLayer { mask in
            mask.fill(
                Path(ramp), with: .linearGradient(
                    Self.gradient,
                    startPoint: CGPoint(x: rightToLeft ? bounds.maxX - feather.start : bounds.minX + feather.start, y: ramp.midY),
                    endPoint: CGPoint(x: rightToLeft ? bounds.maxX - feather.end : bounds.minX + feather.end, y: ramp.midY)
                )
            )
        }
        feathered.draw(run)
    }
}
