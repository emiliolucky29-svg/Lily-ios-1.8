import Foundation
import os

/// Explicit, temporary comparisons, never selected by a route or a spatial preference.
public enum AudioDiagnosticGraph: String, CaseIterable, Sendable {
    case standard
    case neutral
    case withoutSound
    case minimal
}

/// Opt-in, bounded and memory-only. Never called by an audio render callback. No song or device identities.
public enum AudioDiagnostics {
    private struct State {
        var enabled = false
        var start = ProcessInfo.processInfo.systemUptime
        var entries: [String] = []
    }

    private static let state = OSAllocatedUnfairLock(initialState: State())
    public static var isEnabled: Bool { state.withLock { $0.enabled } }

    public static func start() {
        state.withLock { $0 = State(enabled: true) }
        record("Capture started; route capability is not proof of audible spatialization")
    }

    public static func stop() {
        record("Capture stopped")
        state.withLock { $0.enabled = false }
    }

    public static func record(_ message: @autoclosure () -> String) {
        guard isEnabled else { return }
        let text = String(message().prefix(4_096))
        state.withLock { state in
            guard state.enabled else { return }
            if state.entries.count == 256 { state.entries.removeFirst() }
            let elapsed = ProcessInfo.processInfo.systemUptime - state.start
            state.entries.append(String(format: "+%.3fs ", elapsed) + text)
        }
    }

    public static func report() -> String {
        state.withLock { $0.entries.joined(separator: "\n") }
    }
}
