import AVFoundation
import Foundation

/// The `AVPlayer` route: the same stereo reference as a local 32-bit float WAV, with `allowedAudioSpatializationFormats`
/// set to `.monoAndStereo`. It exists only as a control: if Apple's own player is spatialized on the same phone, in the
/// same app, on the same AirPods, the route Lily's engine takes is what differs.
///
/// It is never played beside the engine: the probe pauses production playback before starting it, and restores it after.
@MainActor public final class SpatialProbeReferencePlayer {
    private var player: AVPlayer?
    private var item: AVPlayerItem?
    private var looping: Task<Void, Never>?

    public private(set) var isRunning = false
    /// Read back after setting it: for audio-only items the default is `.multichannel`, which leaves stereo out.
    public private(set) var allowedFormats: AVAudioSpatializationFormats = []

    public init() {}

    public func start() throws {
        guard !isRunning else { return }
        let url: URL
        do {
            url = try SpatialProbeReference.makeWaveFile()
        } catch {
            throw SpatialProbeFailure.referenceFile
        }
        let item = AVPlayerItem(url: url)
        item.allowedAudioSpatializationFormats = .monoAndStereo
        self.item = item
        allowedFormats = item.allowedAudioSpatializationFormats
        let player = AVPlayer(playerItem: item)
        player.actionAtItemEnd = .none
        self.player = player
        player.play()
        isRunning = true
        // AVPlayer has no loop of its own for a single item; the end of the 16 s file starts it again from zero.
        looping = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(400))
                guard let self, self.isRunning, let player = self.player else { return }
                let length = self.item?.duration.seconds ?? 0
                let position = player.currentTime().seconds
                guard length.isFinite, length > 0, position >= length - 0.2 else { continue }
                _ = await player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
                player.play()
            }
        }
        AudioDiagnostics.record(
            "Probe reference player started backend=AVPlayer allowedFormats=\(allowedFormats.rawValue)"
        )
    }

    public func pause() {
        player?.pause()
    }

    public func resume() {
        guard isRunning else { return }
        player?.play()
    }

    public func stop() {
        guard isRunning else { return }
        isRunning = false
        looping?.cancel()
        looping = nil
        player?.pause()
        player = nil
        item = nil
        AudioDiagnostics.record("Probe reference player stopped")
    }

    public var positionSeconds: Double { player?.currentTime().seconds ?? 0 }

    public func evidence() -> String {
        let status: String
        switch item?.status {
        case .readyToPlay: status = "readyToPlay(1)"
        case .failed: status = "failed(2)"
        default: status = "unknown(0)"
        }
        let control: String
        switch player?.timeControlStatus {
        case .playing: control = "playing(2)"
        case .waitingToPlayAtSpecifiedRate: control = "waiting(1)"
        case .paused: control = "paused(0)"
        default: control = "noPlayer"
        }
        let failure = player?.error ?? item?.error
        let failureText: String
        if let failure = failure as? NSError {
            failureText = "\(failure.domain)#\(failure.code)"
        } else {
            failureText = "none"
        }
        let position = String(format: "%.2f", positionSeconds)
        let reason = player?.reasonForWaitingToPlay?.rawValue ?? "none"
        return "probe.reference backend=AVPlayer running=\(isRunning) "
            + "allowedFormats=\(allowedFormats.rawValue) itemStatus=\(status) timeControl=\(control) "
            + "positionSeconds=\(position) waitingReason=\(reason) error=\(failureText)"
    }
}
