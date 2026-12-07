#!/usr/bin/env python3
"""Conservative tonal regularisation for the measured SADIE D1 BRIRs (offline only).

The correction is one common linear-phase FIR for both ears, so interaural level differences are kept. It
smooths narrow peaks and notches of the measured diffuse-field response (their deviation from a 1/3-octave
trend) by at most 3 dB, and leaves the broad response alone. This is not Apple's calibration.
"""
import argparse
import hashlib
import json
import sys

import numpy as np
from scipy import signal


def load(payload, manifest):
    data = open(payload, "rb").read()
    if hashlib.sha256(data).hexdigest() != manifest["rawSHA256"]:
        sys.exit("the BRIR payload fails its manifest checksum")
    rate = manifest["samplingRate"]
    taps = manifest["taps"]
    sources = len(manifest["sources"])
    filters = np.frombuffer(data, "<i2").astype(np.float64).reshape(sources, 2, taps) / 32767
    return filters, rate, taps


def correction(filters, rate, taps, length=129):
    size = taps
    spectrum = np.fft.rfft(filters, n=size, axis=2)
    power = np.mean(np.abs(spectrum) ** 2, axis=(0, 1))
    frequencies = np.fft.rfftfreq(size, 1 / rate)

    def smooth(octaves):
        bands = []
        for centre in frequencies[1:]:
            lo, hi = centre * 2 ** (-octaves / 2), centre * 2 ** (octaves / 2)
            selected = (frequencies >= lo) & (frequencies <= hi)
            bands.append(np.mean(power[selected]) if selected.any() else power[(np.abs(frequencies - centre)).argmin()])
        return np.array(bands)

    centres = frequencies[1:-1].copy()
    fine, coarse = smooth(1 / 12), smooth(1 / 3)
    deviation = 10 * np.log10(np.maximum(fine, 1e-30) / np.maximum(coarse, 1e-30))
    centres = centres[:deviation.size]
    gain = np.clip(deviation, -3, 3)[:centres.size]
    gain[centres < 120] = 0
    gain[centres > min(16_000, rate / 2 * 0.9)] = 0
    # A linear-phase filter of odd length gives a fixed 64-frame delay, reported as latency.
    h = signal.firwin2(length, np.concatenate(([0], centres, [rate / 2])),
                      10 ** (-np.concatenate(([0], gain, [0])) / 20), fs=rate, window="hann")
    # Normalise at 1 kHz only, not per ear.
    w, response = signal.freqz(h, worN=[1000], fs=rate)
    h = h / max(abs(response[0]), 1e-6)
    peak = float(np.max(np.abs(h)))
    return np.clip(h / peak * 0.9, -1, 1), gain, centres


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("payload")
    parser.add_argument("manifest")
    parser.add_argument("--output", required=True)
    parser.add_argument("--report", required=True)
    args = parser.parse_args()
    payload = json.load(open(args.manifest))
    filters, rate, taps = load(args.payload, payload)
    h, gain, centres = correction(filters, rate, taps)
    quantised = np.round(h * 32767).astype("<i2")
    raw = quantised.tobytes()
    with open(args.output, "wb") as handle:
        handle.write(raw)
    report = {
        "format": "Lily tonal correction v1",
        "dataset": "SADIE II D1 BRIRs, Apache-2.0, DOI 10.3390/app8112029",
        "length": int(h.size),
        "delayFrames": (int(h.size) - 1) // 2,
        "samplingRate": rate,
        "maxCorrectionDB": 3,
        "maxAppliedDB": float(np.max(np.abs(gain))),
        "noCorrectionOutsideHz": [120, min(16_000, rate / 2 * 0.9)],
        "encoding": "int16 little-endian, value / 32767, one common filter for both ears",
        "rawBytes": len(raw),
        "rawSHA256": hashlib.sha256(raw).hexdigest(),
        "maxAbsoluteQuantisationError": float(np.max(np.abs(quantised.astype(np.float64) / 32767 - h))),
        "interpretation": "narrow peak/notch regularisation only; not a calibrated Apple or AirPods response",
    }
    with open(args.report, "w", encoding="utf-8") as handle:
        json.dump(report, handle, indent=2)
        handle.write("\n")
    print(f"wrote {args.output} ({len(raw)} bytes) and {args.report}")
    print(f"max applied {report['maxAppliedDB']:.2f} dB, quantisation error {report['maxAbsoluteQuantisationError']:.3e}")


if __name__ == "__main__":
    main()
