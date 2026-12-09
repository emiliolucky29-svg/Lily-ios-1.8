# Current checkpoint: externalized stereo and hybrid externalization (executed)

E — Externalized Stereo and H — Hybrid Externalization are now implemented in code, selected as R7 candidates, and
rendered through the measured sets, not renamed branches of true stereo:

- `SpatialExternalizer` (portable Swift, `Spatial/Portable/SpatialExternalizer.swift`) builds the acoustic field from the
  final stereo mix in the STFT domain: a 2048-point sqrt-Hann transform at 75 % overlap, the same 50 ms covariance the
  adaptive upmixer smooths, and `PrimaryAmbientUpmixer.decompose` for the primary/ambient split. Both candidates are
  corrected per bin from the set's own measurements, averaged over five bins in decibels, limited to ±6 dB, and normalised
  against that set's measured energy, so a correction moves a band balance and never a level.
- E renders the measured front pair as the front scene, corrects the phantom centre towards the set's own measured centre
  direction (only where a bin is nearly centred, so a panned source keeps its position), and sends the whole ambient above
  110 Hz to the measured sides. H leaves the front pair exactly as measured and sends a conservative half of the ambient
  above 150 Hz. The front keeps the power complement of what the sides carry, so the ambient is neither duplicated nor
  removed.
- Both are fed by the measured bass guard, a statistical attack guard (an energy rise faster than the covariance's 50 ms
  integration stays frontal), and a confidence weight (a coherent source that still carries a little room keeps its centre).
- Two defects of the earlier work were found and fixed while wiring them: `scene` was allocated for five planes while the
  upmixer writes six (a 1 KB heap overrun), and the adaptive renderer was fed FL, FR, C, LFE and SL, so the silent LFE
  plane stood in a side's place. The six planes are now allocated and the two sides compacted into the five measured
  directions.
- One declared output latency is held: the field is built on the upmixer's own 2048-point STFT, so `latencyFrames` stays
  2 510 at 48 kHz for all four candidates and every set, and a candidate switch moves neither the wet against the dry nor
  the declared latency. Each candidate keeps its own wet buffer, so a switch crossfades two rendered fields.

Evidence, all from Lily's own host tests on the bundled sets (`SpatialExternalizationTests`, 12 new tests):

| Property | Measurement |
|---|---|
| Measured energy against an independent Float64 transform | within 1 % at every bin, on D1, D2 and IoSR |
| Correction bounds | within ±6 dB, smoothed (≤ 2,5 dB per bin), level-neutral within 0,5 dB per set |
| Phantom-centre correction | a stable-panned source keeps its own power ratio within 0,02 |
| Mono, left-only, stable pan | no lateral energy (below 1 % of the front), mono stays centred |
| Independent ambient stereo | reaches the sides for both E and H; E sends more than H (≥ 1,5×) |
| Bass guard | bass below the corner stays in front (below 10 % of the front), the band above reaches the sides |
| Attack guard | an onset from silence stays frontal until the covariance settles |
| Envelopment (IACC) | true stereo > H > E on independent music-like channels |
| Latency | every candidate and every set declares 2 510 frames at 48 kHz |

Verified: `swift test -c release -Xswiftc -warnings-as-errors --no-parallel --filter
'Spatial|PlaybackClockTests|SoundUnitStereoTests|AudioGraphStereoTests|FixedSpatialKernelTests'` → **90 tests in 11
suites passed**; simulator Debug build → **BUILD SUCCEEDED**; `zsh scripts/lint.sh` → **Lint passed**; a new unsigned IPA was
built from this tree, validated and transferred, and its size, SHA-256 and transfer state are recorded in
`artifacts/build-info.json`; `artifacts/Lily.ipa` holds it and `artifacts/Lily-r7.1-before-externalization.ipa` keeps the
build before the field.

Still open, and not claimed: an authorised recorded-music corpus and its validation split (FMA per-track licence, York
AudioLab/Zenodo 2602033); EBU test signals and libebur128 for an independent loudness and true-peak reference; IoSR's
higher-precision payload, which exists only on a build Mac; per-band IACC, ILD, DRR and early/late exports through the
real engine on real music; the perceptive comparison on AirPods against Apple Music's Fixed mode; and D2's level on
recorded music, which its own measured head leaves under the original. No listening result and no Apple equivalence are
claimed.

---

# Previous checkpoint: FIR and wet-delay regression repair

The historical report below is superseded, not a statement of current acceptance. Its claims of completed calibration, latency validation and only physical work remaining are withdrawn. The old archive is unchanged.

This checkpoint reran the actual working tree before changing DSP. Its True Stereo corrected-path readings were D1 -20.9027, D2 -29.1126 and IoSR -10.9474 LUFS, not the previously communicated -18.34/-22.60/-7.59. The same synthetic fixture after repairs gives -17.9866/-25.4229/-18.1754. Original: -18.8904. These are existing harness readings, NOT an EBU-validated independent loudness measurement or recorded-music calibration.

Two concrete DSP defects were fixed:
- The generated tonal FIR's inverse transform was not centred before its Hann window. The window suppressed the main impulse and subsequent 1 kHz normalization amplified the residual. The DFT frequency grid now matches its 129-point transform, the impulse is centred at frame 64, and the extra 64-frame output delay was removed. All three profiles pass measured impulse-response symmetry and a +/-3.5 dB bound sampled every 125 Hz at 48 kHz.
- The wet delay cursor advanced once per block instead of once per sample. A new low-level PCM regression checks the entire delayed output against the independently rendered front-pair convolution with error below 1e-7. Existing block-equivalence tests alone could not detect this shared corruption.

The macro failure was `allSatisfy(\\.isFinite)` inside `#expect`, expanded into a throwing call by Swift Testing. An explicitly typed Bool outside the macro preserves the assertion and restores test compilation.

IoSR is temporarily bypassed in SoundUnit production, retaining the original stereo branch and its normal effects. Offline tests still exercise IoSR, with and without correction. No R6 fallback is used. D2 remains uncalibrated. No production-quality or perceptual acceptance is claimed.

73 spatial/PlaybackClock tests execute: four issues in two calibration tests remain. Two new regression tests and expanded mixed callback sizes pass. Debug and Release simulator builds and lint pass. Broader integration attempts encounter converter fixture failures and CoreAudio `comp != nullptr` termination; they are not passing runs.

Local evidence: `artifacts/spatial-r7.1-final-validation/checkpoint.json` and `comparison.csv`. Full WAV/JSON/CSV/SVG and logs exist on the build Mac under `build/r71-checkpoint/`; they have NOT been transferred to the local repository. Reproduce with `bash scripts/spatial/validate-r71.sh` (nonzero exit is currently expected from the two calibration tests). No new IPA was generated or transferred.

---

## Historical report (not current acceptance evidence)


# R7.1 measured-set audit — executed

The audit ran on this Mac with `swift test --filter SpatialAuditTests` at 48 kHz, on the code that now bundles the
SADIE II D1, SADIE II D2 and IoSR listening-room sets. It fed the same 2-second deterministic musical fixture to the
production stage, once per set and candidate, and wrote fourteen WAVs, `metrics.json`, `metrics.csv` and
`frequency-response.svg` on the build Mac, where the tables below were read from. They are reproducible with the
command above; the WAVs are not published with this repository. The archive in `docs/audit/r7.1-acoustic-audit.tar.gz`
belongs to the previous pass, the eight D1-only variants, and has not been replaced.

**The stimulus is Lily's own synthetic musical fixture, not a licensed recording and not a listening test.**

| Variant | LUFS | True peak dBTP | ITD | ILD dB | IACC | Wet gain | Declared latency | First output |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| Original stereo | −18.89 | −2.47 | 0 | −0.25 | 0.881 | 1 | 0 | 0 |
| R6 reference | −19.25 | −1.30 | 1 | +0.47 | 0.908 | 1 | 2,191 | 2,441 |
| D1 True Stereo | −16.39 | −2.11 | 0 | −0.08 | 0.926 | 0.711 | 2,510 | 2,511 |
| D1 Adaptive Surround | −18.78 | −2.31 | 0 | −0.93 | 0.854 | 0.711 | 2,510 | 2,527 |
| D1 Hybrid | −16.38 | −2.11 | 0 | −0.09 | 0.928 | 0.711 | 2,510 | 2,511 |
| D2 True Stereo | −25.05 | −5.97 | 0 | +0.79 | 0.767 | 0.569 | 2,510 | 2,512 |
| D2 Adaptive Surround | −26.29 | −7.67 | 0 | +1.16 | 0.611 | 0.569 | 2,510 | 2,527 |
| D2 Hybrid | −25.03 | −5.96 | 0 | +0.79 | 0.768 | 0.569 | 2,510 | 2,512 |
| IoSR True Stereo | −16.56 | −3.71 | 16 | +0.54 | 0.890 | 40.98 | 2,510 | 2,511 |
| IoSR Adaptive Surround | −18.10 | −5.87 | 0 | +0.71 | 0.922 | 40.98 | 2,510 | 3,464 |
| IoSR Hybrid | −16.58 | −3.72 | 16 | +0.54 | 0.889 | 40.98 | 2,510 | 2,511 |
| D1 True Stereo, no tonality | −15.63 | −1.33 | 0 | −0.07 | 0.925 | 0.711 | 2,446 | 2,448 |
| D1 Adaptive, no tonality | −18.01 | −1.45 | 0 | −0.92 | 0.853 | 0.711 | 2,446 | 2,460 |
| D1 Hybrid, no tonality | −15.62 | −1.33 | 0 | −0.08 | 0.927 | 0.711 | 2,446 | 2,448 |

## What the measurements show

- **The wet level is now calibrated from the measured set itself**, one common gain for both ears, clamped to
  ±36 dB: D1 0.711, D2 0.569, IoSR 40.98. On an independent stereo channel the stage returns the input's own
  broadband level within 0.5 dB for all three sets (executed test `everySetIsCalibratedToItsOwnEnergy`).
- **A music-like programme does not land at the same level across sets.** With one-pole low-passed noise, D1 and IoSR
  come back within 0.2 dB of the input and D2 about 9 dB under it (executed test
  `everySetKeepsAMusicLikeLevelOfItsOwnMeasurement`). D2's published head is brighter and drier: its response at
  4 kHz is about 10 dB above 1 kHz, its room tail decays sooner, and its fixture level is lower. Lily applies no
  invented tilt or EQ to hide that; matching D2's voice to D1 is a listening decision, not a calibration constant.
- **D1's remaining offset is the coherent sum, not a wrong gain.** Against the original, D1 True Stereo and Hybrid
  read +2.5 LU, down from +5.3 LU before calibration. The fixture is mostly correlated, so the measured front pair
  adds coherently; the independent-channel reference the gain is defined on is exact.
- **Every candidate now shares one declared output latency, 2,510 frames**, and one wet delay, 2,047 frames: the
  upmixer's own delay is paid by True Stereo and Hybrid too, so a candidate switch neither moves the wet against the
  dry nor changes the latency. The declared figure is exact: with an impulse at frame 0 the first output is at 2,510
  (executed test `firstWetOutputIsTheDeclaredLatency`). The musical fixture's first output is one or two frames later
  because its own first samples are zero.
- **Adaptive Surround's ambient ramp is still visible**: its first output is at 2,527 for D1 and D2 and 3,464 for
  IoSR, because the upmixer builds its ambient path over four hops after a start. That ramp is a level ramp, not an
  undeclared delay; the dry and wet stay aligned at 2,510.
- **IoSR's own delay shows in the interaural time difference**: ITD 16 samples on True Stereo and Hybrid against 0
  for the SADIE sets. It is the measured room's own geometry, not a Lily offset.
- **D2 moves the image**: ILD +0.79 dB and IACC 0.767 against the original's −0.25 dB and 0.881, and its sides are
  even further out (+1.16 dB, 0.611 with the adaptive upmixer). This is a different measured head, and it must be
  listened to before it is offered as an equal voice.
- **The tonality calibration costs about 0.76 LU and 0.77 dB of true peak** on D1 (15.63 → 16.39 LUFS, −1.33 →
  −2.11 dBTP). It narrows peaks; it does not set level.
- **The callback's block size no longer changes the music**: 1, 17, 64, 127, 511 and 4,096 frames give identical PCM
  (executed tests `anyBlockSizeGivesTheSameOutput` and `arbitraryBlocksAreEquivalent`). Before this pass the wet of the
  final partial block was repeated, so a frame count that was not a multiple of 256 repeated up to 255 frames.
- The report contains the full per-band response, early/late energy, DRR and antiphase delta in `metrics.json` and
  `metrics.csv`; no acoustic listening claim is made from them.

## Conclusion

The three measured sets and the three candidates are implemented, loaded and selectable, and their level, delay and
PCM are measured. What remains is not code: **listening on AirPods**, a decision about whether D2's own voice should
be matched to D1 at all, and the physical timer, allocation and microphone checks. No claim of Apple equivalence is
made from this audit, and none can be.


## Checkpoint: K-weighting calibration, IoSR resolved (executed)

The suite compiles and runs again: `swift test -c release -Xswiftc -warnings-as-errors --no-parallel --filter 'Spatial|PlaybackClockTests'` reports **73 tests in 8 suites passed**. The simulator Debug build passes. The IoSR regression was **the tonality FIR's inverse-transform origin**, already repaired in the previous checkpoint: with that repair IoSR measures −18,18 LUFS with its correction and −17,51 without it, against −18,89 for the original, and **the production quarantine is lifted**: the gate is now the stage itself (a resource that fails its checksum, or a stage that cannot be built), never a profile's name.

The wet gain no longer uses a private shelf heuristic. `KWeighting` is one shared definition of BS.1770's two biquads, and both the calibration and the meter weigh the programme with it: the gain is `sqrt(2·ΣW / Σ|H|²W)` with `W = programme·|K|²`, where the programme is assumed pink above 20 Hz with a 9 kHz roll-off. The clamp is symmetric at ±36 dB (0.0158…63.1); the IoSR payload needs about +30,6 dB of it, which is the measured dataset scale, not a correction invented for it.

Measured on the synthetic fixture (K-weighted differences against the original are in `artifacts/spatial-r7.1-final-validation/checkpoint.json`): D1 −17,99 LUFS with correction and −17,60 without, D2 −25,42 and −25,06, IoSR −18,18 and −17,51. On an independent pink signal the three sets now spread **within 0.5 dB** (the level test measures K-weighted energy, and the spread check passes), which is the fair-comparison requirement; the absolute level of D1 sits about 0.6 dB under the input, which is the pink model's own constant, not a per-set error.

Still open, and not claimed: D2 remains about 6,5 dB under the original on the fixture with its measured response (its published head is drier; no invented tilt is applied), so a **real, licensed music corpus** is required before its level can be called calibrated. EBU reference signals and libebur128 have not been run. No listening test, no AirPlay or AirPods validation, and no Apple comparison has been made.
