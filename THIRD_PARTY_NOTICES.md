# Third-party material this project uses or consulted

Lily's fixed spatial renderer is Lily's own code (`FixedSpatialKernel.swift`, `SoundUnit.swift`,
`AppleSpatialCandidate.swift`): no third-party source was copied into it, and no redistributable assets are shipped.

Consulted, not copied:

- **Apple — "Generating spatial audio from a multichannel audio stream" sample code**, MIT licence, `LICENSE.txt`
  © 2024 Apple Inc. Read to confirm the public pull-model hosting pattern for AUSpatialMixer. The same pattern was
  written independently in `AppleSpatialCandidate.swift` (Swift concurrency: `AudioUnitRender` is called through the
  allocating API, not from a render callback) and none of its code is included.

- **pnck/foo_out_avfoundation**, Apache-2.0, © 2021-2025 pnck. Read for its DSP parameters only (FFT size and hop,
  covariance smoothing, rear level, decorrelation delays); no source lines were copied, and its foobar2000 component, HAL
  code and licensing are not ported. Lily's kernel is a different, simpler design with no FFT and no upmixer.

- **yukij3/atmos-control**, MIT, © 2026 dmitrijtretakov. Its published phase-0 results, read as a report, motivated
  testing AUSpatialMixer availability offline; no code is used.

- **Mikhail Naganov, "Headphone stereo, part III"** and the previous parts, read as measurement reports; no text, figures
  or code are reproduced.

Nothing is downloaded at runtime, no impulse response is bundled, and no measured personal HRTF is included.


## Added in the R6 production pass

- **SADIE II Database**, University of York, Apache-2.0, release v2-2, Zenodo DOI 10.5281/zenodo.12092466.
  Subject D1, `D1_48K_24bit_256tap_FIR_SOFA.sofa`, SHA-256 `9af7cb19531e52fb7ae8ec92621e6ab62b1d5fe584b3742be36699a0ddb0ccd4`.
  Five horizontal directions were selected and quantised to int16; the licence and notice ship beside the
  app, and the database is cited in `docs/spatialize-stereo-status.md`. No per-ear normalization, no Apple
  data and no additional diffuse-field equalisation are applied to it.
- **pnck/foo_out_avfoundation `src/dsp_upmix.cpp`** (Apache-2.0) was read again for the power-complementary
  bass crossover and the two all-pass sections per rear. The fixed front ambient complement in
  `PrimaryAmbientUpmixer` is Lily's own correction for the energy those sections leave behind.
- Apple's PHASE article, `personalizing-spatial-audio-in-your-app` (read as documentation), confirms that
  `AVGameBypassSystemSpatialAudio` is a game-category key and that personal profiles and head tracking each
  need their own entitlement. AUSpatialMixer parameters are documented separately from that article.


## R7 measured BRIR pass

- **SADIE II Database — D1 BRIRs**, University of York, Apache-2.0, release v2-2, Zenodo DOI
  10.5281/zenodo.12092466, `D1_48K_24bit_0.3s_FIR_SOFA.sofa` SHA-256
  `f61cc7e0919bc40d95af84aea24e599c6b0a74256adf9f19350add060abd7c8b`.
  Five horizontal directions at elevation 0 were selected (45, −45, 0, 90 and −90 degrees, the measured
  positions nearest R6's layout) and quantised to int16, with one shared scale. The generated payload is
  `Packages/YTMKit/Sources/YTMAudio/Spatial/Portable/Resources/sadie-d1-brir.bin`, SHA-256
  `b35ba782046843a8a0e483cbcf618002225ea95eec36288dedcc25c1cbdeabfb`; its manifest records the
  original file hash, the exact directions, the quantisation error and the transformations. The database is
  already diffuse-field equalised; no extra EQ, per-ear normalisation or Apple profile is applied.
  The notice ships as `App/Resources/SADIE-NOTICE.txt` and the Apache licence as
  `App/Resources/SADIE-LICENSE.txt`.

- **IoSR Listening Room BRIRs**, University of Surrey, CC BY 4.0, DOI 10.15126/surreydata.00813511.
  Read and evaluated as a second room reference; not incorporated in this pass because its RBIR set is
  measured for 22.2 loudspeakers at 2.5-degree head angles, which needs a larger extraction than the
  compact D1 subset. No file from it is shipped.

- **Calypso 5.0 BRIRs**, Hagen Wierstorf / TU Berlin, Zenodo DOI 10.5281/zenodo.49691 (and 160761).
  Inspected as a third reference. The downloaded archive identifies itself as CC BY-NC-SA 3.0, not the
  CC-BY-4.0 stated on the newer record, which does not fit a freely redistributed app. No file or filter
  from it is shipped.

- **Steam Audio**, Valve, Apache-2.0, and **FFTConvolver / AudioFFT**, HiFi-LoFi, MIT: read as references
  for partitioned convolution and room simulation. No SDK, source line or binary is included; the partition
  layout, FFT overlap-add and direct-reference test in `PartitionedBRIRRenderer` are Lily's own.
