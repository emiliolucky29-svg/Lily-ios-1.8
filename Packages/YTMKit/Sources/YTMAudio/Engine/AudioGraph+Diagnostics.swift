import AVFoundation

extension AudioGraph {
    /// Queried on the engine queue, never in the render callback. Only inspect the public output AU.
    func diagnosticDescription() -> String {
        let output = engine.outputNode
        let component: String
        if #available(iOS 27, macOS 27, *) {
            component = output.withAudioUnit { Self.describe($0) }
        } else {
            component = Self.describe(output.audioUnit)
        }
        return """
        backend=AVAudioEngine.device variant=\(diagnosticMode.rawValue) running=\(engine.isRunning) manual=\(engine.isInManualRenderingMode)
        outputAU \(component) voiceProcessing=\(output.isVoiceProcessingEnabled) presentationLatency=\(output.presentationLatency)
        player \(Self.describe(playerFormat))
        output.input \(Self.describe(output.inputFormat(forBus: 0)))
        output.hardware \(Self.describe(output.outputFormat(forBus: 0)))
        player.renderedSample=\(renderedSample()?.sample ?? -1)
        allowedAudioSpatializationFormats=not applicable (no AVSampleBufferAudioRenderer)
        \(spatialDescription)
        """
    }

    private static func describe(_ unit: AudioUnit?) -> String {
        guard let unit else { return "unavailable" }
        let component = AudioComponentInstanceGetComponent(unit)
        var description = AudioComponentDescription()
        let status = AudioComponentGetDescription(component, &description)
        guard status == noErr else { return "descriptionError=\(status)" }
        return "type=\(fourCC(description.componentType)) subtype=\(fourCC(description.componentSubType)) manufacturer=\(fourCC(description.componentManufacturer))"
    }

    private static func fourCC(_ value: UInt32) -> String {
        String(bytes: [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: value >> $0) }, encoding: .ascii)
            ?? String(value)
    }

    private static func describe(_ format: AVAudioFormat?) -> String {
        guard let format else { return "unset" }
        let asbd = format.streamDescription.pointee
        let layout = format.channelLayout.map { String($0.layoutTag) } ?? "unspecified"
        return "rate=\(format.sampleRate) channels=\(format.channelCount) bits=\(asbd.mBitsPerChannel) flags=\(asbd.mFormatFlags) bytesPerFrame=\(asbd.mBytesPerFrame) interleaved=\(format.isInterleaved) layout=\(layout)"
    }
}

extension PlaybackEngine {
    func diagnosticDescription() -> String {
        """
        \(graph.diagnosticDescription())
        generation=\(generation) session=\(session) paused=\(paused) buffering=\(buffering) playerRunning=\(playerRunning)
        musicalPosition=\(clock.position()) scheduledEndFrame=\(playerFrames) aheadFrames=\(aheadFrames) buffers=\(scheduled.count)
        producingIsHeard=\(producing === heard) plan=\(plan != nil) renderingMix=\(fade != nil) sourceTempo=\(scheduled.first?.tempo ?? 1)
        Note: renderingMix describes generation ahead of presentation, not necessarily the audible mix.
        """
    }
}
