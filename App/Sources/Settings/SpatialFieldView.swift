import SwiftUI

/// Explanatory artwork only. No microphone, motion, route or audio-render data enters this view.
enum SpatialIllustration: String, CaseIterable {
    case introduction, preparation, stereo, fixed, tracked, complete
}

/// A small, bounded Canvas scene: projected orbital paths behind and in front of a softly lit listening point.
/// Twenty frames per second only while visible and active; accessibility and low-power modes use a still scene.
struct SpatialFieldView: View {
    let stage: SpatialIllustration
    var animated = true

    @Environment(\.theme) private var theme
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var visible = false
    @State private var epoch = Date()

    private var moving: Bool {
        animated && visible && scenePhase == .active && !reduceMotion
            && !ProcessInfo.processInfo.isLowPowerModeEnabled
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20, paused: !moving)) { timeline in
            let time = moving ? timeline.date.timeIntervalSince(epoch) : 0
            Canvas { context, size in
                let painter = SpatialFieldPainter(
                    theme: theme, stage: stage, time: time,
                    strongLines: contrast == .increased, ambient: !reduceTransparency
                )
                painter.draw(in: &context, size: size)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear {
            epoch = Date()
            visible = true
        }
        .onDisappear { visible = false }
    }
}

private struct SpatialFieldPainter {
    let theme: Theme
    let stage: SpatialIllustration
    let time: Double
    let strongLines: Bool
    let ambient: Bool

    private var palette: DiagnosticPalette { DiagnosticPalette(theme: theme) }
    private var drift: Double { sin(time / 18) * 0.065 }

    func draw(in context: inout GraphicsContext, size: CGSize) {
        let center = CGPoint(x: size.width * 0.5, y: size.height * 0.49)
        let radius = min(size.width * 0.43, size.height * 0.49)
        guard radius > 0 else { return }
        if ambient {
            let halo = CGRect(x: center.x - radius * 1.5, y: center.y - radius,
                              width: radius * 3, height: radius * 2)
            context.fill(Path(ellipseIn: halo), with: .radialGradient(
                Gradient(colors: [palette.mist.opacity(theme.isLight ? 0.32 : 0.23), palette.mist.opacity(0)]),
                center: CGPoint(x: center.x - radius * 0.3, y: center.y - radius * 0.2),
                startRadius: 0, endRadius: radius * 1.45
            ))
        }
        if stage == .stereo {
            stereo(in: &context, center: center, radius: radius)
            return
        }
        let count = stage == .complete ? 2 : (stage == .preparation ? 3 : 6)
        // Split each orbit at its depth plane, so the sphere genuinely occludes the rear arcs.
        orbits(in: &context, center: center, radius: radius, count: count, front: false)
        sphere(in: &context, center: center, radius: radius * (stage == .preparation ? 0.36 : 0.46))
        orbits(in: &context, center: center, radius: radius, count: count, front: true)
        if stage == .tracked { listener(in: &context, center: center, radius: radius) }
        if stage == .fixed || stage == .tracked { anchors(in: &context, center: center, radius: radius) }
    }

    private func sphere(in context: inout GraphicsContext, center: CGPoint, radius: CGFloat) {
        let bounds = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
        let path = Path(ellipseIn: bounds)
        context.fill(path, with: .radialGradient(
            Gradient(stops: [
                .init(color: palette.pearl, location: 0),
                .init(color: palette.silver, location: 0.5),
                .init(color: palette.shade, location: 1),
            ]),
            center: CGPoint(x: center.x - radius * 0.42, y: center.y - radius * 0.48),
            startRadius: 0, endRadius: radius * 1.85
        ))
        context.stroke(path, with: .linearGradient(
            Gradient(colors: [palette.pearl, theme.ink.opacity(0.08), palette.mist.opacity(0.5)]),
            startPoint: CGPoint(x: bounds.minX, y: bounds.minY), endPoint: CGPoint(x: bounds.maxX, y: bounds.maxY)
        ), lineWidth: 0.7)
        // A narrow reflective contour, rather than a flat filled circle or a symbol.
        var reflection = Path()
        reflection.addArc(center: center, radius: radius * 0.88,
                          startAngle: .degrees(202), endAngle: .degrees(276), clockwise: false)
        context.stroke(reflection, with: .color(palette.pearl.opacity(0.65)),
                       style: StrokeStyle(lineWidth: 0.65, lineCap: .round))
    }

    private func orbits(in context: inout GraphicsContext, center: CGPoint, radius: CGFloat, count: Int, front: Bool) {
        for orbit in 0..<count {
            let tilt = -0.94 + Double(orbit) * 0.39
            let yaw = 0.38 + Double(orbit) * 0.47
            let scale = 0.78 + Double(orbit % 3) * 0.1
            var path = Path()
            var connected = false
            for sample in 0...96 {
                let angle = Double(sample) / 96 * .pi * 2
                let point = project(angle: angle, tilt: tilt, yaw: yaw, radius: radius * scale, center: center)
                if (point.depth >= 0) == front {
                    if connected { path.addLine(to: point.position) } else { path.move(to: point.position) }
                    connected = true
                } else {
                    connected = false
                }
            }
            let opacity = strongLines ? 0.55 : (front ? 0.29 : 0.11)
            context.stroke(path, with: .color(palette.line.opacity(opacity)), lineWidth: front ? 0.8 : 0.55)
            if stage != .complete {
                // The two listening scenes keep their sources anchored. Only the introductory sculpture drifts.
                let phase = Double(orbit) * 1.91 + (stage == .introduction ? drift : 0)
                let node = project(angle: phase, tilt: tilt, yaw: yaw, radius: radius * scale, center: center)
                if (node.depth >= 0) == front {
                    let r: CGFloat = front ? 2.8 : 1.5
                    let dot = Path(ellipseIn: CGRect(x: node.position.x - r, y: node.position.y - r, width: r * 2, height: r * 2))
                    context.fill(dot, with: .color(palette.line.opacity(front ? 0.65 : 0.23)))
                }
            }
        }
    }

    private func project(angle: Double, tilt: Double, yaw: Double, radius: CGFloat, center: CGPoint)
        -> (position: CGPoint, depth: Double) {
        let motion = stage == .introduction || stage == .preparation ? drift : 0
        let x = cos(angle)
        let y = sin(angle) * cos(tilt + motion)
        let z = sin(angle) * sin(tilt + motion)
        let rx = x * cos(yaw) + z * sin(yaw)
        let rz = -x * sin(yaw) + z * cos(yaw)
        let perspective = 1 / (1 - rz * 0.19)
        return (CGPoint(x: center.x + radius * rx * perspective * 1.26,
                        y: center.y + radius * y * perspective * 0.87), rz)
    }

    private func stereo(in context: inout GraphicsContext, center: CGPoint, radius: CGFloat) {
        for side in [-1.0, 1.0] {
            let source = CGPoint(x: center.x + radius * 0.72 * side, y: center.y)
            for index in 0..<3 {
                let r = radius * (0.32 + Double(index) * 0.17)
                var arc = Path()
                arc.addArc(center: source, radius: r,
                           startAngle: .degrees(side < 0 ? -52 : 128),
                           endAngle: .degrees(side < 0 ? 52 : 232), clockwise: false)
                context.stroke(arc, with: .color(palette.line.opacity(0.28 - Double(index) * 0.065)), lineWidth: 0.8)
            }
            sphere(in: &context, center: source, radius: radius * 0.23)
            context.draw(Text(side < 0 ? "L" : "R").font(.system(size: 11, weight: .medium))
                .foregroundColor(theme.textSecondary), at: CGPoint(x: source.x, y: source.y + radius * 0.48))
        }
    }

    private func anchors(in context: inout GraphicsContext, center: CGPoint, radius: CGFloat) {
        for side in [-1.0, 1.0] {
            let x = center.x + radius * 1.24 * side
            var tick = Path()
            tick.move(to: CGPoint(x: x, y: center.y - 5))
            tick.addLine(to: CGPoint(x: x, y: center.y + 5))
            context.stroke(tick, with: .color(palette.line.opacity(0.45)), lineWidth: 0.8)
        }
    }

    private func listener(in context: inout GraphicsContext, center: CGPoint, radius: CGFloat) {
        var drawing = context
        drawing.translateBy(x: center.x, y: center.y)
        drawing.rotate(by: .degrees(sin(time / 4) * 12))
        let r = radius * 0.16
        let head = Path(ellipseIn: CGRect(x: -r, y: -r * 1.15, width: r * 2, height: r * 2.3))
        drawing.stroke(head, with: .color(palette.line.opacity(0.75)), lineWidth: 1)
        var nose = Path()
        nose.move(to: CGPoint(x: -r * 0.25, y: -r * 1.12))
        nose.addLine(to: CGPoint(x: 0, y: -r * 1.52))
        nose.addLine(to: CGPoint(x: r * 0.25, y: -r * 1.12))
        drawing.stroke(nose, with: .color(palette.line.opacity(0.75)), lineWidth: 1)
        var arc = Path()
        arc.addArc(center: .zero, radius: r * 1.95, startAngle: .degrees(205), endAngle: .degrees(335), clockwise: false)
        drawing.stroke(arc, with: .color(palette.line.opacity(0.45)),
                       style: StrokeStyle(lineWidth: 0.8, lineCap: .round, dash: [2, 4]))
    }
}
