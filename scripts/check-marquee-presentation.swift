import AppKit
import SwiftUI

/// Actual production views, rendered on macOS. Not an iPhone screenshot or a frame-pacing benchmark.
@main struct CheckMarqueePresentation {
    @MainActor static func main() {
        let titles = [
            "hate that i made you love me", "we can’t be friends (wait for your love)",
            "break up with your girlfriend, i’m bored", "the boy is mine", "Focus", "NASA",
            "get well soon", "Fiebre (Prod. King Doudou)", "日本語の長い曲名と音楽", "한국어 노래 제목",
            "عنوان الأغنية طويل جدًا للاختبار", "cafe\u{301} 🎵 👩🏽‍🚀 (live)", String(repeating: "Long title ", count: 30),
        ]
        for title in titles {
            let host = NSHostingView(rootView: Text(verbatim: title).font(.system(size: 21, weight: .semibold)).fixedSize())
            let textWidth = host.fittingSize.width
            for rtl in [false, true] {
                let model = MarqueeMotion(textWidth: textWidth, viewportWidth: 180, displayScale: 2)
                let rest = pixels(title: title, model: model, sample: .init(), rtl: rtl)
                if model.overflows {
                    let end = pixels(title: title, model: model, sample: .init(distance: model.distance), rtl: rtl)
                    precondition(rest == end, "second copy must exactly replace first, including in RTL: \(title)")
                    let nearEnd = pixels(title: title, model: model, sample: model.sample(at: model.cycleDuration - 0.001), rtl: rtl)
                    let error = zip(rest, nearEnd).map { abs(Int($0) - Int($1)) }.reduce(0, +)
                    precondition(Double(error) / Double(rest.count) < 1, "no pixel flash at wrap")
                    let moving = pixels(title: title, model: model, sample: model.sample(at: 9), rtl: rtl)
                    precondition(moving != rest, "text really moves")
                } else {
                    precondition(rest == pixels(title: title, model: model, sample: model.sample(at: 50), rtl: rtl))
                }
            }
            print("Rendered \(title.prefix(45)): T=\(textWidth)")
        }
        checkMask()
        checkLifecycle()
        print("Production marquee pixels passed: two-copy wrap, both directions, static titles, alpha edges and lifecycle. NOT iOS visual/performance validation.")
    }

    @MainActor static func pixels(title: String, model: MarqueeMotion, sample: MarqueeMotion.Sample, rtl: Bool) -> [UInt8] {
        let view = MarqueeStrip(title: title, size: CGSize(width: 180, height: 32), motion: model, sample: sample, rightToLeft: rtl)
            .font(.system(size: 21, weight: .semibold)).foregroundStyle(.white)
            .environment(\.layoutDirection, rtl ? .rightToLeft : .leftToRight)
            .frame(width: 180, height: 32)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        guard let image = renderer.cgImage else { preconditionFailure("No SwiftUI rendering device") }
        return bytes(image)
    }

    static func bytes(_ image: CGImage) -> [UInt8] {
        var result = [UInt8](repeating: 0, count: image.width * image.height * 4)
        result.withUnsafeMutableBytes { buffer in
            let context = CGContext(data: buffer.baseAddress, width: image.width, height: image.height,
                bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        return result
    }

    @MainActor static func checkMask() {
        for leading in [0.0, 0.5, 1] {
            let renderer = ImageRenderer(content: MarqueeFeather(width: 180, configuration: .init(), leading: leading).frame(width: 180, height: 10))
            renderer.scale = 1
            let data = bytes(renderer.cgImage!)
            func alpha(_ x: Int) -> Int { Int(data[(5 * 180 + x) * 4 + 3]) }
            precondition(alpha(30) == 255 && alpha(150) == 255)
            precondition(alpha(164) > alpha(170) && alpha(170) > alpha(178), "fixed right alpha feather")
            if leading == 0 { precondition(alpha(0) == 255, "first character is not faded while holding") }
            else { precondition(alpha(0) < alpha(6) && alpha(6) < alpha(12)) }
        }
    }

    @MainActor @Observable final class State {
        var title = "we can’t be friends (wait for your love)"
        var song = "one"
        var visible = true
        var scene = ScenePhase.active
        var width: CGFloat = 180
    }

    struct Live: View {
        let state: State
        var body: some View {
            PlayerMarqueeTitle(title: state.title, songID: state.song, isVisible: state.visible,
                configuration: .init(holdDuration: 0.1))
                .font(.system(size: 21, weight: .semibold)).foregroundStyle(.white)
                .frame(width: state.width, height: 32, alignment: .leading)
                .environment(\.scenePhase, state.scene)
        }
    }

    @MainActor static func checkLifecycle() {
        let state = State()
        let host = NSHostingView(rootView: Live(state: state))
        host.frame = CGRect(x: 0, y: 0, width: 180, height: 32)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        window.orderFront(nil)
        func snap(_ delay: Double) -> [UInt8] {
            RunLoop.current.run(until: Date().addingTimeInterval(delay))
            host.layoutSubtreeIfNeeded()
            let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
            host.cacheDisplay(in: host.bounds, to: rep)
            return bytes(rep.cgImage!)
        }
        let early = snap(0.06)
        let later = snap(0.5)
        precondition(early != later, "visible production component starts moving")
        // Reduce Motion is read-only in this macOS SDK; exercise the same suspension via visibility below.
        state.visible = false
        let hidden = snap(0.15)
        precondition(hidden == snap(0.3), "hidden view has no movement")
        state.visible = true
        state.scene = .background
        let background = snap(0.15)
        precondition(background == snap(0.3), "background cancels the cycle")
        state.scene = .active
        state.title = "NASA"
        state.song = "two"
        let short = snap(0.15)
        precondition(short == snap(0.4), "new short song does not inherit old offset")
        state.title = "we can’t be friends (wait for your love)"
        state.width = 1000
        let expanded = snap(0.15)
        precondition(expanded == snap(0.3), "fitting geometry suspends motion")
        window.orderOut(nil)
    }
}
