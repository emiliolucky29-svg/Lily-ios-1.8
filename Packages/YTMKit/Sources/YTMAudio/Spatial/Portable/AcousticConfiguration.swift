import Foundation

/// How much of the measured room the stage keeps. These are experimental acoustic candidates for Sound Lab, not presets:
/// the measured response is the reference, and the others trade part of its late field for clarity.
public enum AcousticDepth: String, CaseIterable, Sendable {
    /// The payload itself: no window, no gain, nothing removed.
    case measured
    /// The direct arrival intact, the early reflections under it and the late field well under.
    case directHeavy
    /// A moderate reduction of the early reflections and the late field, so the room stays present.
    case balanced
    /// The direct arrival intact, most of the late field removed: the smallest room Lily can render.
    case ambienceReduced

    public var name: String {
        switch self {
        case .measured: "Measured room"
        case .directHeavy: "Direct heavy"
        case .balanced: "Balanced room"
        case .ambienceReduced: "Reduced ambience"
        }
    }

    public var detail: String {
        switch self {
        case .measured:
            "The measured set exactly as published: the reference every other candidate is compared with."
        case .directHeavy:
            "Direct arrival intact, early reflections at −3 dB and late field at −8 dB: the closest image."
        case .balanced:
            "Early reflections at −1.2 dB and late field at −4.4 dB: depth kept, room under the music."
        case .ambienceReduced:
            "Early reflections at −5 dB and late field at −14 dB: the least room Lily can render."
        }
    }

    /// gD, gE and gL of `H = gD·HD + gE·HE + gL·HL`, as amplitude gains. `measured` uses the payload itself.
    var gains: (direct: Float, early: Float, late: Float) {
        switch self {
        case .measured: (1, 1, 1)
        // −0.0 dB, −3.0 dB and −8.0 dB
        case .directHeavy: (1, 0.7079, 0.3981)
        // −0.0 dB, −1.2 dB and −4.4 dB
        case .balanced: (1, 0.8710, 0.6026)
        // −0.0 dB, −5.0 dB and −14.0 dB
        case .ambienceReduced: (1, 0.5623, 0.1995)
        }
    }
}

/// How far the measured late field reaches. The payload holds 341 ms at 48 kHz; 250, 150 and 80 ms keep only the head
/// of it with a smooth tail, and full keeps every tap.
public enum AcousticLate: String, CaseIterable, Sendable {
    case full
    case ms250
    case ms150
    case ms80

    public var name: String {
        switch self {
        case .full: "Full tail"
        case .ms250: "250 ms"
        case .ms150: "150 ms"
        case .ms80: "80 ms"
        }
    }

    public var detail: String {
        switch self {
        case .full: "Every measured tap, 341 ms: the whole measured room."
        case .ms250: "The first 250 ms, with a 20 ms smooth tail: the room without its far end."
        case .ms150: "The first 150 ms: only the reflections that define the room's shape."
        case .ms80: "The first 80 ms: the direct arrival and the first reflections, almost no tail."
        }
    }

    /// Nil for the whole payload.
    var seconds: Double? {
        switch self {
        case .full: nil
        case .ms250: 0.250
        case .ms150: 0.150
        case .ms80: 0.080
        }
    }
}

/// One acoustic candidate: how much room and how far its tail reaches.
public struct AcousticConfiguration: Hashable, Sendable {
    public var depth: AcousticDepth
    public var late: AcousticLate

    public init(depth: AcousticDepth = .measured, late: AcousticLate = .full) {
        self.depth = depth
        self.late = late
    }

    /// As Settings keeps it: `depth+late`, one string, so the two choices travel as one setting.
    public init(rawValue: String) {
        let parts = rawValue.split(separator: "+")
        self.init(
            depth: parts.first.flatMap { AcousticDepth(rawValue: String($0)) } ?? .measured,
            late: parts.count > 1 ? (AcousticLate(rawValue: String(parts[1])) ?? .full) : .full
        )
    }

    public var rawValue: String { "\(depth.rawValue)+\(late.rawValue)" }

    /// True for the payload itself, with no preparation at all.
    public var isMeasured: Bool { depth == .measured && late == .full }

    public var name: String { depth == .measured ? late.name : "\(depth.name), \(late.name)" }

    /// What the stage and its diagnostics say it rendered.
    public var description: String { rawValue }
}
