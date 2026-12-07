import CoreGraphics
import Foundation

/// A failure fit to show, and the sentence for it. The host's own errors are projected into this, so the design can
/// print one without knowing what threw it.
public struct DesignError: Error, Hashable, Sendable, CustomStringConvertible {
    public var message: String

    public init(_ message: String) {
        self.message = message
    }

    public var description: String { message }
}

/// Seconds as the player's labels word them: 3:07, and an hour when there is one.
public enum DesignFormatting {
    public static func duration(_ seconds: Int) -> String {
        let total = max(seconds, 0)
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let rest = total % 60
        if hours > 0 { return String(format: "%d:%02d:%02d", hours, minutes, rest) }
        return String(format: "%d:%02d", minutes, rest)
    }

    /// A count as a row's trailing label: 12 songs, 1 song.
    public static func count(_ count: Int, _ noun: String) -> String {
        "\(count) \(noun)\(count == 1 ? "" : "s")"
    }
}

/// How the design lays a screen out, so its numbers can be checked without a screen. The host supplies the real ones;
/// the defaults are a 430 pt iPhone's.
public struct DesignMetrics: Equatable, Sendable {
    /// 7.5% of a 430 pt phone, as the references measure it.
    public var playerPadding: CGFloat
    public var width: CGFloat
    public var height: CGFloat
    public var safeTop: CGFloat
    public var safeBottom: CGFloat
    /// iPhone Duo, whose hinge can be folded to scrub.
    public var hasHinge: Bool

    public init(
        playerPadding: CGFloat = 32, width: CGFloat = 430, height: CGFloat = 932, safeTop: CGFloat = 59,
        safeBottom: CGFloat = 34, hasHinge: Bool = false
    ) {
        self.playerPadding = playerPadding
        self.width = width
        self.height = height
        self.safeTop = safeTop
        self.safeBottom = safeBottom
        self.hasHinge = hasHinge
    }

    public static let phone = DesignMetrics()
}
