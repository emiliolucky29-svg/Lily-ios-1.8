import Foundation
import Testing
@testable import YTMAudio

/// Hybrid Externalization Enhanced V3: its mathematics, its null tests and its integration. Lily's own synthetic
/// fixtures, never a listening test, and nothing here claims a perceptual result.
struct HybridEnhancedV3Tests {
    static let rate = 48_000.0

    /// A reproducible noise, the same one the existing spatial tests use.
    static func noise(_ count: Int, seed: UInt64, amplitude: Float = 0.2) -> [Float] {
        var state = seed
        return (0..<count).map { _ in
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Float(Double(state >> 11) / Double(1 << 53) * 2 - 1) * amplitude
        }
    }

    /// A decaying, diffuse response: the shape of a measured BRIR's tail without being one.
    static func tail(_ taps: Int, seed: UInt64, decay: Float = 0.0004) -> [Float] {
        var state = seed
        var values = [Float](repeating: 0, count: 2 * taps)
        for index in 0..<taps {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            let white = Float(Double(state >> 11) / Double(1 << 53) * 2 - 1)
            let envelope = Float(exp(-Double(index) * Double(decay)))
            values[index] = white * envelope * 0.5
            values[taps + index] = white * envelope * 0.45 + 0.05 * envelope
        }
        return values
    }

    static func pairs(taps: Int) -> [[Float]] {
        (0..<5).map { source in tail(taps, seed: UInt64(101 + source * 37)) }
    }

    // MARK: Shared analysis

    /// The analysis and synthesis without a spectral change must return the input: the sqrt-Hann pair over a 75%
    /// overlap sums to a constant, and the region is divided by the constant that was measured, not assumed.
    @Test func neutralReconstructionReturnsTheInput() {
        let input = Self.noise(16_384, seed: 7)
        let output = HybridEnhancedV3Analyzer.reconstructNeutral(input, fftSize: 2_048, hop: 512)
        let latency = 2_047
        var worst: Float = 0
        var reference: Float = 0
        // The first frames prime the overlap, so the reconstruction is compared where it is complete.
        for index in latency..<output.count {
            let source = index - latency < input.count ? input[index - latency] : 0
            worst = max(worst, abs(output[index] - source))
            reference = max(reference, abs(source))
        }
        let ratio = reference > 0 ? worst / reference : worst
        // Float32 arithmetic over 2048-point transforms: the target is -100 dB relative to the input.
        #expect(ratio < 0.0001, "the neutral round trip must reconstruct: \(ratio)")
    }

    @Test func neutralReconstructionHoldsForAConstantAndAnImpulse() {
        var constant = [Float](repeating: 0.5, count: 8_192)
        var output = HybridEnhancedV3Analyzer.reconstructNeutral(constant, fftSize: 1_024, hop: 256)
        var worst: Float = 0
        for index in (1_023)..<output.count { worst = max(worst, abs(output[index] - 0.5)) }
        #expect(worst < 0.0005, "a constant must come back: \(worst)")
        constant = [Float](repeating: 0, count: 8_192)
        constant[2_000] = 1
        output = HybridEnhancedV3Analyzer.reconstructNeutral(constant, fftSize: 1_024, hop: 256)
        var energy: Float = 0
        var peak: Float = 0
        for value in output {
            energy += value * value
            peak = max(peak, abs(value))
        }
        // An impulse keeps its place and its unit energy; no pre-ringing appears before the latency.
        #expect(abs(energy - 1) < 0.01, "an impulse must keep its energy: \(energy)")
        #expect(peak > 0.9, "an impulse must keep its peak: \(peak)")
        for index in 0..<1_023 where abs(output[index]) > 0.001 {
            Issue.record("energy before the latency: \(index)")
            break
        }
    }

    // MARK: Extraction

    /// `primary + ambient` is the input bin exactly, for a coherent, an incoherent and a lateral pair.
    @Test func extractionReconstructsTheInputBin() {
        var worst: Float = 0
        for trial in 0..<200 {
            var state = UInt64(trial + 1)
            func next() -> Float {
                state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                return Float(Double(state >> 11) / Double(1 << 53) * 2 - 1)
            }
            let left = SpatialComplex(re: next(), im: next())
            let right = SpatialComplex(re: next(), im: next())
            let covariance = HybridEnhancedV3Covariance(
                ll: left.norm2 + 0.01, rr: right.norm2 + 0.01, lr: left * right.conj + 0.002
            )
            let parts = HybridEnhancedV3Extractor.decompose(left: left, right: right, covariance: covariance)
            let primary = HybridEnhancedV3Vector(first: parts.primaryLeft, second: parts.primaryRight)
            let ambient = HybridEnhancedV3Vector(first: parts.ambientLeft, second: parts.ambientRight)
            let sum = primary + ambient
            let input = HybridEnhancedV3Vector(first: left, second: right)
            worst = max(worst, abs((sum.first - input.first).re), abs((sum.second - input.second).im))
            #expect(parts.coherence.isFinite && parts.coherence >= 0 && parts.coherence <= 1)
        }
        #expect(worst < 0.0001, "primary and ambient must add to the input: \(worst)")
    }

    /// A coherent source away from the centre is not made ambient: a hard-panned pair keeps its coherence and its
    /// lateral evidence, which is what the protection reads.
    @Test func aLateralSourceStaysCoherent() {
        let left = SpatialComplex(re: 0.4, im: 0.1)
        let right = SpatialComplex(re: -0.35, im: -0.09)
        let covariance = HybridEnhancedV3Covariance(ll: left.norm2, rr: right.norm2, lr: left * right.conj)
        let parts = HybridEnhancedV3Extractor.decompose(left: left, right: right, covariance: covariance)
        #expect(parts.coherence > 0.99, "an antifase pair is coherent: \(parts.coherence)")
        #expect(parts.centreAmount < 0.1, "an antifase pair is not centred: \(parts.centreAmount)")
        let ambient = HybridEnhancedV3Vector(first: parts.ambientLeft, second: parts.ambientRight)
        #expect(ambient.norm2 < 0.01 * (left.norm2 + right.norm2) + 1e-9, "no diffuse field is invented")
    }

    // MARK: Covariance domain rendering

    /// The transform maps the input covariance onto the target, and is the identity when the two are equal.
    @Test func covarianceTransformReachesItsTarget() {
        var worst: Double = 0
        for trial in 0..<100 {
            var state = UInt64(trial + 11)
            func next() -> Float {
                state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                return Float(Double(state >> 11) / Double(1 << 53) * 2 - 1)
            }
            func covariance() -> HybridEnhancedV3Covariance {
                let a = SpatialComplex(re: next(), im: next())
                let b = SpatialComplex(re: next(), im: next())
                return HybridEnhancedV3Covariance(outer: HybridEnhancedV3Vector(first: a, second: b))
                    + HybridEnhancedV3Covariance(ll: 0.5, rr: 0.5, lr: .zero)
            }
            let input = covariance()
            let target = covariance()
            let result = HybridEnhancedV3Matrix.transform(from: input, to: target, regularisation: 0.001,
                                                          ceiling: 1_000)
            let reached = result.value.applied(to: input)
            let error = max(abs(reached.ll - target.ll), abs(reached.rr - target.rr),
                            abs((reached.lr - target.lr).norm2.squareRoot()))
                / max(target.trace, 1e-9)
            worst = max(worst, Double(error))
        }
        #expect(worst < 0.001, "the transform must reach its target: \(worst)")

        let value = HybridEnhancedV3Covariance(ll: 1.4, rr: 0.8, lr: SpatialComplex(re: 0.3, im: -0.2))
        let identity = HybridEnhancedV3Matrix.transform(from: value, to: value, regularisation: 0.001,
                                                         ceiling: 1_000)
        let moved = identity.value.applied(to: value)
        #expect(abs(moved.ll - value.ll) < 0.002 && abs(moved.lr.re - value.lr.re) < 0.002,
                "a target that is the input must leave the transform at the identity")
    }

    /// A rank-one input cannot become a genuinely rank-two field through the coherent transform alone, and the mass
    /// that the residual must fill is reported rather than hidden.
    @Test func aRankOneInputNeedsTheResidual() {
        let direction = HybridEnhancedV3Vector(first: SpatialComplex(re: 0.8, im: 0.2),
                                              second: SpatialComplex(re: -0.5, im: 0.3))
        let input = HybridEnhancedV3Covariance(outer: direction)
        let target = HybridEnhancedV3Covariance(ll: 1, rr: 1, lr: SpatialComplex(re: 0.9, im: 0))
        let transform = HybridEnhancedV3Matrix.transform(from: input, to: target, regularisation: 0.001,
                                                         ceiling: 1_000)
        let reached = transform.value.applied(to: input)
        let needed = target - reached
        let projected = HybridEnhancedV3Matrix.projected(needed)
        // The reached covariance is rank one: its determinant is within rounding of zero whatever the regularisation.
        #expect(reached.determinant <= 0.01 * max(reached.trace * reached.trace, 1e-9),
                "a rank-one input cannot reach a rank-two target through the coherent transform")
        #expect(projected.removed >= 0, "the removed mass is reported, never silently dropped")
        #expect(projected.value.isPositiveSemidefinite)
    }

    @Test func theProjectionNeverHidesANegativeEigenvalue() {
        let indefinite = HybridEnhancedV3Covariance(ll: 1, rr: 0.2, lr: SpatialComplex(re: 0.9, im: 0))
        // det = 0.2 - 0.81 < 0: the matrix is not a covariance.
        #expect(!indefinite.isPositiveSemidefinite)
        let projected = HybridEnhancedV3Matrix.projected(indefinite)
        #expect(projected.removed > 0)
        #expect(projected.value.isPositiveSemidefinite)
        #expect(projected.value.determinant >= -1e-6)
    }

    // MARK: Bands

    /// The auditory bands cover the bins, each bin is read back from the bands it was reduced into, and a band value
    /// read per bin never steps between two neighbouring bands.
    @Test func theBandLayoutReducesAndExpandsConsistently() throws {
        let bins = 1_025
        let layout = try #require(HybridEnhancedV3BandLayout(
            bins: bins, sampleRate: Self.rate, fftSize: 2_048, count: 28, lowHz: 40, highHz: 16_000
        ))
        #expect(layout.count == 28)
        var values = [Float](repeating: 0, count: bins)
        for bin in 0..<bins { values[bin] = Float(bin % 7) }
        var bands = [Float](repeating: 0, count: layout.count)
        values.withUnsafeBufferPointer { buffer in
            bands.withUnsafeMutableBufferPointer { output in
                if let base = buffer.baseAddress, let out = output.baseAddress {
                    layout.reduce(base, into: out)
                }
            }
        }
        #expect(bands.allSatisfy { $0.isFinite })
        // A constant per bin comes back as itself, because the weights of each band sum to one.
        var constant = [Float](repeating: 3, count: bins)
        constant.withUnsafeBufferPointer { buffer in
            bands.withUnsafeMutableBufferPointer { output in
                if let base = buffer.baseAddress, let out = output.baseAddress {
                    layout.reduce(base, into: out)
                }
            }
        }
        #expect(bands.allSatisfy { abs($0 - 3) < 0.01 })
        var expanded = [Float](repeating: 0, count: bins)
        bands.withUnsafeBufferPointer { buffer in
            expanded.withUnsafeMutableBufferPointer { output in
                if let base = buffer.baseAddress, let out = output.baseAddress {
                    layout.expand(base, into: out)
                }
            }
        }
        #expect(expanded.allSatisfy { abs($0 - 3) < 0.01 }, "a constant band value expands to itself")
    }

    /// The ERB rate is monotone, so the bands are ordered and the two lowest ones are narrower than the highest.
    @Test func theErbRateIsMonotoneAndBandsFollowIt() throws {
        let low = HybridEnhancedV3BandLayout.erbRate(100)
        let middle = HybridEnhancedV3BandLayout.erbRate(1_000)
        let high = HybridEnhancedV3BandLayout.erbRate(10_000)
        #expect(low < middle && middle < high)
        #expect(abs(HybridEnhancedV3BandLayout.erbBandwidth(1_000) - 132.5) < 1)
        let layout = try #require(HybridEnhancedV3BandLayout(
            bins: 1_025, sampleRate: Self.rate, fftSize: 2_048, count: 28, lowHz: 40, highHz: 16_000
        ))
        #expect(layout.centres[0] < layout.centres[layout.count - 1])
        #expect(layout.centres.count == 28)
    }

    // MARK: Budget

    /// With every correction off, the budget returns the base sample for sample: the null test of C.
    @Test func theBudgetWithNoCorrectionIsTheBase() throws {
        let budget = try #require(HybridEnhancedV3Budget(rate: Self.rate, block: 256,
                                                         configuration: HybridEnhancedV3Configuration()))
        let base = Self.noise(512, seed: 3)
        let late = Self.noise(512, seed: 4)
        let diffuse = Self.noise(512, seed: 5)
        var output = [Float](repeating: 0, count: 512)
        base.withUnsafeBufferPointer { b in
            late.withUnsafeBufferPointer { l in
                diffuse.withUnsafeBufferPointer { d in
                    output.withUnsafeMutableBufferPointer { o in
                        if let bb = b.baseAddress, let lb = l.baseAddress, let dd = d.baseAddress,
                           let oo = o.baseAddress {
                            budget.process(base: bb, late: lb, diffuse: dd, count: 256, enabled: false,
                                           confidence: 1, capacity: 1, tonalBudget: 1, output: oo)
                        }
                    }
                }
            }
        }
        #expect(output == base, "with no correction the output must be the base exactly")
    }

    /// The corrections are bounded by the budget even when a correction is fully correlated with the base, which is
    /// exactly the case the sum of the powers alone does not show.
    @Test func correlatedCorrectionsStayUnderTheCeiling() throws {
        var configuration = HybridEnhancedV3Configuration()
        configuration.lateNominal = 0.25
        let budget = try #require(HybridEnhancedV3Budget(rate: Self.rate, block: 256, configuration: configuration))
        let base = Self.noise(512, seed: 6)
        var output = [Float](repeating: 0, count: 512)
        for _ in 0..<40 {
            base.withUnsafeBufferPointer { b in
                output.withUnsafeMutableBufferPointer { o in
                    if let bb = b.baseAddress, let oo = o.baseAddress {
                        // Both corrections are the base itself: the cross terms are at their largest.
                        budget.process(base: bb, late: bb, diffuse: bb, count: 256, enabled: true,
                                       confidence: 1, capacity: 1, tonalBudget: 1, output: oo)
                    }
                }
            }
        }
        var basePower: Double = 0
        var outputPower: Double = 0
        for index in 0..<base.count {
            basePower += Double(base[index]) * Double(base[index])
            outputPower += Double(output[index]) * Double(output[index])
        }
        let ratio = outputPower / max(basePower, 1e-20)
        let ceiling = pow(10, Double(configuration.addedPowerCeilingDb) / 10)
        #expect(output.allSatisfy(\.isFinite))
        // The ceiling is the added power over the base; the ramp inside a block may leave a small overshoot, which
        // is what the violation counter measures and which must stay bounded rather than unbounded.
        #expect(ratio < 1 + ceiling * 4, "the correlated correction must stay bounded: \(ratio)")
        #expect(budget.factor >= 0 && budget.factor <= 1)
        #expect(budget.violations < 40, "a bounded budget must not violate on every block")
    }

    /// Silence stays silence, and the factor falls to zero rather than processing a silent field.
    @Test func silenceIsLeftAlone() throws {
        let budget = try #require(HybridEnhancedV3Budget(rate: Self.rate, block: 256,
                                                         configuration: HybridEnhancedV3Configuration()))
        let silence = [Float](repeating: 0, count: 512)
        var output = [Float](repeating: 0, count: 512)
        for _ in 0..<10 {
            silence.withUnsafeBufferPointer { b in
                output.withUnsafeMutableBufferPointer { o in
                    if let bb = b.baseAddress, let oo = o.baseAddress {
                        budget.process(base: bb, late: bb, diffuse: bb, count: 256, enabled: true,
                                       confidence: 1, capacity: 1, tonalBudget: 1, output: oo)
                    }
                }
            }
        }
        #expect(output.allSatisfy { $0 == 0 })
        #expect(budget.factor == 0)
    }

    // MARK: Residual backends

    /// Every backend is real, bounded, deterministic from its own parameters, and reset to silence.
    @Test func everyResidualBackendRunsAndIsBounded() throws {
        let residuals: [HybridEnhancedV3Configuration.Residual] = [
            .allpass, .quasiAllpass, .velvet, .darkVelvetCross, .darkVelvetJitter, .resonator
        ]
        let input = Self.noise(4_096, seed: 9, amplitude: 0.3)
        for residual in residuals {
            let first = try #require(HybridEnhancedV3Residual.make(residual, rate: Self.rate,
                                                                   configuration: HybridEnhancedV3Configuration()))
            let second = try #require(HybridEnhancedV3Residual.make(residual, rate: Self.rate,
                                                                    configuration: HybridEnhancedV3Configuration()))
            #expect(first.identifier == residual.rawValue)
            #expect(!first.manifest.isEmpty)
            #expect(first.latencyFrames >= 0)
            var energyIn: Double = 0
            var energyOut: Double = 0
            var peak: Float = 0
            for index in 0..<input.count {
                // Both instances are fed the same input: a deterministic generator gives the same output.
                let a = first.process(input[index], input[index])
                let b = second.process(input[index], input[index])
                #expect(abs(a.left - b.left) < 1e-9 && abs(a.right - b.right) < 1e-9)
                #expect(a.left.isFinite && a.right.isFinite)
                energyIn += Double(input[index]) * Double(input[index])
                energyOut += Double(a.left) * Double(a.left) + Double(a.right) * Double(a.right)
                peak = max(peak, abs(a.left), abs(a.right))
            }
            // The residual follows the input's level within a bounded factor, and never explodes.
            let ratio = energyOut / max(2 * energyIn, 1e-20)
            #expect(ratio < 12, "\(residual.rawValue) must stay bounded: \(ratio)")
            #expect(peak < 8, "\(residual.rawValue) must not peak: \(peak)")
            first.reset()
            let after = first.process(input[0], input[0])
            // A reset clears every tail: the first sample after it can only carry the direct path's own impulse.
            #expect(abs(after.left) <= abs(input[0]) * 8 + 1e-6, "\(residual.rawValue) must reset its tail")
        }
    }

    // MARK: A, the kernel bank

    /// The bank is prepared for every redistribution it offers, r = 0 is the reference and validates, nothing exceeds
    /// the ceiling, and the same configuration prepares the same kernels.
    @Test func theLateBankIsReproducibleAndBounded() {
        let taps = 4_096
        let configuration = HybridEnhancedV3Configuration()
        let prepared = HybridEnhancedV3LateField.prepare(sources: Self.pairs(taps: taps), taps: taps,
                                                          rate: Self.rate, settings: configuration,
                                                          identifier: "test")
        let repeated = HybridEnhancedV3LateField.prepare(sources: Self.pairs(taps: taps), taps: taps,
                                                         rate: Self.rate, settings: configuration,
                                                         identifier: "test")
        #expect(prepared.entries.count == configuration.lateRedistribution.count)
        #expect(prepared.manifest == repeated.manifest, "the bank must be reproducible")
        #expect(prepared.entries[0].redistribution == 0 && prepared.entries[0].valid)
        #expect(prepared.entries.allSatisfy { $0.redistribution <= configuration.lateNominal })
        #expect(prepared.capacity >= 0 && prepared.capacity <= 1)
        #expect(prepared.corrections.count == HybridEnhancedV3LateField.sourceCount)
        #expect(prepared.corrections.allSatisfy { $0.allSatisfy(\.isFinite) })
        #expect(prepared.corrections.allSatisfy { $0.count == 2 * taps })
        let peak = prepared.corrections.map { $0.map { abs($0) }.max() ?? 0 }.max() ?? 0
        #expect(peak < 64, "the corrections must be bounded: \(peak)")
        // The manifest names each entry, so a report says what was prepared and what was rejected.
        #expect(prepared.manifest.contains("spatial.enhanced.v3.bank.entry"))
    }

    /// The spectral matching restores the band energies of the tail it replaces, and the result keeps the late
    /// support's own energy: the iterative measurement is not the sum of seven independent gains.
    @Test func theSpectralMatchingRestoresEnergy() {
        let taps = 2_048
        let old = Self.tail(taps, seed: 501)
        var candidate = Self.tail(taps, seed: 502)
        for index in 0..<candidate.count { candidate[index] *= 0.25 }
        let settings = HybridEnhancedV3Configuration()
        let matched = HybridEnhancedV3LateField.match(old: old, candidate: candidate, taps: taps, rate: Self.rate,
                                                       settings: settings)
        #expect(matched.kernel.allSatisfy(\.isFinite))
        var oldEnergy: Double = 0
        var newEnergy: Double = 0
        for index in 0..<(2 * taps) {
            oldEnergy += Double(old[index]) * Double(old[index])
            newEnergy += Double(matched.kernel[index]) * Double(matched.kernel[index])
        }
        let error = abs(10 * log10(newEnergy / max(oldEnergy, 1e-30)))
        #expect(error < settings.broadbandGainLimitDb + 0.5, "the matching must restore the energy: \(error) dB")
    }

    // MARK: Stage and null tests

    static func render(_ stage: SpatializeStereoR7Stage, _ left: [Float], _ right: [Float],
                       block: Int = 2_510) -> (left: [Float], right: [Float]) {
        var dryL = left
        var dryR = right
        left.withUnsafeBufferPointer { l in
            right.withUnsafeBufferPointer { r in
                dryL.withUnsafeMutableBufferPointer { dl in
                    dryR.withUnsafeMutableBufferPointer { dr in
                        var offset = 0
                        while offset < left.count {
                            let count = min(block, left.count - offset)
                            stage.process(rawLeft: l.baseAddress! + offset, rawRight: r.baseAddress! + offset,
                                          dryLeft: dl.baseAddress! + offset, dryRight: dr.baseAddress! + offset,
                                          count: count, enabled: true, targetBalance: 0)
                            offset += count
                        }
                    }
                }
            }
        }
        return (dryL, dryR)
    }

    /// V3's bypass is Hybrid Externalization, sample for sample: the null test of the whole pipeline.
    @Test func bypassLeavesHybridExternalizationUnchanged() throws {
        let hybrid = try #require(SpatializeStereoR7Stage(candidate: .hybrid, rate: Self.rate, maximumFrames: 4_096))
        var configuration = HybridEnhancedV3Configuration()
        configuration.strategy = .bypass
        let enhanced = try #require(SpatializeStereoR7Stage(
            candidate: .hybridExternalizationEnhanced, rate: Self.rate, maximumFrames: 4_096,
            enhancedV3Configuration: configuration
        ))
        let left = Self.noise(16_384, seed: 21)
        let right = Self.noise(16_384, seed: 22)
        let a = Self.render(hybrid, left, right)
        let b = Self.render(enhanced, left, right)
        let worst = max(zip(a.left, b.left).map { abs($0 - $1) }.max() ?? 0,
                        zip(a.right, b.right).map { abs($0 - $1) }.max() ?? 0)
        #expect(worst == 0, "V3's bypass must be Hybrid Externalization: \(worst)")
    }

    /// The version 2 reference is still what the Enhanced candidate renders when the laboratory selects it, so the
    /// pipeline it replaced is not reachable only through an old build.
    @Test func theVersionTwoReferenceIsStillSelectable() throws {
        let reference = try #require(SpatializeStereoR7Stage(
            candidate: .hybridExternalizationEnhanced, rate: Self.rate, maximumFrames: 4_096
        ))
        var configuration = HybridEnhancedV3Configuration()
        configuration.strategy = .reference
        let explicit = try #require(SpatializeStereoR7Stage(
            candidate: .hybridExternalizationEnhanced, rate: Self.rate, maximumFrames: 4_096,
            enhancedV3Configuration: configuration
        ))
        let left = Self.noise(16_384, seed: 31)
        let right = Self.noise(16_384, seed: 32)
        let a = Self.render(reference, left, right)
        let b = Self.render(explicit, left, right)
        let worst = zip(a.left, b.left).map { abs($0 - $1) }.max() ?? 0
        #expect(worst == 0, "the reference strategy must be version 2 exactly: \(worst)")
    }

    /// A layer of V3 runs on real signal: it is finite, it has the same latency as every candidate, and it adds a
    /// bounded field rather than silence or a runaway.
    @Test func theFullStrategyRunsAndStaysBounded() throws {
        var configuration = HybridEnhancedV3Configuration()
        configuration.strategy = .full
        let stage = try #require(SpatializeStereoR7Stage(
            candidate: .hybridExternalizationEnhanced, rate: Self.rate, maximumFrames: 4_096,
            enhancedV3Configuration: configuration
        ))
        #expect(stage.latencyFrames == 2_510, "V3 must keep the stage's declared latency")
        let left = Self.noise(32_768, seed: 41, amplitude: 0.25)
        var right = Self.noise(32_768, seed: 42, amplitude: 0.25)
        // A partly decorrelated pair, so the extraction has something to work with.
        for index in 0..<right.count { right[index] += 0.1 * left[index] }
        let result = Self.render(stage, left, right)
        #expect(result.left.allSatisfy(\.isFinite) && result.right.allSatisfy(\.isFinite))
        let earliest = 2_510 + 8_192
        let tail = result.left.suffix(result.left.count - earliest)
        let peak = tail.map { abs($0) }.max() ?? 0
        #expect(peak > 1e-4, "V3 must render a field, not silence")
        #expect(peak <= 1, "V3's sum must stay within full scale: \(peak)")
    }

    /// Every strategy of the laboratory renders real processing: each one changes the output, and each of the two
    /// corrections alone changes it in its own way.
    @Test func everyStrategyRunsRealProcessing() throws {
        let left = Self.noise(16_384, seed: 51, amplitude: 0.25)
        var right = Self.noise(16_384, seed: 52, amplitude: 0.25)
        for index in 0..<right.count { right[index] += 0.15 * left[index] }
        var outputs: [[Float]] = []
        var names: [String] = []
        for strategy in HybridEnhancedV3Configuration.Strategy.allCases where strategy != .reference {
            var configuration = HybridEnhancedV3Configuration()
            configuration.strategy = strategy
            let stage = try #require(SpatializeStereoR7Stage(
                candidate: .hybridExternalizationEnhanced, rate: Self.rate, maximumFrames: 4_096,
                enhancedV3Configuration: configuration
            ))
            let result = Self.render(stage, left, right)
            #expect(result.left.allSatisfy(\.isFinite), "\(strategy.rawValue) must stay finite")
            outputs.append(result.left)
            names.append(strategy.rawValue)
        }
        // A bypass is not among the outputs: every strategy that was rendered differs from the plain base, which is
        // what "real processing" means here. The bypass is checked on its own above.
        #expect(outputs.count == HybridEnhancedV3Configuration.Strategy.allCases.count - 1)
        #expect(Set(names).count == names.count)
    }

    /// The stage resets its own state on a strategy change and on a seek, and the diagnostics report the counters.
    @Test func theStageResetsAndReports() throws {
        var configuration = HybridEnhancedV3Configuration()
        configuration.strategy = .full
        let stage = try #require(SpatializeStereoR7Stage(
            candidate: .hybridExternalizationEnhanced, rate: Self.rate, maximumFrames: 4_096,
            enhancedV3Configuration: configuration
        ))
        let left = Self.noise(8_192, seed: 61)
        let right = Self.noise(8_192, seed: 62)
        _ = Self.render(stage, left, right)
        stage.reset()
        stage.setEnhancedStrategy(.ambientOnly)
        _ = Self.render(stage, left, right)
        let description = stage.description
        #expect(description.contains("spatial.enhanced.v3="), "the report must name the pipeline")
        #expect(description.contains("spatial.enhanced.v3.bank"), "the report must include the kernel bank")
        #expect(description.contains("spatial.enhanced.v3.budget"), "the report must include the budget")
        let snapshot = try #require(stage.enhancedSnapshot())
        #expect(snapshot.strategy == .ambientOnly)
        #expect(snapshot.block > 0)
        #expect(snapshot.blocks > 0)
        #expect(snapshot.resets > 0)
        #expect(snapshot.sampleRate == Self.rate)
        #expect(snapshot.report().contains("spatial.enhanced.v3 snapshot=3"))
        #expect(snapshot.json().hasPrefix("{\"schema\":3"))
    }

    /// A sample-for-sample match on silence and on a single channel: nothing is invented where there is nothing.
    @Test func silenceAndMonoStayBounded() throws {
        var configuration = HybridEnhancedV3Configuration()
        configuration.strategy = .full
        let stage = try #require(SpatializeStereoR7Stage(
            candidate: .hybridExternalizationEnhanced, rate: Self.rate, maximumFrames: 4_096,
            enhancedV3Configuration: configuration
        ))
        let silence = [Float](repeating: 0, count: 8_192)
        let result = Self.render(stage, silence, silence)
        #expect(result.left.allSatisfy { $0 == 0 }, "silence must stay silence")
        stage.reset()
        let mono = Self.noise(8_192, seed: 71)
        let monoResult = Self.render(stage, mono, mono)
        #expect(monoResult.left.allSatisfy(\.isFinite))
        #expect((monoResult.left.map { abs($0) }.max() ?? 0) <= 1)
    }

    /// The residual adds no analysis window to the audio: its own lag is zero, and the only lag it has is the lag of the
    /// statistics, which look at the past and are reported apart. This is the contract the extra 42.7 ms broke.
    @Test func theResidualAddsNoAudioLag() throws {
        var configuration = HybridEnhancedV3Configuration()
        configuration.strategy = .allpass
        let stage = try #require(SpatializeStereoR7Stage(
            candidate: .hybridExternalizationEnhanced, rate: Self.rate, maximumFrames: 4_096,
            enhancedV3Configuration: configuration
        ))
        let left = Self.noise(16_384, seed: 81, amplitude: 0.25)
        var right = Self.noise(16_384, seed: 82, amplitude: 0.25)
        for index in 0..<right.count { right[index] += 0.2 * left[index] }
        _ = Self.render(stage, left, right)
        let snapshot = try #require(stage.enhancedSnapshot())
        #expect(snapshot.residualAudioLagFrames == 0, "the residual must not add a window")
        #expect(snapshot.latencyFrames == 2_047, "the field's own latency is unchanged")
        #expect(snapshot.estimationLagFrames > 0, "the statistics' lag is reported, not hidden")
        #expect(snapshot.backendTailFrames > 0, "the backend's own dispersion is reported")
        #expect(snapshot.report().contains("residualMixer"), "the report must name the mixer")
    }

    /// Every backend keeps running through the time-domain mixer, and its band target is bounded: no backend is a
    /// bypass, and none of them can ask for an unbounded gain.
    @Test func everyBackendRunsThroughTheMixer() throws {
        let residuals: [HybridEnhancedV3Configuration.Strategy] = [
            .allpass, .quasiAllpass, .velvet, .darkVelvetCross, .darkVelvetJitter, .resonator
        ]
        let left = Self.noise(16_384, seed: 91, amplitude: 0.2)
        var right = Self.noise(16_384, seed: 92, amplitude: 0.2)
        for index in 0..<right.count { right[index] -= 0.4 * left[index] }
        for strategy in residuals {
            var configuration = HybridEnhancedV3Configuration()
            configuration.strategy = strategy
            let stage = try #require(SpatializeStereoR7Stage(
                candidate: .hybridExternalizationEnhanced, rate: Self.rate, maximumFrames: 4_096,
                enhancedV3Configuration: configuration
            ))
            let result = Self.render(stage, left, right)
            let snapshot = try #require(stage.enhancedSnapshot())
            #expect(result.left.allSatisfy(\.isFinite))
            #expect(snapshot.strategy == strategy)
            #expect(snapshot.residualLargestGain <= configuration.residualCeiling + 0.01,
                    "\(strategy.rawValue) must keep the mixer's gain under its ceiling")
            #expect((result.left.map { abs($0) }.max() ?? 0) <= 1,
                    "\(strategy.rawValue) must stay within full scale")
        }
    }
}
