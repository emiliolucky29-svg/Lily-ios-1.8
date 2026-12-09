import AppKit
import SwiftUI

/// Compile on the build Mac with `swiftc -parse-as-library` and run: it lays real SwiftUI rows out in a hosted view and
/// reads back the frames their readers publish. It exists for one question the staggered move rests on: a block's carried
/// shift is visual only, so the frame its reader publishes, and the marker the scroll targets, keep the layout's place.
/// It says nothing about how the move looks on an iPhone.
@main struct CheckLyricsCarry {
    static let shift: CGFloat = 24
    static let rowHeight: CGFloat = 40
    static let spacing: CGFloat = 10

    @MainActor static func main() {
        let after = measure { index, row in
            // The shape the panel uses: the shift sits inside the marker and the reader.
            row.offset(y: index == 1 ? shift : 0)
                .overlay(alignment: .top) { Color.clear.frame(height: 1) }
                .background { reader(index) }
        }
        let before = measure { index, row in
            // The other way round, for contrast: a reader inside the shift measures the displacement itself.
            row.background { reader(index) }
                .offset(y: index == 1 ? shift : 0)
        }
        let middle = rowHeight + spacing
        let bottom = 2 * (rowHeight + spacing)
        for (name, frames) in [("reader inside the shift", before), ("the panel's order", after)] {
            precondition(frames[0]?.minY == 0, "\(name): the first row stays on its place")
            precondition(frames[2]?.minY == bottom, "\(name): the last row stays on its place")
            precondition(frames[1] != nil, "\(name): the shifted row publishes a frame")
            print("\(name): first \(frames[0]?.minY ?? -1), shifted \(frames[1]?.minY ?? -1), last \(frames[2]?.minY ?? -1)")
        }
        precondition(after[1]?.minY == middle, "the shift is visual only: the reader keeps the layout's place")
        precondition(after[1]?.height == rowHeight, "the shift changes no height")
        precondition(before[1]?.minY == middle + shift, "a reader inside the shift would measure the displacement")
        print("Staggered block shift: stays visual; frames and markers keep the layout's own place")
        checkMotion()
    }

    // MARK: - The wave itself

    /// Plays one move in a hosted window and reads the block's drawn position frame by frame. It compares the ways
    /// SwiftUI can carry an independent trajectory, and then plays the panel's own block — its own arithmetic, its own
    /// tokens — for the rows near the arriving phrase. It says nothing about an iPhone.
    @MainActor static func checkMotion() {
        let single = sample(.single, delay: 0)
        print("one animated channel: \(single.map { Int($0.rounded()) })")
        guard let reach = single.max(), reach > 40 else {
            print("The hosted view does not run animations here, so the wave cannot be measured on this machine")
            return
        }
        let chained = sample(.chained, delay: 0.12)
        let nested = sample(.nested, delay: 0.12)
        print("two channels, chained updates: \(chained.map { Int($0.rounded()) })")
        print("two channels, nested scopes: \(nested.map { Int($0.rounded()) })")
        // Two state changes made in one update, or chained through onChange, are run on one animation: the difference
        // cancels and there is no wave at all. That is what the keyframed channel is for.
        precondition((chained.max() ?? 0) < 2 && (nested.max() ?? 0) < 2,
            "two animated springs on one view still move a block as one slab")

        // The panel's own block, for the rows around the arriving phrase.
        let window = 0.42
        let style = LyricsLayout.Wave.standard
        let room = window * style.roomShare
        for rows in [0, 1, 2, 3] {
            let wait = LyricsLayout.stagger(rows: rows, window: window, room: room, wave: style)
            let curve = wave(rows: rows, window: window, room: room, style: style)
            let peak = curve.max() ?? 0
            print("row \(rows): waits \(Int((wait * 1000).rounded())) ms, trails up to \(Int(peak.rounded())) pt, ends at \(Int((curve.last ?? 0).rounded())) pt")
            precondition(curve.allSatisfy { $0 >= -2 }, "row \(rows): a block only ever trails")
            precondition(peak <= limit(style) + 2, "row \(rows): never closes the gap to the block below it")
            precondition(abs(curve.last ?? 0) < 3, "row \(rows): back on its own place when the move is over")
        }
        precondition((wave(rows: 0, window: window, room: room, style: style).max() ?? 0) < 2,
            "the arriving phrase does not lag: it is in place when its own words light up")
        let near = wave(rows: 1, window: window, room: room, style: style).max() ?? 0
        let far = wave(rows: 3, window: window, room: room, style: style).max() ?? 0
        precondition(far > 8, "the wave is visible, not a token displacement")
        precondition(far > near + 2, "the wave grades with distance")
        // A line-timed move: the same block, on the reactive window a short gap leaves. Shorter in time, never smaller
        // in kind, and still on its own place when the move is over.
        let tight = LyricsLayout.reactiveWindow(gap: 0.6)
        print("reactive window for a 0.6 s gap: \(Int((tight * 1000).rounded())) ms")
        for rows in [1, 3] {
            let curve = wave(rows: rows, window: tight, room: tight * style.roomShare, style: style)
            let peak = curve.max() ?? 0
            print("row \(rows) of a line-timed move: trails up to \(Int(peak.rounded())) pt, ends at \(Int((curve.last ?? 0).rounded())) pt")
            precondition(peak > 6, "the cascade is there, not a token displacement")
            precondition(peak <= limit(style) + 2, "and it never closes the gap")
            precondition(abs(curve.last ?? 0) < 3, "and it is over when the move is")
        }
        precondition(
            LyricsLayout.stagger(rows: 4, window: tight, room: tight * style.roomShare, wave: style)
                < LyricsLayout.stagger(rows: 4, window: window, room: room, wave: style),
            "a fast line-timed move compresses its waits")
        // A block's curve follows the values it is handed after the view has appeared: the lag is computed while it
        // runs, so nothing is captured when the row first appears.
        let following = following()
        print("second move: \(Int(following.wide.rounded())) pt then \(Int(following.narrow.rounded())) pt")
        precondition(following.narrow < following.wide * 0.6,
            "an animatable block follows the values it is handed while it runs")
    }

    /// The gap the panel allows a block to trail, in points: the smooth limit `BlockMotion` applies.
    static func limit(_ style: LyricsLayout.Wave) -> CGFloat {
        LyricsLayout.blockSpacing * style.gapShare
    }

    /// The distance and the wait a block is handed. They change between moves on purpose: a curve built into a
    /// timeline when the view first appeared would replay the first values, while a lag computed while the view runs
    /// follows the last ones.
    nonisolated(unsafe) static var KeyedDistance: CGFloat = 80
    nonisolated(unsafe) static var KeyedWait: Double = 0.045

    /// A block's peak over two moves: the first worth 80 pt, the second 24 pt, with the same view all along.
    @MainActor static func following() -> (wide: CGFloat, narrow: CGFloat) {
        KeyedDistance = 80
        let first = sample(.live, delay: 0)
        KeyedDistance = 24
        let second = sample(.live, delay: 0)
        return (first.max() ?? 0, second.max() ?? 0)
    }

    /// The panel's block for one row, played on this machine: one line step of distance, the row's own wait, the
    /// panel's spring, and the gap the wave may never close.
    @MainActor static func wave(rows: Int, window: Double, room: Double, style: LyricsLayout.Wave) -> [CGFloat] {
        KeyedWait = LyricsLayout.stagger(rows: rows, window: window, room: room, wave: style)
        KeyedDistance = LyricsLayout.baselineStep + LyricsLayout.blockSpacing
        KeyedStyle = style
        return sample(.live, delay: 0)
    }

    nonisolated(unsafe) static var KeyedStyle: LyricsLayout.Wave = .standard

    /// How long the slowest block of the move under way is still travelling.
    static var KeyedSpan: Double {
        max(KeyedWait + LyricsLayout.transitionResponse(window: 0.42), 0.1)
    }

    enum Kind {
        case single
        case chained
        case nested
        case live
    }

    /// One block as an animatable view: a linear clock runs, and the lag is computed from it every frame, from the
    /// block's values as they are then, exactly as `BlockMotion` does. Nothing is captured when it first appears.
    struct Lag<Content: View>: View, Animatable {
        var fraction: CGFloat
        let distance: CGFloat
        let wait: Double
        let response: Double
        let span: Double
        let style: LyricsLayout.Wave
        let content: Content

        var animatableData: CGFloat {
            get { fraction }
            set { fraction = newValue }
        }

        var body: some View {
            content.offset(y: lag)
        }

        private var lag: CGFloat {
            guard wait > 0, distance > 0 else { return 0 }
            let time = Double(min(max(fraction, 0), 1)) * span
            let raw = distance * style.depth * CGFloat(
                LyricsLayout.lag(time: time, delay: wait, response: response)
            )
            let limit = LyricsLayout.blockSpacing * style.gapShare
            return limit * CGFloat(tanh(Double(raw / limit)))
        }
    }

    /// Renders the block every frame of one move and returns its drawn displacement from its resting place, in points.
    @MainActor static func sample(_ kind: Kind, delay: Double) -> [CGFloat] {
        let trigger = Trigger()
        let size = CGSize(width: 120, height: 220)
        let host = NSHostingView(rootView: Marker(trigger: trigger, kind: kind, delay: delay))
        host.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        window.orderFront(nil)
        host.layoutSubtreeIfNeeded()
        for _ in 0..<10 { RunLoop.current.run(until: Date().addingTimeInterval(0.01)); host.layoutSubtreeIfNeeded() }
        // Its resting place, measured before the move starts: every sample is read against this.
        guard let rest = top(of: host) else {
            window.orderOut(nil)
            return []
        }

        var drawn: [CGFloat] = []
        trigger.travel = 80
        trigger.token = 1
        for _ in 0..<60 {
            RunLoop.current.run(until: Date().addingTimeInterval(1.0 / 60))
            host.layoutSubtreeIfNeeded()
            if let top = top(of: host) { drawn.append(top - rest) }
        }
        window.orderOut(nil)
        return drawn
    }

    /// The top edge of the coloured block, in points from the top of the hosted view.
    @MainActor static func top(of host: NSView) -> CGFloat? {
        let size = host.bounds.size
        guard size.width > 0, size.height > 0,
              let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return nil }
        host.cacheDisplay(in: host.bounds, to: rep)
        let scale = CGFloat(rep.pixelsHigh) / size.height
        for row in 0..<rep.pixelsHigh {
            for column in stride(from: 0, to: rep.pixelsWide, by: 2) {
                guard let colour = rep.colorAt(x: column, y: row) else { continue }
                if colour.redComponent > 0.6, colour.greenComponent < 0.4, colour.blueComponent < 0.4 {
                    return CGFloat(row) / scale
                }
            }
        }
        return nil
    }

    @MainActor final class Trigger: ObservableObject {
        @Published var travel: CGFloat = 0
        @Published var token = 0
    }

    /// The panel's block, in miniature: one spring, in the arrangement under test.
    struct Marker: View {
        @ObservedObject var trigger: Trigger
        let kind: Kind
        let delay: Double

        @State private var lead: CGFloat = 0
        @State private var trail: CGFloat = 0
        @State private var phase: CGFloat = 0

        var body: some View {
            switch kind {
            case .single:
                column
                    .offset(y: lead)
                    .onChange(of: trigger.token) { _, _ in
                        withAnimation(spring) { lead = trigger.travel }
                    }
            case .chained:
                column
                    .offset(y: lead - trail)
                    .onChange(of: trigger.token) { _, _ in
                        withAnimation(spring) { lead = trigger.travel }
                    }
                    .onChange(of: lead) { _, now in
                        withAnimation(spring.delay(delay)) { trail = now }
                    }
            case .nested:
                column
                    .offset(y: lead)
                    .animation(spring.delay(delay), value: lead)
                    .offset(y: -trail)
                    .animation(spring, value: trail)
                    .onChange(of: trigger.token) { _, _ in
                        lead = trigger.travel
                        trail = trigger.travel
                    }
            case .live:
                // The block as it is in the app: one linear clock, and the lag computed from it while it runs, from
                // whatever the block's values are at that moment.
                Lag(
                    fraction: phase, distance: CheckLyricsCarry.KeyedDistance, wait: CheckLyricsCarry.KeyedWait,
                    response: LyricsLayout.transitionResponse(window: 0.42),
                    span: CheckLyricsCarry.KeyedSpan, style: CheckLyricsCarry.KeyedStyle, content: column
                )
                .onChange(of: trigger.token) { _, _ in
                    withAnimation(.linear(duration: CheckLyricsCarry.KeyedSpan)) { phase += 1 }
                }
            }
        }

        static var span: Double { CheckLyricsCarry.KeyedSpan }

        private var column: some View {
            VStack(spacing: 0) {
                Color.clear.frame(height: 90)
                Color.red.frame(width: 60, height: 40)
                Color.clear
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }

        private var spring: Animation { .spring(response: 0.35, dampingFraction: 1, blendDuration: 0.12) }
    }

    struct Frames: PreferenceKey {
        static let defaultValue: [Int: CGRect] = [:]
        static func reduce(value: inout [Int: CGRect], nextValue: () -> [Int: CGRect]) {
            value.merge(nextValue(), uniquingKeysWith: { _, new in new })
        }
    }

    @MainActor static func reader(_ index: Int) -> some View {
        GeometryReader { geometry in
            Color.clear.preference(key: Frames.self, value: [index: geometry.frame(in: .named("content"))])
        }
    }

    /// Hosts a column of identical rows, lets SwiftUI lay it out, and reads the frames its readers published.
    @MainActor static func measure(@ViewBuilder _ row: @escaping (Int, AnyView) -> some View) -> [Int: CGRect] {
        var published: [Int: CGRect] = [:]
        let content = VStack(alignment: .leading, spacing: spacing) {
            ForEach(0..<3, id: \.self) { index in
                row(index, AnyView(Color.gray.frame(width: 200, height: rowHeight)))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .coordinateSpace(name: "content")
        .onPreferenceChange(Frames.self) { published = $0 }
        let host = NSHostingView(rootView: content)
        host.frame = CGRect(x: 0, y: 0, width: 300, height: 300)
        host.layoutSubtreeIfNeeded()
        for _ in 0..<40 {
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
            host.layoutSubtreeIfNeeded()
        }
        return published
    }
}
