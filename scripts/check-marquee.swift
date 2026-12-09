import Foundation

@main struct CheckMarquee {
    static func close(_ a: Double, _ b: Double, _ message: String = "") {
        precondition(abs(a - b) < 0.00001, "\(message): \(a) != \(b)")
    }

    static func main() {
        for width in [201.0, 320.25, 800, 4000] {
            let model = MarqueeMotion(textWidth: width, viewportWidth: 200, displayScale: 3)
            precondition(model.overflows)
            let cycle = model.cycleDuration
            for turn in [0.0, 1, 19, 10000] {
                for hold in [0.001, 4, 7.999, 8.0] {
                    close(model.sample(at: turn * cycle + hold).distance, 0, "eight seconds at home")
                    close(model.sample(at: turn * cycle + hold).leadingFade, 0)
                }
                close(model.sample(at: turn * cycle + 9).distance, model.sample(at: 9).distance, "no drift")
            }
            close(model.sample(at: 9.5).distance - model.sample(at: 9).distance, 14, "28 points/second")
            close(model.sample(at: cycle - 0.000001).distance, model.distance, "complete copy plus gap")
            close(model.sample(at: cycle + 0.000001).distance, 0)
            close(model.sample(at: cycle - 0.000001).leadingFade, 0, "continuous mask at wrap")
            precondition(model.sample(at: 8.05).distance > 0)
            var previous = 0.0
            for step in 0..<1000 {
                let time = 8 + model.movementDuration * Double(step) / 1000
                let sample = model.sample(at: time)
                precondition(sample.distance >= previous, "no autoreverse")
                previous = sample.distance
            }
            for hz in [15, 30, 60, 120] {
                // Sample independently after omitted frames; no integrator state exists to accumulate an error.
                for step in stride(from: 0, to: hz * 10, by: 4) {
                    let time = Double(step) / Double(hz)
                    close(model.sample(at: time).distance, model.sample(at: time + cycle * 7).distance)
                }
            }
            let before = model.sample(at: 8.15 - 0.000001).distance
            let after = model.sample(at: 8.15 + 0.000001).distance
            precondition(abs(after - before) < 0.0001, "ramp joins continuously")
            print("T=\(width): D=\(model.distance), movement=\(model.movementDuration)s, cycle=\(cycle)s")
        }
        for width in [0.0, -1, 100, 200, 200.2, Double.nan, .infinity] {
            let model = MarqueeMotion(textWidth: width, viewportWidth: 200, displayScale: 3)
            precondition(!model.overflows && model.sample(at: 100).distance == 0)
            precondition(model.sample(at: 100).nextBoundary == nil)
        }
        let invalid = MarqueeMotion(textWidth: 300, viewportWidth: 0)
        precondition(!invalid.overflows)
        var linear = MarqueeMotion(textWidth: 300, viewportWidth: 200)
        linear.configuration.rampDuration = 0
        close(linear.movementDuration, 12)
        close(linear.sample(at: 9).distance, 28)
        linear.configuration.scrollSpeed = 0
        precondition(linear.sample(at: 9).nextBoundary == nil)
        print("Marquee model passed: hold, speed, ramps, wrap, mask continuity, invalid sizes, pixel tolerance and skipped-frame sampling")
    }
}
