# R7 status — measured BRIR spatialization

**What this is.** R7 renders the final stereo mix through measured room responses: the SADIE II D1 set, the SADIE II D2
set and the IoSR listening-room set, each at 48 kHz, 16,384 taps and five directions, decoded on the control thread and
convolved by a uniform partitioned FFT engine. D1 stays the default. R6 remains in the repository as a reference only.

**What is not claimed.** No AirPods or iPhone listening, no acoustic capture, no Apple Music comparison. Which set and
which candidate sounds better is **not yet known**. Everything below is an objective measurement of the code and the PCM
it produces in the host tests.

| # | Requirement | State | Evidence |
|---|---|---|---|
| 1 | Real measured rooms | COMPLETE | D1 and D2 (Apache-2.0) plus IoSR (CC BY 4.0), each 0.3 s, 16,384 taps, five directions at elevation 0 |
| 2 | Payload integrity | COMPLETE | each payload verified against its SHA-256 before decoding; no half-read set is ever used |
| 3 | True stereo | COMPLETE | two inputs, four measured FIR paths, cross-ear responses kept |
| 4 | Partitioned convolution | COMPLETE | uniform 256-frame partitions; direct double-precision reference within 1e-4 |
| 5 | Production integration | COMPLETE | `SpatializeStereoR7Stage` inside `SoundUnit`, after EQ, over the final mix; one output |
| 6 | Real-time safety | PARTIAL | plans, filters, rings and a 16 KB wet line preallocated; no allocation, lock, IO or string in the callback |
| 7 | Level calibration | COMPLETE | one common gain from the measured front pair's energy, clamped to ±36 dB: D1 0.711, D2 0.569, IoSR 40.98; independent-channel level within 0.5 dB of the input |
| 8 | Latency | COMPLETE (PCM) | 2,510 frames at 48 kHz for every candidate and set: 255 gathering, 2,047 upmixer, 144 guard, 64 tonality; dry delayed the same; physical A/V sync unmeasured |
| 9 | Any callback size | COMPLETE | input gathered into whole blocks and wet held one block; 1 to 4,096-frame callbacks give identical PCM |
| 10 | ON/OFF and candidate transitions | COMPLETE | 100 ms blend, pre-aligned dry/wet, alternative headphone effects suspended not overwritten; click check unmeasured |
| 11 | Five-source scene | COMPLETE | FL 45, FR −45, C 0, SL 90, SR −90 (IoSR: ±60); no 30 or 110 degree measurement exists, and the deviation is recorded |
| 12 | Selection | COMPLETE | Sound Lab lists the three sets and the four candidates; the normal Spatialize stereo switch turns on E; a set change rebuilds the renderer at the same position, a candidate change never restarts |
| 13 | Existing effects | COMPLETE | EQ, crossfeed/wide/mono, balance, limiter, speed, automix, WSOLA, crossfade, downloads, streaming, lyrics, background playback untouched |
| 14 | Tests | COMPLETE (host) | 90 spatial, clock and unit tests in 11 suites pass with `-warnings-as-errors`, including 12 for the externalizing field; the full-suite failures are the two artwork expectations and the fixtures that need AAC/Opus encoders this Mac lacks |
| 15 | Strict build | COMPLETE | Release tests with `-warnings-as-errors`; iOS Debug build for the simulator succeeds; lint passes |
| 16 | IPA | COMPLETE | `artifacts/Lily.ipa`, built from this tree, validation passed, transfer verified; its size and SHA-256 are in `artifacts/build-info.json` and `artifacts/Lily.ipa.sha256` |
| 17 | Listening acceptance | BLOCKED-DEVICE | no set and no candidate has been heard; D2 in particular needs a listening decision before it is offered as an equal voice |
| 18 | Apple comparison | BLOCKED-DEVICE | protocol only, no captures, no claims |
| 19 | E — Externalized Stereo | COMPLETE (host) | front pair as the front scene, phantom centre corrected towards the set's measured centre direction only where a bin is nearly centred, the ambient above 110 Hz through the measured sides; corrections bounded to ±6 dB and level-neutral per set |
| 20 | H — Hybrid Externalization | COMPLETE (host) | the measured front pair untouched, a conservative half of the ambient above 150 Hz through the measured sides; the earlier branch's extracted centre is no longer dropped |
| 21 | One latency for E and H | COMPLETE (PCM) | the field is built on the upmixer's 2048-point STFT, so 2,510 frames at 48 kHz holds for all four candidates and every set |

## Artifact

- `artifacts/Lily.ipa`, arm64, iOS 26.0 minimum, Xcode 27.2, unsigned, validation passed, transfer verified; its size
  and SHA-256 are in `artifacts/build-info.json` and `artifacts/Lily.ipa.sha256`. The build before the externalizing
  field is kept as `Lily-r7.1-before-externalization.ipa`; the earlier builds of this pass, which carried earlier
  documentation, as `Lily-r7.1-profiles-first.ipa`, `Lily-r7.1-profiles-second.ipa` and `Lily-r7.1-profiles-third.ipa`;
  earlier R7 and R6 builds are kept beside them. The checkpoint is `artifacts/spatial-r71-externalization/checkpoint.json`.

## What the measurements say

- The three sets are different measurements: each payload matches its manifest RMS to six decimals and its own SHA-256.
- On a music-like programme, D1 and IoSR come back within 0.2 dB of the input, and D2 about 9 dB under it: D2's
  published head is brighter and drier, and Lily adds no invented tilt or EQ to hide that.
- Against the original stereo, D1 true stereo and hybrid read +2.5 LU (down from +5.3 before calibration) because the
  synthetic fixture is mostly correlated; the independent-channel reference the gain is defined on is exact.
- D2 moves the image (ILD +0.79 dB, IACC 0.767 against −0.25 dB and 0.881), and IoSR carries its own 16-sample ITD.
- The tonality calibration costs about 0.76 LU and 0.77 dB of true peak on D1 and is not a level control.
- E and H are no longer renamed true stereo. Both are built from the set's own measurements: the measured centre
  direction sizes the front's phantom centre correction, the measured sides carry the ambient, and both corrections are
  limited to ±6 dB and normalised against the set's own energy, so they move a band balance and not a level. On
  independent music-like channels the interaural coherence falls for H and falls further for E, while a mono, left-only
  or stable-panned source reaches neither the sides nor a different position.
- The externalizing field is guarded in three ways: the bass stays in front below 110 Hz (E) or 150 Hz (H), an energy
  rise faster than the covariance's 50 ms integration stays frontal, and a coherent source that still carries a little
  room does not have its centre pushed to the sides.

## The honest limits

- **This may still not sound like Apple Music.** It is a measured-room binaural render, not Apple's algorithm.
- **D2 is a different head, not a second seat of D1.** Its level, tilt and image differ on the same music, and whether
  that voice should be matched to D1 is a listening decision, not a constant.
- **The IoSR set is measured about 32 dB quieter** than the SADIE sets; its own gain corrects that, and its noise floor
  is scaled with it. No listening has confirmed the result.
- **Latency is 2,510 frames** (52.3 ms at 48 kHz, 56.9 ms at 44.1 kHz), constant ON/OFF, for every candidate and set.
- **The partition is uniform at 256 frames**; non-uniform partitions and the iPhone CPU/thermal budget are unmeasured.
- **R6 is kept only as a reference**, not as a fallback; an unavailable set bypasses to normal stereo.
- **Sound Lab is in Advanced Diagnostics**, not normal Settings.
- **Calypso was not used:** its archive declares CC BY-NC-SA 3.0. AppleSpatial data is not used either.
