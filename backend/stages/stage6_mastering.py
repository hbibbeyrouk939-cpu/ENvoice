"""Stage 6: VAD-Gated Pro Reference Matching (Minimum-Phase FIR) & Broadcast Mastering.

Pipeline:
  1. Optional Pro Reference Tonal Matching:
     - Extracts ONLY active speech segments via Silero VAD (or energy VAD fallback)
       from both target and reference tracks so silence/noise never skews EQ.
     - Computes 1/3-octave smoothed spectral difference clamped to [-6, +6] dB,
       scaled by `match_alpha` (0..1).
     - Converts magnitude transfer curve into a causal **Minimum-Phase FIR**
       via real-cepstrum Hilbert transform (zero pre-ringing on vocal transients!).
  2. ITU-R BS.1770-4 K-Weighted Integrated Loudness calibration to `target_lufs`
     (default -16.0 LUFS for podcast/YouTube/voiceover broadcast).
  3. 4x Oversampled (192 kHz) 5.0 ms Lookahead True-Peak Limiter enforcing a
     hard ceiling strictly <= `true_peak` (default -1.0 dBTP).
  4. Atomic export to `PCM_24`, `FLOAT`, or `PCM_16`.
"""

from __future__ import annotations

import argparse
import json
import math
import sys
from collections import deque
from pathlib import Path
from typing import Any

import numpy as np
from scipy import signal

try:
    from backend.audio_io import ExportSubtype, read_audio, write_audio
    from backend.stages.stage1_declick import (
        _compute_energy_speech_mask,
        _load_silero_speech_mask,
    )
except ImportError:
    sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
    from audio_io import ExportSubtype, read_audio, write_audio
    from stages.stage1_declick import (
        _compute_energy_speech_mask,
        _load_silero_speech_mask,
    )


def _extract_speech_samples(mono: np.ndarray, sr: int, use_silero_vad: bool) -> tuple[np.ndarray, bool]:
    mask = _load_silero_speech_mask(mono, sr) if use_silero_vad else None
    used_silero = mask is not None
    if mask is None:
        mask = _compute_energy_speech_mask(mono, sr)
    active = mono[mask]
    if active.size < int(0.3 * sr):
        return mono, used_silero
    return active, used_silero


def _design_minimum_phase_match_fir(
    src_speech: np.ndarray,
    ref_speech: np.ndarray,
    sr: int,
    *,
    alpha: float = 0.75,
    max_boost_db: float = 6.0,
    max_cut_db: float = -6.0,
    num_taps: int = 1025,
) -> tuple[np.ndarray, float]:
    """Design a causal Minimum-Phase FIR matching src_speech to ref_speech (0 pre-ringing)."""
    nfft = 4096
    freqs, psd_src = signal.welch(src_speech.astype(np.float64), fs=sr, nperseg=min(nfft, len(src_speech)), nfft=nfft)
    _, psd_ref = signal.welch(ref_speech.astype(np.float64), fs=sr, nperseg=min(nfft, len(ref_speech)), nfft=nfft)

    # Smooth both spectra in 1/3-octave log-frequency bands
    diff_db = np.zeros_like(freqs, dtype=np.float64)
    src_db = 10.0 * np.log10(np.maximum(psd_src, 1e-14))
    ref_db = 10.0 * np.log10(np.maximum(psd_ref, 1e-14))

    for i, f in enumerate(freqs):
        if f < 80.0 or f > 16_000.0:
            diff_db[i] = 0.0
            continue
        f_lo = f / (2.0 ** (1.0 / 6.0))
        f_hi = f * (2.0 ** (1.0 / 6.0))
        band = (freqs >= f_lo) & (freqs <= f_hi)
        if np.any(band):
            diff_db[i] = float(np.mean(ref_db[band]) - np.mean(src_db[band]))

    # Remove broadband level offset so EQ match alters tone only (LUFS handles loudness)
    vocal_mid = (freqs >= 300.0) & (freqs <= 3500.0)
    if np.any(vocal_mid):
        diff_db -= float(np.median(diff_db[vocal_mid]))

    # Smooth taper at 65-95 Hz and 14.5-17.5 kHz to avoid sub-bass/Nyquist artifacts
    taper = np.ones_like(freqs)
    lo_ramp = (freqs >= 60.0) & (freqs < 100.0)
    taper[freqs < 60.0] = 0.0
    taper[lo_ramp] = (freqs[lo_ramp] - 60.0) / 40.0
    hi_ramp = (freqs > 14_500.0) & (freqs <= 17_500.0)
    taper[hi_ramp] = 1.0 - (freqs[hi_ramp] - 14_500.0) / 3000.0
    taper[freqs > 17_500.0] = 0.0

    clamped_db = np.clip(diff_db * taper * float(np.clip(alpha, 0.0, 1.0)), max_cut_db, max_boost_db)
    mag = 10.0 ** (clamped_db / 20.0)

    # Real-cepstrum minimum-phase construction (causal, zero pre-ringing!)
    log_mag_full = np.concatenate([np.log(np.maximum(mag, 1e-6)), np.log(np.maximum(mag[-2:0:-1], 1e-6))])
    cep = np.fft.ifft(log_mag_full).real
    win_cep = np.zeros_like(cep)
    win_cep[0] = 1.0
    half = nfft // 2
    win_cep[1:half] = 2.0
    win_cep[half] = 1.0
    min_phase_spec = np.exp(np.fft.fft(cep * win_cep))
    ir = np.fft.ifft(min_phase_spec).real[:num_taps]

    # Gentle right-half Hann window tail decay so FIR truncates cleanly at 0
    fade_len = max(32, num_taps // 8)
    fade = 0.5 * (1.0 + np.cos(np.linspace(0.0, np.pi, fade_len)))
    ir[-fade_len:] *= fade

    max_eq_excursion = float(np.max(np.abs(clamped_db)))
    return ir, max_eq_excursion


def measure_integrated_lufs(audio: np.ndarray, sr: int = 48_000) -> float:
    """ITU-R BS.1770-4 K-weighted gated integrated loudness (400 ms blocks, 75% overlap)."""
    arr = audio if audio.ndim == 2 else audio[:, np.newaxis]
    n_frames, n_ch = arr.shape
    if n_frames < int(0.4 * sr):
        rms = float(np.sqrt(np.mean(arr.astype(np.float64) ** 2)))
        return -70.0 if rms <= 1e-9 else max(-70.0, -0.691 + 20.0 * math.log10(rms))

    # Exact published ITU-R BS.1770-4 K-weighting coefficients at 48 kHz
    b1 = np.array([1.53512485958697, -2.69169618940638, 1.19839281085285])
    a1 = np.array([1.0, -1.69065929318241, 0.73248077421585])
    b2 = np.array([1.0, -2.0, 1.0])
    a2 = np.array([1.0, -1.99004745483398, 0.99007225036621])

    kw_pwr = np.zeros(n_frames, dtype=np.float64)
    for ch in range(n_ch):
        y = signal.lfilter(b2, a2, signal.lfilter(b1, a1, arr[:, ch].astype(np.float64)))
        kw_pwr += y * y

    block_len = int(round(0.400 * sr))
    step = int(round(0.100 * sr))
    csum = np.concatenate([[0.0], np.cumsum(kw_pwr)])
    starts = np.arange(0, n_frames - block_len + 1, step)
    if starts.size == 0:
        mean_p = float(np.mean(kw_pwr))
        return -70.0 if mean_p <= 1e-12 else -0.691 + 10.0 * math.log10(mean_p)

    block_means = (csum[starts + block_len] - csum[starts]) / float(block_len)
    block_lufs = -0.691 + 10.0 * np.log10(np.maximum(block_means, 1e-12))

    # Absolute gate (-70 LUFS) then relative gate (-10 LU below ungated mean)
    abs_keep = block_lufs > -70.0
    if not np.any(abs_keep):
        return -70.0
    mean_abs = float(np.mean(block_means[abs_keep]))
    rel_thresh = -0.691 + 10.0 * math.log10(max(mean_abs, 1e-12)) - 10.0
    rel_keep = abs_keep & (block_lufs > rel_thresh)
    if not np.any(rel_keep):
        return -0.691 + 10.0 * math.log10(max(mean_abs, 1e-12))
    final_mean = float(np.mean(block_means[rel_keep]))
    return -0.691 + 10.0 * math.log10(max(final_mean, 1e-12))


def apply_true_peak_limiter_4x(
    audio: np.ndarray,
    sr: int = 48_000,
    *,
    ceiling_dbtp: float = -1.0,
    lookahead_ms: float = 5.0,
    release_ms: float = 65.0,
) -> tuple[np.ndarray, float, float]:
    """4x oversampled (192 kHz) lookahead True-Peak Limiter with -1.0 dBTP guarantee."""
    arr = audio.astype(np.float64, copy=True)
    n_frames, n_ch = arr.shape
    if n_frames == 0:
        return audio.astype(np.float32), -120.0, 0.0

    # 0.04 dB internal guard so 192 kHz inter-sample peaks never breach target ceiling
    ceiling_lin = 10.0 ** ((ceiling_dbtp - 0.04) / 20.0)

    # Compute exact 4x oversampled peak envelope per 48 kHz sample frame
    tp_env = np.zeros(n_frames, dtype=np.float64)
    for ch in range(n_ch):
        up4 = np.abs(signal.resample_poly(arr[:, ch], 4, 1))
        up4_trimmed = up4[: n_frames * 4].reshape(n_frames, 4)
        tp_env = np.maximum(tp_env, np.max(up4_trimmed, axis=1))

    req_gain = np.where(tp_env > ceiling_lin, ceiling_lin / np.maximum(tp_env, 1e-12), 1.0)

    # Centered lookahead minimum window (5 ms) + smooth attack/release envelope
    la_samples = max(8, int(round((lookahead_ms * 0.001) * sr)))
    half_la = la_samples // 2

    # O(N) monotonic deque sliding minimum for zero-overshoot lookahead
    padded = np.pad(req_gain, (half_la, la_samples - half_la - 1), mode="edge")
    held_gain = np.empty(n_frames, dtype=np.float64)
    dq: deque[int] = deque()
    for i in range(len(padded)):
        v = float(padded[i])
        while dq and padded[dq[-1]] >= v:
            dq.pop()
        dq.append(i)
        if dq[0] <= i - la_samples:
            dq.popleft()
        out_i = i - la_samples + 1
        if 0 <= out_i < n_frames:
            held_gain[out_i] = padded[dq[0]]

    # Exponential release smoother (65 ms) + moving-average attack ramp
    rel_c = math.exp(-1.0 / max(1.0, (release_ms * 0.001) * sr))
    released = np.empty(n_frames, dtype=np.float64)
    g_state = 1.0
    for i in range(n_frames):
        hg = held_gain[i]
        if hg < g_state:
            g_state = hg
        else:
            g_state = rel_c * g_state + (1.0 - rel_c) * hg
        released[i] = g_state

    sm_len = max(5, la_samples // 3)
    sm_k = np.ones(sm_len, dtype=np.float64) / float(sm_len)
    smooth_gain = np.minimum(np.convolve(released, sm_k, mode="same"), held_gain)
    smooth_gain = np.clip(smooth_gain, 1e-4, 1.0)

    limited = arr * smooth_gain[:, np.newaxis]

    # Final 4x true-peak verification & micro-trim if any synthetic transient nudges ceiling
    final_tp = 0.0
    for ch in range(n_ch):
        up = np.abs(signal.resample_poly(limited[:, ch], 4, 1))
        final_tp = max(final_tp, float(np.max(up)))

    hard_ceiling = 10.0 ** (ceiling_dbtp / 20.0)
    if final_tp > hard_ceiling and final_tp > 1e-12:
        limited *= (hard_ceiling * 0.996) / final_tp
        final_tp = hard_ceiling * 0.996

    tp_dbtp = 20.0 * math.log10(max(final_tp, 1e-12))
    max_gr_db = 20.0 * math.log10(max(float(np.min(smooth_gain)), 1e-6))
    return limited.astype(np.float32), tp_dbtp, max_gr_db


def run_stage6_mastering(
    input_path: Path,
    output_path: Path,
    *,
    reference_path: Path | None = None,
    match_alpha: float = 0.75,
    target_lufs: float = -16.0,
    true_peak_dbtp: float = -1.0,
    export_subtype: ExportSubtype = "PCM_24",
    use_silero_vad: bool = True,
) -> dict[str, Any]:
    audio, sr = read_audio(input_path, target_sr=48_000, mono=False)

    ref_matched = False
    used_silero = False
    max_eq_db = 0.0

    if reference_path is not None and reference_path.is_file() and match_alpha > 0.005:
        ref_audio, _ = read_audio(reference_path, target_sr=sr, mono=True)
        src_speech, used_silero = _extract_speech_samples(np.mean(audio, axis=1), sr, use_silero_vad)
        ref_speech, _ = _extract_speech_samples(ref_audio[:, 0], sr, use_silero_vad)

        fir, max_eq_db = _design_minimum_phase_match_fir(
            src_speech, ref_speech, sr, alpha=match_alpha
        )
        matched = np.empty_like(audio, dtype=np.float32)
        for ch in range(audio.shape[1]):
            matched[:, ch] = signal.fftconvolve(
                audio[:, ch].astype(np.float64), fir, mode="full"
            )[: audio.shape[0]].astype(np.float32)
        audio = matched
        ref_matched = True

    # Two-pass ITU-R BS.1770-4 loudness normalization + 4x True-Peak Limiter
    in_lufs = measure_integrated_lufs(audio, sr)
    makeup_db = float(np.clip(target_lufs - in_lufs, -18.0, 24.0)) if in_lufs > -68.0 else 0.0
    driven = audio * float(10.0 ** (makeup_db / 20.0))

    master, out_tp_dbtp, max_gr_db = apply_true_peak_limiter_4x(
        driven, sr, ceiling_dbtp=true_peak_dbtp
    )
    out_lufs = measure_integrated_lufs(master, sr)

    # Fine second-pass correction if limiter pulled loudness down by > 0.6 LU
    if in_lufs > -68.0 and (target_lufs - out_lufs) > 0.6:
        extra_db = min(3.5, target_lufs - out_lufs)
        master, out_tp_dbtp, max_gr_db = apply_true_peak_limiter_4x(
            master * float(10.0 ** (extra_db / 20.0)), sr, ceiling_dbtp=true_peak_dbtp
        )
        out_lufs = measure_integrated_lufs(master, sr)

    write_audio(output_path, master, sr, subtype=export_subtype)
    return {
        "stage": "stage6_mastering",
        "reference_matched": ref_matched,
        "used_silero_vad": used_silero,
        "max_match_eq_db": round(max_eq_db, 2),
        "input_lufs": round(in_lufs, 2),
        "output_lufs": round(out_lufs, 2),
        "output_true_peak_dbtp": round(out_tp_dbtp, 3),
        "max_limiter_gr_db": round(max_gr_db, 2),
        "export_subtype": export_subtype,
    }


def main() -> None:
    parser = argparse.ArgumentParser(description="ENvoice Stage 6 VAD Reference Match & Mastering")
    parser.add_argument("--input", required=True, type=Path)
    parser.add_argument("--output", required=True, type=Path)
    parser.add_argument("--reference", type=Path, default=None)
    parser.add_argument("--match-alpha", type=float, default=0.75)
    parser.add_argument("--target-lufs", type=float, default=-16.0)
    parser.add_argument("--true-peak", type=float, default=-1.0)
    parser.add_argument("--export-subtype", default="PCM_24", choices=["PCM_16", "PCM_24", "FLOAT"])
    parser.add_argument("--no-silero-vad", action="store_true")
    parser.add_argument("--metrics-json", type=Path, default=None)
    args = parser.parse_args()

    metrics = run_stage6_mastering(
        args.input,
        args.output,
        reference_path=args.reference,
        match_alpha=args.match_alpha,
        target_lufs=args.target_lufs,
        true_peak_dbtp=args.true_peak,
        export_subtype=args.export_subtype,
        use_silero_vad=not args.no_silero_vad,
    )
    if args.metrics_json:
        args.metrics_json.write_text(json.dumps(metrics, indent=2), encoding="utf-8")
    print(json.dumps(metrics))


if __name__ == "__main__":
    main()
