import Foundation
import YTMAudio

extension PlayerController {
    /// Explicit diagnostic action only. Refuses a running blend, never changes persistent sound settings.
    /// Reopens the same song at a chosen position; no attempt to preserve an in-flight transition across graphs.
    @discardableResult public func replayAudioDiagnostic(_ mode: AudioDiagnosticGraph, at position: Double) -> Bool {
        guard !isMixing, let output = audio as? AudioPlayer, position.isFinite else { return false }
        guard mode == .standard || (audio.speed == 1 && !isBuffering) else { return false }
        guard let current else {
            guard mode == .standard else { return false }
            output.useDiagnosticGraph(.standard)
            return true
        }
        let wasPlaying = isPlaying
        playback.resume = (current.id, max(position, 0))
        output.useDiagnosticGraph(mode)
        AudioDiagnostics.record("Explicit diagnostic replay variant=\(mode.rawValue) position=\(position)")
        startCurrent()
        if !wasPlaying { setPaused(true) }
        return true
    }

    /// A diagnostic route (or a manual comparison) stops the lock screen's moving cover, so no second player decodes
    /// beside the one being measured. The song, its position and every setting stay untouched.
    public func suspendMotionArtwork() {
        guard let current else { return }
        nowPlaying?.showMotion(of: current, .off)
        AudioDiagnostics.record("Diagnostic route: Now Playing's moving cover stopped for the route")
    }

    /// Gives the lock screen back the cover the settings ask for, once the route has stopped.
    public func restoreMotionArtwork() {
        guard let current else { return }
        nowPlaying?.showMotion(of: current, settings.value.animatedArt, fetching: !isStopped, again: true)
        AudioDiagnostics.record("Diagnostic route ended: Now Playing's moving cover restored")
    }

    public func audioDiagnosticReport() async -> String {
        let engine = if let output = audio as? AudioPlayer { await output.diagnosticSnapshot() } else { "No production output" }
        return """
        Lily native spatial audio diagnostic, schema 1
        OS: \(ProcessInfo.processInfo.operatingSystemVersionString)
        \(engine)
        \(AudioSessionDiagnostics.snapshot())
        controller playing=\(isPlaying) buffering=\(isBuffering) audibleMix=\(isMixing) position=\(currentTime)
        source=\(stream?.url.isFileURL == true ? "local" : "stream/unknown")
        Acoustic validation: not measured by this report. Fixed/head-tracked selection is not inferred.
        Recent events (maximum 256, capture must be explicitly enabled):
        \(AudioDiagnostics.report())
        """
    }
}
