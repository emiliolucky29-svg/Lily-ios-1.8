import Foundation

/// Uniform partitioned convolution over measured BRIRs. All FFTs, plans and delay lines are made in `init`, on
/// the control thread; `process` allocates nothing and takes no lock. One block of latency, declared exactly.
final class PartitionedBRIRRenderer {
    let sourceCount: Int
    let block: Int
    let latencyFrames: Int
    let taps: Int
    private let partitions: Int
    private let bins: Int
    private let fft: ComplexFFT
    private let planRe: UnsafeMutablePointer<Float>
    private let planIm: UnsafeMutablePointer<Float>
    private let historyRe: UnsafeMutablePointer<Float>
    private let historyIm: UnsafeMutablePointer<Float>
    private let input: UnsafeMutablePointer<Float>
    private let specRe: UnsafeMutablePointer<Float>
    private let specIm: UnsafeMutablePointer<Float>
    private let sumRe: UnsafeMutablePointer<Float>
    private let sumIm: UnsafeMutablePointer<Float>
    private let overlap: UnsafeMutablePointer<Float>
    private var head = 0

    /// `filters[source]` holds that source's left ear taps followed by its right ear taps, `taps` each.
    init?(filters: [[Float]], taps: Int, block requested: Int = 256) {
        guard !filters.isEmpty, filters.allSatisfy({ $0.count >= taps * 2 }), taps > 0 else { return nil }
        let block = [64, 128, 256, 512].contains(requested) ? requested : 256
        sourceCount = filters.count
        self.block = block
        self.taps = taps
        latencyFrames = block
        partitions = (taps + block - 1) / block
        bins = block + 1
        let transform = ComplexFFT(size: block * 2)
        fft = transform
        let plan = sourceCount * 2 * partitions * bins
        planRe = .allocate(capacity: plan)
        planIm = .allocate(capacity: plan)
        planRe.initialize(repeating: 0, count: plan)
        planIm.initialize(repeating: 0, count: plan)
        var re = [Float](repeating: 0, count: block * 2)
        var im = [Float](repeating: 0, count: block * 2)
        for source in 0..<sourceCount {
            for ear in 0..<2 {
                for part in 0..<partitions {
                    for index in 0..<(block * 2) { re[index] = 0; im[index] = 0 }
                    for tap in 0..<block {
                        let index = part * block + tap
                        if index < taps { re[tap] = filters[source][ear * taps + index] }
                    }
                    re.withUnsafeMutableBufferPointer { r in
                        im.withUnsafeMutableBufferPointer { i in
                            if let rb = r.baseAddress, let ib = i.baseAddress {
                                transform.transform(rb, ib, inverse: false)
                            }
                        }
                    }
                    let base = ((source * 2 + ear) * partitions + part) * bins
                    for bin in 0..<bins { planRe[base + bin] = re[bin]; planIm[base + bin] = im[bin] }
                }
            }
        }
        historyRe = .allocate(capacity: sourceCount * partitions * bins)
        historyIm = .allocate(capacity: sourceCount * partitions * bins)
        historyRe.initialize(repeating: 0, count: sourceCount * partitions * bins)
        historyIm.initialize(repeating: 0, count: sourceCount * partitions * bins)
        input = .allocate(capacity: sourceCount * block)
        input.initialize(repeating: 0, count: sourceCount * block)
        specRe = .allocate(capacity: sourceCount * block * 2)
        specIm = .allocate(capacity: sourceCount * block * 2)
        specRe.initialize(repeating: 0, count: sourceCount * block * 2)
        specIm.initialize(repeating: 0, count: sourceCount * block * 2)
        sumRe = .allocate(capacity: block * 2)
        sumIm = .allocate(capacity: block * 2)
        sumRe.initialize(repeating: 0, count: block * 2)
        sumIm.initialize(repeating: 0, count: block * 2)
        overlap = .allocate(capacity: 2 * block)
        overlap.initialize(repeating: 0, count: 2 * block)
    }

    deinit {
        planRe.deallocate(); planIm.deallocate(); historyRe.deallocate(); historyIm.deallocate()
        input.deallocate(); specRe.deallocate(); specIm.deallocate()
        sumRe.deallocate(); sumIm.deallocate(); overlap.deallocate()
    }

    func reset() {
        historyRe.update(repeating: 0, count: sourceCount * partitions * bins)
        historyIm.update(repeating: 0, count: sourceCount * partitions * bins)
        overlap.update(repeating: 0, count: 2 * block)
        input.update(repeating: 0, count: sourceCount * block)
        head = 0
    }

    /// `sources` holds `sourceCount` planes of `count` samples, source s at sources[s * count + i]. `count` must be
    /// `block`; callers split larger renders. Output is written to `left` and `right`, `block` samples each.
    func process(sources: UnsafePointer<Float>, count: Int, left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>) {
        guard count == block else { return }
        for source in 0..<sourceCount {
            let base = source * block
            let re = specRe + source * block * 2
            let im = specIm + source * block * 2
            for index in 0..<(block * 2) { re[index] = 0; im[index] = 0 }
            for frame in 0..<block {
                let value = sources[base + frame]
                input[base + frame] = value.isFinite ? value : 0
                re[frame] = input[base + frame]
            }
            fft.transform(re, im, inverse: false)
            let slot = (head % partitions) * bins
            let history = source * partitions * bins
            for bin in 0..<bins {
                historyRe[history + slot + bin] = re[bin]
                historyIm[history + slot + bin] = im[bin]
            }
        }
        for ear in 0..<2 {
            for bin in 0..<(block * 2) { sumRe[bin] = 0; sumIm[bin] = 0 }
            for source in 0..<sourceCount {
                for part in 0..<partitions {
                    let past = (head - part + partitions) % partitions
                    let h = source * partitions * bins + past * bins
                    let p = ((source * 2 + ear) * partitions + part) * bins
                    for bin in 0..<bins {
                        let are = historyRe[h + bin], aim = historyIm[h + bin]
                        let bre = planRe[p + bin], bim = planIm[p + bin]
                        sumRe[bin] += are * bre - aim * bim
                        sumIm[bin] += are * bim + aim * bre
                    }
                }
            }
            // Rebuild the conjugate half of the spectrum the inverse FFT needs for a real output.
            for bin in 1..<block { sumRe[block * 2 - bin] = sumRe[bin]; sumIm[block * 2 - bin] = -sumIm[bin] }
            sumIm[0] = 0
            sumIm[block] = 0
            fft.transform(sumRe, sumIm, inverse: true)
            let out = ear == 0 ? left : right
            for frame in 0..<block {
                out[frame] = sumRe[frame] + overlap[ear * block + frame]
                overlap[ear * block + frame] = sumRe[block + frame]
            }
        }
        head = (head + 1) % partitions
    }
}
