"""Stage 1: 3-Layer Surgical Mouth-Click, Saliva & Plosive Removal (48 kHz).

Runs BEFORE all neural models so mouth clicks, wet lip smacks, and plosive pops
are surgically excised rather than amplified or hallucinated into speech tokens:
  Layer 1 — Paul-L-inspired 20-band geometric filterbank impulsive click repair
            (150 Hz – 16 kHz) with duration guard (<= 12 ms) so sustained
            fricatives (س، ش، ص، ف، s, f) and deep male vocal fundamentals are
            strictly preserved.
  Layer 2 — High-band micro-saliva excision (> 2.2 kHz) combining optional
            Silero VAD boundary weighting with sample-level impulse interpolation
            (and optional ffmpeg `adeclick` when available & requested).
  Layer 3 — Dynamic sub-120 Hz De-Plosive ducking (up to -12 dB) triggered ONLY
            on transient low-frequency air bursts exceeding vocal body energy.
"""

from __future__ import annotations

import argparse
import json
import math
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path
from typing import Any

import numpy as np
from scipy import signal

try:
    from backend.audio_io import read_audio, write_audio
except ImportError:
    sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
    from audio_io import read_audio, write_audio


def _load_silero_speech_mask(mono: np.ndarray, sr: int) -> np.ndarray | None:
    """Return boolean per-sample speech activity mask using Silero VAD if available."""
    try:
        import torch  # type: ignore
        from silero_vad import get_speech_timestamps, load_silero_vad  # type: ignore

        model = load_silero_vad()
        if sr != 16_000:
            g = math.gcd(sr, 16_000)
            audio_16k = signal.resample_poly(mono.astype(np.float64), 16_000 // g, sr // g).astype(
                np.float32
            )
        else:
            audio_16k = mono.astype(np.float32)

        timestamps = get_speech_timestamps(
            torch.from_numpy(audio_16k),
            model,
            sampling_rate=16_000,
            min_speech_duration_ms=80,
            min_silence_duration_ms=60,
        )
        mask = np.zeros(len(mono), dtype=bool)
        scale = sr / 16_000.0
        for seg in timestamps:
            s = max(0, int(round(seg["start"] * scale)))
            e = min(len(mono), int(round(seg["end"] * scale)))
            mask[s:e] = True
        return mask
    except Exception:
        return None


def _compute_energy_speech_mask(mono: np.ndarray, sr: int) -> np.ndarray:
    """Fast deterministic fallback speech mask (250 Hz–3.5 kHz vocal core RMS)."""
    sos = signal.butter(2, [250.0, 3500.0], btype="bandpass", fs=sr, output="sos")
    core = signal.sosfiltfilt(sos, mono.astype(np.float64))
    win = max(1, int(round(0.020 * sr)))
    kernel = np.ones(win, dtype=np.float64) / float(win)
    env = np.sqrt(np.maximum(np.convolve(core * core, kernel, mode="same"), 1e-14))
    env_db = 20.0 * np.log10(env)
    floor_db = float(np.percentile(env_db, 15))
    thresh_db = max(floor_db + 10.0, -45.0)
    return env_db > thresh_db


def _repair_short_spans_cubic(band: np.ndarray, mask: np.ndarray, max_span: int) -> tuple[np.ndarray, int]:
    """Interpolate strictly short impulsive spans (<= max_span) via smooth Hermite bridge."""
    out = band.copy()
    n = len(out)
    idx = np.flatnonzero(mask)
    if idx.size == 0:
        return out, 0

    repaired_count = 0
    # Group contiguous True indices into [start, end] runs
    splits = np.where(np.diff(idx) > 1)[0] + 1
    runs = np.split(idx, splits)

    for run in runs:
        s = int(run[0])
        e = int(run[-1]) + 1
        span = e - s
        if span <= 0 or span > max_span:
            continue
        if s < 4 or e > n - 4:
            continue

        # Build clean endpoint anchors & derivatives from 3 samples before/after click
        y0 = float(out[s - 1])
        y1 = float(out[e])
        m0 = 0.5 * (float(out[s - 1]) - float(out[s - 3]))
        m1 = 0.5 * (float(out[e + 2]) - float(out[e]))

        t = np.linspace(0.0, 1.0, span + 2, dtype=np.float64)[1:-1]
        t2 = t * t
        t3 = t2 * t
        h00 = 2.0 * t3 - 3.0 * t2 + 1.0
        h10 = t3 - 2.0 * t2 + t
        h01 = -2.0 * t3 + 3.0 * t2
        h11 = t3 - t2

        bridge = h00 * y0 + h10 * (m0 * span * 0.25) + h01 * y1 + h11 * (m1 * span * 0.25)
        out[s:e] = bridge
        repaired_count += 1

    return out, repaired_count


def _layer1_multiband_declick(
    x: np.ndarray,
    sr: int,
    *,
    num_bands: int = 20,
    low_hz: float = 150.0,
    high_hz: float = 16_000.0,
    threshold_db: float = 9.5,
    max_click_ms: float = 12.0,
) -> tuple[np.ndarray, int]:
    """Paul-L-inspired 20-band geometric sub-band impulsive click remover."""
    n = len(x)
    if n < 512:
        return x, 0

    edges = np.geomspace(low_hz, min(high_hz, sr * 0.45), num_bands + 1)
    max_span = max(8, int(round((max_click_ms * 0.001) * sr)))
    fast_win = max(5, int(round(0.0015 * sr)))   # 1.5 ms impulse follower
    slow_win = max(65, int(round(0.032 * sr)))   # 32 ms local vocal context
    fast_k = np.ones(fast_win, dtype=np.float64) / float(fast_win)
    slow_k = np.ones(slow_win, dtype=np.float64) / float(slow_win)
    thresh_lin = 10.0 ** (threshold_db / 20.0)

    # Subtract-only residual architecture keeps phase & out-of-band audio 100% untouched
    correction = np.zeros(n, dtype=np.float64)
    total_repaired = 0

    for b_idx in range(num_bands):
        f_lo = float(edges[b_idx])
        f_hi = float(edges[b_idx + 1])
        sos = signal.butter(2, [f_lo, f_hi], btype="bandpass", fs=sr, output="sos")
        band = signal.sosfiltfilt(sos, x)

        abs_b = np.abs(band)
        fast_env = np.convolve(abs_b, fast_k, mode="same")
        slow_env = np.convolve(abs_b, slow_k, mode="same") + 1e-6

        # Higher threshold below 1.2 kHz to protect deep male glottal pulses
        band_thresh = thresh_lin * (1.25 if f_hi < 1200.0 else 1.0)
        # Only trigger on genuine clicks above -62 dBFS floor
        click_mask = (fast_env > slow_env * band_thresh) & (fast_env > 8e-4)
        if not np.any(click_mask):
            continue

        # Dilate by 0.8 ms to capture click ringing skirt
        pad_samp = max(2, int(round(0.0008 * sr)))
        if pad_samp > 0:
            dil_k = np.ones(2 * pad_samp + 1, dtype=np.float64)
            click_mask = np.convolve(click_mask.astype(np.float64), dil_k, mode="same") > 0.5

        repaired_band, count = _repair_short_spans_cubic(band, click_mask, max_span)
        if count > 0:
            correction += repaired_band - band
            total_repaired += count

    return x + correction, total_repaired


def _layer2_highband_saliva_excise(
    x: np.ndarray,
    sr: int,
    speech_mask: np.ndarray,
    *,
    min_hz: float = 2200.0,
) -> tuple[np.ndarray, int]:
    """Surgical >2.2 kHz micro-saliva & wet lip-smack cleaner (tighter outside vowels)."""
    if len(x) < 256:
        return x, 0

    sos_hi = signal.butter(2, min_hz, btype="highpass", fs=sr, output="sos")
    hi = signal.sosfiltfilt(sos_hi, x)

    # First-order difference highlights ultra-sharp wet mouth micro-transients
    diff_abs = np.abs(np.diff(hi, prepend=hi[0]))
    ctx_win = max(65, int(round(0.025 * sr)))
    ctx_k = np.ones(ctx_win, dtype=np.float64) / float(ctx_win)
    local_med = np.convolve(diff_abs, ctx_k, mode="same") + 5e-5

    # Stricter threshold during pauses/word-onsets (where saliva clicks are loudest),
    # gentler during active vowels/fricatives so sibilants remain untouched.
    ratio_thresh = np.where(speech_mask, 7.5, 4.8)
    spike_mask = (diff_abs > local_med * ratio_thresh) & (diff_abs > 1.2e-3)
    if not np.any(spike_mask):
        return x, 0

    # Dilate slightly (0.4 ms) and repair strictly short spikes (<= 5 ms)
    pad = max(2, int(round(0.0004 * sr)))
    dil_k = np.ones(2 * pad + 1, dtype=np.float64)
    spike_mask = np.convolve(spike_mask.astype(np.float64), dil_k, mode="same") > 0.5
    max_micro_span = max(6, int(round(0.005 * sr)))

    repaired_hi, count = _repair_short_spans_cubic(hi, spike_mask, max_micro_span)
    if count == 0:
        return x, 0
    return x + (repaired_hi - hi), count


def _layer3_dynamic_deplosive(
    x: np.ndarray,
    sr: int,
    *,
    cutoff_hz: float = 120.0,
    max_cut_db: float = 12.0,
) -> tuple[np.ndarray, float]:
    """Dynamic sub-120 Hz plosive tamer (ducks only sudden low-end mic pops)."""
    if len(x) < 256:
        return x, 0.0

    sos_sub = signal.butter(2, cutoff_hz, btype="lowpass", fs=sr, output="sos")
    sos_body = signal.butter(2, [250.0, 2500.0], btype="bandpass", fs=sr, output="sos")
    sub = signal.sosfiltfilt(sos_sub, x)
    body = signal.sosfiltfilt(sos_body, x)

    win_sub = max(16, int(round(0.012 * sr)))
    win_body = max(32, int(round(0.025 * sr)))
    k_sub = np.ones(win_sub, dtype=np.float64) / float(win_sub)
    k_body = np.ones(win_body, dtype=np.float64) / float(win_body)

    sub_rms = np.sqrt(np.maximum(np.convolve(sub * sub, k_sub, mode="same"), 1e-14))
    body_rms = np.sqrt(np.maximum(np.convolve(body * body, k_body, mode="same"), 1e-14))

    sub_db = 20.0 * np.log10(sub_rms)
    body_db = 20.0 * np.log10(body_rms)

    # Plosive signature: sub-120 Hz energy exceeds vocal body by > 7 dB and is louder than -30 dBFS
    excess_db = np.maximum(0.0, (sub_db - body_db) - 7.0)
    active = sub_db > -30.0
    cut_db = np.where(active, np.minimum(max_cut_db, excess_db * 0.85), 0.0)

    # Smooth attenuation envelope (15 ms) so bass recovery is completely transparent
    sm_win = max(16, int(round(0.015 * sr)))
    sm_k = np.ones(sm_win, dtype=np.float64) / float(sm_win)
    cut_db = np.convolve(cut_db, sm_k, mode="same")
    max_applied = float(np.max(cut_db)) if cut_db.size else 0.0
    if max_applied < 0.25:
        return x, 0.0

    sub_gain = 10.0 ** (-cut_db / 20.0)
    out = x - sub * (1.0 - sub_gain)
    return out, max_applied


def _optional_ffmpeg_adeclick(audio: np.ndarray, sr: int, min_hz: float = 2200.0) -> tuple[np.ndarray, bool]:
    """Apply ffmpeg `adeclick` strictly above `min_hz` when ffmpeg is available."""
    ffmpeg_bin = shutil.which("ffmpeg")
    if not ffmpeg_bin:
        return audio, False

    with tempfile.TemporaryDirectory() as td:
        in_wav = Path(td) / "in.wav"
        out_wav = Path(td) / "out.wav"
        write_audio(in_wav, audio, sr, subtype="FLOAT")

        # High-pass -> adeclick -> recombine with untouched low band inside ffmpeg
        fc = (
            f"[0:a]asplit=2[lo][hi];"
            f"[lo]lowpass=f={int(min_hz)}:poles=2[lo_f];"
            f"[hi]highpass=f={int(min_hz)}:poles=2,adeclick=w=25:o=75:t=2.5[hi_c];"
            f"[lo_f][hi_c]amix=inputs=2:normalize=0[out]"
        )
        cmd = [
            ffmpeg_bin,
            "-y",
            "-v",
            "error",
            "-i",
            str(in_wav),
            "-filter_complex",
            fc,
            "-map",
            "[out]",
            "-acodec",
            "pcm_f32le",
            "-ar",
            str(sr),
            str(out_wav),
        ]
        res = subprocess.run(cmd, capture_output=True, text=True, check=False)
        if res.returncode != 0 or not out_wav.is_file():
            return audio, False
        cleaned, _ = read_audio(out_wav, target_sr=sr, mono=False)
        if cleaned.shape[0] != audio.shape[0]:
            cleaned = cleaned[: audio.shape[0]]
        return cleaned, True


def run_stage1_declick(
    input_path: Path,
    output_path: Path,
    *,
    use_silero_vad: bool = True,
    require_ffmpeg: bool = False,
) -> dict[str, Any]:
    """Execute full 3-layer Stage 1 de-click + de-plosive processing."""
    audio, sr = read_audio(input_path, target_sr=48_000, mono=False)
    n_frames, n_ch = audio.shape

    mono_ref = np.mean(audio, axis=1)
    vad_mask = _load_silero_speech_mask(mono_ref, sr) if use_silero_vad else None
    used_silero = vad_mask is not None
    if vad_mask is None:
        vad_mask = _compute_energy_speech_mask(mono_ref, sr)

    out = np.empty_like(audio, dtype=np.float32)
    l1_clicks = 0
    l2_clicks = 0
    max_plosive_cut = 0.0

    for ch in range(n_ch):
        x = audio[:, ch].astype(np.float64)
        x, c1 = _layer1_multiband_declick(x, sr)
        x, c2 = _layer2_highband_saliva_excise(x, sr, vad_mask)
        x, plos = _layer3_dynamic_deplosive(x, sr)
        out[:, ch] = x.astype(np.float32)
        l1_clicks += c1
        l2_clicks += c2
        max_plosive_cut = max(max_plosive_cut, plos)

    used_adeclick = False
    if require_ffmpeg or shutil.which("ffmpeg"):
        out, used_adeclick = _optional_ffmpeg_adeclick(out, sr)

    write_audio(output_path, out, sr, subtype="FLOAT")
    return {
        "stage": "stage1_declick",
        "frames": int(n_frames),
        "channels": int(n_ch),
        "used_silero_vad": used_silero,
        "used_ffmpeg_adeclick": used_adeclick,
        "multiband_clicks_repaired": int(l1_clicks),
        "micro_saliva_clicks_repaired": int(l2_clicks),
        "max_plosive_cut_db": round(max_plosive_cut, 2),
    }


def main() -> None:
    parser = argparse.ArgumentParser(description="ENvoice Stage 1 Surgical De-Click & De-Plosive")
    parser.add_argument("--input", required=True, type=Path)
    parser.add_argument("--output", required=True, type=Path)
    parser.add_argument("--no-silero-vad", action="store_true")
    parser.add_argument("--require-ffmpeg", action="store_true")
    parser.add_argument("--metrics-json", type=Path, default=None)
    args = parser.parse_args()

    metrics = run_stage1_declick(
        args.input,
        args.output,
        use_silero_vad=not args.no_silero_vad,
        require_ffmpeg=args.require_ffmpeg,
    )
    if args.metrics_json:
        args.metrics_json.write_text(json.dumps(metrics, indent=2), encoding="utf-8")
    print(json.dumps(metrics))


if __name__ == "__main__":
    main()
