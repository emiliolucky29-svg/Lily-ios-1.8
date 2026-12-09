import CryptoKit
import Foundation

/// The measured sets Lily bundles: five directions, two ears, 16,384 taps at 48 kHz each. Sound Lab chooses one, and
/// it is decoded once on the control thread, never in the render callback.
public enum BRIRSetID: String, CaseIterable, Sendable {
    case d1, d2, iosr

    /// As Sound Lab names it.
    public var name: String {
        switch self {
        case .d1: "SADIE II D1"
        case .d2: "SADIE II D2"
        case .iosr: "IoSR Listening Room"
        }
    }

    /// The room and the seat, for the diagnostics.
    public var room: String {
        switch self {
        case .d1: "SADIE II D1, acoustically treated listening room"
        case .d2: "SADIE II D2, the second measured head in the same room"
        case .iosr: "IoSR Listening Room, University of Surrey"
        }
    }
}

/// One measured set: its dataset, its licence and its payload, decoded once. Nothing here is an Apple response and
/// nothing is corrected towards one.
struct BRIRProfile {
    let id: BRIRSetID
    let dataset: String
    let licence: String
    /// The measured directions and the room, including how far they sit from R6's layout.
    let layout: String
    let rate: Double
    let taps: Int
    let sourceNames: [String]
    let rawSHA256: String
    /// One common delay per receiver for the whole set; no per-source delay was applied.
    let delayLeftFrames: Double
    let delayRightFrames: Double
    /// [source][ear * taps + tap], ear 0 left and 1 right. Nil when the payload fails its checksum.
    let filters: [Float]?

    var loaded: Bool { filters != nil }

    /// The two ear responses of `source`.
    func pair(_ source: Int) -> (left: [Float], right: [Float])? {
        guard let filters, source >= 0, source < sourceNames.count else { return nil }
        let start = source * 2 * taps
        return (Array(filters[start..<start + taps]), Array(filters[start + taps..<start + 2 * taps]))
    }
}

/// The bundled sets, each decoded at first use, so only the set that is played is ever in memory.
enum BRIRProfiles {
    static let rate = 48_000.0
    static let taps = 16_384
    static let sourceNames = ["FL", "FR", "C", "SL", "SR"]

    static let d1 = load(.d1)
    static let d2 = load(.d2)
    static let iosr = load(.iosr)

    static func profile(_ id: BRIRSetID) -> BRIRProfile {
        switch id {
        case .d1: d1
        case .d2: d2
        case .iosr: iosr
        }
    }

    /// Reads the payload whole, verifies its SHA-256 and only then decodes it; a mismatch leaves the filters nil rather
    /// than a set that is half read. No resampling, per-ear normalisation, alignment or synthetic tail.
    private static func load(_ id: BRIRSetID) -> BRIRProfile {
        let (file, dataset, licence, layout, digest) = metadata(id)
        func make(_ filters: [Float]?) -> BRIRProfile {
            BRIRProfile(id: id, dataset: dataset, licence: licence, layout: layout, rate: rate, taps: taps,
                        sourceNames: sourceNames, rawSHA256: digest, delayLeftFrames: 0, delayRightFrames: 0,
                        filters: filters)
        }
        guard let url = Bundle.module.url(forResource: file, withExtension: "bin"),
              let data = try? Data(contentsOf: url, options: .mappedIfSafe),
              data.count == sourceNames.count * 2 * taps * 2 else { return make(nil) }
        let measured = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard measured == digest else { return make(nil) }
        let filters = data.withUnsafeBytes { raw in
            (0..<(sourceNames.count * 2 * taps)).map { index in
                Float(Int16(littleEndian: raw.loadUnaligned(fromByteOffset: index * 2, as: Int16.self))) / 32767
            }
        }
        return make(filters)
    }

    /// What each bundled manifest records: the dataset, its licence, the measured layout and the payload's SHA-256.
    private static func metadata(
        _ id: BRIRSetID
    ) -> (file: String, dataset: String, licence: String, layout: String, digest: String) {
        switch id {
        case .d1:
            return (
                "sadie-d1-brir",
                "SADIE II Database, release v2-2 (18-06-2024), Zenodo DOI 10.5281/zenodo.12092466, D1",
                "Apache-2.0, Copyright 2018 University of York; cite Armstrong, Thresh, Murphy, Xie 2018, DOI 10.3390/app8112029",
                "D1 acoustically treated listening room; front 45, centre 0, sides 90 degrees at elevation 0; D1 has no 30 or 110 degree measurement, so R6's layout is moved rather than invented",
                "b35ba782046843a8a0e483cbcf618002225ea95eec36288dedcc25c1cbdeabfb"
            )
        case .d2:
            return (
                "sadie-d2-brir",
                "SADIE II Database, release v2-2 (18-06-2024), Zenodo DOI 10.5281/zenodo.12092466, D2",
                "Apache-2.0, Copyright 2018 University of York; cite Armstrong, Thresh, Murphy, Xie 2018, DOI 10.3390/app8112029",
                "D2, the second measured head of the same database; front 45, centre 0, sides 90 degrees at elevation 0; the 30 and 110 degree measurements are absent here too",
                "842a68392e4158d3724cd83f2802961fd8e96e92e74471ed71ce96c8e5bd6fa7"
            )
        case .iosr:
            return (
                "iosr-brir",
                "IoSR Listening Room Multichannel BRIRs, University of Surrey, DOI 10.15126/surreydata.00813511",
                "Creative Commons Attribution 4.0; cite Francombe 2017; no NonCommercial or ShareAlike variant was used",
                "IoSR listening room, Cortex MK2 head at the front head angle, 22.2 loudspeakers; front 60, centre 0, sides 90 degrees at elevation 0; no 30 degree measurement exists at elevation 0",
                "e9794a0df7ef1aa09053102d7d20521ab5754656380a4ae82d97948338ccb02c"
            )
        }
    }
}
