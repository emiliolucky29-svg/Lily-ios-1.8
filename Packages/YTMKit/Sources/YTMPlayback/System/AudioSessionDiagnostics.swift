import AVFoundation
import MediaPlayer
import YTMAudio

/// Read-only snapshots; neither route capability nor renderingMode proves a headphone treatment is audible.
@MainActor enum AudioSessionDiagnostics {
    static func snapshot() -> String {
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        let ports = session.currentRoute.outputs.map {
            "type=\($0.portType.rawValue) channels=\($0.channels?.count ?? 0) spatialEnabled=\($0.isSpatialAudioEnabled)"
        }.joined(separator: "; ")
        let info = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:]
        // Explicit allowlist: never export titles, URLs, artwork, route names or device identifiers.
        let metadata = [MPNowPlayingInfoPropertyMediaType, MPNowPlayingInfoPropertyPlaybackRate,
                        MPNowPlayingInfoPropertyElapsedPlaybackTime, MPMediaItemPropertyPlaybackDuration]
            .map { "\($0)=\(info[$0].map { String(describing: $0) } ?? "unset")" }.joined(separator: " ")
        return """
        session category=\(session.category.rawValue) mode=\(session.mode.rawValue) options=\(session.categoryOptions.rawValue) policy=\(session.routeSharingPolicy.rawValue)
        rate=\(session.sampleRate) preferredRate=\(session.preferredSampleRate) IO=\(session.ioBufferDuration) preferredIO=\(session.preferredIOBufferDuration)
        channels=\(session.outputNumberOfChannels) preferred=\(session.preferredOutputNumberOfChannels) maximum=\(session.maximumOutputNumberOfChannels) multichannelContent=\(session.supportsMultichannelContent)
        outputLatency=\(session.outputLatency) renderingMode=\(session.renderingMode.rawValue) (not a headphone success criterion)
        route [\(ports)]
        NowPlaying present=\(!info.isEmpty) state=\(MPNowPlayingInfoCenter.default().playbackState.rawValue) \(metadata)
        remote play=\(MPRemoteCommandCenter.shared().playCommand.isEnabled) pause=\(MPRemoteCommandCenter.shared().pauseCommand.isEnabled)
        """
        #else
        return "Session diagnostics require iOS"
        #endif
    }

    static func record(_ reason: String) {
        guard AudioDiagnostics.isEnabled else { return }
        AudioDiagnostics.record("\(reason)\n\(snapshot())")
    }
}
