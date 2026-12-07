import SwiftUI
import YTMAudio
import YTMCore

/// Advanced Diagnostics only: the same playback, the same position, the same loudness, switching candidates without
/// restarting the song. It is a listening comparison, not a claim of Apple equivalence.
struct SpatialSoundLabScreen: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @State private var blind = false

    private static let candidates = SpatializeStereoR7Stage.Candidate.allCases
    private static let profiles = BRIRSetID.allCases

    /// The chosen room and tail, as Settings keeps them.
    private var depth: String {
        String(app.settings.value.spatialAcoustic.split(separator: "+").first ?? "measured")
    }

    private var late: String {
        let parts = app.settings.value.spatialAcoustic.split(separator: "+")
        return parts.count > 1 ? String(parts[1]) : "full"
    }

    var body: some View {
        @Bindable var settings = app.settings
        Form {
            Section {
                ForEach(Self.profiles, id: \.rawValue) { profile in
                    Button {
                        app.player.setSpatialProfile(profile.rawValue)
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(profile.name).foregroundStyle(theme.text)
                                Text(Self.detail(profile))
                                    .font(.caption)
                                    .foregroundStyle(theme.textDim)
                            }
                            Spacer()
                            if settings.value.spatialProfile == profile.rawValue {
                                Image(systemName: "checkmark").foregroundStyle(theme.text)
                            }
                        }
                    }
                }
            } header: {
                Text("Measured sets")
            } footer: {
                Text("A different set is a different room and seating, measured, not an Apple response. Changing it rebuilds the renderer as a device change does: the song carries on from the same position after a short gap.")
            }
            Section {
                ForEach(AcousticDepth.allCases, id: \.rawValue) { depth in
                    Button {
                        app.player.setSpatialAcoustic("\(depth.rawValue)+\(late)")
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(depth.name).foregroundStyle(theme.text)
                                Text(depth.detail)
                                    .font(.caption)
                                    .foregroundStyle(theme.textDim)
                            }
                            Spacer()
                            if app.settings.value.spatialAcoustic.hasPrefix(depth.rawValue + "+") {
                                Image(systemName: "checkmark").foregroundStyle(theme.text)
                            }
                        }
                    }
                }
            } header: {
                Text("Room")
            } footer: {
                Text("How much of the measured room is kept, from the measured response itself to the smallest room Lily can render. Changing it rebuilds the renderer as a device change does: the song carries on from the same position after a short gap.")
            }
            Section {
                ForEach(AcousticLate.allCases, id: \.rawValue) { late in
                    Button {
                        app.player.setSpatialAcoustic("\(depth)+\(late.rawValue)")
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(late.name).foregroundStyle(theme.text)
                                Text(late.detail)
                                    .font(.caption)
                                    .foregroundStyle(theme.textDim)
                            }
                            Spacer()
                            if app.settings.value.spatialAcoustic.hasSuffix("+" + late.rawValue) {
                                Image(systemName: "checkmark").foregroundStyle(theme.text)
                            }
                        }
                    }
                }
            } header: {
                Text("Late field")
            } footer: {
                Text("How far the measured tail reaches. A shorter tail keeps the direct arrival and the first reflections and drops the far end of the room; these are experimental candidates, not presets.")
            }
            Section {
                ForEach(Self.candidates, id: \.rawValue) { candidate in
                    Button {
                        app.player.setSpatialCandidate(candidate.rawValue)
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(blind ? "Candidate \(Self.candidates.firstIndex(of: candidate).map { $0 + 1 } ?? 0)" : candidate.name)
                                    .foregroundStyle(theme.text)
                                Text(blind ? "Hidden until the comparison ends" : Self.detail(candidate))
                                    .font(.caption)
                                    .foregroundStyle(theme.textDim)
                            }
                            Spacer()
                            if settings.value.spatialCandidate == candidate.rawValue {
                                Image(systemName: "checkmark").foregroundStyle(theme.text)
                            }
                        }
                    }
                    .disabled(app.player.current == nil)
                }
            } header: {
                Text("Listening candidates")
            } footer: {
                Text("Every candidate renders the set above from the same song and position, with one output latency. Apple Music is not compared here.")
            }
            Section("Comparison") {
                Toggle("Blind names", isOn: $blind)
                Text("Spatialize stereo in Settings chooses whether Lily renders at all. Sound Lab only chooses which voice is heard; apply the same comfortable volume by ear.")
                    .font(.caption)
                    .foregroundStyle(theme.textDim)
            }
        }
        .navigationTitle("Spatial Sound Lab")
        .navigationBarTitleDisplayMode(.inline)
    }

    private static func detail(_ profile: BRIRSetID) -> String {
        switch profile {
        case .d1:
            "The first seat of the measured room, at 45 and 90 degrees: Lily's original set."
        case .d2:
            "The second measured head of the same database, at 45 and 90 degrees; its own published level and room gain apply."
        case .iosr:
            "Another room, measured with 22.2 loudspeakers at 60 and 90 degrees; calibrated to its own energy."
        }
    }

    private static func detail(_ candidate: SpatializeStereoR7Stage.Candidate) -> String {
        switch candidate {
        case .trueStereo:
            "Measured front pair, both ears crossing: the most faithful to the stereo mix, and the reference the other candidates are compared with."
        case .externalizedStereo:
            "The front pair with its phantom centre corrected towards the set's own measured centre, and the whole measured room around you: the candidate built to sound outside the head."
        case .hybrid:
            "The measured front pair untouched, with a conservative, band-dependent ambient field around you: the externalization that keeps the front scene's own fidelity."
        case .adaptiveSurround:
            "The five measured directions, fed by the adaptive primary and ambient upmixer: the experimental comparator."
        }
    }
}
