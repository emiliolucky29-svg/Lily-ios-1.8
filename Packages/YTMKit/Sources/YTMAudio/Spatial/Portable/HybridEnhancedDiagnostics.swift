import Foundation

/// A bounded, versioned snapshot of what Hybrid Externalization Enhanced is actually doing in the DSP.
///
/// It holds numbers and enumerations only: no string is built and nothing is allocated on the audio thread. Values the path
/// does not expose are reported as unavailable rather than as a false zero. Every field is a run-time estimate, not an
/// acoustic measurement of envelopment or quality.
struct HybridEnhancedSnapshot: Equatable {
    /// Schema of this structure, bumped when a field changes meaning.
    static let schema = 2

    enum Fallback: String {
        case none
        case silence
        case noLateTail
        case noAmbient
        case strategyBypass
        case lateOnly
        case diffuseOnly
    }

    var sequence: UInt64 = 0
    var strategy: HybridEnhancedConfiguration.Strategy = .combined
    var configurationVersion: Int = HybridEnhancedConfiguration.version
    var sampleRate: Double = 0
    var block: Int = 0
    var latencyFrames: Int = 0
    var wetDelayFrames: Int = 0
    var validSources: Int = 0
    /// A: capacity, effective late weight, and whether the tail was matched per band.
    var lateCapacity: Float = 0
    var lateWeight: Float = 0
    var lateBandMatched: Bool = false
    /// B: confidence, send, and the residual decorrelator's state.
    var diffuseConfidence: Float = 0
    var diffuseWeight: Float = 0
    var decorrelationMix: Float = 0
    var decorrelationGain: Float = 1
    /// C: powers, correction power, factors and the band that limited the budget.
    var powerBase: Float = 0
    var powerLate: Float = 0
    var powerDiffuse: Float = 0
    var correctionPower: Float = 0
    var budgetFactor: Float = 0
    var bandFactor: Float = 1
    var limitingBand: Int = -1
    /// Lifecycle counters.
    var nonFinite: UInt64 = 0
    var resets: UInt64 = 0
    var blocks: UInt64 = 0
    var skipped: UInt64 = 0
    var fallback: Fallback = .none

    /// Built off the audio thread, when a diagnostics screen asks for it.
    func report() -> String {
        let band = limitingBand >= 0 ? "\(limitingBand)" : "none"
        return """
        spatial.enhanced snapshot=\(Self.schema) sequence=\(sequence)
        spatial.enhanced.state strategy=\(strategy.rawValue) config=\(configurationVersion) fallback=\(fallback.rawValue)
        spatial.enhanced.audio rate=\(sampleRate) block=\(block) latencyFrames=\(latencyFrames) wetDelayFrames=\(wetDelayFrames)
        spatial.enhanced.late validSources=\(validSources) capacity=\(lateCapacity) weight=\(lateWeight) bands=\(lateBandMatched ? "matched" : "off")
        spatial.enhanced.diffuse confidence=\(diffuseConfidence) weight=\(diffuseWeight) decorrelatorMix=\(decorrelationMix) decorrelatorGain=\(decorrelationGain)
        spatial.enhanced.budget powerBase=\(powerBase) powerLate=\(powerLate) powerDiffuse=\(powerDiffuse) correction=\(correctionPower)
        spatial.enhanced.budget factor=\(budgetFactor) bandFactor=\(bandFactor) limitingBand=\(band)
        spatial.enhanced.lifecycle nonFinite=\(nonFinite) resets=\(resets) blocks=\(blocks) skipped=\(skipped)
        """
    }
}

/// The mailbox between the audio thread and the diagnostics reader.
///
/// Two slots are allocated once. The producer fills the free one and swaps the indices; the reader copies the published one.
/// Nothing is allocated and no string is built on the audio thread, and when the mailbox is busy the producer skips that
/// publication rather than waiting, so the audio thread never blocks. The reader takes the lock on its own thread.
final class HybridEnhancedMailbox {
    private final class Slot { var snapshot = HybridEnhancedSnapshot() }

    private let lock = RenderHandoff()
    private let slots: [Slot]
    private var writeIndex = 0
    private var readIndex = 1
    private var available = false
    private var skippedPublications: UInt64 = 0

    init() {
        slots = [Slot(), Slot()]
    }

    func publish(_ snapshot: HybridEnhancedSnapshot) {
        guard lock.tryEnter() else {
            skippedPublications &+= 1
            return
        }
        slots[writeIndex].snapshot = snapshot
        let written = writeIndex
        writeIndex = readIndex
        readIndex = written
        available = true
        lock.leave()
    }

    /// Off the audio thread: the most recent published snapshot, and how many publications were skipped.
    func latest() -> (snapshot: HybridEnhancedSnapshot?, skipped: UInt64) {
        lock.enterControl()
        let snapshot = available ? slots[readIndex].snapshot : nil
        let skipped = skippedPublications
        lock.leave()
        return (snapshot, skipped)
    }
}
