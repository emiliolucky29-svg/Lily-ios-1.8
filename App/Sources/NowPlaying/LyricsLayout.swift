import CoreGraphics
import Foundation
#if canImport(UIKit)
import SwiftUI
import UIKit
#endif

/// Local design tokens for lyrics only. All dimensions are logical points at a 393 pt reference width.
nonisolated enum LyricsLayout {
    static let horizontalMargin: CGFloat = 32
    static let artworkSize: CGFloat = 72
    static let artworkRadius: CGFloat = 9.5
    static let handleWidth: CGFloat = 60
    static let handleHeight: CGFloat = 4
    static let handleInset: CGFloat = 7
    static let handleOpacity = 0.45
    static let handleArtworkGap: CGFloat = 22
    static let headerBottomGap: CGFloat = 1
    static let metadataGap: CGFloat = 12
    static let metadataSpacing: CGFloat = 1.5
    static let titleSize: CGFloat = 17
    static let titleTracking: CGFloat = -0.2
    static let artistSize: CGFloat = 15
    static let artistOpacity = 0.76
    static let starSize: CGFloat = 24
    static let moreSize: CGFloat = 22
    static let buttonGap: CGFloat = 4
    static let buttonTrailingInset: CGFloat = 16
    static let fontSize: CGFloat = 34
    /// Points across which the fill's leading edge fades. Points rather than a share of the word, so a long word
    /// and a short one light up alike; a share of the font, so Dynamic Type keeps the same softness.
    static let fillFeatherWidth: CGFloat = 12
    static let tracking: CGFloat = -0.4
    static let baselineStep: CGFloat = 41
    static let blockSpacing: CGFloat = 28
    /// 165 pt viewport origin + 76 pt = 241 pt first capital ink, after accounting for the font's ascender.
    static let activeInkLead: CGFloat = 76
    static let topFadeLength: CGFloat = 50
    static let topFadeMidOpacity = 0.65
    /// The band at the viewport's foot while the deck is here, in points: it ends just above the progress bar and
    /// fades the words out completely, as the deck covers the strip under it.
    static let bottomFadeLength: CGFloat = 26
    /// Where that band ends above the viewport's foot when no deck decides it.
    static let bottomFadeClearance: CGFloat = 8
    /// And while the deck is away: a longer band that ends at the surface's own foot and leaves the words at half
    /// strength, so the last phrases stay readable instead of being hidden by the fade.
    static let hiddenFadeLength: CGFloat = 88
    static let hiddenFadeAlpha: CGFloat = 0.5
    /// Where the band's two profiles are sampled, as shares of its length, with the words' alpha at each: one through
    /// the anchors the short fade always had, and one through the gentle quarter curve that leaves half at the foot.
    /// Both start at 1 and neither ever reaches zero.
    static let fadeSamples: [(location: Double, deck: Double, away: Double)] = [
        (0.25, 0.709, 0.95),
        (0.43, 0.5, 0.874),
        (0.50, 0.4135, 0.82),
        (0.75, 0.1047, 0.65),
        (0.77, 0.08, 0.639),
    ]

    /// A viewport's bottom band: where it ends, how long it is, and how much of the words it leaves at its end.
    struct BottomFade: Equatable {
        /// Points from the player surface's foot up to where the band ends.
        var endInset: CGFloat
        /// Its length, in points.
        var length: CGFloat
        /// The words' alpha at the band's end: zero hides them, a half leaves them readable.
        var endAlpha: CGFloat

        /// While the deck is here: a short band that clears the words before the progress bar.
        static let deck = BottomFade(endInset: bottomFadeClearance, length: bottomFadeLength, endAlpha: 0)
        /// While it is away: a long, partial fade that ends at the surface's own foot and never hides the words.
        static let away = BottomFade(endInset: 0, length: hiddenFadeLength, endAlpha: hiddenFadeAlpha)
    }
    /// The words not yet sung, inside the active phrase too, drawn at nine tenths of the 0.45 they had, so a phrase
    /// still waiting reads as dim as the inactive ones around it.
    static let pendingOpacity = 0.405
    static let messageSize: CGFloat = 20
    static let messageOpacity = 0.75
    /// Reading by hand: every finished phrase at nine tenths of the 0.7 it had.
    static let readingOpacity = 0.63
    static let opacityDuration = 0.32
    static let blurDuration = 0.42
    static let readingDuration = 0.3
    static let scrollResponse = 0.6
    static let scrollDamping = 1.0
    static let scrollBlend = 0.12
    static let resumeSeconds = 4.0
    /// Wall-time anticipation at the current playback speed; the deadline is always a real word timestamp.
    static let predictionLead = 0.420
    static let predictionMinimum = 0.260
    static let predictionMaximum = 0.520
    /// One average single-line step, as a share of the viewport: how far the reference lead carries the words.
    static let predictionStep = 0.10
    static let predictionAvailableShare = 0.45

    // A word-timed move is one trajectory. Each block also carries that trajectory twice — the panel's own, and its
    // own, later — and what it is drawn at is the difference between the two, which is exactly the path the panel's
    // spring would have given it had it started when that block starts. Nothing is added to the resting place.
    /// Which motion word-timed moves use. `.plain` is the panel's single spring, the motion the lyrics had before any
    /// staggering: flipping this one token makes the two comparable on the same song, at the same timestamps.
    enum MotionMode {
        case plain
        case wave
    }
    static let motionMode: MotionMode = .wave
    static var staggerEnabled: Bool { motionMode == .wave }

    /// Every number a word-timed move's blocks are staggered by, in one place. `.diagnostic` exaggerates each of them
    /// tenfold so the wave can be seen on a phone and told apart from a plain scroll; it is offered in Settings ▸
    /// Playback as a check, never as a look.
    struct Wave: Equatable {
        /// Wall seconds a block one row away from the arriving phrase waits, and the increment's floor and ceiling.
        var base: Double
        var minimum: Double
        var maximum: Double
        /// The most a block anywhere in the list waits.
        var accumulated: Double
        /// How fast the increment eases off, below the arrival and above it.
        var decay: Double
        var decayAhead: Double
        /// Rows counted before the increment stops compounding.
        var steps: Int
        /// Shares of a move's window: how much of it a block may wait for, and how long the last block may still be
        /// travelling for. Both are capped further by the room the next move actually leaves.
        var windowShare: Double
        var roomShare: Double
        /// The most a block's own trajectory is worth, as a share of the move's distance, before the gap limits it.
        var depth: CGFloat
        /// The most a block may trail, as a share of the gap between two blocks. A smooth limit, not a plateau, so
        /// two blocks never close on each other and a long move still grades instead of flattening at the top.
        var gapShare: CGFloat
        /// Viewports either side of the anchored phrase whose blocks take part.
        var reach: CGFloat

        static let standard = Wave(
            base: 0.050, minimum: 0.022, maximum: 0.066, accumulated: 0.195, decay: 1.07, decayAhead: 1.15,
            steps: 12, windowShare: 0.42, roomShare: 0.6, depth: 0.49, gapShare: 0.82, reach: 1.2
        )
        static let diagnostic = Wave(
            base: 0.150, minimum: 0.060, maximum: 0.260, accumulated: 0.450, decay: 1.07, decayAhead: 1.15,
            steps: 12, windowShare: 0.6, roomShare: 0.9, depth: 1.6, gapShare: 2.4, reach: 3
        )
    }
    /// The share of its own response at which a critically damped spring is 99.5 % of the way there, so a move's
    /// window and the spring that makes it are sized from one number.
    static let transitionSettle = 0.827
    static let backdropCycle = 16.0
    static let backdropCrossfade = 0.9
    static let backdropShade: [(location: CGFloat, opacity: Double)] = [
        (0, 0.10), (0.30, 0.12), (0.55, 0.17), (0.75, 0.25), (1, 0.32),
    ]

    /// The spring's response for a move of `window` wall seconds: the curve settles as the next words begin.
    static func transitionResponse(window: Double) -> Double { max(window, 0.08) * transitionSettle }

    /// The wall seconds a move is given when no plan has a deadline for it: a line-timed move, or a word-timed one the
    /// prediction cannot place. The reference window, shortened by the gap to the phrase after it: a block's own clock
    /// is worth at most 1.25 windows, so six tenths of the gap leaves it over before the next move restarts it. It
    /// sizes a move that has already begun, and never makes one begin early.
    static func reactiveWindow(gap: Double?, reference: Double = predictionLead) -> Double {
        guard let gap, gap.isFinite, gap > 0 else { return reference }
        return min(reference, max(0.08, gap * 0.6))
    }

    /// How long a block waits before its own trajectory starts. The arriving phrase waits not at all, so it is in place
    /// when its first word lights up; each block further out waits a little longer, the increment easing off with
    /// distance, and the room the move actually has caps the lot, so a fast song loses the wave before the deadline.
    static func stagger(rows: Int, window: Double, room: Double, wave: Wave = .standard) -> Double {
        guard staggerEnabled, rows != 0 else { return 0 }
        let steps = min(abs(rows), wave.steps)
        var delay = 0.0
        var increment = wave.base
        for _ in 0..<steps {
            delay += min(wave.maximum, max(wave.minimum, increment))
            increment /= rows > 0 ? wave.decay : wave.decayAhead
        }
        return max(0, min(delay, wave.accumulated, window * wave.windowShare, max(0, room)))
    }

    /// The share of the move a critically damped spring of `response` has covered `time` seconds after it was let go.
    /// SwiftUI maps a spring's response to ω = 2π / response.
    static func progress(_ time: Double, response: Double) -> Double {
        guard time > 0, response > 0 else { return 0 }
        let x = 2 * Double.pi / response * time
        return min(1, 1 - (1 + x) * exp(-x))
    }

    /// How far a block's own trajectory, which starts `delay` later, sits behind the panel's at `time`: the share of the
    /// move it has still to cover. Zero at the start, at its widest once the wait is over, and zero again when both
    /// springs have arrived, so a block is never displaced from its own place before or after a move.
    static func lag(time: Double, delay: Double, response: Double) -> Double {
        max(0, progress(time, response: response) - progress(time - delay, response: response))
    }

    static func scale(for width: CGFloat) -> CGFloat { min(max(width / 393, 0.85), 1.12) }
    static func margin(for width: CGFloat) -> CGFloat { horizontalMargin * scale(for: width) }
    static func artwork(for width: CGFloat) -> CGFloat { artworkSize * scale(for: width) }
    static func headerGap(for width: CGFloat) -> CGFloat { handleArtworkGap * scale(for: width) }
    static func buttonTarget(scale: CGFloat) -> CGFloat { max(44, 44 * scale) }

    /// The caller supplies metrics from the same scaled system font used to render Text. No per-song offsets.
    static func readingLead(height: CGFloat, scale: CGFloat, inkInset: CGFloat = 8) -> CGFloat {
        min(max(activeInkLead * scale - inkInset, 0), max(0, height * 0.25))
    }

    /// A one-point target at the top of each phrase makes the anchor independent of the phrase's height.
    static func anchor(height: CGFloat, lead: CGFloat) -> CGFloat {
        height > 1 ? min(max(lead / (height - 1), 0), 1) : 0
    }

    struct Emphasis: Equatable {
        let opacity: Double
        let blur: CGFloat
    }

    // Absolute blur points, not scaled by text size or multiplied by the number of phrases. The maximum was eased
    // from 4.5 to 4.0: the phrases furthest from the active one were reading as smudges rather than as dimmed text,
    // and the interpolation is smoothstep, so the near ones keep the depth they had.
    static let minimumBlur: CGFloat = 1.5
    static let maximumBlur: CGFloat = 4.0
    /// A non-active phrase's brightness, the nearest one and the furthest: ten per cent under the 0.46 and 0.33 the
    /// phrases used to read at, so the active one leads by a little more.
    static let nearOpacity = 0.414
    static let farOpacity = 0.297
    static let progressionStart: CGFloat = 0.04
    static let progressionEnd: CGFloat = 0.55

    /// How much of its blur the phrase arriving in the field has shed, by how far along its own move it is: nothing
    /// at the start, about a fifth by a quarter of the way, over half at the middle, and all of it at the end. The
    /// cubic is monotonic on 0…1 and passes through the four references of the look.
    static func sharpness(progress: CGFloat) -> CGFloat {
        let p = min(max(progress, 0), 1)
        return min(max(p * (0.3333 + p * (2.2667 - 1.6 * p)), 0), 1)
    }

    /// The blur and opacity the arriving phrase carries at `progress` of its own move: exactly what it had as an
    /// inactive phrase at the start, nothing left at the end.
    static func entrance(progress: CGFloat, blur: CGFloat, opacity: Double) -> Emphasis {
        let sharp = sharpness(progress: progress)
        return Emphasis(
            opacity: opacity + (1 - opacity) * Double(sharp),
            blur: max(0, blur * (1 - sharp))
        )
    }

    /// Frames are measured after wrapping, in the same content coordinate space. Scroll offsets cancel out.
    /// Missing geometry uses the nearest emphasis until layout arrives, never an estimated text height.
    static func emphasis(
        frame: CGRect?, activeFrame: CGRect?, active: Bool, viewportHeight: CGFloat, reading: Bool = false
    ) -> Emphasis {
        if active { return Emphasis(opacity: 1, blur: 0) }
        if reading { return Emphasis(opacity: readingOpacity, blur: 0) }
        var distance: CGFloat = 0
        if let frame, let activeFrame {
            // Upcoming: active bottom to phrase top. Past: the equivalent edge-to-edge gap above it.
            distance = max(0, frame.minY - activeFrame.maxY, activeFrame.minY - frame.maxY)
        }
        let height = viewportHeight.isFinite ? max(viewportHeight, 1) : 1
        let start = height * progressionStart
        let end = height * progressionEnd
        let progress = min(max((distance - start) / max(end - start, 1), 0), 1)
        let smooth = progress * progress * (3 - 2 * progress)
        return Emphasis(
            opacity: min(nearOpacity, max(farOpacity, nearOpacity + (farOpacity - nearOpacity) * Double(smooth))),
            blur: min(maximumBlur, max(minimumBlur, minimumBlur + (maximumBlur - minimumBlur) * smooth))
        )
    }

    /// The mask's bottom band for a viewport `height` points tall, as fractions of it: opaque above `start`, clear at
    /// `end`. The band is a fixed number of points, so a taller viewport shows more phrases rather than a taller haze,
    /// and it never moves with the active phrase, which would fade the lyrics differently from song to song.
    static func bottomFade(height: CGFloat) -> (start: CGFloat, end: CGFloat) {
        let height = max(height, 1)
        let end = max(0, height - bottomFadeClearance)
        let start = max(0, end - bottomFadeLength)
        return (min(start / height, 1), min(end / height, 1))
    }

    /// The ticker the fill and the line clock run on. Display-linked, so a fill moves on every frame the phone
    /// draws: the 60 a second it used capped a 120 Hz display at half its frames, and the fill stepped through a
    /// word instead of crossing it. Never a shorter interval than the phone can draw.
    static let fillInterval = 1.0 / 120

    #if canImport(UIKit)
    static let titleWeight = Font.Weight.bold
    static let artistWeight = Font.Weight.medium
    static let lyricWeight = Font.Weight.heavy

    /// The spring the panel has always moved on, kept for every line-only scroll and for seeks, resumes and layout.
    static var scrollAnimation: Animation {
        .spring(response: scrollResponse, dampingFraction: scrollDamping, blendDuration: scrollBlend)
    }

    /// The one spring a word-timed move is made on: the scroll, every phrase's blur and every phrase's opacity.
    /// Same damping and blend as the scroll, sized so it has arrived as the incoming phrase's fill begins.
    static func transitionAnimation(window: Double) -> Animation {
        .spring(response: transitionResponse(window: window), dampingFraction: scrollDamping, blendDuration: scrollBlend)
    }

    /// One block's own channel of a move: the panel's spring, and its own wait. Both channels of a block use the
    /// panel's spring exactly, so the difference between them is the lag that block's own trajectory has on the panel.
    static func motionAnimation(window: Double, delay: Double = 0) -> Animation {
        .spring(response: transitionResponse(window: window), dampingFraction: scrollDamping, blendDuration: scrollBlend)
            .delay(delay)
    }

    static func lyricFont(scale: CGFloat, typeSize: DynamicTypeSize) -> UIFont {
        UIFontMetrics(forTextStyle: .largeTitle).scaledFont(
            for: UIFont.systemFont(ofSize: fontSize * scale, weight: .heavy),
            compatibleWith: UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(typeSize))
        )
    }

    static func inkInset(scale: CGFloat, typeSize: DynamicTypeSize) -> CGFloat {
        let font = lyricFont(scale: scale, typeSize: typeSize)
        return max(0, font.ascender - font.capHeight)
    }

    static func lineSpacing(scale: CGFloat, typeSize: DynamicTypeSize) -> CGFloat {
        let font = lyricFont(scale: scale, typeSize: typeSize)
        let textScale = font.pointSize / (fontSize * scale)
        return max(0, baselineStep * scale * textScale - font.lineHeight)
    }

    /// Width of the feathered edge of the fill, in points of the rendered phrase.
    static func fillFeather(scale: CGFloat, typeSize: DynamicTypeSize) -> CGFloat {
        fillFeatherWidth * lyricFont(scale: scale, typeSize: typeSize).pointSize / fontSize
    }
    #endif
}
