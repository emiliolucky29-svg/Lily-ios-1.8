import Foundation
import Synchronization

/// Bounded admission, not a blocking mutex on the audio thread. Only POD snapshots live behind this gate.
/// Control callers may wait; the render callback attempts exactly once and keeps its last complete settings on failure.
/// acquire/release orders every snapshot access. Failure is counted in production diagnostics.
final class RenderHandoff: Sendable {
    private let occupied = Atomic<Bool>(false)

    func tryEnter() -> Bool {
        occupied.compareExchange(expected: false, desired: true, ordering: .acquiring).exchanged
    }

    func enterControl() {
        while !tryEnter() { Thread.sleep(forTimeInterval: 0.0001) }
    }

    func leave() { occupied.store(false, ordering: .releasing) }
}
