import Foundation

/// ITU-R BS.1770's K-weighting, as the two biquads the recommendation defines: a high shelf and a high pass. The
/// calibration and the harness share this one definition, so the level the wet gain targets and the level a meter reads
/// are weighed the same way. It is a filter response, not a claim of conformity: the harness's gated meter is what the
/// measurements use, and no broadcast target is imposed on music.
enum KWeighting {
    /// The shelf, then the high pass, at `rate`; `b` and `a` are each b0, b1, b2 and a0, a1, a2 with a0 = 1.
    static func coefficients(rate: Double) -> (shelf: (b: (Double, Double, Double), a: (Double, Double, Double)),
                                              highPass: (b: (Double, Double, Double), a: (Double, Double, Double))) {
        // Stage 1: a high shelf at about 1.68 kHz.
        let k = tan(.pi * 1_681.974450955533 / rate)
        let vh = pow(10, 3.999843853973347 / 20)
        let vb = pow(vh, 0.4996667741545416)
        let q = 0.7071752369554196
        let a0 = 1 + k / q + k * k
        let shelf = (
            b: ((vh + vb * k / q + k * k) / a0, 2 * (k * k - vh) / a0, (vh - vb * k / q + k * k) / a0),
            a: (1.0, 2 * (k * k - 1) / a0, (1 - k / q + k * k) / a0)
        )
        // Stage 2: a high pass at about 38 Hz.
        let k2 = tan(.pi * 38.13547087602444 / rate)
        let q2 = 0.5003270373238773
        let a2 = 1 + k2 / q2 + k2 * k2
        let highPass = (
            b: (1 / a2, -2 / a2, 1 / a2),
            a: (1.0, 2 * (k2 * k2 - 1) / a2, (1 - k2 / q2 + k2 * k2) / a2)
        )
        return (shelf, highPass)
    }

    /// The squared magnitude of the whole K-weighting at `frequency`, which is what a meter's filters apply.
    static func squared(_ frequency: Double, rate: Double) -> Double {
        guard frequency > 0, rate > 0, frequency < rate / 2 else { return 0 }
        let stages = coefficients(rate: rate)
        return magnitude(stages.shelf, frequency, rate) * magnitude(stages.highPass, frequency, rate)
    }

    /// Filters `values` through the two biquads, as a meter does before it sums the energy.
    static func filter(_ values: [Float], rate: Double) -> [Float] {
        let stages = coefficients(rate: rate)
        return biquad(biquad(values, stages.shelf, rate), stages.highPass, rate)
    }

    private static func magnitude(_ stage: (b: (Double, Double, Double), a: (Double, Double, Double)),
                                  _ frequency: Double, _ rate: Double) -> Double {
        let w = 2 * Double.pi * frequency / rate
        let z1 = (cos(w), -sin(w))
        let z2 = (cos(2 * w), -sin(2 * w))
        let numeratorReal = stage.b.0 + stage.b.1 * z1.0 + stage.b.2 * z2.0
        let numeratorImaginary = stage.b.1 * z1.1 + stage.b.2 * z2.1
        let denominatorReal = stage.a.0 + stage.a.1 * z1.0 + stage.a.2 * z2.0
        let denominatorImaginary = stage.a.1 * z1.1 + stage.a.2 * z2.1
        let denominator = denominatorReal * denominatorReal + denominatorImaginary * denominatorImaginary
        guard denominator > 0 else { return 0 }
        return (numeratorReal * numeratorReal + numeratorImaginary * numeratorImaginary) / denominator
    }

    private static func biquad(_ values: [Float], _ stage: (b: (Double, Double, Double), a: (Double, Double, Double)),
                               _ rate: Double) -> [Float] {
        _ = rate
        var previous = (Double(0), Double(0))
        var output = [Float](repeating: 0, count: values.count)
        for index in values.indices {
            let value = Double(values[index])
            let filtered = stage.b.0 * value + previous.0
            previous.0 = stage.b.1 * value - stage.a.1 * filtered + previous.1
            previous.1 = stage.b.2 * value - stage.a.2 * filtered
            output[index] = Float(filtered)
        }
        return output
    }
}
