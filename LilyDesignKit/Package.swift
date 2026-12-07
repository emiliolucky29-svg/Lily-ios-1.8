// swift-tools-version: 6.0
import PackageDescription

// The design kit is split the way the host is: contracts that know nothing of Lily, and the design layer
// that reads them. Neither depends on YTMKit or on the app, so the package resolves and builds on its own.
let package = Package(
    name: "LilyDesign",
    platforms: [.iOS("26.0")],
    products: [
        .library(name: "LilyDesignContracts", targets: ["LilyDesignContracts"]),
        .library(name: "LilyDesign", targets: ["LilyDesign"]),
    ],
    targets: [
        // Foundation and Apple frameworks only.
        .target(name: "LilyDesignContracts", swiftSettings: [.enableUpcomingFeature("ExistentialAny")]),
        // SwiftUI and the contracts. No host types, no network, no audio.
        .target(
            name: "LilyDesign",
            dependencies: ["LilyDesignContracts"],
            resources: [.copy("Resources/feature-coverage.json")],
            swiftSettings: [.enableUpcomingFeature("ExistentialAny")]
        ),
        .testTarget(name: "LilyDesignTests", dependencies: ["LilyDesign"], swiftSettings: [.enableUpcomingFeature("ExistentialAny")]),
        .testTarget(
            name: "LilyDesignContractTests", dependencies: ["LilyDesignContracts"],
            swiftSettings: [.enableUpcomingFeature("ExistentialAny")]
        ),
    ],
    swiftLanguageModes: [.v6]
)
