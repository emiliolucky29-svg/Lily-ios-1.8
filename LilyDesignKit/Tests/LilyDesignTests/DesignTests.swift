import Foundation
import Testing
@testable import LilyDesign

// What the design computes on its own, checked without a screen: the numbers the views draw from.

struct DesignFormattingTests {
    @Test func secondsReadAsThePlayerWordsThem() {
        #expect(DesignFormatting.duration(0) == "0:00")
        #expect(DesignFormatting.duration(7) == "0:07")
        #expect(DesignFormatting.duration(187) == "3:07")
        #expect(DesignFormatting.duration(3599) == "59:59")
        #expect(DesignFormatting.duration(3600) == "1:00:00")
        #expect(DesignFormatting.duration(-5) == "0:00")
    }

    @Test func aCountIsSingularForOne() {
        #expect(DesignFormatting.count(1, "song") == "1 song")
        #expect(DesignFormatting.count(12, "song") == "12 songs")
        #expect(DesignFormatting.count(0, "song") == "0 songs")
    }
}

struct DesignMetricsTests {
    @Test func theDefaultMetricsAreA430PointPhone() {
        let metrics = DesignMetrics.phone
        #expect(metrics.width == 430)
        #expect(metrics.playerPadding == 32)
        #expect(!metrics.hasHinge)
    }
}

struct FeatureCoverageTests {
    /// The record the kit ships must describe every surface it claims, and every entry must name where it is reached
    /// from. A surface added to the design without an entry fails here rather than passing unnoticed.
    @Test func everySurfaceHasAnEntryWithAnEntryPoint() throws {
        let coverage = try Self.coverage()
        let states = Set((coverage["states"] as? [String: Any] ?? [:]).keys)
        #expect(!states.isEmpty)
        let surfaces = try #require(coverage["surfaces"] as? [[String: Any]])
        #expect(!surfaces.isEmpty)
        let names = Set(surfaces.compactMap { $0["surface"] as? String })
        for required in ["nowPlaying", "lyrics", "artwork", "queue", "album", "playlist", "artist", "library"] {
            #expect(names.contains(required), "no coverage entry for \(required)")
        }
        for surface in surfaces {
            let name = surface["surface"] as? String ?? "?"
            #expect((surface["entryPoint"] as? String)?.isEmpty == false, "\(name) has no entry point")
            let state = surface["state"] as? String ?? ""
            #expect(states.contains(state), "\(name) has the unknown state '\(state)'")
            let actions = surface["actions"] as? [[String: Any]] ?? []
            #expect(!actions.isEmpty, "\(name) names no actions")
            for action in actions {
                let label = action["name"] as? String ?? "?"
                #expect((action["entry"] as? String)?.isEmpty == false, "\(name).\(label) has no entry")
                let actionState = action["state"] as? String ?? ""
                #expect(states.contains(actionState), "\(name).\(label) has the unknown state '\(actionState)'")
            }
        }
    }

    /// A capability the design does not reach is a decision, and it has to be written down. This is the check that a
    /// surface whose own screen replaces an official one still names what the official screen could do.
    @Test func everyReplacedSurfaceNamesWhatItDoesNotReach() throws {
        let coverage = try Self.coverage()
        let surfaces = try #require(coverage["surfaces"] as? [[String: Any]])
        let withGaps = surfaces.filter { surface in
            (surface["actions"] as? [[String: Any]] ?? []).contains { $0["state"] as? String == "hostOnly" }
        }
        #expect(!withGaps.isEmpty, "no surface records a hostOnly gap: official main has moved beyond our base, so some must exist")
        for surface in withGaps {
            let name = surface["surface"] as? String ?? "?"
            #expect((surface["files"] as? [String])?.isEmpty == false, "\(name) names no files")
        }
    }

    private static func coverage() throws -> [String: Any] {
        let url = try #require(Bundle.module.url(forResource: "feature-coverage", withExtension: "json"))
        let data = try Data(contentsOf: url)
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
}
