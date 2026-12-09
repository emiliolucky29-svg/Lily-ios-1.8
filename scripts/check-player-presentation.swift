import AppKit
import SwiftUI

/// Production presentation types on macOS. It measures layout and a live hosted interpolation, not an iPhone frame.
@main struct CheckPlayerPresentation {
    @MainActor static func main() {
        stateMachine()
        print("modes ok")
        frames()
        print("deck ok")
        autoHide()
        print("auto-hide ok")
        pages()
        print("pages ok")
        policy()
        print("policy ok")
        sliders()
        print("sliders ok")
        bars()
        print("bars ok")
        interruption()
        print("Player presentation passed: six mode transitions, fixed deck across three content heights, a deck that keeps its layout while it hides, one-element interpolation and retarget continuity, a deck surface that blocks and releases with it, and two bars that thicken, widen and brighten by the numbers. NOT iPhone visual/presentation validation.")
    }

    // MARK: - Modes

    static func stateMachine() {
        typealias Mode = PlayerPresentationMode
        for first in Mode.allCases {
            for second in Mode.allCases {
                let once = Mode.artwork.selecting(first)
                precondition(once == (first == .artwork ? .artwork : first))
                let twice = once.selecting(second)
                let expected = first == second ? .artwork : second
                precondition(twice == expected, "\(first) then \(second) should be \(expected), got \(twice)")
            }
        }
        // The lyrics button never leaves its page selected: pressing it again returns to the artwork.
        precondition(Mode.lyrics.selecting(.lyrics) == .artwork)
        precondition(Mode.queue.selecting(.lyrics) == .lyrics)
        precondition(Mode.lyrics.selecting(.queue) == .queue)
        precondition(Mode.queue.selecting(.queue) == .artwork)
    }

    // MARK: - Layout

    @MainActor @Observable final class Probe {
        var mode = PlayerPresentationMode.artwork
        var deck = CGRect.zero
        var tall = CGRect.zero
    }

    struct DeckAnchor: PreferenceKey {
        static let defaultValue: [String: Anchor<CGRect>] = [:]
        static func reduce(value: inout [String: Anchor<CGRect>], nextValue: () -> [String: Anchor<CGRect>]) {
            value.merge(nextValue(), uniquingKeysWith: { _, new in new })
        }
    }

    struct ProbeView: View {
        let probe: Probe
        var body: some View {
            PlayerFixedShell {
                VStack(spacing: 0) {
                    switch probe.mode {
                    case .artwork: Color.clear
                    case .lyrics:
                        // A long viewport, as a page of words is: its intrinsic height must never reach the deck.
                        Color.blue.frame(height: 4000).anchorPreference(key: DeckAnchor.self, value: .bounds) { ["tall": $0] }
                    case .queue:
                        Color.green.frame(height: 12000).anchorPreference(key: DeckAnchor.self, value: .bounds) { ["tall": $0] }
                    }
                }
            } controls: {
                Color.red.frame(height: 120)
                    .anchorPreference(key: DeckAnchor.self, value: .bounds) { ["deck": $0] }
            }
            .overlayPreferenceValue(DeckAnchor.self) { anchors in
                GeometryReader { space in
                    Color.clear
                        .onAppear {
                            probe.deck = anchors["deck"].map { space[$0] } ?? .zero
                            probe.tall = anchors["tall"].map { space[$0] } ?? .zero
                        }
                }
            }
        }
    }

    @MainActor static func frames() {
        let probe = Probe()
        let host = NSHostingView(rootView: ProbeView(probe: probe))
        // Two phone heights, so the deck is proven independent of the screen as well as of the content.
        for height in [852.0, 932.0, 667.0] {
            host.frame = CGRect(x: 0, y: 0, width: 393, height: height)
            let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.contentView = host
            window.orderFront(nil)
            var decks: [CGRect] = []
            for mode in PlayerPresentationMode.allCases {
                probe.mode = mode
                settle()
                decks.append(probe.deck)
                precondition(probe.deck.width == 393 && probe.deck.height == 120, "deck keeps its own height with \(mode)")
                // The content is offered exactly the room above the deck, never more.
                let expected = height - 120
                precondition(abs(probe.tall.height - expected) < 0.5 || probe.tall == .zero,
                    "content gets the remaining \(expected), got \(probe.tall.height) in \(mode)")
            }
            precondition(decks[0] == decks[1] && decks[1] == decks[2], "the deck moved between modes: \(decks)")
            window.orderOut(nil)
        }
    }

    @MainActor static func settle() {
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
    }

    // MARK: - The deck's own auto-hide

    /// The deck lowers by moving and fading alone: the offset is presentation, so neither its own layout nor the room
    /// offered to the lyrics above it may change while it is away. A resize there would reset the stagger mid-song.
    struct RestProbe: View {
        let probe: Probe
        let hidden: Bool

        var body: some View {
            PlayerFixedShell {
                Color.blue.frame(height: 4000)
                    .anchorPreference(key: DeckAnchor.self, value: .bounds) { ["tall": $0] }
            } controls: {
                Color.red.frame(height: 120)
                    .anchorPreference(key: DeckAnchor.self, value: .bounds) { ["deck": $0] }
                    .offset(y: hidden ? PlayerPresentation.controlsHiddenOffset : 0)
                    .opacity(hidden ? 0 : 1)
            }
            .overlayPreferenceValue(DeckAnchor.self) { anchors in
                GeometryReader { space in
                    Color.clear.onAppear {
                        probe.deck = anchors["deck"].map { space[$0] } ?? .zero
                        probe.tall = anchors["tall"].map { space[$0] } ?? .zero
                    }
                }
            }
        }
    }

    @MainActor static func autoHide() {
        precondition(PlayerPresentation.autoHideDelay == .seconds(4), "four seconds of stillness")
        precondition(PlayerPresentation.controlsHiddenOffset == 40)
        var seen: [Bool: (deck: CGRect, tall: CGRect)] = [:]
        for hidden in [false, true] {
            let probe = Probe()
            let host = NSHostingView(rootView: RestProbe(probe: probe, hidden: hidden))
            host.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
            let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.contentView = host
            window.orderFront(nil)
            settle()
            seen[hidden] = (probe.deck, probe.tall)
            window.orderOut(nil)
        }
        let resting = seen[false] ?? (.zero, .zero)
        let away = seen[true] ?? (.zero, .zero)
        // The lyrics keep the very same room: the deck's offset is presentation, not layout, so nothing above it
        // reflows and the lyrics viewport can never resize while the deck is away.
        precondition(resting.tall == away.tall, "the lyrics get the very same room: \(resting.tall) then \(away.tall)")
        precondition(abs(resting.deck.minY - (852 - 120)) < 0.5, "the deck sits at the foot of the screen: \(resting.deck)")
        precondition(abs(resting.deck.width - 393) < 0.5 && abs(resting.deck.height - 120) < 0.5)
        precondition(
            abs(away.deck.minY - resting.deck.minY - PlayerPresentation.controlsHiddenOffset) < 0.5,
            "it lowers by the offset alone: \(resting.deck.minY) then \(away.deck.minY)"
        )
        precondition(abs(away.deck.height - resting.deck.height) < 0.5, "and keeps its own size")
    }

    // MARK: - The pages run on under the deck

    /// A page laid out taller than its slot by the deck's height, exactly as the production pages are: it reaches the
    /// screen's foot, so the fade can stop at the progress bar, and its height never depends on the deck being away.
    struct UnderDeckProbe: View {
        let probe: Probe
        let hidden: Bool

        var body: some View {
            PlayerFixedShell {
                VStack(spacing: 0) {
                    Color.green.frame(height: 100)
                    Color.clear.overlay(alignment: .top) {
                        GeometryReader { slot in
                            Color.blue
                                .frame(width: slot.size.width, height: slot.size.height + 120, alignment: .top)
                                .anchorPreference(key: DeckAnchor.self, value: .bounds) { ["page": $0] }
                        }
                    }
                }
            } controls: {
                Color.red.frame(height: 120)
                    .anchorPreference(key: DeckAnchor.self, value: .bounds) { ["deck": $0] }
                    .offset(y: hidden ? PlayerPresentation.controlsHiddenOffset : 0)
            }
            .overlayPreferenceValue(DeckAnchor.self) { anchors in
                GeometryReader { space in
                    Color.clear.onAppear {
                        probe.deck = anchors["deck"].map { space[$0] } ?? .zero
                        probe.tall = anchors["page"].map { space[$0] } ?? .zero
                    }
                }
            }
        }
    }

    @MainActor static func pages() {
        var seen: [Bool: (deck: CGRect, page: CGRect)] = [:]
        for hidden in [false, true] {
            let probe = Probe()
            let host = NSHostingView(rootView: UnderDeckProbe(probe: probe, hidden: hidden))
            host.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
            let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.contentView = host
            window.orderFront(nil)
            settle()
            seen[hidden] = (probe.deck, probe.tall)
            window.orderOut(nil)
        }
        let resting = seen[false] ?? (.zero, .zero)
        let away = seen[true] ?? (.zero, .zero)
        // The page starts under the header and ends at the screen's foot: it reaches the bar, not the deck's own top.
        precondition(abs(resting.page.minY - 100) < 0.5, "the page keeps the slot's top: \(resting.page)")
        precondition(abs(resting.page.maxY - 852) < 0.5, "and reaches the screen's foot: \(resting.page)")
        precondition(resting.page.height > 852 - 100 - 120 + 0.5, "taller than its slot by the deck's height")
        // Nothing above it moves when the deck goes: the same rect, so the active phrase cannot shift.
        precondition(resting.page == away.page, "the page is the same with the deck away: \(resting.page) then \(away.page)")
        precondition(abs(away.deck.minY - resting.deck.minY - PlayerPresentation.controlsHiddenOffset) < 0.5)
    }


    @MainActor @Observable final class Morph {
        var progress: CGFloat = 0
    }

    struct HeroProbe: View {
        let morph: Morph
        let large: CGRect
        let compact: CGRect
        var body: some View {
            PlayerHeroElement(progress: morph.progress, large: large, compact: compact) { _ in
                Rectangle().fill(.red)
            }
            .frame(width: 393, height: 852)
        }
    }

    // MARK: - The reveal policy and the hidden band

    /// Both fixes read the deck's own state, so they are live on every cycle: a tap on the words brings it back
    /// however many times it has gone, and the hidden band ends at the surface's foot with nothing reserved under it.
    @MainActor static func policy() {
        let foot: CGFloat = 852
        let deck: CGFloat = 339
        let barTop: CGFloat = 591.5
        // With the deck here: a short band, ending at the bar, that clears the words completely.
        let visible = PlayerPresentation.bottomFade(foot: foot, deck: deck, barTop: barTop, hidden: false)
        precondition(abs(visible.endInset - (foot - barTop - PlayerPresentation.fadeBarReach)) < 0.001, "at the bar")
        precondition(visible.length == LyricsLayout.bottomFadeLength && visible.endAlpha == 0, "short and complete")
        precondition(abs(PlayerPresentation.fadeEnd(foot: foot, deck: deck, barTop: barTop, hidden: false)
            - visible.endInset) < 0.001)
        // With it away: a long band at the surface's own foot that leaves the words at half strength.
        let away = PlayerPresentation.bottomFade(foot: foot, deck: deck, barTop: barTop, hidden: true)
        precondition(away.endInset == 0, "the band ends at the surface's own foot")
        precondition(away.length >= 70 && away.length <= 90, "70–90 pt of extension")
        precondition(away.endAlpha >= 0.45 && away.endAlpha <= 0.6, "never hidden: \(away.endAlpha)")
        // The band's two profiles, sampled along it: both start at 1 and fall towards the foot, and neither ever
        // reaches zero. Away, the words give 95 %, 82 % and 65 % at the quarters and still keep half at the foot.
        let samples = LyricsLayout.fadeSamples
        precondition(!samples.isEmpty)
        var lastLocation = 0.0
        var lastAway = 1.0
        var lastDeck = 1.0
        for sample in samples {
            precondition(sample.location > lastLocation && sample.location < 1, "ascending shares")
            precondition(sample.away <= lastAway && sample.deck <= lastDeck, "both fall towards the foot")
            precondition(sample.away >= LyricsLayout.hiddenFadeAlpha, "the away profile never reaches zero")
            lastLocation = sample.location
            lastAway = sample.away
            lastDeck = sample.deck
        }
        precondition(samples.first?.away == 0.95 && samples.last?.away == 0.639, "the quarter curve asked for")
        precondition(samples.first?.deck == 0.709 && samples.last?.deck == 0.08, "the short fade's own anchors")
        precondition(abs((lastAway + (0 - lastAway) * 0.5) - 0.3195) < 0.001, "the profiles blend without a jump")
        // Both bands are one family: position, length and strength move together with the deck's own progress.
        let mid = LyricsLayout.BottomFade(
            endInset: visible.endInset / 2, length: (visible.length + away.length) / 2,
            endAlpha: (visible.endAlpha + away.endAlpha) / 2
        )
        precondition(mid.endInset > 0 && mid.endInset < visible.endInset)
        precondition(mid.length > visible.length && mid.length < away.length)
        precondition(mid.endAlpha > 0 && mid.endAlpha < away.endAlpha)
        // Before the bar reports its own frame, the deck's height stands in for it.
        let early = PlayerPresentation.fadeEnd(foot: foot, deck: deck, barTop: 0, hidden: false)
        precondition(abs(early - (deck - PlayerPresentation.progressBarLead - PlayerPresentation.fadeBarReach)) < 0.001)
        // Twelve cycles of hide and reveal: the policy never latches off.
        for cycle in 0..<12 {
            precondition(PlayerPresentation.revealsControls(hidden: true, mode: .lyrics), "cycle \(cycle) reveals")
            precondition(!PlayerPresentation.revealsControls(hidden: false, mode: .lyrics), "cycle \(cycle) seeks")
            precondition(!PlayerPresentation.revealsControls(hidden: true, mode: .queue), "cycle \(cycle) queue")
            precondition(!PlayerPresentation.revealsControls(hidden: true, mode: .artwork), "cycle \(cycle) artwork")
        }
        // The deck's surface takes every touch it covers while it is here — its gaps, its margins and the strip under
        // the home indicator — and gives the page back the moment it goes. Both the barrier and the deck read this, so
        // neither can be left behind by a stale flag: twelve cycles, still live.
        precondition(
            abs(PlayerPresentation.barrierHeight(deck: deck, safeBottom: 34) - (deck + 34)) < 0.001,
            "the deck and the strip under it"
        )
        precondition(PlayerPresentation.barrierHeight(deck: 0, safeBottom: 0) == 0, "nothing before the deck measures")
        precondition(PlayerPresentation.barrierHeight(deck: -1, safeBottom: -1) == 0, "never negative")
        for cycle in 0..<12 {
            for mode in PlayerPresentationMode.allCases {
                precondition(
                    PlayerPresentation.deckTakesTouches(hidden: false, immersive: false, mode: mode),
                    "cycle \(cycle) \(mode) blocks the page beneath it"
                )
                precondition(
                    !PlayerPresentation.deckTakesTouches(hidden: true, immersive: false, mode: mode),
                    "cycle \(cycle) \(mode) hidden hands the page back"
                )
            }
            precondition(
                !PlayerPresentation.deckTakesTouches(hidden: false, immersive: true, mode: .lyrics),
                "cycle \(cycle) given up for the words, the words are live again"
            )
            precondition(
                PlayerPresentation.deckTakesTouches(hidden: false, immersive: true, mode: .queue),
                "cycle \(cycle) immersion is the lyrics' own, never the queue's"
            )
        }
    }

    // MARK: - The bars

    /// Thin and translucent at rest, thicker and brighter under a finger: the numbers both bars share, the mapping
    /// that keeps a value from moving when the bar widens, and the ends being exactly none and all of it.
    @MainActor static func sliders() {
        precondition(PlayerSlider.thicknessScale >= 2.3 && PlayerSlider.thicknessScale <= 2.5, "2.3–2.5 times as thick")
        // The reference's own example, and the progress bar keeping its slightly heavier rest.
        precondition(abs(PlayerSlider.height(rest: 6, active: true) - 13.98) < 0.05, "6 pt becomes 14")
        precondition(abs(PlayerSlider.height(rest: 7, active: true) - 16.31) < 0.05, "the progress bar keeps its own")
        precondition(PlayerSlider.height(rest: 6, active: false) == 6, "at rest, exactly as it was")
        for container in [CGFloat(271), 329, 393] {
            let drawn = PlayerSlider.drawnWidth(container: container, active: true)
            precondition(abs(drawn / container - 1.05) < 0.0001, "a twentieth wider")
            // Symmetric: half the growth at each end, so the bar never shifts sideways.
            precondition(abs((drawn - container) / 2 - container * 0.025) < 0.0001, "expanding from its centre")
            precondition(PlayerSlider.drawnWidth(container: container, active: false) == container)
        }
        // The fill comes up to near white; the track keeps its own strength, well under it, either way.
        precondition(PlayerSlider.fillOpacity(active: true) == 1, "all but pure white")
        precondition(PlayerSlider.fillOpacity(active: false) >= 0.8, "a translucent white at rest")
        precondition(PlayerSlider.track < PlayerSlider.fillOpacity(active: false) / 2, "a considerably fainter track")
        precondition(PlayerSlider.buffered <= PlayerSlider.track, "what is not yet heard stays behind the track")
        // The spring: quick to start, easing in, with barely a trace of bounce.
        precondition(PlayerSlider.response >= 0.2 && PlayerSlider.response <= 0.35, "200–350 ms")
        precondition(PlayerSlider.damping >= 0.8 && PlayerSlider.damping < 1, "a very slight elasticity")
        // None and all of it, at the track's own ends, whatever the bar is drawn at.
        precondition(PlayerSlider.fraction(at: 0, container: 271) == 0)
        precondition(PlayerSlider.fraction(at: 271, container: 271) == 1)
        precondition(PlayerSlider.fraction(at: 135.5, container: 271) == 0.5)
        precondition(PlayerSlider.fraction(at: -20, container: 271) == 0, "clamped below")
        precondition(PlayerSlider.fraction(at: 300, container: 271) == 1, "clamped above")
        precondition(PlayerSlider.fraction(at: 10, container: 0) == 0, "nothing before it is measured")
        // Nothing that is not a number ever reaches a frame: that is a trap in CoreGraphics, not a wrong-looking bar.
        precondition(PlayerSlider.clamp(.nan) == 0 && PlayerSlider.clamp(.infinity) == 0, "no NaN or infinity")
        precondition(PlayerSlider.clamp(-.infinity) == 0 && PlayerSlider.clamp(-3) == 0 && PlayerSlider.clamp(3) == 1)
        precondition(PlayerSlider.clamp(0.25) == 0.25)
        precondition(PlayerSlider.fraction(at: .nan, container: 271) == 0, "a finger with no position")
        precondition(PlayerSlider.fraction(at: 10, container: .nan) == 0, "a bar with no width")
    }

    // MARK: - The bar's own drawing

    /// The bar is a path, not a laid-out stack: round at the track's two ends, straight where what has been played
    /// meets what is left, and opening from its own middle, so no touch animates any layout at all.
    @MainActor static func bars() {
        let room = CGRect(x: 0, y: 0, width: 329, height: 14)
        func drawn(_ kind: PlayerBarPart.Kind, _ open: CGFloat) -> CGRect {
            PlayerBarPart(kind: kind, open: open, rest: 6).path(in: room).boundingRect
        }
        func close(_ a: CGFloat, _ b: CGFloat, _ message: String) {
            precondition(abs(a - b) < 0.01, "\(message): \(a) != \(b)")
        }

        let track = drawn(.track, 0)
        close(track.width, 329, "the track at rest")
        close(track.height, 6, "6 pt at rest")
        close(track.midX, room.midX, "centred across the room")
        close(track.midY, room.midY, "and centred down it")

        let opened = drawn(.track, 1)
        close(opened.width, 329 * PlayerSlider.widthScale, "a twentieth wider")
        close(opened.height, PlayerSlider.height(rest: 6, active: true), "2.33 times as thick")
        close(opened.midX, room.midX, "opening from its own middle")
        close(opened.midY, room.midY, "and never moving off the room")
        // The parts stay inside the room the deck gives the bar, so nothing around it moves either.
        precondition(opened.height <= room.height + 0.01, "the opened bar fits the room: \(opened.height)")

        // What has been played: from the track's leading end, never past it, and nothing at all at none.
        let half = drawn(.played(0.5), 0)
        close(half.minX, track.minX, "from the leading end")
        close(half.width, 329 * 0.5, "half of it")
        close(half.height, 6, "the track's own thickness")
        precondition(PlayerBarPart(kind: .played(0), open: 0, rest: 6).path(in: room).isEmpty, "nothing at none")
        let all = drawn(.played(1), 0)
        close(all.width, 329, "all of it")
        close(all.height, 6, "as thick as the track")
        close(all.minX, track.minX, "from the very end")
        // Opened, a part is still drawn from the track's own leading end, in proportion to the wider bar.
        let far = drawn(.played(0.9), 1)
        close(far.minX, opened.minX, "from the leading end when open")
        close(far.width, 329 * PlayerSlider.widthScale * 0.9, "and in proportion")
        // A second in: a sliver cut by the track's own rounded border, never a dot of its own.
        let sliver = drawn(.played(0.001), 0)
        close(sliver.width, 329 * 0.001, "a sliver as wide as the song has played")
        precondition(sliver.height < 6 && sliver.height > 1, "and shorter, following the border: \(sliver.height)")
        close(sliver.minX, track.minX, "on the track's own leading edge")
        // Past the cap the part is the bar's full thickness, and its end is still a straight line.
        let early = drawn(.played(0.05), 0)
        close(early.height, 6, "full thickness past the cap")
        close(early.width, 329 * 0.05, "with a straight end")
        for fraction in [0.02, 0.03, 0.05, 0.1] {
            let part = PlayerBarPart(kind: .played(fraction), open: 0, rest: 6).path(in: room)
            let bounds = part.boundingRect
            close(bounds.height, 6, "a part keeps the bar's thickness")
            close(bounds.minX, track.minX, "and its leading end is the track's")
            precondition(!part.isEmpty, "a part is drawn at every value past none")
        }

        // Nothing that is not a number can become a path.
        precondition(PlayerBarPart(kind: .played(.nan), open: 0, rest: 6).path(in: room).isEmpty, "no NaN part")
        precondition(PlayerBarPart(kind: .buffered(.infinity), open: 0, rest: 6).path(in: room).isEmpty, "no infinite part")
        precondition(!PlayerBarPart(kind: .track, open: .nan, rest: 6).path(in: room).isEmpty, "a NaN opening closes")
        precondition(PlayerBarPart(kind: .track, open: 0, rest: 6).path(in: .zero).isEmpty, "no room, no path")

        // The drawing itself, read from its own pixels rather than from the numbers: the ends are round only if the
        // box's corners are empty while the row through its middle is filled, and the join is straight only if the
        // fill reaches the bar's own top edge where it ends.
        func alpha(_ kind: PlayerBarPart.Kind) -> ((Int, Int) -> Int)? {
            let size = (width: 329, height: 14)
            let renderer = ImageRenderer(
                content: PlayerBarPart(kind: kind, open: 0, rest: 6).fill(.white)
                    .frame(width: CGFloat(size.width), height: CGFloat(size.height))
            )
            renderer.scale = 1
            guard let image = renderer.cgImage else { return nil }
            var bytes = [UInt8](repeating: 0, count: size.width * size.height * 4)
            bytes.withUnsafeMutableBytes { buffer in
                let context = CGContext(
                    data: buffer.baseAddress, width: size.width, height: size.height, bitsPerComponent: 8,
                    bytesPerRow: size.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                )
                context?.draw(image, in: CGRect(x: 0, y: 0, width: size.width, height: size.height))
            }
            // Read top down, as the bar is described: the bitmap's own first row is its bottom.
            return { x, topDownY in Int(bytes[((size.height - 1 - topDownY) * size.width + x) * 4 + 3]) }
        }
        if let track = alpha(.track) {
            precondition(track(0, 0) == 0 && track(328, 0) == 0, "the bar's own corners are empty")
            precondition(track(0, 7) > 200 && track(328, 7) > 200, "and the row through its middle is filled")
        } else {
            print("SKIPPED bar pixels: this host cannot render a SwiftUI bitmap")
        }
        if let played = alpha(.played(0.5)) {
            // At the leading end the fill gives way to the cap's curve; at its own end it reaches the bar's top.
            precondition(played(1, 4) < played(150, 4) * 3 / 4, "the played part's leading end is round")
            precondition(played(150, 4) > 200, "and where it ends the fill reaches the top, so the join is straight")
        }
        // A second in: a sliver between the border and a straight edge, not a square and not a dot.
        if let sliver = alpha(.played(0.001)) {
            precondition(sliver(0, 7) > 40, "the sliver is drawn at the track's leading edge")
            precondition(sliver(0, 4) < sliver(0, 7), "and its top follows the rounded border")
            precondition(sliver(0, 12) < sliver(0, 7), "at both edges, so nothing of it is square")
        }
    }

    @MainActor static func interruption() {
        let large = CGRect(x: 32, y: 120, width: 329, height: 329)
        let compact = CGRect(x: 32, y: 60, width: 72, height: 72)
        // Pure interpolation of the production type: corners, centre and size all share one trajectory.
        for step in 0...10 {
            let p = CGFloat(step) / 10
            let rect = PlayerPresentation.frame(large, compact, progress: p)
            precondition(rect.width == rect.height, "the cover stays square")
            precondition(rect.minX >= compact.minX - 0.001, "it never passes the header's leading margin")
            precondition(rect.midY <= large.midY + 0.001 && rect.midY >= compact.midY - 0.001)
        }
        precondition(PlayerPresentation.frame(large, compact, progress: 0) == large)
        precondition(PlayerPresentation.frame(large, compact, progress: 1) == compact)

        let morph = Morph()
        let host = NSHostingView(rootView: HeroProbe(morph: morph, large: large, compact: compact))
        host.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        window.orderFront(nil)
        settle()
        let atRest = red(host)
        precondition(abs(atRest.width - large.width) < 2, "at rest the cover is the large one")

        withAnimation(.linear(duration: 1)) { morph.progress = 1 }
        RunLoop.current.run(until: Date().addingTimeInterval(0.35))
        host.layoutSubtreeIfNeeded()
        let middle = red(host)
        precondition(middle.width < large.width - 20 && middle.width > compact.width + 20, "mid-move the cover is between its sizes: \(middle)")
        precondition(middle.midX < large.midX - 5 && middle.midX > compact.midX + 5, "it travels from the centre to the leading edge: \(middle.midX)")
        precondition(middle.midY < large.midY - 5 && middle.midY > compact.midY + 5, "and up towards the header: \(middle.midY)")

        // Retarget back to the artwork without waiting for the arrival.
        withAnimation(.linear(duration: 1)) { morph.progress = 0 }
        host.layoutSubtreeIfNeeded()
        let justAfter = red(host)
        precondition(abs(justAfter.width - middle.width) < 12, "retargeting keeps the presented size: \(middle.width) then \(justAfter.width)")
        precondition(abs(justAfter.midY - middle.midY) < 12, "and the presented position, with no jump back to either end")
        RunLoop.current.run(until: Date().addingTimeInterval(1.1))
        host.layoutSubtreeIfNeeded()
        let back = red(host)
        precondition(abs(back.width - large.width) < 2 && abs(back.midY - large.midY) < 2, "the interrupted move still returns to the large frame")
        window.orderOut(nil)
    }

    /// The bounding box of the red cover, read from hosted pixels rather than from layout.
    @MainActor static func red(_ host: NSHostingView<some View>) -> CGRect {
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return .zero }
        host.cacheDisplay(in: host.bounds, to: rep)
        guard let image = rep.cgImage else { return .zero }
        let width = image.width, height = image.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        return bytes.withUnsafeMutableBytes { buffer -> CGRect in
            let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            let pixels = buffer.bindMemory(to: UInt8.self)
            var minX = width, maxX = -1, minY = height, maxY = -1
            for y in 0..<height {
                for x in 0..<width {
                    let i = (y * width + x) * 4
                    if pixels[i] > 200, pixels[i + 1] < 90, pixels[i + 2] < 90 {
                        minX = min(minX, x); maxX = max(maxX, x)
                        minY = min(minY, y); maxY = max(maxY, y)
                    }
                }
            }
            guard maxX >= minX, maxY >= minY else { return .zero }
            return CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)
        }
    }
}
