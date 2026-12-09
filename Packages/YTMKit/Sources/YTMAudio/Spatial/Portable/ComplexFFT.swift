import Foundation

/// In-place radix-2 complex FFT. Tables and bit reversal are built once, on the thread that creates the object; a
/// transform touches only the caller's buffers, so it allocates nothing. Forward is unscaled and inverse divides by
/// N, so inverse(forward(x)) returns x.
final class ComplexFFT {
    let size: Int
    private let bitReversed: UnsafeMutablePointer<Int>
    private let cosines: UnsafeMutablePointer<Float>
    private let sines: UnsafeMutablePointer<Float>

    /// Rounded up to a power of two, at least 2.
    init(size requested: Int) {
        var n = 2
        while n < requested { n <<= 1 }
        size = n
        let bits = n.trailingZeroBitCount
        bitReversed = .allocate(capacity: n)
        for index in 0..<n {
            var reversed = 0
            var rest = index
            for _ in 0..<bits {
                reversed = (reversed << 1) | (rest & 1)
                rest >>= 1
            }
            bitReversed[index] = reversed
        }
        cosines = .allocate(capacity: n / 2)
        sines = .allocate(capacity: n / 2)
        for k in 0..<(n / 2) {
            let angle = -2 * Double.pi * Double(k) / Double(n)
            cosines[k] = Float(cos(angle))
            sines[k] = Float(sin(angle))
        }
    }

    deinit {
        bitReversed.deallocate()
        cosines.deallocate()
        sines.deallocate()
    }

    /// Transforms `re` and `im`, each `size` long, in place.
    func transform(_ re: UnsafeMutablePointer<Float>, _ im: UnsafeMutablePointer<Float>, inverse: Bool) {
        let n = size
        for index in 0..<n {
            let other = bitReversed[index]
            if other > index {
                let realPart = re[index]
                re[index] = re[other]
                re[other] = realPart
                let imaginaryPart = im[index]
                im[index] = im[other]
                im[other] = imaginaryPart
            }
        }
        var length = 2
        while length <= n {
            let half = length >> 1
            let stride = n / length
            var start = 0
            while start < n {
                for k in 0..<half {
                    let wr = cosines[k * stride]
                    let wi = inverse ? -sines[k * stride] : sines[k * stride]
                    let a = start + k
                    let b = a + half
                    let tr = re[b] * wr - im[b] * wi
                    let ti = re[b] * wi + im[b] * wr
                    re[b] = re[a] - tr
                    im[b] = im[a] - ti
                    re[a] += tr
                    im[a] += ti
                }
                start += length
            }
            length <<= 1
        }
        if inverse {
            let scale = 1 / Float(n)
            for index in 0..<n {
                re[index] *= scale
                im[index] *= scale
            }
        }
    }
}
