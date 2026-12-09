#!/usr/bin/env python3
"""Packs the IoSR Listening Room BRIR subset (CC BY 4.0, University of Surrey) for Lily.

Offline only. The 1.4 GB GeneralFIR set holds 24 loudspeakers x 144 head angles. The front head angle is
used, the five loudspeakers nearest the requested azimuths at zero elevation are selected, and 16,384 taps
are kept. No head tracking, no per-ear normalisation and no extra EQ.

Scale: the raw IoSR responses peak near 0.014, while SADIE sits near 0.8. Packing the raw values with one
int16 LSB of 1/32767 kept only about 9 effective bits, so the response is stored after ONE common factor for
all five sources and both ears: `scale` brings the largest tap of the selected subset to 0.9 of full scale.
The factor is written to the manifest and the stage divides its gain by the same factor, so the level a
listener hears is unchanged. Nothing is normalised per ear or per source.
"""
import argparse
import hashlib
import json
import sys

import h5py
import numpy as np

DESIRED = [("FL", -60.0), ("FR", 60.0), ("C", 0.0), ("SL", -90.0), ("SR", 90.0)]
TARGET_PEAK = 0.9


def bearing(p):
    return float(np.degrees(np.arctan2(p[0], p[2])))


def height(p):
    return float(np.degrees(np.arcsin(np.clip(p[1] / max(np.linalg.norm(p), 1e-9), -1, 1))))


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("sofa")
    parser.add_argument("--taps", type=int, default=16384)
    parser.add_argument("--output", required=True)
    parser.add_argument("--manifest", required=True)
    args = parser.parse_args()
    with h5py.File(args.sofa, "r") as f:
        licence = str(f.attrs.get("License", ""))
        if "Creative Commons Attribution 4.0" not in licence:
            sys.exit("the IoSR licence is not CC BY 4.0")
        positions = np.array(f["EmitterPosition"])[0].T
        rate = float(np.array(f["Data.SamplingRate"]).reshape(-1)[0])
        if rate != 48_000:
            sys.exit(f"expected 48 kHz, found {rate}")
        # 24 loudspeakers per head angle, angle 0 first.
        base = positions[:24]
        selected = []
        for name, target in DESIRED:
            best = None
            for i, p in enumerate(base):
                off = abs((bearing(p) - target + 180) % 360 - 180)
                value = off + abs(height(p)) * 2
                if best is None or value < best[0]:
                    best = (value, i, bearing(p), height(p))
            _, index, az, el = best
            if abs(az - target) > 20:
                sys.exit(f"no loudspeaker near {target} degrees")
            selected.append((index, az, el))
        rows = []
        for index, az, el in selected:
            response = np.array(f["Data.IR"][index, :, : args.taps], dtype=np.float64)
            rows.append(response)
    exact_raw = np.array(rows)
    # One factor for the whole set: the largest tap of the five selected responses lands at TARGET_PEAK.
    scale = TARGET_PEAK / float(np.max(np.abs(exact_raw)))
    exact = exact_raw * scale
    quantised = np.clip(np.round(exact * 32767), -32768, 32767).astype("<i2")
    raw = quantised.tobytes()
    open(args.output, "wb").write(raw)
    sources = []
    for (name, target), (index, az, el), response in zip(DESIRED, selected, exact_raw):
        cross = np.correlate(response[1], response[0], mode="full")
        scaled = response * scale
        sources.append({
            "source": name, "requestedAzimuth": target, "measuredAzimuth": round(az, 1),
            "elevation": round(el, 1), "itdSamples": float(np.argmax(cross) - (len(response[0]) - 1)),
            "rmsLeft": float(np.sqrt(np.mean(scaled[0] ** 2))),
            "rmsRight": float(np.sqrt(np.mean(scaled[1] ** 2))),
        })
    manifest = {
        "format": "Lily BRIR v1",
        "dataset": "IoSR Listening Room Multichannel BRIR dataset, University of Surrey, CC BY 4.0, "
                   "DOI 10.15126/surreydata.00813511",
        "licence": "Creative Commons Attribution 4.0; cite Francombe 2017",
        "subject": "Cortex MK2 dummy head, front head angle, 22.2 loudspeakers",
        "sofaFile": "IoSR_ListeningRoom_BRIRs.sofa",
        "sofaSHA256": "f5cfcba8b7f5f3c7bb18ef04b0f1991b36865a7bb6d2d4062ec6eaf7c0ffb60e",
        "samplingRate": 48000, "taps": args.taps, "sources": sources,
        "rawPeakOfSelectedSubset": float(np.max(np.abs(exact_raw))),
        "commonScale": scale,
        "commonScaleDB": 20 * np.log10(scale),
        "scaleMeaning": "amplitude factor applied to every tap before int16 quantisation; the stage's gain is divided "
                        "by this factor, so the level is unchanged",
        "transformation": "24 loudspeakers at head angle 0, nearest the requested horizontal directions, "
                          "first 16,384 taps; one common amplitude scale; no resampling, no per-ear normalisation",
        "rawBytes": len(raw), "rawSHA256": hashlib.sha256(raw).hexdigest(),
        "maxAbsoluteQuantisationError": float(np.max(np.abs(quantised.astype(np.float64) / 32767 - exact))),
    }
    json.dump(manifest, open(args.manifest, "w"), indent=2)
    open(args.manifest, "a").write("\n")
    print(f"wrote {args.output} ({len(raw)} bytes) and {args.manifest}; common scale {scale:.6g} "
          f"({20 * np.log10(scale):.3f} dB)")
    print(json.dumps(sources, indent=1))


if __name__ == "__main__":
    main()
