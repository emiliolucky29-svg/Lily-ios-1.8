#if os(iOS)
// iOS only, and deliberately: every call here is the iOS 26 API of AVSampleBufferAudioRenderer, which macOS 27 marks
// deprecated in favour of its receiver-based replacement. Compiling it for macOS would either lose iOS 26 support or
// raise warnings the package's tests treat as errors.

import AVFoundation
import CoreMedia
import Foundation
import os

/// Hands generated PCM to `AVSampleBufferAudioRenderer`, the one AVFoundation output that lets a sender say which
/// source layouts may be spatialized — `AVAudioEngine` has no such property at all.
///
/// One chunk per call while the renderer is ready, and the renderer's own readiness is the backpressure, so the queue
/// cannot grow without bound.
///
/// A flush the system makes on its own (an interruption, a route change) drops the queue and cannot be resumed mid-file
/// without a gap: this stops feeding and counts it, and the route is started again instead of pretending continuity.
final class SpatialProbeFeeder: @unchecked Sendable {
    struct Counters: Sendable {
        var chunks = 0
        var enqueuedFrames = 0
        var flushes = 0
        var running = false
    }

    private struct State {
        var counters = Counters()
        var sourceFrame = 0
        /// Frames from the start of the session, which the presentation timestamps follow across loops.
        var presentationFrame = 0
    }

    private let state = OSAllocatedUnfairLock(initialState: State())
    private let renderer: AVSampleBufferAudioRenderer
    private let format: CMAudioFormatDescription
    private let queue = DispatchQueue(label: "com.lily.spatial-probe.feeder", qos: .userInitiated)
    /// A call that filled the renderer's whole queue would keep this queue for itself, and a route change waits on it.
    private let chunkBudget = 24
    private var flushObserver: (any NSObjectProtocol)?

    init(renderer: AVSampleBufferAudioRenderer, format: CMAudioFormatDescription) {
        self.renderer = renderer
        self.format = format
    }

    func start() {
        state.withLock { $0.counters.running = true }
        if flushObserver == nil {
            flushObserver = NotificationCenter.default.addObserver(
                forName: NSNotification.Name.AVSampleBufferAudioRendererWasFlushedAutomatically,
                object: renderer, queue: nil
            ) { [weak self] _ in
                guard let self else { return }
                self.state.withLock {
                    $0.counters.running = false
                    $0.counters.flushes += 1
                }
                self.renderer.stopRequestingMediaData()
            }
        }
        renderer.requestMediaDataWhenReady(on: queue) { [weak self] in self?.feed() }
    }

    func stop() {
        state.withLock { $0.counters.running = false }
        if let flushObserver { NotificationCenter.default.removeObserver(flushObserver) }
        flushObserver = nil
    }

    var counters: Counters { state.withLock { $0.counters } }

    private func feed() {
        var budget = chunkBudget
        while renderer.isReadyForMoreMediaData, budget > 0 {
            let snapshot = state.withLock { $0 }
            guard snapshot.counters.running else { return }
            let count = min(SpatialProbeReference.chunkFrames, SpatialProbeReference.frames - snapshot.sourceFrame)
            let pcm = SpatialProbeReference.samples(startingAt: snapshot.sourceFrame, count: count)
            let time = CMTime(
                value: CMTimeValue(snapshot.presentationFrame),
                timescale: CMTimeScale(SpatialProbeReference.sampleRate)
            )
            guard let buffer = SpatialProbeReference.makeSampleBuffer(pcm: pcm, presentationTime: time, format: format)
            else {
                state.withLock { $0.counters.running = false }
                AudioDiagnostics.record("Probe feeder stopped: CoreMedia refused a stereo buffer")
                return
            }
            renderer.enqueue(buffer)
            state.withLock {
                $0.sourceFrame += count
                if $0.sourceFrame >= SpatialProbeReference.frames { $0.sourceFrame = 0 }
                $0.presentationFrame += count
                $0.counters.enqueuedFrames += count
                $0.counters.chunks += 1
            }
            budget -= 1
        }
    }
}

/// The `AVSampleBufferAudioRenderer` route: PCM Lily could produce itself, presented by the one output that takes an
/// explicit spatialization allowance.
@MainActor public final class SpatialProbeRenderer {
    private let synchronizer = AVSampleBufferRenderSynchronizer()
    private let renderer = AVSampleBufferAudioRenderer()
    private var feeder: SpatialProbeFeeder?
    private var format: CMAudioFormatDescription?

    public private(set) var isRunning = false
    /// Read back after setting it: AVFoundation defaults this to multichannel, which does not cover stereo.
    public private(set) var allowedFormats: AVAudioSpatializationFormats = []

    public init() {
        renderer.allowedAudioSpatializationFormats = .monoAndStereo
        allowedFormats = renderer.allowedAudioSpatializationFormats
    }

    public func start() throws {
        guard !isRunning else { return }
        guard let format = SpatialProbeReference.makeFormatDescription() else {
            throw SpatialProbeFailure.pcmFormat
        }
        self.format = format
        #if os(iOS)
        // The route's own session, as Lily already sets it; only made active again, never reconfigured.
        try? AVAudioSession.sharedInstance().setActive(true)
        #endif
        renderer.allowedAudioSpatializationFormats = .monoAndStereo
        allowedFormats = renderer.allowedAudioSpatializationFormats
        synchronizer.addRenderer(renderer)
        let feeder = SpatialProbeFeeder(renderer: renderer, format: format)
        self.feeder = feeder
        synchronizer.setRate(1, time: .zero)
        feeder.start()
        isRunning = true
        AudioDiagnostics.record(
            "Probe renderer started backend=AVSampleBufferAudioRenderer allowedFormats=\(allowedFormats.rawValue)"
        )
    }

    public func pause() {
        guard isRunning else { return }
        synchronizer.setRate(0, time: synchronizer.currentTime())
    }

    public func resume() {
        guard isRunning else { return }
        synchronizer.setRate(1, time: synchronizer.currentTime())
    }

    public func stop() {
        guard isRunning else { return }
        isRunning = false
        feeder?.stop()
        feeder = nil
        renderer.stopRequestingMediaData()
        renderer.flush()
        let now = synchronizer.currentTime()
        synchronizer.setRate(0, time: now)
        synchronizer.removeRenderer(renderer, at: now, completionHandler: nil)
        AudioDiagnostics.record("Probe renderer stopped")
    }

    /// Where the timebase is, for the step page. The renderer itself exposes no presented-frame count.
    public var presentationSeconds: Double { synchronizer.currentTime().seconds }

    /// What was delivered, what the renderer reports, and where the timebase is. Presented frames are not exposed by
    /// AVFoundation, so the position is the synchronizer's own clock and is labelled as such.
    public func evidence() -> String {
        let counters = feeder?.counters ?? SpatialProbeFeeder.Counters()
        let status: String
        switch renderer.status {
        case .unknown: status = "unknown(0)"
        case .rendering: status = "rendering(1)"
        case .failed: status = "failed(2)"
        @unknown default: status = "status(\(renderer.status.rawValue))"
        }
        let failureText: String
        if let failure = renderer.error as? NSError {
            failureText = "\(failure.domain)#\(failure.code)"
        } else {
            failureText = "none"
        }
        let rendererLine = "probe.renderer backend=AVSampleBufferAudioRenderer running=\(isRunning) "
            + "feeding=\(counters.running) allowedFormats=\(allowedFormats.rawValue) status=\(status) "
            + "error=\(failureText) sufficientMediaData=\(renderer.hasSufficientMediaDataForReliablePlaybackStart)"
        let rate = Int(SpatialProbeReference.sampleRate)
        let pcmLine = "probe.pcm rate=\(rate) channels=\(SpatialProbeReference.channelCount) bits=32 interleaved=yes "
            + "layout=stereo bytesPerFrame=\(SpatialProbeReference.bytesPerFrame) "
            + "chunkFrames=\(SpatialProbeReference.chunkFrames) seconds=\(Int(SpatialProbeReference.durationSeconds))"
        let seconds = String(format: "%.3f", synchronizer.currentTime().seconds)
        let rateText = String(format: "%.2f", synchronizer.rate)
        let queueLine = "probe.queue chunks=\(counters.chunks) framesEnqueued=\(counters.enqueuedFrames) "
            + "presentationSeconds=\(seconds) rate=\(rateText) automaticFlushes=\(counters.flushes)"
        let note = "probe.note framesPresented=not exposed by AVFoundation; "
            + "presentationSeconds is the synchronizer's clock"
        return [rendererLine, pcmLine, queueLine, note].joined(separator: "\n")
    }
}


#endif
