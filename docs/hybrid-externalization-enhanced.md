# Hybrid Externalization Enhanced

A fifth, independent candidate of `SpatializeStereoR7Stage`. It is chosen in Sound Lab, persisted as
`spatialCandidate = "hybridExternalizationEnhanced"`, and it is never on by default: the shipped default stays
`externalizedStereo`, and "Spatialize stereo" still selects E. Hybrid Externalization, Adaptive Surround BRIR,
Externalized Stereo, True Stereo and Off keep their identifiers, resources, configuration and code.

## Chain

`SoundUnit` keeps its order: sanitise, EQ, sanitise, raw copy, `Stereo`, then the spatial stage, then the shared
`Limiter`. The stage receives the post-EQ raw stereo before `Stereo` and the dry signal after it. Enhanced reads the
same two inputs and writes only its own wet buffer, `wetF`.

## Paths

`HybridEnhancedStage` combines three corrections on top of H's own wet (`y0`):

    y = y0 + t * (r * dA + g * dB)

* **A — late-field redistribution** (`HybridEnhancedLateField`). Each of H's four source responses (FL, FR, SL, SR)
  splits at a raised-cosine window into `late = h * w` and `early = h - late`, so the two add back to `h` exactly.
  The onset is the first sample where a 1 ms mean of the ear energy reaches a tenth of its peak, taken once per source
  and shared by both ears, so interaural time and level of the direct sound are kept. Each late tail is then exchanged
  with its lateral partner (FL with SL, FR with SR) and rescaled to its own original energy. The renderer adds
  `dA = newLate - oldLate` on the same four buses H renders, so the field becomes a blend of two tails of equal
  energy rather than an extra tail. Defaults: 80 ms start, 20 ms transition, 0.35 exchange.
* **B — diffuse binaural field** (`HybridEnhancedDiffuseField`). Its own 2048-point sqrt-Hann STFT, hop 512, the
  same latency as `SpatialExternalizer` (2047), so the two fields line up. Per bin: the input covariance is
  smoothed, `PrimaryAmbientUpmixer.decompose` gives the ambient pair, and the ambient covariance is matched to the
  lateral target

      M = sqrt(p) * T^(1/2) * (S + eps I)^(-1/2)

  where `T` is the covariance of the measured SL and SR binaural responses, normalised to a mean ear power of one, and
  `p` is the ambient's own mean ear power. The result is already binaural, so no HRTF is applied twice; its energy
  follows the ambient and its coherence follows the lateral pair. A near-singular `S` fades the bin out instead of
  inverting noise. Guards: `(1 - coherence)^2`, a centred-vocal band reduction of up to half, a quartic bass cut at
  120 Hz left to H, and an attack guard that closes a bin when its energy rises faster than the 80 ms covariance.
* **C — one budget** (`HybridEnhancedStage`). Powers and cross terms of `y0`, `dA` and `dB` are smoothed over
  200 ms; `g` puts `dB` at -18 dB of `y0`'s power times the guards' confidence; `r` is `lateNominal` (0.25) scaled
  by the share of sources with a valid tail. The joint factor `t` in [0, 1] is the largest whose added power stays
  under `addedPowerCeilingDb` (-15 dB) and above `cancellationFloorDb` (-3 dB). It falls in one block when exceeded
  and rises over twenty, and is ramped across the block so a change never clicks.

`dA` is delayed by one renderer block, the delay the base accumulates inside H's renderer, so both corrections are
summed on the same input frame.

## Equivalence and fallbacks

* `strategy = .bypass`, or no valid late tail and no ambient confidence, gives `y = y0`: the same arithmetic on the
  same buses, so the output is sample-for-sample identical to Hybrid Externalization.
* A mono or centred input has no ambient to send: the guards close B instead of inventing a field.
* `HybridEnhancedStage` failing to build leaves Enhanced silent on top of H; the diagnostics report
  `spatial.enhanced=unavailable`.

## Latency

Enhanced declares the same output latency as every candidate: 2510 frames at 48 kHz, 256-sample blocks. Its diffuse
field and alignment are inside that budget; nothing is added twice.

## Real-time safety

All FFT plans, buffers, matrices, windows and rings are allocated in `init`, on the control thread. `process` allocates
nothing, takes no lock, does no I/O and no logging. Biharmonic roots, inverse and matrix products are per bin over 2x2
matrices only. State is reset on seek, load, route change and rebuild, never per block.

## Configuration

`HybridEnhancedConfiguration` (version 1) holds every constant with its unit and its reason; the stage stores an
immutable copy at init. The strategy (A, B, C or bypass) is a constructor argument and an internal diagnostic, not a
user slider.

## Resources and limits

Only the measured D1 set is used: FL +45, FR -45, C 0, SL +90, SR -90, 16384 taps at 48 kHz. D1 has no
measurement at +/-135 or +/-150 degrees, so A redistributes the measured tails between the measured directions; it does
not claim reflections arriving from behind, and B's target is the lateral pair, not a measured arrival sphere.

Nothing here has been compiled, run, measured or listened to: no device, compiler or shell was available. Every number is
an engineering starting point, not a listening result.


## Revision of 9 December 2026

Corrections made after auditing the first version against its own mathematics [DEDUCCIÓN]:

* **A claimed energy preservation it did not have.** With equal-energy tails and a blend factor x, the late power is
  `(1-x)^2 Eu + x^2 Ev + 2x(1-x)Re<u,v>`; uncorrelated at x = 0.25 that is 0.625 Eu (-2.0 dB), so the late field
  shrank exactly where envelopment should come from. The blended tail is now rescaled to the energy of the tail it
  replaces (scale bounded to 0.7...1.4), the delta is built for the nominal weight and divided by it, and each delta tap
  is bounded, so r = lateNominal applying it is energy preserving and a cancelled blend is never boosted.
* **A exchanged every tail both ways.** A reciprocal swap with two similar tails can cancel, and a binaural response does
  not carry the direction of each reflection. Now a front source takes a bounded share of its same-side lateral tail and a
  lateral source keeps its own tail by default (`lateralTailExchange = 0`): the measured part carrying the lateral cue is
  not removed.
* **A's capacity counted channels.** It is now the energy share of the sources with a usable tail, so A fades out where
  the measured tails cannot support it.
* **B squared its diffuseness twice.** `coherence` from `PrimaryAmbientUpmixer.decompose` is `1 - lambdaMin/lambdaMax`,
  so `(1-c)^2` applied as amplitude weighted a power ratio twice. The diffuseness is now linear, and the guards
  (bass, attack, hard-pan balance, centred band) are combined with a minimum instead of a product of five factors
  below one, which is what made a working field inaudible.
* **B added no hard-pan guard.** A source with one ear far below the other now reduces the send through its own balance
  factor, independently of a momentary coherence.
* **B's bass transition was power but applied as amplitude** (-6 dB at 120 Hz). It is now applied as power, so -3 dB at
  the cutoff; the 120-300 Hz range keeps its body.
* **C capped only the net power.** A correction that correlates with the base can pass the net ceiling while still being
  large, so the correction power has its own ceiling (-18 dB). A silence floor forces r = g = 0, and a strategy change
  resets the branches instead of resuming stale state.
* **C used cross terms without a bound.** Each smoothed cross term is clamped to its Cauchy-Schwarz bound, which only
  trims numerical violations.

Still not implemented, and not claimed [PENDIENTE]: per-band energy matching of A's tails (only broadband matching with
bounded gain), a band-split budget (C's budget is one scalar over both ears), decorrelation of B's residual branches
(the measured lateral pair supplies coherence, no extra allpass or FDN was added), and no listening or measurement has
been done.


## Version 3

Version 2 above is kept whole: its files, its configuration, its arithmetic and its behaviour are unchanged, and it is
still the pipeline the Enhanced candidate renders when Sound Lab selects `reference`. A separate pipeline,
**Hybrid Externalization Enhanced V3**, now sits beside it: a shared analyser and weighted overlap-add, an extraction
from the complex covariance with bounded ICTD compensation, an auditory-band protection mask, a spectro-temporally
matched late field, an adaptive covariance domain field with a measured residual, and an exact per-band power budget
under a joint A/B controller, with five selectable residual backends and a schema 3 diagnostic snapshot. It is described
in [hybrid-externalization-enhanced-v3.md](hybrid-externalization-enhanced-v3.md), which also carries the compliance
matrix and the limitations: nothing of it has been compiled, measured on a device or listened to here.
