# Spatialize stereo (Fixed): research, implementation and limits

Lily's own fixed binaural renderer, as an alternative to the system's Spatialize Stereo → Fixed. It never claims to
be Apple's renderer, and nothing here was measured on AirPods: everything below is either documentation read, code
inspected, or local offline rendering on a Mac.

## What the sources actually say

| Source | Verified content | Not supported by it |
| --- | --- | --- |
| [Apple: Generating spatial audio from a multichannel stream](https://developer.apple.com/documentation/audiotoolbox/generating-spatial-audio-from-a-multichannel-audio-stream) (sample MIT, `LICENSE.txt` 2024 Apple) | Pull model, `AudioComponentFindNext`/`InstanceNew`, output `Stereo` on `kAudioUnitScope_Output`, `kAudioUnitProperty_SpatializationAlgorithm = UseOutputType`, `SpatialMixerSourceMode = AmbienceBed`, `SpatialMixerOutputType = Headphones`, `SpatialMixerEnableHeadTracking = 1` | Anything about 2-channel stereo input: the sample feeds 8 channels and its text (`MPEG_7_1_A`) contradicts its code (`Atmos_7_1_4`) |
| [allowedAudioSpatializationFormats (renderer)](https://developer.apple.com/documentation/avfoundation/avsamplebufferaudiorenderer/allowedaudiospatializationformats) / [player item](https://developer.apple.com/documentation/avfoundation/avplayeritem/allowedaudiospatializationformats) | `monoAndStereo`, `multichannel`, `monoStereoAndMultichannel`; the earlier assertion that `.none` does not exist is withdrawn pending an SDK declaration check; the documented player-item default is `multichannel` for audio-only content | Any guarantee that widening the declaration produces an audible effect |
| [isSpatialAudioEnabled](https://developer.apple.com/documentation/avfaudio/avaudiosessionportdescription/isspatialaudioenabled) | A capability flag, typical of 2-channel hardware with enhanced multichannel playback | That the system is rendering spatial audio now, or that Fixed is selected |
| [AVAudioEnvironmentNode](https://developer.apple.com/documentation/avfaudio/avaudioenvironmentnode) | Spatialization only for mono connection formats; multichannel output only with `AudioUnit` layouts (no LFE/7.1.4); `applicableRenderingAlgorithms` | Any stereo input spatialization |
| [AirPods guide: spatial audio and head tracking](https://support.apple.com/guide/airpods/dev00eb7e0a3/web) | Per app, in Control Center: Off, Fixed, Head Tracked; the setting persists **for that app** | Any app API to read or set that state |
| [Logic Pro: monitoring formats](https://support.apple.com/guide/logicpro/monitoring-formats-lgcp179f27c1/mac) | The Apple Renderer's Music mode *is* Apple Music's headphone virtualization | That it is a stereo upmixer (it renders object mixes) |
| [WWDC25/251](https://developer.apple.com/videos/play/wwdc2025/251/) | `AUAudioMix` → `AUSpatialMixer`, FOA (4-channel) captured audio | Any stereo upmix API |
| [pnck/foo_out_avfoundation](https://github.com/pnck/foo_out_avfoundation) (Apache-2.0, `main` HEAD `9faa15a9bf949cf6069a2211fb4cc4d8d3f5f506`) | FFT 2048/512, sqrt-Hann, covariance smoothing 50 ms, 2→5.1 with bass management (−12 dB mains floor, 113 Hz), LFE from the mains, rear all-pass decorrelation 0.7 with 149/211 and 179/263 samples | That any of it matches Apple |
| [yukij3/atmos-control](https://github.com/yukij3/atmos-control) (MIT, HEAD `d2d89a6cd27e5dd9341ab9a8f05469f203791511`) | On macOS 26.5.1, a raw AUSpatialMixer, without the spatial-audio profile entitlement, spatialized for AirPods Pro 3 | Any macOS 27.2 result, any iOS result, any device-name detection |
| [mnaganov: headphone stereo, part III](https://mnaganov.github.io/2023/12/headphone-stereo-improved-part-iii.html) | One listener's AirPods Pro 2 Fixed measurement: no reverb below ~120 Hz, Ambient dominance near 2/6.5/11 kHz | A universal Apple specification |
| [Patents US11417347B2](https://patents.google.com/patent/US11417347B2/en), [US20240314509A1](https://patents.google.com/patent/US20240314509A1) | BRIR bass correction, ambience extraction | Any shipping-feature equivalence; a patent grants no licence |

Not accessible, therefore unverified: AES e-library 13930/14334/14659 (Cloudflare bot check), several HIG example
images, fuzzy-giggle's impulse responses (no licence at all), the ASH datasets (CC BY-NC-SA / AGPL), and Portal's App Store
page. Nothing from those is used or encoded here.

## What was implemented

- `Spatial/Portable/` — the R7 production engine:
  - `BRIRProfile` — SADIE II D1 measured room, five directions at elevation 0, decoded once on the control thread.
  - `PartitionedBRIRRenderer` — uniform 256-frame partitions, preallocated FFTs, frequency-domain delay lines and overlap-add, no allocation in `process`.
  - `SpatializeStereoR7Stage` — true stereo (two inputs, four measured paths), the five-source adaptive scene, and the hybrid front + measured-side ambience. All share one latency and blend wet over 100 ms when the candidate changes.
  - `SpatialPeakGuard` — 4x intersample detector on the wet branch.
- `SoundUnit.swift` — R7 sits after the equaliser on the final mix; OFF keeps the original stereo plus legacy limiter, and ON suspends crossfeed/wide/mono without overwriting their preferences.
- `AudioGraph.swift` — route gate from public route types; the candidate is stored separately and only Sound Lab writes it.
- `SpatialSoundLabScreen.swift` — Advanced Diagnostics comparison: same song, position, output and latency, with an optional blind name switch.
- `R6` (`SpatialProductionStage`, `PrimaryAmbientUpmixer`, `SpatialSceneRenderer`) is kept as a reference, not the default.

## Results actually obtained

Mac host, Xcode 27.1, SDK 27.1, Apple Silicon:

| Check | Result |
| --- | --- |
| R7 and selected spatial/sound/engine tests | 48 tests in 7 suites pass with warnings as errors |
| Measured payload | 327,680 bytes, SHA-256 `b35ba782…abfb`, checksum verified on decode |
| Partitioned vs direct convolution | Largest difference under 1e-4 on a 48-tap filter |
| True stereo | Left impulse reaches the far ear, later and quieter |
| Candidates | Same 400-frame latency; true stereo and the five-source scene differ |
| Non-finite input | Removed before and after the wet renderer |

## Limits, stated plainly

- **Nothing was heard.** No AirPods, iPhone or Apple Music comparison; similarity is not claimed.
- **R6 was rejected by listening**, which is why it is no longer the default.
- **The measured room is narrower than R6's layout**: SADIE D1 has ±45 and ±90, not ±30 and ±110.
- **Latency is 400 frames**, constant on OFF.
- **The partition is uniform**, and iPhone CPU/deadline behaviour is not measured.
- **No tonal calibration** beyond the database's own diffuse-field equalisation was applied.
- **Turn system spatial audio off** in Control Center while using this effect.
- **Calypso (CC BY-NC-SA 3.0) and IoSR were not incorporated**; only SADIE II D1, which is Apache-2.0, ships.

## Checking it on the iPhone

1. Start a song, put the AirPods on, and turn Spatial Audio **Off** in Control Center.
2. Settings ▸ Sound ▸ Headphones ▸ turn **Spatialize stereo** on and off, at the same volume.
3. Advanced Diagnostics ▸ **Spatial Sound Lab** switches measured candidates without restarting the song; the blind switch hides their names.
4. Compare with Apple Music on the same stereo passage, Fixed, with Dolby Atmos off, before deciding whether R7 is better than R6.



## Corrected component diagnostic — final checkpoint

The candidate no longer reports `kAudioUnitErr_InvalidProperty` when `AudioComponentFindNext` returns nil. Lookup absence and local property-access validation have no OSStatus; statuses returned by AudioUnit calls remain separate. Allocation parameters are validated before allocating. Property diagnostics include ID, scope, bus, requested value, property size/access and immediate readback. Stream-format/layout setup and each initialize/render result are logged.

Advanced Diagnostics → **Test R6 production PCM** runs the actual `SoundUnit` render callback offline on the user's device, after the equaliser and over the full mix. It reports the active backend, latency, wet and dry frames, callback p95/p99, peak and non-finite count. The AUSpatialMixer probe remains separate and does not run R5 when the candidate fails.

Host verification for this pass: Xcode 27.1 (27A9275), SDK 27.1, Apple Silicon. Portable DSP 20/20, R6 production 12/12 and engine/sound 45/45 tests pass with warnings as errors; lint passes; Debug and Release build; the harness exported 48 fixtures and measured p99 ≈0.14 ms at 64 frames. Two unrelated suites still fail on this host (artwork expectations and missing AAC/Opus encoders).

A new unsigned iPhoneOS IPA was built and validated: see `docs/spatialize-stereo-status.md`. Physical iPhone, AirPods, A/V sync, CPU/thermal and listening validation remain pending.

