import SwiftUI

/// Only the expanded player's title uses this. Font, tracking, colour and button actions stay with the caller.
struct PlayerMarqueeTitle: View {
    let title: String
    let songID: String
    var isVisible = true
    var configuration = MarqueeMotion.Configuration()

    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.layoutDirection) private var direction
    @Environment(\.locale) private var locale

    private struct Identity: Hashable {
        let song: String
        let title: String
        let typeSize: DynamicTypeSize
        let direction: LayoutDirection
        let locale: String
    }

    var body: some View {
        // The original single-line Text negotiates width/height with the metadata stack. The overlay cannot enlarge it.
        Text(verbatim: title)
            .lineLimit(1)
            .hidden()
            .overlay {
                GeometryReader { geometry in
                    MarqueeViewport(title: title, size: geometry.size, isVisible: isVisible, configuration: configuration)
                        .id(Identity(song: songID, title: title, typeSize: typeSize, direction: direction, locale: locale.identifier))
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: title))
    }
}

private struct MarqueeViewport: View {
    let title: String
    let size: CGSize
    let isVisible: Bool
    let configuration: MarqueeMotion.Configuration

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.displayScale) private var displayScale
    @Environment(\.layoutDirection) private var direction
    @State private var measured: CGSize = .zero
    @State private var appeared = false
    @State private var epoch: ContinuousClock.Instant?
    @State private var runningKey: RunKey?
    @State private var scrolling = false

    private struct RunKey: Equatable {
        let motion: MarqueeMotion
        let height: CGFloat
        let allowed: Bool
    }

    private var motion: MarqueeMotion {
        MarqueeMotion(textWidth: measured.width, viewportWidth: size.width, displayScale: displayScale, configuration: configuration)
    }

    private var key: RunKey {
        RunKey(motion: motion, height: measured.height, allowed: appeared && isVisible && scenePhase == .active && !reduceMotion && motion.overflows)
    }

    private var label: some View {
        Text(verbatim: title).lineLimit(1).fixedSize(horizontal: true, vertical: false)
    }

    var body: some View {
        let currentKey = key
        let active = currentKey.allowed && runningKey == currentKey
        Group {
            if measured.width > 0 {
                TimelineView(.animation(paused: !active || !scrolling)) { _ in
                    let sample = active ? motion.sample(at: elapsed) : MarqueeMotion.Sample()
                    MarqueeStrip(title: title, size: size, motion: motion, sample: sample, rightToLeft: direction == .rightToLeft)
                }
            } else {
                // Before the measurement callback, SwiftUI itself chooses the fitting version. Never flash ellipses
                // or feather a short title, even on the first layout pass.
                ViewThatFits(in: .horizontal) {
                    label
                    label.frame(width: size.width, alignment: .leading)
                        .mask { MarqueeFeather(width: size.width, configuration: configuration, leading: 0, rightToLeft: direction == .rightToLeft) }
                }
                .frame(width: size.width, height: size.height, alignment: .leading)
            }
        }
        .background(alignment: .leading) {
            label.hidden()
                .onGeometryChange(for: CGSize.self) { $0.size } action: { measured = $0 }
        }
        .accessibilityHidden(true)
        // Offset and mask samples never inherit the surrounding player's spring or song-change animation.
        .transaction { $0.animation = nil; $0.disablesAnimations = true }
        .onAppear { appeared = true }
        .onDisappear { appeared = false; epoch = nil; scrolling = false }
        .task(id: currentKey) { await run(currentKey) }
    }

    private var elapsed: Double {
        guard let epoch else { return 0 }
        let duration = epoch.duration(to: .now).components
        return Double(duration.seconds) + Double(duration.attoseconds) / 1e18
    }

    private func run(_ key: RunKey) async {
        epoch = nil
        scrolling = false
        runningKey = key
        guard key.allowed else { return }
        let origin = ContinuousClock.now
        epoch = origin
        do {
            while !Task.isCancelled {
                let sample = key.motion.sample(at: elapsed)
                scrolling = sample.scrolling
                guard let boundary = sample.nextBoundary else { return }
                // Absolute deadlines: callback latency cannot accumulate drift. Two wakes per cycle, none per frame.
                try await ContinuousClock().sleep(until: origin.advanced(by: .seconds(boundary)))
                try Task.checkCancellation()
            }
        } catch {
            // A new identity/geometry/visibility owns the state now; an obsolete task must not write it.
        }
    }
}

/// The same production drawing is exercised by the deterministic macOS pixel probe.
struct MarqueeStrip: View {
    let title: String
    let size: CGSize
    let motion: MarqueeMotion
    let sample: MarqueeMotion.Sample
    var rightToLeft = false

    var body: some View {
        ZStack(alignment: .leading) {
            copy
            if motion.overflows {
                copy.offset(x: (rightToLeft ? -1 : 1) * motion.distance)
            }
        }
        .offset(x: (rightToLeft ? 1 : -1) * sample.distance)
        .frame(width: size.width, height: size.height, alignment: .leading)
        .mask {
            if motion.overflows {
                MarqueeFeather(width: size.width, configuration: motion.configuration, leading: sample.leadingFade, rightToLeft: rightToLeft)
            } else {
                Rectangle()
            }
        }
        .accessibilityHidden(true)
    }

    private var copy: some View {
        Text(verbatim: title).lineLimit(1).fixedSize(horizontal: true, vertical: false)
    }
}

/// Fixed viewport alpha, not a coloured overlay. Physical ends are mirrored without reversing characters.
struct MarqueeFeather: View {
    let width: CGFloat
    let configuration: MarqueeMotion.Configuration
    let leading: Double
    var rightToLeft = false

    var body: some View {
        let start = min(0.5, max(0, configuration.leadingFadeLength) / max(1, width))
        let end = min(0.5, max(0, configuration.trailingFadeLength) / max(1, width))
        LinearGradient(stops: [
            .init(color: .white.opacity(1 - leading), location: 0),
            .init(color: .white, location: start),
            .init(color: .white, location: 1 - end),
            .init(color: .clear, location: 1),
        ], startPoint: UnitPoint(x: rightToLeft ? 1 : 0, y: 0.5), endPoint: UnitPoint(x: rightToLeft ? 0 : 1, y: 0.5))
        // Coordinates above are physical; do not let an RTL environment mirror them a second time.
        .environment(\.layoutDirection, .leftToRight)
    }
}
