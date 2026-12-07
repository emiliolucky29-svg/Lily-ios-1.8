# Audio Diagnostics — Spatial, Soft, Precise

## Research before implementation

The references were inspected before changing the UI. The web inspector reviewed actual stills of Endel, Apple hardware/Spatial Audio, Nothing Ear and Portal, together with Apple's WWDC transcripts and HIG text. This is a synthesis, not a reproduction of another app's screen.

| Reference | Useful decision | Lily's interpretation |
| --- | --- | --- |
| [Apple: Spatial Audio / Endel](https://developer.apple.com/news/?id=0vz78ua8) | Depth comes from intersecting planes, light behind a form and different foreground/background weights, not concentric circles around a symbol. | Perspective-projected orbital paths split into front/rear layers around a shaded sphere. |
| [Endel: Tune Sound](https://60fps.design/apps/endel) | Fine curves and sparse sources can communicate acoustic space without technical controls. | Six related procedural scenes; no interactive handles implying control of system spatialization. |
| [Endel onboarding](https://theappfuel.com/examples/endel_onboarding) | A continuous graphic field and restrained actions create continuity. | One surface, shared geometry, neutral primary actions and short text links. No Settings rows for navigation. |
| [Apple Hearing Health](https://www.apple.com/newsroom/2024/10/how-apple-developed-the-worlds-first-end-to-end-hearing-health-experience/) | Hardware lighting, clear instruction and controlled visual density make a technical experience approachable. | Small integrated preparation illustration, three requirements, a single actionable message per failing requirement. |
| Apple AirPods / Vision Pro / Music | Pearlescent surfaces, product volume, editorial hierarchy and grouping rather than decorative cards. | Left-aligned editorial titles, 26 pt margins, limited typography and a lit graphic region without a rectangular container. |
| [Nothing Ear](https://www.clubic.com/test-produit-529869-test-nothing-ear-des-ecouteurs-complets-et-matures.html) | Depth and visible internal structure communicate precision. | Fine layered geometry, without Nothing's typography, red branding or hardware imagery. |
| [Portal](https://apps.apple.com/us/app/portal-escape-into-nature/id1436994560) | The scene communicates the listening experience; controls remain subordinate. | The field is the hero, not an enlarged functional symbol. |
| [WWDC25 356](https://developer.apple.com/videos/play/wwdc2025/356/) / [323](https://developer.apple.com/videos/play/wwdc2025/323/) | Content and navigation occupy different layers; hierarchy comes from layout and grouping. | Native `.glass` navigation buttons only; no glass on the field, answers, requirements or report. |

Additional references: [Design Resources](https://developer.apple.com/design/resources/), HIG [principles](https://developer.apple.com/design/human-interface-guidelines/design-principles), [typography](https://developer.apple.com/design/human-interface-guidelines/typography), [layout](https://developer.apple.com/design/human-interface-guidelines/layout), [color](https://developer.apple.com/design/human-interface-guidelines/color), [materials](https://developer.apple.com/design/human-interface-guidelines/materials), [buttons](https://developer.apple.com/design/human-interface-guidelines/buttons) and [onboarding](https://developer.apple.com/design/human-interface-guidelines/onboarding).

Research limits: HIG illustrations and some Design Resources content did not render. Endel videos were inspected as stills, not verified in motion. Portal's App Store link redirected to a non-HTTP scheme, so the inspector used indexed screenshots instead. The two current-state screenshots mentioned in the request were not available as files; the baseline was established from source and the user's description.

## Implementation

All implementation changes are confined to `App/Sources/Settings/`:

- `SpatialFieldView.swift`: bounded SwiftUI Canvas scene, projected ellipses, depth-separated arcs, small source nodes, radial sphere shading and local desaturated illumination. No downloaded images, external libraries, motion sensors, microphone or audio-render inputs.
- `AudioDiagnosticDesign.swift`: local adaptive palette, typography, screen/navigation scaffold, action dock, automatic status indicators, selection options and technical readout components.
- `AudioDiagnosticPages.swift`: value-only welcome, preparation, listening, results and matrix views. These are shared with previews, not parallel mock screens.
- `AudioDiagnosticsScreen.swift`: live route presentation, navigation to the new pages, existing session ownership, subjective summary copy that excludes Off.
- `AudioDiagnosticFlow.swift`: connects the new views to the existing session and explicit diagnostic actions. Retains the readiness conditions, C/D warning and stored answers. Restores A on results/departure and reapplies the displayed variant when resuming before accepting another mark.
- `AudioDiagnosticAdvanced.swift`: same manual tools and parser, now with shared typography, a collapsible tools area and expandable readout sections.
- `AudioDiagnosticReport.swift`: shared surface, native navigation and selectable report text; bundled document/export content retained.
- `AudioDiagnosticPreviews.swift`: DEBUG-only fixtures, no AppModel or player construction.

### Graphic family

1. Introduction: six intersecting orbital planes, source nodes and a softly lit listening sphere.
2. Preparation: three contained planes and a smaller listening point.
3. Stereo: two clearly separated sources with inward acoustic arcs, labelled L/R.
4. Fixed: an enclosing field with stationary sources and reference ticks.
5. Head Tracked: stationary field with a small top-view listener moving slightly inside it. The movement is illustrative, never tied to a measured head pose.
6. Results: two reduced orbital planes; no badge, reward or fabricated measurement.

Animations are confined to the illustration, capped at 20 fps, paused offscreen/inactive and disabled for Reduce Motion, low-power mode and preview fixtures. Reduce Transparency removes the ambient halo. Increased Contrast strengthens lines and control outlines. Runtime playback performance has not been profiled.

### Hierarchy and accessibility

- Editorial title 34 pt; step title 30 pt; body 17 pt; supporting text 14 pt; metadata 12–13 pt. Uses Lily's existing Dynamic Type font modifier and native SF fonts.
- Content width capped at 460 pt, side margins 26 pt. Introduction illustration adapts between 200 and 240 pt; preparation is 124 pt.
- Neutral primary control, at least 54 pt high, allowed to grow with its text. Navigation/text actions have at least 44 pt hit areas.
- No fixed one-line truncation on titles, requirements or result names. At accessibility sizes the compact results matrix becomes a vertically readable result for each variant.
- A checkmark means ready; an hourglass means waiting. Neither is an interactive selection control.
- Selected responses use a quiet surface and accent checkmark with selection haptics. Selection is saved immediately by the existing mechanism; Continue advances the test, not a second recording step.
- Off uses reference-specific response labels. Its stored answer remains available in the full report but does not count toward spatial success.
- Device names come from the current route and refresh on route changes. A name/route flag is not proof of hardware compatibility or an audible spatial effect. Non-AirPods outputs are not labelled as AirPods.

### Functional boundary

No changes in this iteration to AVAudioEngine, AudioGraph, SoundUnit, Automix, crossfade, WSOLA, PlaybackClock, PCM, AVAudioSession configuration, package sources, A–D graph implementations, media registration or persistent user settings. Snapshot and listening-mark functions remain the existing functions. The report still includes all variants, Off/Fixed/Head Tracked answers and the existing diagnostic report. Only its human-readable subjective summary changed.

Public APIs checked against Apple documentation: `.glass` is available on iOS 26; `.buttonBorderShape(.circle)` predates iOS 26. The project deployment target is iOS 26.0. No project-file changes or dependencies were required.

## Verification

Completed on the remote build Mac:

- `xcode_build`, Lily, Release, simulator: **passed**.
- `zsh scripts/lint.sh`: **passed** (`LINT_EXIT=0`).
- `zsh scripts/build-ipa.sh`: **passed**, generated `build/Lily.ipa` (5.6 MB).
- `zsh scripts/validate-ipa.sh build/Lily.ipa`: **passed**. `Payload/Lily.app`, `local.lily.ios`, 1.0.4 (1), iOS 26+, arm64, iPhoneOS, unsigned. App size 9.4 MB.
- `xcode_build`, Lily, Debug, simulator: **passed**, including DEBUG-only preview source.
- Reference search: no remaining `DiagnosticRings`, `DiagnosticHeroView` or `DiagnosticStepLayout` usage.

The IPA exists on the remote build machine; the command tool does not copy it into the device project or provide a download URL. It is unsigned, not an install link.

### Visual review remains pending

No SwiftUI previews or screenshots of the implemented app were rendered. The build Mac has no simulators and the Run tool does not return screenshots. Compilation and lint are not visual approval. No claim is made that the composition, clipping, glass rendering or motion has been visually validated.

The following real-page fixtures exist in **both light and dark**:

- Welcome / disconnected.
- Welcome / connected.
- Preparation / incomplete, including the compact simulator notice.
- Preparation / complete.
- Stereo reference.
- Fixed.
- Head Tracked.
- Results.
- Advanced Diagnostics.

Additional fixtures cover 320 × 568 welcome and accessibility-size results/Head Tracked. Fixtures are clearly labelled in source and excluded from Release builds.

Still to inspect on rendered previews or device: title wrapping, footer reachability, ordinary-size welcome without scrolling, line visibility in both appearances, field proportions, VoiceOver order, large-text layouts, Reduce Motion/Transparency, selected response contrast and scroll behaviour. Still to exercise on a physical iPhone: route changes, Control Center round-trip, back/forward answer persistence, temporary departure, A restoration, C/D volume warning, actual A–D comparisons and full report sharing.
