# R7.1 implementation register — regression checkpoint

Baseline: HEAD `3a4a839`, extensively dirty working tree retained without reset or commit. Baseline stage source SHA-256: `de80bf6e549a91ee1a6cd14c0212c9ea50d70a492002532db8c0c77360ac77fc`. This identifies the stage, not the entire working tree. Xcode 27.2 (27B52), Swift 6.4.2, iPhoneOS SDK 27.2.

The authoritative checkpoint and phase 0/A–L states are in `artifacts/spatial-r7.1-final-validation/checkpoint.json`. Earlier COMPLETE designations for gain calibration, latency, delivery and full audit were not justified and are withdrawn.

Implemented in this checkpoint:
- Swift Testing macro repair without removing assertions.
- Centred tonal FIR synthesis, correct DFT frequency grid and removal of duplicated group delay.
- Per-sample wet delay advancement, verified against the front convolution output.
- Failed handoff acquisition no longer reads shared candidate state or releases another owner's gate. Balance smoothing no longer resets each block. This is not a complete concurrency certification.
- IoSR production quarantine with explicit bypass diagnostics; offline experiments remain possible.
- Tonality ON/OFF audit for all profiles, not D1 alone.
- Expanded mixed callback sizes; two substantial DSP regressions.
- Reproducible validation runner retaining source/resource hashes, source archive, logs and exit statuses without uploading or replacing IPA files.

Tests: 73 spatial/PlaybackClock cases execute, four issues in two musical-level tests remain. Debug/Release simulator and lint pass. Integration suite is incomplete after converter fixture failures and a CoreAudio exception. The original, corrected and repeatable audit outputs are on the build Mac; local JSON/CSV are explicitly summary evidence, not transferred full archives.

Next exact work: `BRIRStructure.musicGain(pairs:taps:rate:)` and tests `everySetIsCalibratedAtOneMusicLevel` / `everySetKeepsTheSameMusicLikeLevel`, using an independently validated loudness meter and authorized recorded music. Do not loosen tolerances, choose a profile by name, or reactivate IoSR based solely on the synthetic fixture.

Still pending: corpus, EBU meter reference, stage-by-stage exports, full temporal/spectral BRIR audit, Hybrid refinement, covariance/antiphase study, configuration-aware musical trims, complete latency compensation, safe interruption-free profile replacement, production realtime instrumentation, controlled blind lab, full regression acceptance and new IPA. These are software tasks, not merely physical listening tasks.

No existing IPA was overwritten. No new IPA hash or successful transfer is claimed. No physical listening, iPhone timing, allocation instrumentation or Apple equivalence is claimed.


## Checkpoint: K-weighting and IoSR (executed)

| Phase | State | Evidence | Next exact task |
|---|---|---|---|
| 0. Baseline and tests | **DONE** | 73 spatial/PlaybackClock tests pass in 8 suites with `-warnings-as-errors`; simulator Debug build passes | lint and the full integration suite on a Mac with AAC/Opus encoders |
| A. IoSR regression | **RESOLVED, level pending** | cause: the tonality FIR's inverse-transform origin, repaired; IoSR −18,18 LUFS with correction, −17,51 without, against −18,89 original; quarantine lifted | calibrate D2's −6,5 dB on real music |
| A. Loudness reference | **PARTIAL** | `KWeighting.swift` is one shared BS.1770 definition for the gain and the harness; pink spread ≤ 0.5 dB | EBU test set and libebur128 parity |
| B. Recorded-music corpus | **PENDING** | no FMA track with a per-track CC licence obtained; the synthetic fixture is not a corpus | fetch 12–24 licensed excerpts, split calibration and validation |
| C. BRIRStructure | **RETAINED** | onset, direct 2 ms, early 80 ms, 20 ms tail fade, complementary windows; reconstruction within 1e-6 | per-profile onset and boundary audit |
| D. Hybrid / Adaptive / antiphase | **PENDING** | unchanged this checkpoint | forward-preserving Hybrid, reliability-weighted ambience, phase tests |
| E. Tonality per set | **PARTIAL** | generated per set from its own payload, 400 Hz–16 kHz, 129 taps, 64 frames, no amplification | measure the binaural matrix, not the average magnitude |
| F. Peaks and dynamics | **PARTIAL** | correction before `SpatialPeakGuard`; sample peaks bounded | independent true-peak reference |
| G. Profile transitions | **PENDING** | a set or room change still rebuilds the renderer at the same position | prepared off-thread stage swap |
| H. Convolution and realtime | **PARTIAL** | sample-preserving wet delay, 1–4096 frame callbacks identical | ASan/TSan and deadline measurement |
| I. Sound Lab | **PARTIAL** | sets, candidates, rooms and tails selectable | A/B segment return and real blind order |
| J. Exportable audit | **PARTIAL** | checkpoint.json, comparison.csv, execution.md | export the new measurements |
| K. Strict build | **PARTIAL** | spatial tests and simulator build pass | lint, full integration |
| L. IPA | **BUILT, delivery blocked** | 6,252,673 bytes, SHA-256 `447bf6bf20f19e654910670bf50fc7dd35bf2794f104d561457cf469a7879e5b`, validation passed, transfer verified | download with retries or rebuild; `artifacts/Lily.ipa` still holds the previous build |



## Checkpoint: externalized stereo and hybrid externalization (executed)

| Item | State | Evidence |
|---|---|---|
| E — Externalized Stereo | **IMPLEMENTED, wired** | `SpatialExternalizer` (mode `externalizedStereo`), candidate `externalizedStereo`, rendered by its own four-direction `PartitionedBRIRRenderer`; selected by the normal Spatialize stereo switch |
| H — Hybrid Externalization | **IMPLEMENTED, wired** | same field builder, mode `hybrid`, its own renderer; the front pair is left exactly as measured |
| One declared latency | **HELD** | the field is built on the upmixer's 2048-point STFT, so `latencyFrames` stays 2 510 at 48 kHz for all four candidates and every set |
| Level | **HELD** | both corrections are normalised against the set's own measured energy, so they move a band balance and not a level; the wet gain stays the measured one |
| Mixer defect | **FIXED** | the adaptive renderer was reading the silent LFE plane in a side's place; the six upmixer planes are now compacted to the five measured directions, and `scene` is allocated for six |
| Peak guard | **RETAINED** | correction before `SpatialPeakGuard`, as before |

Measured decisions, all in `Packages/YTMKit/Tests/YTMAudioTests/Spatial/SpatialExternalizationTests.swift`:

- The field's measured energy is checked against a direct Float64 transform written without the FFT table: every bin within 1 % on the three sets.
- Phantom centre: the correction is taken from the set's own measured centre direction against the two front sources' binaural sum, limited to ±6 dB, averaged over five bins in decibels, normalised against the set's phantom energy, and applied only where the bin is nearly centred (`centreAmount > 0.8`). A panned source keeps its position within 0.02 of its own power ratio.
- Diffuse field: the measured sides are corrected against the front pair with the same bounds and normalisation, and are moved only above the bass guard (110 Hz for E, 150 Hz for H) and only by how diffuse the bin is; an independent stereo pair is what reaches the sides, and a mono, left-only or stable-panned source does not.
- Transient guard: an onset that starts from silence stays frontal until the 50 ms covariance has integrated it.
- Envelopment: the interaural coherence of the rendered output is lower for H than for true stereo, and lower for E than for H, on independent music-like channels.

Verified commands: `swift test -c release -Xswiftc -warnings-as-errors --no-parallel --filter 'Spatial|PlaybackClockTests|SoundUnitStereoTests|AudioGraphStereoTests|FixedSpatialKernelTests'` → **90 tests in 11 suites passed**; `xcodebuild -scheme Lily -configuration Debug -sdk iphonesimulator` → **BUILD SUCCEEDED**; `zsh scripts/lint.sh` → **Lint passed**; `scripts/build-ipa.sh --upload` → a new unsigned IPA, validated, transfer verified, with its size and SHA-256 recorded in `artifacts/build-info.json`.

`SoundUnitStereoTests` now covers the declared latency: it renders 4 096 frames, which holds the 2 510-frame delay and the render after it, and it passes at 44,1 and 48 kHz. The full audio bundle still cannot finish on this host, for reasons already recorded: `AVAudioConverter(from:to:)` returns nil for the Opus and AAC fixtures, and `AVAudioPlayerNode` aborts in this headless environment.

Still open, and not claimed: an authorised recorded-music corpus (FMA per-track licence or York AudioLab/Zenodo 2602033) and its validation split; EBU test signals and libebur128 for an independent loudness and true-peak reference; the remaining 2,10 dB spread between sets on the synthetic fixture; IoSR's higher-precision payload, which exists only on a build Mac; per-band IACC/DRR/latency exports through the real engine; and the perceptive comparison on AirPods against Apple Music's Fixed mode. No listening result is claimed.
