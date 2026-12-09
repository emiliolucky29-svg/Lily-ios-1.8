#!/usr/bin/env python3
"""Builds Lily's compact measured BRIR set from the SADIE II D1 archives (Apache-2.0).

Offline only; nothing here runs on the phone. The output is a little-endian int16 payload with an
attributed manifest. No per-ear normalisation, no invented room and no synthetic late tail.
"""
import argparse
import hashlib
import json
import math
import os
import sys

import h5py
import numpy as np

# The 5.0 layout this build uses: SADIE D1 has no 30 or 110 degree measurements, so the measured
# 45 and 90 degree positions are used and the deviation is recorded, not hidden.
SOURCES = [("FL", 45.0), ("FR", -45.0), ("C", 0.0), ("SL", 90.0), ("SR", -90.0)]


def text(value):
    return value.decode("utf-8") if isinstance(value, bytes) else str(value)


def nearest(positions, azimuth, elevation=0.0):
    candidates = []
    for index, position in enumerate(positions):
        az, el = float(position[0]), float(position[1])
        off = abs((az - azimuth + 180.0) % 360.0 - 180.0)
        if abs(el - elevation) < 1e-6:
            candidates.append((off, index, az, el))
    if not candidates:
        sys.exit(f"no elevation {elevation} measurement for {azimuth}")
    off, index, az, el = min(candidates)
    if off > 0.5:
        sys.exit(f"no measurement within 0.5 degrees of {azimuth} at {elevation}")
    return index, az, el


def file_sha256(path):
    digest = hashlib.sha256()
    with open(path, "rb") as handle:
        for block in iter(lambda: handle.read(1 << 20), b""):
            digest.update(block)
    return digest.hexdigest()


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("sofa")
    parser.add_argument("--taps", type=int, default=16384)
    parser.add_argument("--output", required=True)
    parser.add_argument("--manifest", required=True)
    args = parser.parse_args()

    with h5py.File(args.sofa, "r") as f:
        attributes = {key: text(value) for key, value in f.attrs.items()}
        if "Apache" not in attributes.get("License", ""):
            sys.exit("the SOFA licence is not the SADIE II Apache-2.0 licence")
        positions = np.array(f["SourcePosition"], dtype=np.float64)
        rate = float(np.array(f["Data.SamplingRate"]).reshape(-1)[0])
        ir = np.array(f["Data.IR"], dtype=np.float64)
        delay = np.array(f["Data.Delay"], dtype=np.float64)
    if rate != 48_000:
        sys.exit(f"expected 48 kHz, found {rate}")
    if ir.ndim != 3 or ir.shape[1] != 2:
        sys.exit(f"unexpected Data.IR shape {ir.shape}")
    if args.taps > ir.shape[2]:
        sys.exit(f"{args.taps} taps asked of a {ir.shape[2]}-tap set")

    rows = []
    details = []
    for name, azimuth in SOURCES:
        index, measured, elevation = nearest(positions, azimuth)
        response = ir[index, :, : args.taps]
        if not np.all(np.isfinite(response)):
            sys.exit(f"{name} holds non-finite samples")
        rows.append(response)
        # onset by cross-correlation, never by peak threshold; interaural difference positive for the left ear
        cross = np.correlate(response[1], response[0], mode="full")
        itd = float(np.argmax(cross) - (len(response[0]) - 1))
        details.append(
            {
                "source": name,
                "requestedAzimuth": azimuth,
                "measuredAzimuth": measured,
                "elevation": elevation,
                "itdSamples": itd,
                "delayLeftFrames": float(delay[0, 0]),
                "delayRightFrames": float(delay[0, 1]),
                "delayScope": "one common delay per receiver for the whole set",
                "rmsLeft": float(np.sqrt(np.mean(response[0] ** 2))),
                "rmsRight": float(np.sqrt(np.mean(response[1] ** 2))),
            }
        )

    exact = np.array(rows)
    quantised = np.clip(np.round(exact * 32767), -32768, 32767).astype("<i2")
    raw = quantised.tobytes()
    exact_bytes = exact.astype("<f8").tobytes()
    with open(args.output, "wb") as handle:
        handle.write(raw)

    manifest = {
        "format": "Lily BRIR v1",
        "dataset": "SADIE II Database, release v2-2 (18-06-2024), Zenodo DOI 10.5281/zenodo.12092466",
        "licence": "Apache-2.0, Copyright 2018 University of York; cite Armstrong, Thresh, Murphy, Xie 2018, "
                   "DOI 10.3390/app8112029",
        "subject": attributes.get("ListenerShortName", ""),
        "sofaFile": os.path.basename(args.sofa),
        "sofaSHA256": file_sha256(args.sofa),
        "samplingRate": int(rate),
        "taps": args.taps,
        "sources": details,
        "layout": "5.0, front 45 degrees, centre 0, sides 90 degrees; SADIE D1 has no 30 or 110 degree "
                  "measurements, so this build moves the front pair and the sides inwards and records it",
        "encoding": "int16 little-endian, value / 32767, layout [source][ear][tap]; ear 0 left, 1 right",
        "rawBytes": len(raw),
        "rawSHA256": hashlib.sha256(raw).hexdigest(),
        "exactFloat64SHA256": hashlib.sha256(exact_bytes).hexdigest(),
        "maxAbsoluteQuantisationError": float(np.max(np.abs(quantised.astype(np.float64) / 32767 - exact))),
        "transformations": [
            "selection of the 0-degree-elevation measurements nearest the requested azimuths",
            f"first {args.taps} taps kept",
            "int16 quantisation as above",
            "no resampling, no per-ear normalisation, no per-ear alignment, no synthetic tail",
        ],
    }
    with open(args.manifest, "w", encoding="utf-8") as handle:
        json.dump(manifest, handle, indent=2)
        handle.write("\n")
    print(f"wrote {args.output} ({len(raw)} bytes) and {args.manifest}")
    print(json.dumps(manifest["sources"], indent=1))
    print(f"max quantisation error {manifest['maxAbsoluteQuantisationError']:.3e}")


if __name__ == "__main__":
    main()
