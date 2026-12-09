import Foundation

/// One complex 2-vector, the two ears of one time-frequency region.
struct HybridEnhancedV3Vector: Equatable {
    var first = SpatialComplex.zero
    var second = SpatialComplex.zero

    static let zero = HybridEnhancedV3Vector()

    var norm2: Float { first.norm2 + second.norm2 }

    static func + (lhs: HybridEnhancedV3Vector, rhs: HybridEnhancedV3Vector) -> HybridEnhancedV3Vector {
        HybridEnhancedV3Vector(first: lhs.first + rhs.first, second: lhs.second + rhs.second)
    }

    static func - (lhs: HybridEnhancedV3Vector, rhs: HybridEnhancedV3Vector) -> HybridEnhancedV3Vector {
        HybridEnhancedV3Vector(first: lhs.first - rhs.first, second: lhs.second - rhs.second)
    }

    static func * (scale: Float, value: HybridEnhancedV3Vector) -> HybridEnhancedV3Vector {
        HybridEnhancedV3Vector(first: scale * value.first, second: scale * value.second)
    }

    /// The inner product v^H x, the quantity a covariance is an expectation of.
    func inner(_ other: HybridEnhancedV3Vector) -> SpatialComplex {
        first.conj * other.first + second.conj * other.second
    }

    var isFinite: Bool { first.re.isFinite && first.im.isFinite && second.re.isFinite && second.im.isFinite }
}

/// The Hermitian covariance of one time-frequency region: `[[ll, lr], [conj(lr), rr]]`, the matrix `E[x x^H]`.
///
/// It is the only structure the extraction, the covariance domain rendering and the budget reason about, so all of
/// them see the same numbers: left power, right power and the one complex cross term that holds the coherence.
struct HybridEnhancedV3Covariance: Equatable {
    var ll: Float = 0
    var rr: Float = 0
    var lr = SpatialComplex.zero

    static let zero = HybridEnhancedV3Covariance()

    init() {}

    init(ll: Float, rr: Float, lr: SpatialComplex) {
        self.ll = ll
        self.rr = rr
        self.lr = lr
    }

    /// The covariance of one region's 2-vector, `x x^H`.
    init(outer x: HybridEnhancedV3Vector) {
        self.init(ll: x.first.norm2, rr: x.second.norm2, lr: x.first * x.second.conj)
    }

    var trace: Float { ll + rr }
    /// Mean ear power, the scale every regularisation is relative to.
    var mean: Float { 0.5 * trace }
    var determinant: Float { ll * rr - lr.norm2 }
    /// `det / tr^2`, 0 for a rank-one region and 0.25 for an isotropic one.
    var rankRatio: Float {
        let t = trace
        return t > 1e-30 ? max(determinant, 0) / (t * t) : 0
    }

    /// The magnitude of the complex coherence, `|lr| / sqrt(ll rr)`, zero when either ear is silent.
    var coherence: Float {
        let product = ll * rr
        return product > 1e-30 ? min(lr.norm2.squareRoot() / product.squareRoot(), 1) : 0
    }

    /// The complex coherence itself, `lr / sqrt(ll rr)`, zero when either ear is silent.
    var complexCoherence: SpatialComplex {
        let product = ll * rr
        guard product > 1e-30 else { return .zero }
        let scale = 1 / product.squareRoot()
        return scale * lr
    }

    var isFinite: Bool {
        ll.isFinite && rr.isFinite && lr.re.isFinite && lr.im.isFinite
    }

    /// Within numerical tolerance of the cone of positive semidefinite matrices: non-negative diagonal and a
    /// determinant that is not negative beyond rounding.
    var isPositiveSemidefinite: Bool {
        let tolerance = 1e-5 * max(trace * trace, 1e-30)
        return ll >= -tolerance && rr >= -tolerance && determinant >= -tolerance
    }

    static func + (lhs: HybridEnhancedV3Covariance, rhs: HybridEnhancedV3Covariance) -> HybridEnhancedV3Covariance {
        HybridEnhancedV3Covariance(ll: lhs.ll + rhs.ll, rr: lhs.rr + rhs.rr, lr: lhs.lr + rhs.lr)
    }

    static func - (lhs: HybridEnhancedV3Covariance, rhs: HybridEnhancedV3Covariance) -> HybridEnhancedV3Covariance {
        HybridEnhancedV3Covariance(ll: lhs.ll - rhs.ll, rr: lhs.rr - rhs.rr, lr: lhs.lr - rhs.lr)
    }

    static func * (scale: Float, value: HybridEnhancedV3Covariance) -> HybridEnhancedV3Covariance {
        HybridEnhancedV3Covariance(ll: scale * value.ll, rr: scale * value.rr, lr: scale * value.lr)
    }

    /// One smoothing step with `alpha` in [0, 1]; a value that is not finite leaves the state as it was.
    func smoothed(toward instant: HybridEnhancedV3Covariance, alpha: Float) -> HybridEnhancedV3Covariance {
        guard instant.isFinite else { return self }
        let a = min(max(alpha, 0), 1)
        return HybridEnhancedV3Covariance(
            ll: ll + a * (instant.ll - ll),
            rr: rr + a * (instant.rr - rr),
            lr: lr + a * (instant.lr - lr)
        )
    }

    /// `u^H R u` for one unit vector, the power that vector carries.
    func power(of u: HybridEnhancedV3Vector) -> Float {
        u.inner(HybridEnhancedV3Vector(first: ll * u.first + lr * u.second,
                                       second: lr.conj * u.first + rr * u.second)).re
    }
}

/// A general complex 2x2 matrix `[[a, b], [c, d]]`: a covariance domain transform, never a covariance itself.
struct HybridEnhancedV3Transform: Equatable {
    var a = SpatialComplex.zero
    var b = SpatialComplex.zero
    var c = SpatialComplex.zero
    var d = SpatialComplex.zero

    static let identity = HybridEnhancedV3Transform(
        a: SpatialComplex(re: 1, im: 0), b: .zero, c: .zero, d: SpatialComplex(re: 1, im: 0)
    )

    init() {}

    init(a: SpatialComplex, b: SpatialComplex, c: SpatialComplex, d: SpatialComplex) {
        self.a = a
        self.b = b
        self.c = c
        self.d = d
    }

    init(_ value: HybridEnhancedV3Covariance) {
        self.init(a: SpatialComplex(re: value.ll, im: 0), b: value.lr,
                  c: value.lr.conj, d: SpatialComplex(re: value.rr, im: 0))
    }

    /// A transform with the given real diagonal, for the square roots of an eigenbasis' eigenvalues.
    init(diagonal first: Float, _ second: Float) {
        self.init(a: SpatialComplex(re: first, im: 0), b: .zero, c: .zero, d: SpatialComplex(re: second, im: 0))
    }

    /// The matrix whose columns are `first` and `second`: the basis of a covariance's eigenvectors.
    init(columns first: HybridEnhancedV3Vector, _ second: HybridEnhancedV3Vector) {
        self.init(a: first.first, b: second.first, c: first.second, d: second.second)
    }

    var conjugateTranspose: HybridEnhancedV3Transform {
        HybridEnhancedV3Transform(a: a.conj, b: c.conj, c: b.conj, d: d.conj)
    }

    var covariance: HybridEnhancedV3Covariance {
        HybridEnhancedV3Covariance(ll: a.re, rr: d.re, lr: b)
    }

    var isFinite: Bool {
        a.re.isFinite && a.im.isFinite && b.re.isFinite && b.im.isFinite
            && c.re.isFinite && c.im.isFinite && d.re.isFinite && d.im.isFinite
    }

    static func * (lhs: HybridEnhancedV3Transform, rhs: HybridEnhancedV3Transform) -> HybridEnhancedV3Transform {
        HybridEnhancedV3Transform(a: lhs.a * rhs.a + lhs.b * rhs.c, b: lhs.a * rhs.b + lhs.b * rhs.d,
                                  c: lhs.c * rhs.a + lhs.d * rhs.c, d: lhs.c * rhs.b + lhs.d * rhs.d)
    }

    static func * (scale: Float, value: HybridEnhancedV3Transform) -> HybridEnhancedV3Transform {
        HybridEnhancedV3Transform(a: scale * value.a, b: scale * value.b, c: scale * value.c, d: scale * value.d)
    }

    func apply(_ x: HybridEnhancedV3Vector) -> HybridEnhancedV3Vector {
        HybridEnhancedV3Vector(first: a * x.first + b * x.second, second: c * x.first + d * x.second)
    }

    /// `M R M^H`, the covariance the transform produces from `input`'s.
    func applied(to input: HybridEnhancedV3Covariance) -> HybridEnhancedV3Covariance {
        let first = HybridEnhancedV3Vector(
            first: a * SpatialComplex(re: input.ll, im: 0) + b * input.lr.conj,
            second: a * input.lr + b * SpatialComplex(re: input.rr, im: 0)
        )
        let second = HybridEnhancedV3Vector(
            first: c * SpatialComplex(re: input.ll, im: 0) + d * input.lr.conj,
            second: c * input.lr + d * SpatialComplex(re: input.rr, im: 0)
        )
        let ll = first.first * a.conj + first.second * b.conj
        let rr = second.first * c.conj + second.second * d.conj
        let lr = first.first * c.conj + first.second * d.conj
        return HybridEnhancedV3Covariance(ll: ll.re, rr: rr.re, lr: lr)
    }

    /// The largest singular value, from the larger eigenvalue of `M^H M`.
    var largestSingularValue: Float {
        let product = conjugateTranspose * self
        let half = 0.5 * (product.a.re + product.d.re)
        let difference = 0.5 * (product.a.re - product.d.re)
        let spread = (difference * difference + product.b.norm2).squareRoot()
        return max(half + spread, 0).squareRoot()
    }

    /// Linear interpolation with another transform, used to smooth across bins and across hops.
    func blended(toward other: HybridEnhancedV3Transform, weight: Float) -> HybridEnhancedV3Transform {
        guard other.isFinite else { return self }
        let w = min(max(weight, 0), 1)
        func mix(_ x: SpatialComplex, _ y: SpatialComplex) -> SpatialComplex {
            SpatialComplex(re: x.re + w * (y.re - x.re), im: x.im + w * (y.im - x.im))
        }
        return HybridEnhancedV3Transform(a: mix(a, other.a), b: mix(b, other.b),
                                          c: mix(c, other.c), d: mix(d, other.d))
    }
}

/// The eigenvalues and unit eigenvectors of a Hermitian covariance, descending.
struct HybridEnhancedV3Basis {
    var major: Float
    var minor: Float
    var first: HybridEnhancedV3Vector
    var second: HybridEnhancedV3Vector
    /// Whether the two eigenvalues were within rounding of each other, so the axes are not determined by the data.
    var degenerate: Bool
}

enum HybridEnhancedV3Matrix {
    /// The eigendecomposition of a Hermitian covariance, in closed form for 2x2.
    ///
    /// For `[[a, b], [conj b, d]]` the eigenvalues are `(a + d)/2 ± sqrt(((a - d)/2)^2 + |b|^2)`. The major
    /// eigenvector is `(b, major - a)`, normalised; it is orthogonal to `(b, minor - a)` by construction, because
    /// `(major - a)(minor - a) = -|b|^2`. A diagonal matrix with equal entries has no determined axis: the axes are
    /// then the coordinate ones and the basis is marked degenerate, so the extraction never reads a direction into it.
    static func eigen(_ value: HybridEnhancedV3Covariance) -> HybridEnhancedV3Basis {
        let half = 0.5 * (value.ll + value.rr)
        let difference = 0.5 * (value.ll - value.rr)
        let spread = (difference * difference + value.lr.norm2).squareRoot()
        let major = half + spread
        let minor = max(half - spread, 0)
        let degenerate = spread <= 1e-9 * max(major, 1e-30)
        func normalised(_ first: SpatialComplex, _ second: Float) -> HybridEnhancedV3Vector? {
            let vector = HybridEnhancedV3Vector(first: first, second: SpatialComplex(re: second, im: 0))
            let power = vector.norm2
            guard power > 1e-30, power.isFinite else { return nil }
            let scale = 1 / power.squareRoot()
            return scale * vector
        }
        let majorAxis = normalised(value.lr, major - value.ll)
            ?? HybridEnhancedV3Vector(first: SpatialComplex(re: 1, im: 0), second: .zero)
        let minorAxis = normalised(value.lr, minor - value.ll)
            ?? HybridEnhancedV3Vector(first: .zero, second: SpatialComplex(re: 1, im: 0))
        return HybridEnhancedV3Basis(major: max(major, 0), minor: minor, first: majorAxis, second: minorAxis,
                                     degenerate: degenerate)
    }

    /// `U diag(f(major), f(minor)) U^H`, a function of the covariance's eigenvalues with its own axes.
    static func rebuilt(_ value: HybridEnhancedV3Covariance, major: Float, minor: Float) -> HybridEnhancedV3Covariance {
        let basis = eigen(value)
        let first = basis.first
        let second = basis.second
        func outer(_ v: HybridEnhancedV3Vector, _ scale: Float) -> HybridEnhancedV3Covariance {
            HybridEnhancedV3Covariance(ll: scale * v.first.norm2, rr: scale * v.second.norm2,
                                       lr: scale * (v.first * v.second.conj))
        }
        return outer(first, major) + outer(second, minor)
    }

    /// The principal square root of a positive semidefinite covariance.
    static func root(_ value: HybridEnhancedV3Covariance) -> HybridEnhancedV3Covariance {
        let basis = eigen(value)
        return rebuilt(value, major: basis.major.squareRoot(), minor: basis.minor.squareRoot())
    }

    /// The inverse square root, with each eigenvalue floored at `floor` so a nearly singular covariance has a
    /// bounded inverse rather than an unbounded one.
    static func inverseRoot(_ value: HybridEnhancedV3Covariance, floor: Float) -> HybridEnhancedV3Covariance {
        let basis = eigen(value)
        let major = max(basis.major, floor)
        let minor = max(basis.minor, floor)
        return rebuilt(value, major: 1 / major.squareRoot(), minor: 1 / minor.squareRoot())
    }

    /// The inverse of a Hermitian covariance, with each eigenvalue floored, so a nearly singular ambient has a
    /// bounded inverse rather than an unbounded one. It is used for the residual's orthogonalisation, never to claim that
    /// a rank-one matrix can be inverted.
    static func inverse(_ value: HybridEnhancedV3Covariance, floor: Float) -> HybridEnhancedV3Covariance {
        let basis = eigen(value)
        let major = max(basis.major, floor)
        let minor = max(basis.minor, floor)
        return rebuilt(value, major: 1 / major, minor: 1 / minor)
    }

    /// The projection onto the positive semidefinite cone, and the mass of negative eigenvalue that it had to remove.
    /// The mass is reported, never silently dropped: a negative eigenvalue means the target was not reachable.
    static func projected(_ value: HybridEnhancedV3Covariance) -> (value: HybridEnhancedV3Covariance, removed: Float) {
        guard value.isFinite else { return (.zero, value.trace) }
        let basis = eigen(value)
        let removed = max(-basis.major, 0) + max(-basis.minor, 0)
        return (rebuilt(value, major: max(basis.major, 0), minor: max(basis.minor, 0)), removed)
    }

    /// The covariance domain transform for which `M Ra M^H` is `Rt`, bounded by `ceiling`.
    ///
    /// With `Ra = V Λ V^H`, `K = Λ^(1/2) V^H Rt V Λ^(1/2)` is Hermitian positive semidefinite when `Rt` is,
    /// and `M = V Λ^(-1/2) K^(1/2) Λ^(-1/2) V^H` then satisfies `M Ra M^H = Rt` exactly. The eigenvalues of
    /// `Ra` are floored at `regularisation` times its mean ear power, so a rank-one ambient is not inverted into an
    /// unbounded gain: the transform then moves the covariance as far toward the target as that rank allows, and the
    /// part it cannot reach is left to the residual, which is where a rank-one input can gain a second dimension.
    ///
    /// The largest singular value is limited to `ceiling` so a nearly singular input can never request a huge gain;
    /// `limited` reports that the bound was used.
    static func transform(from input: HybridEnhancedV3Covariance, to target: HybridEnhancedV3Covariance,
                          regularisation: Float, ceiling: Float) -> (value: HybridEnhancedV3Transform,
                                                                   limited: Bool, condition: Float) {
        let basis = eigen(input)
        let floor = max(regularisation * max(input.mean, 1e-20), 1e-20)
        let major = max(basis.major, floor)
        let minor = max(basis.minor, floor)
        let condition = major / minor
        let columns = HybridEnhancedV3Transform(columns: basis.first, basis.second)
        let rotated = columns.conjugateTranspose.applied(to: target)
        let rootMajor = major.squareRoot()
        let rootMinor = minor.squareRoot()
        let scaled = HybridEnhancedV3Covariance(
            ll: major * max(rotated.ll, 0),
            rr: minor * max(rotated.rr, 0),
            lr: SpatialComplex(re: rootMajor * rootMinor, im: 0) * rotated.lr
        )
        let square = root(scaled)
        let inverse = HybridEnhancedV3Transform(diagonal: 1 / rootMajor, 1 / rootMinor)
        var value = columns * inverse * HybridEnhancedV3Transform(square) * inverse * columns.conjugateTranspose
        let singular = value.largestSingularValue
        var limited = false
        let bound = max(ceiling, 1)
        if !singular.isFinite {
            return (.identity, true, condition)
        }
        if singular > bound {
            value = (bound / singular) * value
            limited = true
        }
        return (value, limited, condition)
    }
}

/// The auditory band layout of version 3: soft, overlapping bands on the ERB scale, and the seven broad bands kept
/// from version 2 for its compatibility limits.
///
/// `ERB(f) = 24.7 (4.37 f / 1000 + 1)` is the equivalent rectangular bandwidth of the auditory filter and
/// `ERB rate(f) = 21.4 log10(1 + 4.37 f / 1000)` its number; bands evenly spaced in that rate follow how the ear
/// resolves frequency rather than how the FFT does. At a 2048-point FFT at 48 kHz a bin is 23.4 Hz wide, so below
/// about 500 Hz several bands fall inside one bin: their weights are then shared from the bins that exist and the
/// layout never claims resolution the transform does not have.
struct HybridEnhancedV3BandLayout {
    let count: Int
    let bins: Int
    let sampleRate: Double
    let fftSize: Int
    /// `weights[band * bins + bin]`, row-major; each band's weights sum to `sums[band]`.
    let weights: [Float]
    let sums: [Float]
    /// `binSums[bin]` is the sum of that bin's weights over the bands, used to read a band value back per bin.
    let binSums: [Float]
    /// Centre frequency of each band, in Hz, for the diagnostics.
    let centres: [Float]

    static func erbRate(_ hz: Double) -> Double {
        21.4 * log10(1 + 4.37 * max(hz, 0) / 1_000)
    }

    static func erbBandwidth(_ hz: Double) -> Double {
        24.7 * (4.37 * max(hz, 0) / 1_000 + 1)
    }

    /// `count` bands between `lowHz` and `highHz`, each bin weight a raised cosine between neighbouring centres.
    init?(bins: Int, sampleRate: Double, fftSize: Int, count requested: Int, lowHz: Float, highHz: Float) {
        guard bins > 1, fftSize > 1, sampleRate > 0, requested >= 2 else { return nil }
        let count = requested
        let low = Double(max(lowHz, 1))
        let high = Double(max(highHz, low * 2))
        let first = Self.erbRate(low)
        let last = Self.erbRate(min(high, sampleRate / 2))
        guard last > first else { return nil }
        var edges = [Double](repeating: 0, count: count + 1)
        for index in 0...count {
            let rate = first + (last - first) * Double(index) / Double(count)
            // Invert the ERB rate: f = (10^(rate / 21.4) - 1) 1000 / 4.37.
            edges[index] = (pow(10, rate / 21.4) - 1) * 1_000 / 4.37
        }
        var weights = [Float](repeating: 0, count: count * bins)
        var sums = [Float](repeating: 0, count: count)
        var centres = [Float](repeating: 0, count: count)
        let width = Double(bins - 1)
        for band in 0..<count {
            let lower = max(edges[band], 0)
            let upper = max(edges[band + 1], lower + 1e-9)
            let centre = 0.5 * (lower + upper)
            centres[band] = Float(centre)
            var sum: Float = 0
            for bin in 0..<bins {
                let frequency = Double(bin) * sampleRate / Double(fftSize)
                // A raised cosine across the band, so neighbouring bands cross at half weight and no bin steps.
                let weight = frequency <= lower || frequency >= upper
                    ? 0
                    : Float(0.5 * (1 - cos(2 * Double.pi * (frequency - lower) / (upper - lower))))
                weights[band * bins + bin] = weight
                sum += weight
            }
            guard sum > 1e-12 else { continue }
            sums[band] = sum
            for bin in 0..<bins { weights[band * bins + bin] /= sum }
        }
        var binSums = [Float](repeating: 0, count: bins)
        for bin in 0..<bins {
            var sum: Float = 0
            for band in 0..<count { sum += weights[band * bins + bin] }
            binSums[bin] = sum
        }
        // A band with no bin at all (below the first FFT bin) takes the weight of the nearest band that has one, so
        // the layout never divides by zero and never leaves a band undecided.
        for band in 0..<count where sums[band] <= 0 {
            let neighbour = band > 0 ? band - 1 : min(band + 1, count - 1)
            guard neighbour != band, sums[neighbour] > 0 else { continue }
            for bin in 0..<bins {
                weights[band * bins + bin] = weights[neighbour * bins + bin]
            }
            sums[band] = sums[neighbour]
            centres[band] = centres[neighbour]
            for bin in 0..<bins { binSums[bin] += weights[band * bins + bin] }
        }
        self.count = count
        self.bins = bins
        self.sampleRate = sampleRate
        self.fftSize = fftSize
        self.weights = weights
        self.sums = sums
        self.binSums = binSums
        self.centres = centres
    }

    /// Each band's mean of the per-bin values, the reduction every band decision uses.
    func reduce(_ values: UnsafePointer<Float>, into bands: UnsafeMutablePointer<Float>) {
        for band in 0..<count {
            let row = band * bins
            var sum: Float = 0
            let weight = weights
            for bin in 0..<bins {
                let w = weight[row + bin]
                if w > 0 { sum += w * values[bin] }
            }
            bands[band] = sum
        }
    }

    /// The per-bin value of a band value, interpolated with the same weights the reduction used, so a mask read
    /// back per bin never steps between two bands.
    func expand(_ bands: UnsafePointer<Float>, into values: UnsafeMutablePointer<Float>) {
        let weight = weights
        let sums = binSums
        for bin in 0..<bins {
            let sum = sums[bin]
            guard sum > 1e-12 else {
                values[bin] = 0
                continue
            }
            var value: Float = 0
            for band in 0..<count { value += weight[band * bins + bin] * bands[band] }
            values[bin] = value / sum
        }
    }
}
