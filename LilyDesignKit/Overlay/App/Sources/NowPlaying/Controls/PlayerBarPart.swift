import SwiftUI

/// One part of the player's bar, drawn as a path rather than laid out. Nothing about the bar changes its layout, so
/// a touch only ever animates a drawing: the capsule's thickness, its little widening and how far each part runs all
/// live inside the path. A control pressed a hundred times a session must do nothing more.
///
/// The shape is the player's own: round at the track's two ends, and a straight vertical edge where what has been
/// played meets what is left, which a mask used to give it and this gives without one.
nonisolated struct PlayerBarPart: Shape {
    /// Which part of the bar this is: the track behind everything, what is downloaded and not yet heard, and what
    /// has been played.
    enum Kind: Equatable {
        case track
        case buffered(Double)
        case played(Double)
    }

    let kind: Kind
    /// From 0 to 1: how far the bar has opened under the finger.
    var open: CGFloat
    /// The capsule's thickness at rest, which the opening multiplies.
    let rest: CGFloat

    var animatableData: CGFloat {
        get { open }
        set { open = newValue }
    }

    func path(in rect: CGRect) -> Path {
        guard rect.width > 0, rect.height > 0, rest > 0, rest.isFinite else { return Path() }
        // A drawing can be asked for anything; nothing that is not a number ever becomes a path.
        let opened = open.isFinite ? min(max(open, 0), 1) : 0
        let thickness = PlayerSlider.height(rest: rest, active: true)
        let held = rest + (thickness - rest) * opened
        let length = rect.width * (1 + (PlayerSlider.widthScale - 1) * opened)
        guard length.isFinite, held.isFinite else { return Path() }
        // The bar as it is now: a little thicker, a little wider, and centred on the room it is given, so it opens
        // from its own middle and never moves under the finger.
        let bar = CGRect(
            x: rect.midX - length / 2, y: rect.midY - held / 2, width: length, height: held
        )
        switch kind {
        case .track:
            return Self.capsule(bar)
        case .buffered(let fraction), .played(let fraction):
            let run = PlayerSlider.clamp(fraction)
            guard run > 0 else { return Path() }
            // All of it is the track itself, both ends round.
            guard run < 1 else { return Self.capsule(bar) }
            return Self.part(bar, of: run)
        }
    }

    /// The whole bar: both ends round. A circular corner a half-height deep is exactly the capsule's own end, where
    /// the continuous style would leave it a shade boxy at this size.
    private static func capsule(_ rect: CGRect) -> Path {
        let radius = radius(rect)
        return Path(roundedRect: rect, cornerSize: CGSize(width: radius, height: radius), style: .circular)
    }

    /// One part of it: the track's own outline, cut by a straight vertical edge where the part ends. The end is
    /// straight at every value — a second into a song is a sliver between the track's rounded border and that edge,
    /// never a dot of its own — and the leading end is the very border it shares with the track.
    private static func part(_ bar: CGRect, of fraction: Double) -> Path {
        let outline = capsule(bar).cgPath
        let run = CGRect(x: bar.minX, y: bar.minY, width: bar.width * fraction, height: bar.height)
        return Path(outline.intersection(CGPath(rect: run, transform: nil)))
    }

    private static func radius(_ rect: CGRect) -> CGFloat {
        max(0, min(rect.height / 2, rect.width / 2))
    }
}
