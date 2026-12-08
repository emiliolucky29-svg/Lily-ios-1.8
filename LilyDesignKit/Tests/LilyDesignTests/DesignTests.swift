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
    /// from and which stages it has actually reached. A surface added to the design without an entry fails here rather
    /// than passing unnoticed.
    @Test func everySurfaceHasAnEntryWithAnEntryPoint() throws {
        let coverage = try Self.coverage()
        let stages = Set((coverage["stages"] as? [String: Any] ?? [:]).keys)
        #expect(!stages.isEmpty)
        let surfaces = try #require(coverage["surfaces"] as? [[String: Any]])
        #expect(!surfaces.isEmpty)
        let names = Set(surfaces.compactMap { $0["surface"] as? String })
        for required in ["nowPlaying", "lyrics", "artwork", "queue", "album", "playlist", "artist", "library"] {
            #expect(names.contains(required), "no coverage entry for \(required)")
        }
        for surface in surfaces {
            let name = surface["surface"] as? String ?? "?"
            #expect((surface["entryPoint"] as? String)?.isEmpty == false, "\(name) has no entry point")
            #expect((surface["files"] as? [String])?.isEmpty == false, "\(name) names no files")
            let actions = surface["actions"] as? [[String: Any]] ?? []
            #expect(!actions.isEmpty, "\(name) names no actions")
            for action in actions {
                let label = action["name"] as? String ?? "?"
                #expect((action["entry"] as? String)?.isEmpty == false, "\(name).\(label) has no entry")
                let claimed = action["stages"] as? [String] ?? []
                #expect(!claimed.isEmpty, "\(name).\(label) claims no stage at all")
                for stage in claimed {
                    #expect(stages.contains(stage), "\(name).\(label) has the unknown stage '\(stage)'")
                }
            }
        }
    }

    /// The record says in one place whether a real build has compiled the design. Nothing may be marked `compiled`
    /// or `reachable` while it says none has: those two words mean a build and a run, and a document that claimed
    /// them from a file's existence would be the exact overclaim this kit is written to avoid.
    @Test func nothingClaimsABuildOrARunBeforeThereIsOne() throws {
        let coverage = try Self.coverage()
        let compiled = try #require(coverage["compiled"] as? [String: Any])
        let any = try #require(compiled["any"] as? Bool)
        let surfaces = try #require(coverage["surfaces"] as? [[String: Any]])
        for surface in surfaces {
            let name = surface["surface"] as? String ?? "?"
            for action in surface["actions"] as? [[String: Any]] ?? [] {
                let label = action["name"] as? String ?? "?"
                let claimed = action["stages"] as? [String] ?? []
                if !any {
                    #expect(!claimed.contains("compiled"), "\(name).\(label) claims compiled while no build has")
                    #expect(!claimed.contains("reachable"), "\(name).\(label) claims reachable while nothing has run")
                    #expect(!claimed.contains("tested"), "\(name).\(label) claims tested while nothing has run")
                }
            }
        }
    }

    /// A capability left entirely to the host is a decision, and it has to be written down with its reason. Once
    /// every capability has been wired, "not wired" stops being the interesting case; what still matters is that the
    /// record keeps naming what the host owns, and says why our screens do not offer it.
    @Test func everyCapabilityLeftToTheHostSaysWhy() throws {
        let coverage = try Self.coverage()
        let surfaces = try #require(coverage["surfaces"] as? [[String: Any]])
        var leftToTheHost = 0
        for surface in surfaces {
            let name = surface["surface"] as? String ?? "?"
            for action in surface["actions"] as? [[String: Any]] ?? [] {
                let claimed = action["stages"] as? [String] ?? []
                guard claimed == ["official"] else { continue }
                leftToTheHost += 1
                #expect(
                    (action["why"] as? String)?.isEmpty == false,
                    "\(name).\(action["name"] as? String ?? "?") is left entirely to the host and says no why"
                )
            }
        }
        #expect(leftToTheHost > 0, "the record names no capability as the host's own any more")
    }

    private static func coverage() throws -> [String: Any] {
        let url = try #require(Bundle.module.url(forResource: "feature-coverage", withExtension: "json"))
        let data = try Data(contentsOf: url)
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
}
