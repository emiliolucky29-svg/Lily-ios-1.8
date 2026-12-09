import Foundation
#if canImport(UIKit)
import UIKit
#endif

/// What the installed app is, from public APIs only: the bundle it runs as, the values its Info.plist carries,
/// and whether a profile came with it. The signature's own fields — team, App ID, entitlements — can't be read
/// from inside an app on iOS, so those are read on a Mac by `scripts/validate-signed-ipa.sh`.
enum AudioDiagnosticIdentity {
    struct Field: Identifiable {
        /// The report's key, as in `identity.bundle`.
        let key: String
        let label: String
        let value: String

        var id: String { key }
    }

    static var fields: [Field] {
        let bundle = Bundle.main
        func value(_ key: String) -> String {
            guard let text = bundle.object(forInfoDictionaryKey: key) as? String, !text.isEmpty else {
                return "missing"
            }
            return text
        }
        let identifier = bundle.bundleIdentifier ?? "missing"
        let built = value("LilyBuiltBundleIdentifier")
        let backgrounds = bundle.object(forInfoDictionaryKey: "UIBackgroundModes") as? [String] ?? []
        var fields = [
            Field(key: "bundle", label: "Bundle identifier", value: identifier),
            Field(key: "built", label: "Built as", value: built),
            Field(key: "version", label: "Version", value: value("CFBundleShortVersionString")),
            Field(key: "build", label: "Build", value: value("CFBundleVersion")),
            Field(key: "system", label: "iOS", value: ProcessInfo.processInfo.operatingSystemVersionString),
            Field(key: "profile", label: "Embedded profile", value: embeddedProfile ? "present" : "absent"),
            Field(key: "package", label: "Bundle package type", value: value("CFBundlePackageType")),
            Field(key: "minimum", label: "Minimum iOS", value: value("MinimumOSVersion")),
            Field(
                key: "background", label: "Background audio",
                value: backgrounds.contains("audio") ? "audio" : "none"
            ),
            Field(
                key: "routePolicy", label: "Route sharing policy",
                value: value("AVInitialRouteSharingPolicy")
            ),
        ]
        if built == "missing" {
            fields.append(
                Field(
                    key: "discrepancy", label: "Identifier check",
                    value: "Info.plist carries no built identifier"
                )
            )
        } else if built == identifier {
            fields.append(
                Field(key: "discrepancy", label: "Identifier check", value: "matches the built identifier")
            )
        } else {
            fields.append(
                Field(
                    key: "discrepancy", label: "Identifier check",
                    value: "'\(identifier)' isn't the '\(built)' this app was built as: it was signed under another identifier"
                )
            )
        }
        fields.append(
            Field(
                key: "spatialEntitlement", label: "Spatial Audio entitlement",
                value: "not readable from inside the app; a signed IPA has to carry com.apple.developer.spatial-audio.profile-access"
            )
        )
        return fields
    }

    /// A profile's own file is only there once a signing tool has put it in; an unsigned app has none.
    static var embeddedProfile: Bool {
        Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision") != nil
    }

    /// One `identity.` line each, for the report the technical pages, and the export both carry.
    static var reportLines: [String] {
        fields.map { "identity.\($0.key)=\($0.value)" }
    }
}
