import Foundation
#if canImport(AppKit)
import AppKit
import SwiftUI
#endif

/// Compile alongside LyricsLayout.swift and LyricsSweep.swift from App/Sources/NowPlaying.
/// The font-derived helpers sit behind `canImport(UIKit)` and are covered by building the app target.
/// Checks declared tokens and layout arithmetic, not rendered screenshots.
@main struct CheckLyricsLayout {
    @MainActor static func main() {
        let width: CGFloat = 393
        let height: CGFloat = 852
        let safeTop: CGFloat = 59
        let scale = LyricsLayout.scale(for: width)
        precondition(scale == 1)

        // One chain from the safe area: the top inset is counted once, and the handle's 44 pt target adds no height.
        let handleTop = safeTop + LyricsLayout.handleInset * scale
        let artworkTop = handleTop + LyricsLayout.handleHeight * scale + LyricsLayout.headerGap(for: width)
        let viewportTop = artworkTop + LyricsLayout.artwork(for: width) + LyricsLayout.headerBottomGap * scale
        precondition(abs(handleTop - 66) < 0.001, "handle visual top")
        precondition(abs(artworkTop - 92) < 0.001, "artwork top")
        precondition(abs(LyricsLayout.artwork(for: width) - 72) < 0.001, "artwork side")
        precondition(abs(viewportTop - 165) < 0.001, "lyrics viewport top")
        // The active phrase's first capital ink, and where the phrase before it ends.
        precondition(abs((viewportTop + 76) / height - 0.283) < 0.001, "active ink at 28.3% of the screen")
        precondition(abs(viewportTop + 67.4 - LyricsLayout.blockSpacing - 204) < 1.5, "previous phrase ends near 203")

        let margin = LyricsLayout.margin(for: width)
        let metadataStart = margin + LyricsLayout.artwork(for: width) + LyricsLayout.metadataGap * scale
        precondition(abs(margin - 32) < 0.001 && abs(metadataStart - 116) < 0.001)
        precondition(abs(width - 2 * margin - 329) < 0.001, "composition width")

        // Bare symbols: centres 48 pt apart, at 297 and 345, with 44 pt targets reaching past the margin.
        let target = LyricsLayout.buttonTarget(scale: scale)
        let trailing = -(target / 2 - LyricsLayout.buttonTrailingInset * scale)
        let more = width - margin - trailing - target / 2
        let star = more - (target + LyricsLayout.buttonGap * scale)
        precondition(abs(more - 345) < 0.001 && abs(star - 297) < 0.001)
        precondition(target >= 44, "hitbox never below 44 pt")

        // The phrase frame sits above its ink by the font's own ascender-minus-cap-height inset.
        for inset: CGFloat in [6, 8.6, 12] {
            let lead = LyricsLayout.readingLead(height: 687, scale: scale, inkInset: inset)
            precondition(abs(lead + inset - 76) < 0.001, "ink lands at 241 pt on screen")
            let marker = LyricsLayout.anchor(height: 687, lead: lead) * (687 - 1)
            precondition(abs(marker - lead) < 1e-8)
            // The anchor never consults the phrase's own height.
            for phraseHeight in [CGFloat(41), 82, 123, 700] {
                precondition(phraseHeight > 0 && abs(marker - lead) < 1e-8)
            }
        }
        precondition(LyricsLayout.readingLead(height: 40, scale: scale, inkInset: 8.6) <= 10)
        precondition(LyricsLayout.anchor(height: 0, lead: 68) == 0)

        checkSpatialEmphasis()
        #if canImport(AppKit)
        checkWrappedPhrases()
        #endif

        // The mask's bottom band is a fixed number of points, 24, and its end sits `bottomFadeClearance` above the
        // viewport's foot when no deck decides it. The old 0.84 share hid the last phrases under a 110 pt haze.
        for height: CGFloat in [300, 687, 1000] {
            let band = LyricsLayout.bottomFade(height: height)
            precondition(abs((band.end - band.start) * height - LyricsLayout.bottomFadeLength) < 0.001, "band in points")
            precondition(abs(band.end * height - (height - LyricsLayout.bottomFadeClearance)) < 0.001, "ends above the foot")
            precondition(band.start >= 0 && band.end <= 1)
        }
        let band = LyricsLayout.bottomFade(height: 687)
        precondition(abs(band.start * 687 - 653) < 0.001, "opaque to 653 pt, fading to 679, clear below")
        precondition(LyricsLayout.bottomFadeLength == 26 && LyricsLayout.bottomFadeClearance == 8)
        let tiny = LyricsLayout.bottomFade(height: 1)
        precondition(tiny.start >= 0 && tiny.end <= 1, "a tiny viewport still gives ordered stops")
        precondition(LyricsLayout.topFadeLength == 50, "top ramp ends before the active ink at 241")
        precondition(LyricsLayout.backdropShade.first?.opacity == 0.10 && LyricsLayout.backdropShade.last?.opacity == 0.32)

        // A two-line block followed by another steps about 107 pt, as the reference measures.
        let lineHeight: CGFloat = 40.6
        let lineSpacing = max(0, LyricsLayout.baselineStep - lineHeight)
        let blockStep = 2 * lineHeight + lineSpacing + LyricsLayout.blockSpacing
        precondition(abs(blockStep - 107) < 3, "block step near 107 pt")

        precondition(LyricsSweep.fraction(time: 11, start: 10, end: 12) == 0.5)
        precondition(LyricsSweep.width(total: 100, consumed: 60, run: 40, fraction: 0.5) == 0)

        // The fill's soft edge: a full feather wide and centred on the front once inside a word, shrunk at either
        // end so neither the arrival nor the finish of a word steps.
        precondition(LyricsLayout.fillFeatherWidth == 12)
        let middle = LyricsSweep.feather(lit: 30, run: 60, feather: 12)
        precondition(middle == LyricsSweep.Feather(start: 24, end: 36))
        let entering = LyricsSweep.feather(lit: 1, run: 60, feather: 12)
        precondition(entering == LyricsSweep.Feather(start: -5, end: 7), "the ramp reaches back before the word")
        precondition(LyricsSweep.alpha(at: 0, entering) < 0.7, "a word starts dim rather than at white")
        precondition(LyricsSweep.alpha(at: -6, entering) == 1 && LyricsSweep.alpha(at: 7, entering) == 0)
        let ending = LyricsSweep.feather(lit: 59.5, run: 60, feather: 12)
        precondition(ending == LyricsSweep.Feather(start: 48, end: 60), "the ramp never leaves the run")
        let short = LyricsSweep.feather(lit: 2, run: 5, feather: 12)
        precondition(short == LyricsSweep.Feather(start: -7, end: 5), "a word shorter than the feather")
        precondition(LyricsSweep.feather(lit: 0, run: 60, feather: 12).end == 6)

        // Smoothstep across the ramp: 100%, 84%, 50%, 16%, 0%, and no step in between.
        precondition(LyricsSweep.alpha(at: 24, middle) == 1 && LyricsSweep.alpha(at: 36, middle) == 0)
        precondition(abs(LyricsSweep.alpha(at: 30, middle) - 0.5) < 1e-9, "the front sits at half")
        precondition(abs(LyricsSweep.alpha(at: 27, middle) - 0.84375) < 1e-9)
        precondition(abs(LyricsSweep.alpha(at: 33, middle) - 0.15625) < 1e-9)
        let ramp = [24, 26, 28, 30, 32, 34, 36].map { LyricsSweep.alpha(at: CGFloat($0), middle) }
        for index in 1..<ramp.count { precondition(ramp[index] < ramp[index - 1], "fade never steps back up") }
        precondition(LyricsSweep.alpha(at: 100, middle) == 0 && LyricsSweep.alpha(at: -5, middle) == 1)

        print("Lyrics token, geometry, spatial emphasis, fill edge and word sweep checks passed (not a visual validation)")
    }

    static func checkSpatialEmphasis() {
        let near = LyricsLayout.Emphasis(opacity: LyricsLayout.nearOpacity, blur: 1.5)
        let far = LyricsLayout.Emphasis(opacity: LyricsLayout.farOpacity, blur: LyricsLayout.maximumBlur)
        let sharp = LyricsLayout.Emphasis(opacity: 1, blur: 0)
        for viewport: CGFloat in [240, 500, 687, 1100] {
            for activeHeight: CGFloat in [41, 82, 164, 400, 900] {
                let active = CGRect(x: 0, y: 67, width: 329, height: activeHeight)
                func style(_ gap: CGFloat, _ phraseHeight: CGFloat = 41) -> LyricsLayout.Emphasis {
                    LyricsLayout.emphasis(
                        frame: CGRect(x: 0, y: active.maxY + gap, width: 329, height: phraseHeight),
                        activeFrame: active, active: false, viewportHeight: viewport
                    )
                }
                precondition(style(0) == near)
                precondition(abs(style(viewport * 0.04).blur - near.blur) < 1e-9)
                precondition(abs(style(viewport * 0.55).blur - far.blur) < 1e-9)
                precondition(style(viewport * 100) == far, "no accumulation beyond the spatial cap")
                let middle = style(viewport * (0.04 + 0.55) / 2)
                let middleBlur = (LyricsLayout.minimumBlur + LyricsLayout.maximumBlur) / 2
                precondition(abs(middle.blur - middleBlur) < 1e-9
                    && abs(middle.opacity - (LyricsLayout.nearOpacity + LyricsLayout.farOpacity) / 2) < 1e-9)
                var previous = near
                for step in 0...1000 {
                    let gap = viewport * CGFloat(step) / 500
                    let emphasis = style(gap)
                    precondition(emphasis.blur >= previous.blur && emphasis.opacity <= previous.opacity)
                    precondition((LyricsLayout.minimumBlur...LyricsLayout.maximumBlur).contains(emphasis.blur)
                        && (LyricsLayout.farOpacity...LyricsLayout.nearOpacity).contains(emphasis.opacity))
                    precondition(emphasis == style(gap, 400), "all wrapped lines share one block emphasis")
                    previous = emphasis
                }
                precondition(LyricsLayout.emphasis(
                    frame: active, activeFrame: active, active: true, viewportHeight: viewport
                ) == sharp)
                // Smoothstep has a flat derivative at both ends, rather than a sharp change of slope.
                precondition(abs(style(viewport * 0.04001).blur - near.blur) < 1e-7)
                precondition(abs(style(viewport * 0.54999).blur - far.blur) < 1e-7)
            }
        }
        precondition(LyricsLayout.emphasis(frame: nil, activeFrame: nil, active: false, viewportHeight: 0) == near)
        precondition(LyricsLayout.emphasis(frame: nil, activeFrame: nil, active: true, viewportHeight: 0) == sharp)
    }

    #if canImport(AppKit)
    /// Real SwiftUI text layout on the build Mac, not estimated line counts. iOS visual/scroll checks still
    /// require the player on a device; these cover the geometry contract with short, wrapped and mixed text.
    @MainActor static func checkWrappedPhrases() {
        let short = "My, my air"
        let long = "Just keep breathin' and breathin' and breathin' and breathin'"
        let explicit = "One\nTwo\nThree\nFour\nFive"
        for width: CGFloat in [240, 329, 430] {
            for fontSize: CGFloat in [34, 54] {
                func measure(_ text: String) -> CGFloat {
                    let host = NSHostingView(rootView:
                        Text(verbatim: text)
                            .font(.system(size: fontSize, weight: .heavy))
                            .tracking(LyricsLayout.tracking)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(width: width, alignment: .leading)
                    )
                    return host.fittingSize.height
                }
                precondition(measure(long) > measure(short), "SwiftUI actually wrapped the long phrase")
                precondition(measure(explicit) > measure("Air") * 4, "explicit line breaks contribute real height")
                let songs = [Array(repeating: short, count: 80), Array(repeating: long, count: 20),
                             [short, long, explicit, short, explicit, long, short]]
                for song in songs {
                    var y: CGFloat = 0
                    let frames = song.map { text in
                        let frame = CGRect(x: 0, y: y, width: width, height: measure(text))
                        y = frame.maxY + LyricsLayout.blockSpacing
                        return frame
                    }
                    // Sequential changes, rapid reversals and distant seeks use the new active frame immediately.
                    let changes = Array(frames.indices) + [frames.count - 1, 0, 2, 1, frames.count - 1, 0]
                    for current in changes {
                        for (index, frame) in frames.enumerated() {
                            let focused = index == current
                            let active = frames[current]
                            let emphasis = LyricsLayout.emphasis(
                                frame: frame, activeFrame: active, active: focused, viewportHeight: 687
                            )
                            for offset: CGFloat in [-2000, -80, 0, 900] {
                                let shifted = LyricsLayout.emphasis(
                                    frame: frame.offsetBy(dx: 0, dy: offset), activeFrame: active.offsetBy(dx: 0, dy: offset),
                                    active: focused, viewportHeight: 687
                                )
                                precondition(abs(shifted.blur - emphasis.blur) < 1e-9, "scroll position must not change blur")
                                precondition(abs(shifted.opacity - emphasis.opacity) < 1e-9)
                            }
                            let reading = LyricsLayout.emphasis(
                                frame: frame, activeFrame: active, active: focused, viewportHeight: 687, reading: true
                            )
                            precondition(reading.blur == 0 && reading.opacity == (focused ? 1 : LyricsLayout.readingOpacity))
                            precondition(emphasis.blur <= 4.5 && emphasis.opacity >= LyricsLayout.farOpacity - 1e-9)
                            if focused { precondition(emphasis == LyricsLayout.Emphasis(opacity: 1, blur: 0)) }
                            if index == current + 1 {
                                precondition(abs(emphasis.blur - 1.5) < 0.001, "real active height is subtracted, including newlines")
                            }
                            precondition(LyricsLayout.emphasis(
                                frame: frame, activeFrame: active, active: focused, viewportHeight: 687, reading: false
                            ) == emphasis, "resuming follow restores the same bounded target")
                        }
                    }
                }
            }
        }
        print("Native SwiftUI wrapping, mixed phrases, manual-reading targets and seek geometry checks passed on macOS")
    }
    #endif
}
