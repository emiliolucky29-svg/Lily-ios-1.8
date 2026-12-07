import AppKit
import SwiftUI

/// Reproduces the conditions the iPhone shows and the earlier probes did not: a ScrollView whose content is moved by
/// an animated `scrollTo`, while each row also carries a trajectory of its own. It reads the drawn gap between two
/// consecutive rows frame by frame. With no row trajectory that gap stays exactly the row spacing; with one, the gap
/// must open and close during the move. It is the check the staggered move rests on, and it says nothing about an
/// iPhone beyond what this machine shows.
@main struct CheckLyricsScroll {
    static let rowHeight: CGFloat = 40
    static let spacing: CGFloat = 10
    static let rows = 14
    /// The distance one move carries: four rows, so the third one sits at the anchor after it.
    static let jump = 4

    @MainActor static func main() {
        print("gap between two consecutive rows, in points, frame by frame")
        let plain = sample(.plain)
        let lagged = sample(.lagged)
        print("scroll only:        \(plain.map { Int($0.rounded()) })")
        print("scroll and a lag:   \(lagged.map { Int($0.rounded()) })")
        let resting = rowHeight + spacing
        precondition(plain.allSatisfy { abs($0 - resting) < 1.5 },
            "a plain scroll moves the rows together, as it always did")
        let swing = (lagged.max() ?? 0) - (lagged.min() ?? 0)
        print("the lag moves the rows apart by \(Int(swing)) pt over the move")
        if swing < 2 {
            print("The row's own trajectory is not presented inside an animated scroll on this machine")
        } else {
            print("The row's own trajectory is presented inside an animated scroll on this machine")
        }
        // And with no scroll at all, for contrast: the same trajectory, on its own.
        let alone = sample(.alone)
        print("the lag alone:      \(alone.map { Int($0.rounded()) })")
        precondition((alone.max() ?? 0) - (alone.min() ?? 0) > 2, "the trajectory is real on its own")
    }

    enum Kind {
        /// The plain move: the scroll alone, no row trajectory.
        case plain
        /// The move as the panel makes it: the scroll, and each row's own lag on top.
        case lagged
        /// The lag alone, with the content held still.
        case alone
    }

    @MainActor static func sample(_ kind: Kind) -> [CGFloat] {
        let trigger = Trigger()
        let host = NSHostingView(rootView: Column(trigger: trigger, kind: kind))
        host.frame = CGRect(x: 0, y: 0, width: 260, height: 400)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        window.orderFront(nil)
        for _ in 0..<12 { RunLoop.current.run(until: Date().addingTimeInterval(0.01)); host.layoutSubtreeIfNeeded() }

        var gaps: [CGFloat] = []
        trigger.go = true
        for _ in 0..<40 {
            RunLoop.current.run(until: Date().addingTimeInterval(1.0 / 60))
            host.layoutSubtreeIfNeeded()
            let bands = tops(of: host)
            // The two rows nearest the top of the viewport, whose gap the eye reads as the wave.
            if bands.count >= 2 { gaps.append(bands[1] - bands[0]) }
        }
        window.orderOut(nil)
        return gaps
    }

    /// The top edges of every red row drawn in the hosted view, in points from its top.
    @MainActor static func tops(of host: NSView) -> [CGFloat] {
        let size = host.bounds.size
        guard size.width > 0, size.height > 0,
              let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return [] }
        host.cacheDisplay(in: host.bounds, to: rep)
        let scale = CGFloat(rep.pixelsHigh) / size.height
        var found: [CGFloat] = []
        var inside = false
        for row in 0..<rep.pixelsHigh {
            let red = (stride(from: 6, to: rep.pixelsWide - 6, by: 3).contains { column in
                guard let colour = rep.colorAt(x: column, y: row) else { return false }
                return colour.redComponent > 0.6 && colour.greenComponent < 0.4 && colour.blueComponent < 0.4
            })
            if red, !inside { found.append(CGFloat(row) / scale); inside = true }
            if !red { inside = false }
        }
        return found
    }

    @MainActor final class Trigger: ObservableObject {
        @Published var go = false
    }

    struct Column: View {
        @ObservedObject var trigger: Trigger
        let kind: Kind

        @State private var journey: CGFloat = 0
        @State private var distance: CGFloat = 0

        var body: some View {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: CheckLyricsScroll.spacing) {
                        ForEach(0..<CheckLyricsScroll.rows, id: \.self) { index in
                            Row(fraction: kind == .plain ? 0 : journey, rows: index - CheckLyricsScroll.jump, distance: distance)
                                .id(index)
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
                .onChange(of: trigger.go) { _, _ in
                    guard kind != .alone else {
                        // The lag on its own: no scroll at all.
                        distance = CGFloat(CheckLyricsScroll.jump) * (CheckLyricsScroll.rowHeight + CheckLyricsScroll.spacing)
                        withAnimation(.linear(duration: 0.45)) { journey += 1 }
                        return
                    }
                    distance = CGFloat(CheckLyricsScroll.jump) * (CheckLyricsScroll.rowHeight + CheckLyricsScroll.spacing)
                    if kind == .lagged {
                        withAnimation(.linear(duration: 0.45)) { journey += 1 }
                    }
                    // The panel's own spring: a critically damped move that settles as the next words begin.
                    withAnimation(.spring(response: 0.347, dampingFraction: 1, blendDuration: 0.12)) {
                        proxy.scrollTo(CheckLyricsScroll.jump, anchor: .top)
                    }
                }
            }
        }
    }

    /// One row: a red block, and the lag its own later trajectory has on the panel's.
    struct Row: View, Animatable {
        var fraction: CGFloat
        let rows: Int
        let distance: CGFloat

        var animatableData: CGFloat {
            get { fraction }
            set { fraction = newValue }
        }

        var body: some View {
            Color.red
                .frame(height: CheckLyricsScroll.rowHeight)
                .offset(y: lag)
        }

        private var lag: CGFloat {
            guard rows != 0 else { return 0 }
            let wait = 0.045 * Double(min(abs(rows), 12))
            let time = Double(min(max(fraction, 0), 1)) * 0.45
            return distance * 0.3 * CGFloat(LyricsLag(time: time, delay: wait, response: 0.347))
        }
    }

    /// The same curve the app uses, without its file.
    static func LyricsLag(time: Double, delay: Double, response: Double) -> Double {
        max(0, progress(time, response: response) - progress(time - delay, response: response))
    }

    static func progress(_ time: Double, response: Double) -> Double {
        guard time > 0 else { return 0 }
        let x = 2 * Double.pi / response * time
        return min(1, 1 - (1 + x) * exp(-x))
    }
}
