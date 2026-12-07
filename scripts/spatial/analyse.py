#!/usr/bin/env python3
"""Offline objective calibration; never reports an Apple score without an imported reference.
Requires numpy, scipy; no Python dependency in the app. All default inputs are Lily's synthetic PCM.
"""
import argparse
import base64
import hashlib
import json
from pathlib import Path
import re
import numpy as np
import scipy
from scipy import signal
from scipy.io import wavfile


def k_weight(x, rate):
    # BS.1770 K weighting, De Man bilinear coefficients; equal stereo channel weights, no LFE.
    k = np.tan(np.pi * 1681.974450955533 / rate)
    q = 0.7071752369554196
    vh = 10 ** (3.999843853973347 / 20)
    vb = vh ** 0.4996667741545416
    a0 = 1 + k / q + k * k
    b = np.array([vh + vb * k / q + k*k, 2 * (k*k - vh), vh - vb*k/q + k*k]) / a0
    a = [1, 2 * (k*k - 1) / a0, (1 - k/q + k*k) / a0]
    y = signal.lfilter(b, a, x, axis=0)
    k = np.tan(np.pi * 38.13547087602444 / rate)
    q = 0.5003270373238773
    a0 = 1 + k/q + k*k
    return signal.lfilter([1, -2, 1], [1, 2*(k*k-1)/a0, (1-k/q+k*k)/a0], y, axis=0)


def lufs(x, rate):
    y = k_weight(x, rate)
    size, hop = round(rate * .4), round(rate * .1)
    energies = np.array([np.sum(np.mean(y[i:i+size]**2, axis=0)) for i in range(0, len(y)-size+1, hop)])
    if not len(energies):
        return None
    levels = -.691 + 10*np.log10(np.maximum(energies, 1e-30))
    accepted = energies[levels > -70]
    if not len(accepted):
        return None
    relative = -.691 + 10*np.log10(np.mean(accepted)) - 10
    accepted = energies[(levels > -70) & (levels > relative)]
    return float(-.691 + 10*np.log10(np.mean(accepted))) if len(accepted) else None


def db(value):
    return float(20*np.log10(max(float(value), 1e-15)))


def metrics(x, rate):
    x = np.asarray(x, dtype=np.float64)
    assert np.isfinite(x).all(), 'nonfinite audio in fixture'
    rms = np.sqrt(np.mean(x*x, axis=0))
    peak = np.max(np.abs(x))
    tp = np.max(np.abs(signal.resample_poly(x, 4, 1, axis=0, window=('kaiser', 8.6))))
    # Power by 1/3 octave, rectangular whole-file analysis; this is not a perceptual preference score.
    spectrum = np.fft.rfft(x, axis=0)
    frequencies = np.fft.rfftfreq(len(x), 1/rate)
    bands = {}
    for centre in [31.5, 63, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]:
        mask = (frequencies >= centre / 2**(1/6)) & (frequencies < centre * 2**(1/6))
        bands[str(centre)] = db(np.sqrt(np.sum(np.abs(spectrum[mask])**2)) / len(x))
    corr = float(np.corrcoef(x.T)[0, 1]) if np.all(rms > 1e-12) else None
    return dict(rms=rms.tolist(), peak=float(peak), truePeak4xDBTP=db(tp), lufs=lufs(x, rate),
                crestDB=db(peak / max(np.sqrt(np.mean(x*x)), 1e-15)), correlation=corr, bandsDB=bands)


def profile_report():
    source = Path('Packages/YTMKit/Sources/YTMAudio/Spatial/Portable/SADIEProfile.swift').read_text()
    encoded = source.split('"""')[1]
    raw = base64.b64decode(encoded)
    digest = hashlib.sha256(raw).hexdigest()
    assert digest == re.search(r'rawSHA256 = "([a-f0-9]+)"', source)[1]
    h = np.frombuffer(raw, '<i2').astype(float).reshape(5, 2, 256) / 32767
    result = []
    for name, pair in zip(['FL', 'FR', 'C', 'SL', 'SR'], h):
        # Cross-correlation and low-band phase-slope are independent of a peak threshold.
        corr = signal.correlate(pair[1], pair[0], mode='full')
        lag = int(np.argmax(corr) - (len(pair[0])-1))
        spectra = np.fft.rfft(pair, n=8192, axis=1)
        hz = np.fft.rfftfreq(8192, 1/48000)
        band = (hz > 300) & (hz < 1500)
        phase = np.unwrap(np.angle(spectra[1] * np.conj(spectra[0])))
        slope = np.polyfit(hz[band], phase[band], 1)[0]
        ild = {}
        for f in [125, 250, 500, 1000, 2000, 4000, 8000]:
            selected = (hz > f/2**(1/6)) & (hz < f*2**(1/6))
            energy = np.sum(np.abs(spectra[:, selected])**2, axis=1)
            ild[str(f)] = float(10*np.log10(max(energy[0], 1e-20)/max(energy[1], 1e-20)))
        result.append(dict(source=name, crossCorrelationITDSamples=lag,
                           lowBandPhaseITDSamples=float(-slope * 48000 / (2*np.pi)),
                           peaks=np.argmax(np.abs(pair), axis=1).tolist(), ildDB=ild,
                           energy=np.sum(pair*pair, axis=1).tolist(),
                           dcGain=np.sum(pair, axis=1).tolist()))
    return dict(profileSHA256=digest, sources=result,
                interpretation='Generic D1, not best-profile proof. Already diffuse-field equalized. No Apple data.')


def estimate_matrix(x, y, nfft=1024, regularization=1e-6):
    """H=Syx(Sxx+lambda I)^-1. Aligned same-domain captures only; returns frequency-domain 2x2 matrix."""
    count = min(len(x), len(y))
    xx = np.zeros((nfft//2+1, 2, 2), complex)
    yx = np.zeros_like(xx)
    w = np.hanning(nfft)
    for start in range(0, count-nfft+1, nfft//2):
        a = np.fft.rfft(x[start:start+nfft] * w[:, None], axis=0)
        b = np.fft.rfft(y[start:start+nfft] * w[:, None], axis=0)
        xx += a[:, :, None] * np.conj(a[:, None, :])
        yx += b[:, :, None] * np.conj(a[:, None, :])
    floor = regularization * np.maximum(np.trace(xx, axis1=1, axis2=2).real, 1e-12)
    return yx @ np.linalg.inv(xx + floor[:, None, None] * np.eye(2))


def self_test():
    rng = np.random.default_rng(42)
    x = rng.normal(0, .1, (48000, 2))
    known = np.array([[.8, .15], [-.1, .6]])
    found = estimate_matrix(x, x @ known.T)
    error = float(np.max(np.abs(found - known)))
    assert error < 1e-4, error
    t = np.arange(48000 * 3)/48000
    tone = np.column_stack([.1*np.sin(2*np.pi*1000*t)]*2)
    measured = lufs(tone, 48000)
    assert -20.2 < measured < -19.8, measured
    assert abs((lufs(tone*.5, 48000)-measured) + 6.0206) < .001
    return dict(matrixMaxError=error, stereo1kMinus20DBFSPeakLUFS=measured,
                note='Analytic self-checks, not an EBU compliance certification')


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('directory', nargs='?', default='build/spatial-production')
    parser.add_argument('--reference-input')
    parser.add_argument('--reference-output')
    args = parser.parse_args()
    root = Path(args.directory)
    rows = json.loads((root/'render.json').read_text())
    metrics_rows = []
    for row in rows['results']:
        rate, data = wavfile.read(root/row['file'])
        # Identical settling exclusion for both branches; not a per-file gain adjustment.
        values = metrics(data[int(rate*.3):], rate)
        metrics_rows.append(dict(file=row['file'], fixture=row['fixture'], backend=row['backend'], rate=rate, **values))
    deltas = []
    for row in metrics_rows:
        if row['backend'] != 'R6' or row['fixture'] not in ['mixed', 'noise', 'mono', 'pan', 'antiphase']:
            continue
        dry = next(x for x in metrics_rows if x['backend']=='R0' and x['rate']==row['rate'] and x['fixture']==row['fixture'])
        deltas.append(dict(fixture=row['fixture'], rate=row['rate'], differenceLU=row['lufs']-dry['lufs']))
    output = dict(tool='Lily objective calibration v1', numpy=np.__version__, scipy=scipy.__version__,
                  selfTest=self_test(), profile=profile_report(), metrics=metrics_rows, loudnessDeltas=deltas,
                  recommendedTrimDB=float(-np.median([d['differenceLU'] for d in deltas])),
                  appleReferenceAvailable=False, subjectiveQuality='not measured', allocations='not instrumented',
                  rendering=rows)
    if args.reference_input or args.reference_output:
        assert args.reference_input and args.reference_output, 'both aligned same-domain reference files required'
        rx, x = wavfile.read(args.reference_input); ry, y = wavfile.read(args.reference_output)
        assert rx == ry and x.ndim == 2 and y.ndim == 2 and x.shape[1] == y.shape[1] == 2
        assert x.dtype.kind == y.dtype.kind == 'f', 'use Float32 WAV with documented levels'
        h = estimate_matrix(x, y)
        np.savez(root/'imported-matrix.npz', real=h.real, imaginary=h.imag, rate=rx)
        output['importedReference'] = 'Estimated matrix; domain/transport alignment/permission/repeatability must be established separately'
    (root/'analysis.json').write_text(json.dumps(output, indent=2, allow_nan=False))
    print(json.dumps({k: output[k] for k in ['selfTest','loudnessDeltas','recommendedTrimDB']}, indent=2))
    print('HRTF ITD:', [(r['source'], r['crossCorrelationITDSamples']) for r in output['profile']['sources']])
    print('worst callback:', max(r['maxSeconds'] for r in rows['results']))
    print('max p99:', max(r['p99Seconds'] for r in rows['results']))

if __name__ == '__main__':
    main()
