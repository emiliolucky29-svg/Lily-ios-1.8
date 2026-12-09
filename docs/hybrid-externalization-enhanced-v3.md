# Hybrid Externalization Enhanced V3

Version 3 of the Enhanced candidate: a pipeline beside version 2, which is kept whole and selectable as its reference.
Nothing here changes Hybrid Externalization, Adaptive Surround BRIR, Externalized Stereo, True Stereo, Off, the default
candidate, the render architecture, the equaliser or the playback path.

`SpatializeStereoR7Stage` keeps `Candidate` and every existing identifier. The app tells it which Enhanced pipeline runs
with `spatialEnhanced` (`v3` by default for the Enhanced candidate, `reference` for version 2, which is built from the same
measured pairs). The strategy is taken live on the render thread's next block; switching between version 2 and version 3
needs no new stage, resets nothing outside Enhanced, and never restarts the song. Sound Lab
(`Diagnóstico ▸ Avanzado ▸ Spatial Sound Lab`) lists the strategies, the residual backends and the laboratory ablations.

## Revision of 9 December 2026

Corrections made to the first version of V3 against its own mathematics and against the contract:

* **The residual had an extra analysis window and no longer has one.** The first version synthesised the ambient, filtered
  it, analysed the result again and then applied a per-bin target covariance: that cascade put the residual 2047 frames
  (42.7 ms at 48 kHz) behind the coherent part. A lag of estimation is not a lag of audio: the backend now filters the
  ambient samples of the field's own index and `HybridEnhancedV3ResidualMixer` shapes those same samples, so
  `residualAudioLagFrames = 0`. The per-band residual target is the documented price: the coherent part keeps the per-bin
  target and the residual fills the band-level remainder.
* **B now fills an opportunity instead of doubling a field.** `q` is saturated by the distance between the ambient's own
  coherence and the target's, so when the ambient already carries the target B stops adding. The saturation and the
  distance are in the snapshot.
* **The budget checks the whole ramp, not only its ends.** For each band the quadratic in the ramp's own parameter is
  evaluated at both endpoints, and at the interior vertex for the floor, which is not convex; an inadmissible path is
  reduced until it is admissible, and `gA = gB = 0` is always one of the candidates.
* **The correction has its own headroom guard.** A per-sample factor acts on the correction only, never on `y₀`; it closes
  fast and opens slowly, and a base that already exceeds the internal headroom closes the correction instead of being
  scaled.
* **The joint Gram of base, A and B is tested.** Its principal minors are a diagnostic of the statistics; an EMA of outer
  products taken from the same observations is positive semidefinite by construction, so a failure is counted as an
  inconsistency rather than hidden.
* **The delay estimate is weighted and gated.** Its weight is the coherence times the bin's energy, DC and Nyquist are
  excluded, the residual of the phase-slope fit is measured, and the compensation is withdrawn when the fit or the tonal
  context does not support it. A stale delay is worse than none.
* **The vocal protection follows the centred, coherent component**, not the whole 300 Hz – 4 kHz band, so a decorrelated
  choir or a vocal reverb keeps its own opportunity.
* **The late matching re-imposes causal support** after the spectral filter, measures the energy that escaped before the
  late window and reports it, and evaluates the energy of an interpolated intensity with the real cross products.
* **The ablation switches are wired**: `.spectralMatching`, `.temporalMatching`, `.coherenceMatching`, `.covariance`,
  `.jointControl` now change the processing itself, not only the label.

## The chain

```
x(t) ─► shared analysis ─► extraction ─► protection ─► B: covariance domain ─► synthesis ─► dB (coherent) ─┐
   │                                                                                                      │
   ├─► H (unchanged) ─► y₀ ─────────────────────────────────────────────────────────► budget ─► y        │
   │                                                                                                      │
   └─► sides ─► A: late field ─► dA ───────────────────────────────────────────────────────────────────────┤
                                                                                                          │
      ambient (synthesised) ─► residual backend ─► residual mixer (per band, time domain) ─► dB (residual) ───┘
```

`y = y₀ + Σ_b (gA_b dA_b + gB_b dB_b)`, with `gA_b` the adaptive redistribution over the nominal one, `gB_b` the diffuse
send, both scaled by the budget's factor and by the permission mask. `y₀` is never filtered, decorrelated, equalised or
re-matrixed by the candidate.

## Index clock and latency

One clock per instance. `HybridEnhancedV3Analyzer.frames` counts the analysed frames and `hopStart` is the input index of
the newest frame's first sample; every spectrum, covariance, mask, decision, synthesis, buffer and output belongs to that
frame. The three branches are summed at the same logical index:

| Branch | Where its latency comes from | Frames |
| --- | --- | --- |
| `y₀` (H's wet) | H's own externalization | 2047 inside H; the stage's shared ring and declared latency are unchanged |
| `dA` (A) | partitioned renderer on the same buses | 0 on top of the buses; 2047 from H |
| `dB` (B) coherent | the shared synthesis | `fftSize - 1` = 2047 |
| `dB` (B) residual | none: filtered and shaped on the field's own samples | 0 |
| statistics | causal EMA | `estimationLagFrames` = `covarianceSeconds · Fs`, reported apart |

`N = 2048` is 42.667 ms at 48 kHz and `hop = 512` is 10.667 ms: conversions, not measurements. The stage declares
`latencyFrames = 2047` for the field and adds no alignment delay, so the corrections are summed on the same frame as the
base. The historical 2510-frame contract of the candidate belongs to the stage around this pipeline and is untouched; the
diagnostics report the field's own latency, the residual's audio lag (0), the statistics' lag and the backend's dispersion
separately, so no reader has to add them up.

## Decisions of engineering

* **One transform, and a documented simplification.** B's coherent part is per bin; the residual is per broad band, because
  a per-bin residual matrix needs the residual's spectrum, and its spectrum is exactly what would need the extra window.
  The residual target is the PSD projection of `Rt − M Ra Mᴴ`, averaged over the seven bands.
* **No residual when the target is zero.** A band whose target covariance is zero gets no residual and no identity
  transform: `M = 0`, so nothing is invented to fill a statistic. A band that needs more than the backend's own output
  carries is scaled up to `residualCeiling` at most, and the ratio is reported as `residualMatchDb`.
* **The production preset uses the short-memory backend.** Every backend is a causal generator whose dispersion is its own
  impulse response; none of them buffers a block. The all-pass and the velvet generator are the shortest, the quasi-all-pass
  is bounded by `|g| < 1`, and both dark-velvet variants and the resonators are longer: they remain selectable in the
  laboratory with their own dispersion reported, and the production preset keeps a backend whose tail fits the field.
* **One budget, and it is not a compressor.** The ceilings, the floors, the per-band/per-ear/global limits, the ramp path
  and the headroom guard all act on the corrections; `y₀` is untouched by every one of them.
* **No listening result is claimed.** Nothing below was measured on a device or listened to.

## Laboratory map

| Strategy | A | B coherent | Residual | Budget |
| --- | --- | --- | --- | --- |
| `reference` | version 2 exactly | version 2 | version 2 | version 2 |
| `full` | yes | yes | yes | yes |
| `lateOnly` | yes | no | no | yes |
| `ambientOnly` | no | yes | yes | yes |
| `covarianceOnly` | no | yes | no | yes |
| `allpass` | yes | yes | all-pass | yes |
| `quasiAllpass` | yes | yes | quasi-all-pass | yes |
| `velvet` | yes | yes | velvet | yes |
| `darkVelvetCross` | yes | yes | dark velvet, cross | yes |
| `darkVelvetJitter` | yes | yes | dark velvet, jitter | yes |
| `resonator` | yes | yes | resonators | yes |
| `bypass` | no | no | no | no |

Ablations (`spatialAblations`, Sound Lab only, empty in the shipped profile): `transients`, `primary`, `temporalMatching`,
`spectralMatching`, `coherenceMatching`, `covariance`, `residual`, `jointControl`.

## Files

| File | Contents |
| --- | --- |
| `HybridEnhancedV3Configuration.swift` | Every constant with its unit and its reason, the strategies, the residual choices, the ablations, the ranges a caller's configuration is clamped to. |
| `HybridEnhancedV3Spectral.swift` | Hermitian 2×2 covariance, complex 2×2 transform, eigendecomposition, roots and inverses with eigenvalue floors, projection with its removed mass, ERB layout. |
| `HybridEnhancedV3Analyzer.swift` | Shared STFT and WOLA, measured per-phase normalisation, one index clock, the one-sided power convention, and the two synthesised planes. No residual analysis. |
| `HybridEnhancedV3Extraction.swift` | Primary/ambient extraction, weighted and gated ICTD with its fit, confidence, flux, tonality, direction stability. |
| `HybridEnhancedV3Protection.swift` | Transient, primary/voice, bass, tonal and confidence protections, smooth minimum with a floor, one mask per bin. |
| `HybridEnhancedV3LateField.swift` | A: window, lateral exchange, measured cross-term energy, iterative spectro-temporal matching, causal re-imposition, decay and binaural metrics, candidate bank and manifest. |
| `HybridEnhancedV3Residual.swift` | The five residual backends, the reusable noise, and `HybridEnhancedV3ResidualMixer`, the time-domain band mixer that replaces the residual re-analysis. |
| `HybridEnhancedV3Covariance.swift` | B: measured target, coherence saturation, transform with gain limits, band-level residual target. |
| `HybridEnhancedV3Budget.swift` | C: joint Gram, candidate search, ramp path admissibility, per-sample headroom guard on the correction, sticky joint profiles. |
| `HybridEnhancedV3Diagnostics.swift` | Schema 3 snapshot (numbers and enumerations only), readable report, JSON, two-slot mailbox. |
| `HybridEnhancedV3Stage.swift` | The stage that wires the analyser, the extraction, the protection, A, the residual, B, the mixer and the budget to one block. |
| `Tests/YTMAudioTests/Spatial/HybridEnhancedV3Tests.swift` | Reconstruction, P+A, covariance and rank limits, bands, the budget's null test and ceilings, the five backends, the bank, the null and integration tests, and the residual's zero audio lag. |

## Compliance matrix

Statuses: `[IMPLEMENTADO EN CÓDIGO]`, `[REVISADO ESTÁTICAMENTE]`, `[DEDUCCIÓN]`, `[HIPÓTESIS DE AJUSTE]`,
`[PROBADO AUTOMÁTICAMENTE]` (as written; nothing was executed), `[NO VERIFICADO EN EJECUCIÓN]`, `[BLOQUEO REAL]`.

| Requirement | File | Status | Limitation |
| --- | --- | --- | --- |
| Residual without an extra window | `HybridEnhancedV3Stage`, `HybridEnhancedV3ResidualMixer` | `[IMPLEMENTADO EN CÓDIGO]`, `[REVISADO ESTÁTICAMENTE]` | not run |
| One index clock, residual audio lag 0 | `HybridEnhancedV3Analyzer`, stage | `[REVISADO ESTÁTICAMENTE]`, `[DEDUCCIÓN]` | no impulse test executed |
| WOLA, per-phase normalisation, one-sided power | `HybridEnhancedV3Analyzer` | `[PROBADO AUTOMÁTICAMENTE]` as written | not executed |
| ERB weights, gain interpolation | `HybridEnhancedV3Spectral` | `[PROBADO AUTOMÁTICAMENTE]` as written | 28 bands |
| Hermitian covariance, PSD, floors | `HybridEnhancedV3Spectral`, extraction | `[PROBADO AUTOMÁTICAMENTE]` as written | not executed |
| P+A = X exactly | `HybridEnhancedV3Extraction` | `[PROBADO AUTOMÁTICAMENTE]` as written | not executed |
| ICTD weighted, fitted, gated | `HybridEnhancedV3Extraction` | `[IMPLEMENTADO EN CÓDIGO]`, `[DEDUCCIÓN]` | no cross-correlation search: the alternative is to withdraw the compensation |
| Protection selective, smooth minimum, floor | `HybridEnhancedV3Protection` | `[IMPLEMENTADO EN CÓDIGO]` | floor not calibrated |
| A: matching at every intensity, cross terms, causality | `HybridEnhancedV3LateField` | `[IMPLEMENTADO EN CÓDIGO]` | bank nodes measured off-thread; not executed |
| B: measured target, achievable rank, coherence saturation | `HybridEnhancedV3Covariance` | `[IMPLEMENTADO EN CÓDIGO]` | lateral pair only, no invented rear |
| Residual per band with measured statistics | `HybridEnhancedV3ResidualMixer` | `[IMPLEMENTADO EN CÓDIGO]` | band-level, not per bin |
| Five backends preserved and selectable | `HybridEnhancedV3Residual` | `[PROBADO AUTOMÁTICAMENTE]` as written | not executed |
| C: joint Gram, ramp path, headroom guard | `HybridEnhancedV3Budget` | `[IMPLEMENTADO EN CÓDIGO]`, `[DEDUCCIÓN]` | ceilings are references |
| Joint controller, hysteresis, ablation | `HybridEnhancedV3Budget` | `[IMPLEMENTADO EN CÓDIGO]` | score is an engineering index |
| Real-time: no allocation, lock, string or I/O | all files above | `[REVISADO ESTÁTICAMENTE]` | not instrumented |
| Diagnostics, schema 3, compatible | `HybridEnhancedV3Diagnostics` | `[IMPLEMENTADO EN CÓDIGO]` | numbers only, names added off-thread |
| Integration, live strategy switch | `SpatializeStereoR7Stage` and the chain | `[REVISADO ESTÁTICAMENTE]` | not executed |
| Listening comparison, BS.1116, LEV | — | `[BLOQUEO REAL]` | no device, no loudness-matched session |
| p99 render cost | — | `[NO VERIFICADO EN EJECUCIÓN]` | estimate only |

## Honest limits

* Nothing here was compiled, run, measured on a device or listened to: there is no Xcode, compiler, shell or device in
  this environment. The tests are written and have not been executed.
* `BUILD SUCCEEDED`, an IPA and any claim of clarity, envelopment or preference are not made.
* The ceilings, floors, time constants, thresholds and the redistribution bound are engineering references, not
  measurements.
* The p99 cost of the whole chain was not measured. Per hop the chain runs two forward and four inverse transforms of 2048
  points, the per-bin 2×2 arithmetic over 1025 bins, the seven-band split of three planes, the sparse residual
  convolution and the band mixer: that is an estimate, not a measurement.
* The target covariance comes from the measured lateral pair only; the set has no measurement behind the listener, so no
  rear direction is invented.
* A residual that is matched per band cannot reproduce a per-bin target coherence exactly; that difference is the price of
  removing the extra window, and it is stated rather than hidden.
