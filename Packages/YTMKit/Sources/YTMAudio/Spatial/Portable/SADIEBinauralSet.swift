import Foundation

/// Decodes the generated SADIE II set (SADIEProfile.swift) into HRIR pairs. Pure computation, no I/O, no network: it runs
/// on the control thread when a renderer is prepared, never in the render callback.
enum SADIEBinauralSet {
    /// Source order FL, FR, C, SL, SR, each with its left-ear response, then its right-ear response. Empty if the
    /// embedded data is not the size its manifest states.
    static func pairs() -> [HRIRPair] {
        let taps = SADIEProfile.taps
        let sources = SADIEProfile.sourceNames.count
        let samples = sources * 2 * taps
        guard let data = Data(base64Encoded: SADIEProfile.encodedInt16LE, options: .ignoreUnknownCharacters),
              data.count == samples * 2 else { return [] }
        let values: [Float] = data.withUnsafeBytes { raw in
            (0..<samples).map { Float(Int16(littleEndian: raw.loadUnaligned(fromByteOffset: $0 * 2, as: Int16.self))) / 32767 }
        }
        return (0..<sources).map { source in
            let left = source * 2 * taps
            let right = left + taps
            return HRIRPair(left: Array(values[left..<left + taps]), right: Array(values[right..<right + taps]))
        }
    }
}
