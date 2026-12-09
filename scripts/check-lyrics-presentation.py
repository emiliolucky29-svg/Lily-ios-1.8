#!/usr/bin/env python3
"""Build a macOS pixel probe from the CURRENT production row, motion wrapper and text renderer.
Only engine/environment/UIKit font adapters are replaced. This is not an iOS/device performance test.
"""
from pathlib import Path
import subprocess

root = Path(__file__).resolve().parent.parent
out = root / '.checks'
out.mkdir(exist_ok=True)
source = (root / 'App/Sources/NowPlaying/LyricsPanel.swift').read_text()
row = source[source.index('private struct LyricRow:'):]
block = source[source.index('    private struct BlockMotion<'):source.index('/// Reports only phrase changes')]
readout = (root / 'App/Sources/NowPlaying/LyricsStateReadout.swift').read_text().replace('import YTMCore', '')

adapters = r'''
import AppKit
import SwiftUI

struct Lyrics {
    struct Word { let text: String; let start: Double; let end: Double }
}
struct TestTheme { let onColour = Color.white }
extension EnvironmentValues { @Entry var theme = TestTheme() }
@MainActor @Observable final class TestClock { var time = 9.9; var journey: CGFloat = 1 }
struct Playhead<Content: View>: View {
    let interval: Double
    var held = false
    @ViewBuilder let content: (Double) -> Content
    @Environment(TestClock.self) private var clock
    var body: some View { content(clock.time) }
}
extension View {
    func scaledFont(_ size: CGFloat, weight: Font.Weight = .regular) -> some View { font(.system(size: size, weight: weight)) }
}
extension LyricsLayout {
    static let lyricWeight = Font.Weight.heavy
    static func lyricFont(scale: CGFloat, typeSize: DynamicTypeSize) -> NSFont { .systemFont(ofSize: 34 * scale, weight: .heavy) }
    static func lineSpacing(scale: CGFloat, typeSize: DynamicTypeSize) -> CGFloat { 0 }
    static func fillFeather(scale: CGFloat, typeSize: DynamicTypeSize) -> CGFloat { fillFeatherWidth * scale }
}
'''
layout = (root / 'App/Sources/NowPlaying/LyricsLayout.swift').read_text()
adapters += '\nextension LyricsLayout {\n' + layout[layout.index('    static var scrollAnimation:'):layout.index('    static func lyricFont(')] + '\n}\n'
checks = r'''
@main struct PresentationCheck {
    @MainActor static func main() {
        let clock = TestClock()
        for text in ["AAAA BBBB", "AAAA\nBBBB", "AAAA BBBB AAAA BBBB AAAA BBBB"] {
            let split = text.index(text.startIndex, offsetBy: text.count / 2)
            let words = [Lyrics.Word(text: String(text[..<split]), start: 10, end: 11),
                         Lyrics.Word(text: String(text[split...]), start: 11, end: 12)]
            let plain = capture(clock: clock, text: text, words: words, wave: false)
            let wave = capture(clock: clock, text: text, words: words, wave: true)
            precondition(plain[0] == 0 && wave[0] == 0, "future words must not flash white")
            precondition((plain.last ?? 0) > 100, "finished text contains fully white pixels")
            precondition(plain[3] > 0 && wave[3] > 0, "singing tail remains bright even without current/visual focus")
            for i in plain.indices {
                precondition(abs(plain[i] - wave[i]) < max(30, plain[i] / 12), "wave must not dim the actual filled pixels")
            }
            for i in 2..<plain.count { precondition(plain[i] >= plain[i - 1] - 20, "fill does not lose white pixels as playback advances") }
            print("pixels plain=\(plain), wave=\(wave), characters=\(text.count)")
        }
        checkLive(clock: clock)
        checkLineStagger(clock: clock)
        print("Production SwiftUI row/renderer pixel checks passed on macOS; NOT iPhone visual or frame-pacing validation")
    }

    @MainActor static func row(_ text: String, _ words: [Lyrics.Word], clock: TestClock, wave: Bool) -> some View {
        BlockMotion(journey: wave ? clock.journey : 0, distance: wave ? 120 : 0, wait: 0.05,
            response: 0.35, span: 0.55, depth: 0.49, limit: 23, readout: false,
            content: LyricRow(text: text, words: words, romanised: "", translation: "",
                sharp: false, filling: false, focused: true,
                frame: CGRect(x: 0, y: 100, width: 329, height: 100), activeFrame: .zero,
                viewportHeight: 687, reading: false, scale: 1,
                timing: .init(first: 10, end: 12), observesTime: true,
                preparation: .init(target: 1, start: 9.58, end: 10, destination: 100))
        ).padding(40).frame(width: 409, height: 400).background(.black).environment(clock)
    }

    @MainActor static func capture(clock: TestClock, text: String, words: [Lyrics.Word], wave: Bool) -> [Int] {
        [9.9, 10.0, 10.25, 10.5, 10.75, 11.0, 11.5, 12.0].map { time in
            clock.time = time
            let renderer = ImageRenderer(content: row(text, words, clock: clock, wave: wave))
            renderer.scale = 1
            guard let image = renderer.cgImage else { preconditionFailure("no actual SwiftUI pixels") }
            return bright(image)
        }
    }

    static func bright(_ image: CGImage) -> Int {
        let width = image.width, height = image.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let count = bytes.withUnsafeMutableBytes { buffer -> Int in
            let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            let pixels = buffer.bindMemory(to: UInt8.self)
            return stride(from: 0, to: pixels.count, by: 4).reduce(0) { total, i in total + (pixels[i] > 240 ? 1 : 0) }
        }
        return count
    }

    struct LiveProbe: View {
        let clock: TestClock
        let words: [Lyrics.Word]
        var body: some View { PresentationCheck.row("AAAA BBBB", words, clock: clock, wave: true) }
    }

    @MainActor static func checkLive(clock: TestClock) {
        let words = [Lyrics.Word(text: "AAAA ", start: 10, end: 11), Lyrics.Word(text: "BBBB", start: 11, end: 12)]
        clock.journey = 0
        let host = NSHostingView(rootView: LiveProbe(clock: clock, words: words))
        host.frame = CGRect(x: 0, y: 0, width: 409, height: 400)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        window.orderFront(nil)
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        var samples: [Int] = []
        for tick in 0...30 {
            if tick == 3 || tick == 17 { withAnimation(.linear(duration: 0.55)) { clock.journey += 1 } }
            clock.time = 10 + Double(tick) / 30
            RunLoop.current.run(until: Date().addingTimeInterval(1.0 / 30))
            host.layoutSubtreeIfNeeded()
            guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { preconditionFailure("no bitmap") }
            host.cacheDisplay(in: host.bounds, to: rep)
            guard let image = rep.cgImage else { preconditionFailure("no CGImage") }
            samples.append(bright(image))
        }
        window.orderOut(nil)
        precondition((samples.last ?? 0) > (samples.first ?? 0) + 50)
        precondition(Set(samples).count > 12, "fill visibly advances in the live hosted view")
        print("Live hosted renderer: \(Set(samples).count) distinct pixel counts in 31 samples (not an FPS measurement)")
    }

    /// The production block, handed a line-timed row: the drawn text must travel through the move and come back, which
    /// is the staggered trajectory itself and not a value the panel merely computes. Snapshot rendering of the real
    /// component, not a device frame-pacing test.
    @MainActor static func checkLineStagger(clock: TestClock) {
        var drawn: [Int] = []
        for journey: CGFloat in [1, 1.05, 1.10, 1.18, 1.30, 1.50, 2] {
            let renderer = ImageRenderer(content: lineRow(clock: clock, journey: journey))
            renderer.scale = 1
            guard let image = renderer.cgImage else { preconditionFailure("no actual SwiftUI pixels") }
            drawn.append(topRow(image))
        }
        let rest = drawn.first ?? 0
        let settled = drawn.last ?? 0
        precondition(drawn.allSatisfy { $0 > 0 }, "the line is drawn at every instant of the move")
        precondition(abs(settled - rest) <= 2, "and it is back on its own place when the move is over")
        let widest = drawn.map { abs($0 - rest) }.max() ?? 0
        precondition(widest > 6, "the line-timed block is drawn displaced through the move")
        precondition(widest < 30, "and never by more than the gap allows")
        precondition(Set(drawn.map { abs($0 - rest) }).count > 2, "the travel is graded, not a single step in and out")
        print("Line-timed block, drawn from the production component: \(drawn) (rows), \(widest) pt of travel at most")
    }

    @MainActor static func lineRow(clock: TestClock, journey: CGFloat) -> some View {
        BlockMotion(journey: journey, distance: 120, wait: 0.05, response: 0.35, span: 0.55,
            depth: 0.49, limit: 23, readout: false,
            content: LyricRow(text: "line by line", words: [], romanised: "", translation: "",
                sharp: true, filling: false, focused: false,
                frame: CGRect(x: 0, y: 100, width: 329, height: 41), activeFrame: .zero,
                viewportHeight: 687, reading: false, scale: 1, timing: nil, observesTime: false))
            .padding(40)
            .frame(width: 409, height: 300)
            .background(.black)
            .environment(clock)
    }

    /// The topmost row of pixels the text lights, in the rendered bitmap.
    static func topRow(_ image: CGImage) -> Int {
        let width = image.width, height = image.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        return bytes.withUnsafeMutableBytes { buffer -> Int in
            let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            let pixels = buffer.bindMemory(to: UInt8.self)
            for row in 0..<height {
                for column in 0..<width where pixels[(row * width + column) * 4] > 240 { return row }
            }
            return -1
        }
    }
}
'''
generated = out / 'LyricsPresentation.swift'
generated.write_text(adapters + '\n' + readout + '\n' + block + '\n' + row + '\n' + checks)
paths = ['LyricsLayout.swift', 'LyricsPrediction.swift', 'LyricsSweep.swift', 'LyricsWordState.swift']
subprocess.run(['xcrun', 'swiftc', '-parse-as-library', *[str(root / 'App/Sources/NowPlaying' / p) for p in paths], str(generated), '-o', str(out / 'presentation')], check=True)
subprocess.run([str(out / 'presentation')], check=True)
