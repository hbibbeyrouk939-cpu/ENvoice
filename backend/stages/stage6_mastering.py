"""Stage 6: Broadcast Reference LTAS Matching (Minimum-Phase FIR) & Mastering.

Upgraded Broadcast Mastering Chain (48 kHz / 24-bit TPDF):
  1. Pre-Mastering Polish:
     - 78 Hz High-Pass Filter (18 dB/oct zero-phase Butterworth) protecting 90-150 Hz chest warmth.
     - High-band (> 2.3 kHz) isolated micro-click guard & dynamic sub-120 Hz plosive taming.
  2. 1/3-Octave LTAS Broadcast Reference Spectral Matching:
     - Defaults automatically to `backend/presets/broadcast_reference_profile.json`
       (Khaled Al-Najjar 30-band 40 Hz - 18 kHz speech-only LTAS fingerprint) whenever
       no custom `--reference` audio file is uploaded.
     - Clamped strictly to +/-6.5 dB max excursion, scaled by `reference_match_strength`
       (default 0.75), realized as a 1025-tap causal Minimum-Phase FIR (zero pre-ringing).
  3. Conditional Harmonic Air Extension:
     - Detects codec brickwall roll-off < 16 kHz and synthesizes subtle envelope-gated
       condenser air (15.0 - 20.5 kHz) from 7.2 - 13.8 kHz speech harmonics.
  4. Split-Band Arabic De-Esser (5.5 - 8.5 kHz, 1 ms attack / 40 ms release, max 4.8 dB GR).
  5. Smooth Optical-Style Soft-Knee Vocal Leveler (2.75:1, 6 dB knee, 12 ms / 105 ms).
  6. Natural Pause Floor Continuity (-58 to -62 dBFS, zero hard digital silence gating),
     Closed-Loop ITU-R BS.1770-4 Loudness Normalization (-16.0 / -14.0 LUFS),
     4x-Oversampled (192 kHz) -1.0 dBTP True-Peak Limiter, and 24-bit TPDF WAV Export.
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
from scipy import ndimage, signal

try:
    from backend.audio_io import ExportSubtype, read_audio, write_audio
    from backend.config import DEFAULT_CONFIG
    from backend.stages.stage1_declick import (
        _compute_energy_speech_mask,
        _load_silero_speech_mask,
    )
except ImportError:
    sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
    from audio_io import ExportSubtype, read_audio, write_audio
    from config import DEFAULT_CONFIG
    from stages.stage1_declick import (
        _compute_energy_speech_mask,
        _load_silero_speech_mask,
    )

try:
    import pyloudnorm as pyln  # type: ignore
except ImportError:
    pyln = None


DEFAULT_PROFILE_PATH = DEFAULT_CONFIG.paths.broadcast_reference_profile


def _extract_speech_samples(mono: np.ndarray, sr: int, use_silero_vad: bool) -> tuple[np.ndarray, bool]:
    mask = _load_silero_speech_mask(mono, sr) if use_silero_vad else None
    used_silero = mask is not None
    if mask is None:
        mask = _compute_energy_speech_mask(mono, sr)
    active = mono[mask]
    if active.size < int(0.3 * sr):
        return mono, used_silero
    return active, used_silero


def _linear_phase_band_split(
    audio: np.ndarray,
    sr: int,
    f_lo: float,
    f_hi: float | None = None,
    numtaps: int = 513,
) -> np.ndarray:
    nyq = 0.5 * sr
    if f_hi is None:
        taps = signal.firwin(numtaps, f_lo / nyq, pass_zero=False, window="hann")
    else:
        taps = signal.firwin(numtaps, [f_lo / nyq, f_hi / nyq], pass_zero=False, window="hann")
    half = numtaps // 2
    padded = np.pad(audio, ((half, half), (0, 0)), mode="reflect")
    filtered = signal.lfilter(taps, [1.0], padded, axis=0)
    return filtered[2 * half : 2 * half + len(audio)]


def _fast_envelope_db(
    ctrl_db: np.ndarray,
    ctrl_rate: float,
    attack_ms: float,
    release_ms: float,
) -> np.ndarray:
    atk_c = math.exp(-1.0 / max(1e-6, (attack_ms * 1e-3) * ctrl_rate))
    rel_c = math.exp(-1.0 / max(1e-6, (release_ms * 1e-3) * ctrl_rate))
    out = np.empty_like(ctrl_db)
    st = float(ctrl_db[0])
    for i in range(len(ctrl_db)):
        v = float(ctrl_db[i])
        if v > st:
            st = atk_c * st + (1.0 - atk_c) * v
        else:
            st = rel_c * st + (1.0 - rel_c) * v
        out[i] = st
    return out


def _soft_knee_gr_db(
    level_db: np.ndarray,
    threshold_db: float | np.ndarray,
    ratio: float,
    knee_db: float,
    max_gr_db: float,
) -> np.ndarray:
    slope = 1.0 - (1.0 / ratio)
    over = level_db - threshold_db
    half_k = 0.5 * knee_db
    gr = np.zeros_like(level_db)
    if knee_db > 1e-6:
        in_knee = (over > -half_k) & (over < half_k)
        gr[in_knee] = slope * ((over[in_knee] + half_k) ** 2) / (2.0 * knee_db)
        above = over >= half_k
        gr[above] = slope * over[above]
    else:
        above = over > 0.0
        gr[above] = slope * over[above]
    return np.clip(gr, 0.0, max_gr_db)


def _premaster_cleanup(audio: np.ndarray, sr: int, hpf_hz: float = 78.0) -> tuple[np.ndarray, dict[str, Any]]:
    """Apply 78 Hz 18 dB/oct HPF, >2.3 kHz micro-click guard, and sub-120 Hz plosive taming."""
    n_samples = len(audio)
    x = audio.astype(np.float64, copy=True)
    x -= np.mean(x, axis=0, keepdims=True)

    # 1. Gentle 78 Hz 3rd-order zero-phase Butterworth HPF (18 dB/oct)
    if n_samples > 64 and hpf_hz > 20.0:
        sos_hp = signal.butter(3, hpf_hz, btype="highpass", fs=sr, output="sos")
        x = signal.sosfiltfilt(sos_hp, x, axis=0)

    if n_samples < 1024:
        return x, {"micro_clicks_guarded": 0, "plosive_max_gr_db": 0.0}

    # 2. High-band (> 2.3 kHz) sub-2ms isolated saliva micro-click guard
    hi_band = _linear_phase_band_split(x, sr, f_lo=2300.0, f_hi=None, numtaps=513)
    lo_band = x - hi_band
    blk = max(1, int(0.001 * sr))
    n_blk = n_samples // blk
    clicks_guarded = 0
    if n_blk > 30:
        mono_hi = np.mean(np.abs(hi_band[: n_blk * blk]), axis=1).reshape(n_blk, blk)
        blk_pk = np.max(mono_hi, axis=1)
        med_env = signal.medfilt(blk_pk, kernel_size=25)
        spike_mask = (blk_pk > 0.0015) & (blk_pk > (med_env * 5.5))
        sustained = ndimage.binary_opening(spike_mask, structure=np.ones(4, dtype=bool))
        isolated = spike_mask & (~sustained)
        clicks_guarded = int(np.sum(isolated))
        if clicks_guarded > 0:
            blk_g = np.ones(n_blk, dtype=np.float64)
            blk_g[isolated] = np.minimum(1.0, (med_env[isolated] * 2.2) / (blk_pk[isolated] + 1e-12))
            samp_g = np.repeat(blk_g, blk)
            if len(samp_g) < n_samples:
                samp_g = np.pad(samp_g, (0, n_samples - len(samp_g)), constant_values=1.0)
            samp_g = ndimage.uniform_filter1d(samp_g, size=24)
            hi_band = hi_band * samp_g[:, None]
    x = lo_band + hi_band

    # 3. Dynamic Sub-120 Hz Plosive Tamer (55-120 Hz vs 200-2000 Hz vowel reference)
    plos_band = _linear_phase_band_split(x, sr, f_lo=55.0, f_hi=120.0, numtaps=513)
    rest_band = x - plos_band
    sos_vow = signal.butter(2, [200.0, 2000.0], btype="bandpass", fs=sr, output="sos")
    vow_ref = signal.sosfiltfilt(sos_vow, np.mean(x, axis=1))

    hop = max(1, int(0.001 * sr))
    n_ctrl = n_samples // hop
    plos_max_gr = 0.0
    if n_ctrl > 10:
        p_mono = np.mean(plos_band[: n_ctrl * hop], axis=1).reshape(n_ctrl, hop)
        p_db = 20.0 * np.log10(np.sqrt(np.mean(p_mono ** 2, axis=1)) + 1e-12)
        v_db = 20.0 * np.log10(np.sqrt(np.mean(vow_ref[: n_ctrl * hop].reshape(n_ctrl, hop) ** 2, axis=1)) + 1e-12)
        rate = sr / float(hop)
        p_env = _fast_envelope_db(p_db, rate, attack_ms=4.0, release_ms=55.0)
        v_env = _fast_envelope_db(v_db, rate, attack_ms=8.0, release_ms=70.0)
        p_thresh = np.maximum(-26.0, v_env - 1.5)
        p_gr = _soft_knee_gr_db(p_env, p_thresh, ratio=4.0, knee_db=3.0, max_gr_db=4.5)
        plos_max_gr = float(np.max(p_gr))
        if plos_max_gr > 0.05:
            centers = (np.arange(n_ctrl) + 0.5) * hop
            p_gr_full = np.interp(np.arange(n_samples), centers, p_gr)
            x = rest_band + plos_band * (10.0 ** (-p_gr_full / 20.0))[:, None]

    return x, {
        "micro_clicks_guarded": clicks_guarded,
        "plosive_max_gr_db": round(plos_max_gr, 2),
    }


def _compute_30band_ltas_rel_db(
    speech_mono: np.ndarray,
    sr: int,
    centers_hz: np.ndarray,
) -> np.ndarray:
    """Compute 30-band 1/3-octave LTAS curve normalized to 250-2000 Hz vocal core."""
    nfft = min(16384, max(2048, 1 << int(math.floor(math.log2(max(2048, len(speech_mono)))))))
    freqs, psd = signal.welch(
        speech_mono.astype(np.float64),
        fs=sr,
        window="hann",
        nperseg=min(nfft, len(speech_mono)),
        nfft=nfft,
        scaling="density",
    )
    df = float(freqs[1] - freqs[0]) if len(freqs) > 1 else 1.0
    core_mask = (freqs >= 250.0) & (freqs <= 2000.0)
    core_pow = max(1e-20, float(np.sum(psd[core_mask]) * df))
    core_db = 10.0 * math.log10(core_pow)

    half_third = 2.0 ** (1.0 / 6.0)
    rel_db = np.zeros(len(centers_hz), dtype=np.float64)
    for i, fc in enumerate(centers_hz):
        f_lo = fc / half_third
        f_hi = min(sr * 0.48, fc * half_third)
        mask = (freqs >= f_lo) & (freqs <= f_hi)
        if np.any(mask):
            p_b = max(1e-20, float(np.sum(psd[mask]) * df))
        else:
            p_b = max(1e-20, float(np.interp(fc, freqs, psd)) * (f_hi - f_lo))
        rel_db[i] = 10.0 * math.log10(p_b) - core_db
    return rel_db


def _build_minimum_phase_fir_from_ltas_diff(
    centers_hz: np.ndarray,
    target_rel_db: np.ndarray,
    src_rel_db: np.ndarray,
    sr: int,
    *,
    strength: float = 0.75,
    max_clamp_db: float = 6.5,
    num_taps: int = 1025,
) -> tuple[np.ndarray, float]:
    """Synthesize causal Minimum-Phase FIR from 30-band 1/3-octave LTAS delta (+/-6.5 dB clamp)."""
    nfft = 4096
    freqs = np.fft.rfftfreq(nfft, d=1.0 / sr)

    band_diff = target_rel_db - src_rel_db
    # Center around 0 dB across core vocal midrange (300 - 3000 Hz) so loudness handles gain
    mid_bands = (centers_hz >= 300.0) & (centers_hz <= 3000.0)
    if np.any(mid_bands):
        band_diff = band_diff - float(np.median(band_diff[mid_bands]))

    # Smooth 3-point moving average across 1/3-octave bands to avoid narrow resonant notches
    smooth_band_diff = np.convolve(
        np.pad(band_diff, (1, 1), mode="edge"),
        np.array([0.22, 0.56, 0.22]),
        mode="valid",
    )

    safe_freqs = np.maximum(freqs, 1.0)
    interp_diff = np.interp(
        np.log10(safe_freqs),
        np.log10(centers_hz),
        smooth_band_diff,
        left=0.0,
        right=0.0,
    )

    # Smooth boundary tapers (65-95 Hz low end, 15.0-18.5 kHz high end)
    taper = np.ones_like(freqs)
    taper[freqs < 65.0] = 0.0
    lo_r = (freqs >= 65.0) & (freqs < 95.0)
    taper[lo_r] = (freqs[lo_r] - 65.0) / 30.0
    hi_r = (freqs > 15_000.0) & (freqs <= 18_500.0)
    taper[hi_r] = 1.0 - (freqs[hi_r] - 15_000.0) / 3500.0
    taper[freqs > 18_500.0] = 0.0

    alpha = float(np.clip(strength, 0.0, 1.0))
    clamp = float(abs(max_clamp_db))
    clamped_db = np.clip(interp_diff * taper * alpha, -clamp, clamp)
    mag = 10.0 ** (clamped_db / 20.0)

    # Real-cepstrum Hilbert transform -> causal minimum-phase impulse response
    log_mag_full = np.concatenate([
        np.log(np.maximum(mag, 1e-6)),
        np.log(np.maximum(mag[-2:0:-1], 1e-6)),
    ])
    cep = np.fft.ifft(log_mag_full).real
    win_cep = np.zeros_like(cep)
    win_cep[0] = 1.0
    half = nfft // 2
    win_cep[1:half] = 2.0
    win_cep[half] = 1.0
    min_phase_spec = np.exp(np.fft.fft(cep * win_cep))
    ir = np.fft.ifft(min_phase_spec).real[:num_taps]

    fade_len = max(32, num_taps // 8)
    ir[-fade_len:] *= 0.5 * (1.0 + np.cos(np.linspace(0.0, np.pi, fade_len)))
    return ir, float(np.max(np.abs(clamped_db)))


def _conditional_harmonic_air_extension(
    audio: np.ndarray,
    speech_mono: np.ndarray,
    sr: int,
) -> tuple[np.ndarray, bool]:
    """Extend silky condenser air (15.0-20.5 kHz) if codec rolloff < 16 kHz is detected."""
    if len(speech_mono) < 2048:
        return audio, False

    freqs, psd = signal.welch(speech_mono.astype(np.float64), fs=sr, nperseg=min(4096, len(speech_mono)))
    ref_mask = (freqs >= 9000.0) & (freqs <= 13_500.0)
    hi_mask = (freqs >= 15_800.0) & (freqs <= 19_000.0)
    ref_db = 10.0 * math.log10(max(1e-20, float(np.mean(psd[ref_mask])))) if np.any(ref_mask) else -60.0
    hi_db = 10.0 * math.log10(max(1e-20, float(np.mean(psd[hi_mask])))) if np.any(hi_mask) else -90.0

    # Trigger only when upper-HF drops > 20 dB below 9-13.5 kHz (codec lowpass < 16 kHz)
    if (ref_db - hi_db) <= 20.0:
        return audio, False

    sos_drv = signal.butter(4, [7200.0, 13_800.0], btype="bandpass", fs=sr, output="sos")
    driver = signal.sosfiltfilt(sos_drv, audio, axis=0)
    drv_rms = np.sqrt(ndimage.uniform_filter1d(np.mean(driver ** 2, axis=1), size=max(8, int(0.015 * sr))) + 1e-16)
    gate_th = 10.0 ** (-50.0 / 20.0)
    act_gate = np.clip((drv_rms - gate_th) / (3.0 * gate_th), 0.0, 1.0)

    norm_drv = driver / np.maximum(drv_rms[:, None] * 2.5, 1e-6)
    harm = (0.60 * np.tanh(1.8 * norm_drv) + 0.40 * (np.tanh(1.8 * norm_drv) ** 2)) * (drv_rms[:, None] * 2.5)
    harm = harm * act_gate[:, None]

    sos_ext = signal.butter(5, [15_000.0, 20_500.0], btype="bandpass", fs=sr, output="sos")
    air_ext = signal.sosfiltfilt(sos_ext, harm, axis=0)
    return audio + 0.20 * air_ext, True


def _split_band_arabic_deesser(audio: np.ndarray, sr: int) -> tuple[np.ndarray, float]:
    """Linear-phase split-band dynamic de-esser strictly in 5.5 - 8.5 kHz."""
    n_samples = len(audio)
    if n_samples < 1024:
        return audio, 0.0

    sib_band = _linear_phase_band_split(audio, sr, f_lo=5500.0, f_hi=8500.0, numtaps=513)
    non_sib = audio - sib_band

    sos_body = signal.butter(2, [400.0, 3800.0], btype="bandpass", fs=sr, output="sos")
    body_ref = signal.sosfiltfilt(sos_body, np.mean(audio, axis=1))

    hop = 12  # 0.25 ms @ 48 kHz
    n_ctrl = n_samples // hop
    if n_ctrl < 8:
        return audio, 0.0

    sib_pow = np.mean(sib_band[: n_ctrl * hop] ** 2, axis=1).reshape(n_ctrl, hop)
    sib_db = 10.0 * np.log10(np.mean(sib_pow, axis=1) + 1e-20)
    body_pow = (body_ref[: n_ctrl * hop] ** 2).reshape(n_ctrl, hop)
    body_db = 10.0 * np.log10(np.mean(body_pow, axis=1) + 1e-20)

    rate = sr / float(hop)
    sib_env = _fast_envelope_db(sib_db, rate, attack_ms=1.0, release_ms=40.0)
    body_env = _fast_envelope_db(body_db, rate, attack_ms=10.0, release_ms=80.0)

    dyn_thresh = np.minimum(-22.5, np.maximum(-34.0, body_env - 4.5))
    gr_db = _soft_knee_gr_db(sib_env, dyn_thresh, ratio=4.5, knee_db=3.0, max_gr_db=4.8)
    max_gr = float(np.max(gr_db))
    if max_gr <= 0.05:
        return audio, 0.0

    centers = (np.arange(n_ctrl) + 0.5) * hop
    gr_full = np.interp(np.arange(n_samples), centers, gr_db)
    return non_sib + sib_band * (10.0 ** (-gr_full / 20.0))[:, None], round(max_gr, 2)


def _optical_vocal_leveler(audio: np.ndarray, sr: int) -> tuple[np.ndarray, float]:
    """Smooth 2.75:1 soft-knee optical vocal leveler (12 ms attack / 105 ms release)."""
    n_samples = len(audio)
    hop = 24  # 0.5 ms @ 48 kHz
    n_ctrl = n_samples // hop
    if n_ctrl < 16:
        return audio, 0.0

    sos_sc = signal.butter(2, 110.0, btype="highpass", fs=sr, output="sos")
    sc = signal.sosfilt(sos_sc, audio, axis=0)
    sc_pow = np.mean(sc[: n_ctrl * hop] ** 2, axis=1).reshape(n_ctrl, hop)
    sc_db = 10.0 * np.log10(np.mean(sc_pow, axis=1) + 1e-20)

    opt_env = _fast_envelope_db(sc_db, sr / float(hop), attack_ms=12.0, release_ms=105.0)
    active = opt_env > -50.0
    if np.sum(active) < 10:
        return audio, 0.0

    ratio = 2.75
    knee_db = 6.0
    slope = 1.0 - (1.0 / ratio)
    p99_env = float(np.percentile(opt_env[active], 99.0))
    threshold_db = p99_env - (3.8 / slope)

    gr_db = _soft_knee_gr_db(opt_env, threshold_db, ratio=ratio, knee_db=knee_db, max_gr_db=5.8)
    max_gr = float(np.max(gr_db))
    if max_gr <= 0.05:
        return audio, 0.0

    centers = (np.arange(n_ctrl) + 0.5) * hop
    gr_full = np.interp(np.arange(n_samples), centers, gr_db)
    return audio * (10.0 ** (-gr_full / 20.0))[:, None], round(max_gr, 2)


def _ensure_organic_pause_floor(
    audio: np.ndarray,
    sr: int,
    nominal_floor_dbfs: float = -60.5,
) -> tuple[np.ndarray, float]:
    """Guarantee zero hard digital-silence gating by maintaining a natural -58..-62 dBFS room floor."""
    n_samples, n_ch = audio.shape
    if n_samples < int(0.1 * sr):
        return audio, nominal_floor_dbfs

    mono = np.mean(audio, axis=1)
    win = int(0.050 * sr)
    n_frm = n_samples // win
    frm_rms = np.sqrt(np.mean(mono[: n_frm * win].reshape(n_frm, win) ** 2, axis=1) + 1e-24)
    frm_db = 20.0 * np.log10(np.maximum(frm_rms, 1e-12))
    p10_db = float(np.percentile(frm_db, 10))

    # Add shaped studio comfort room tone only if pauses fall below -62.5 dBFS
    if p10_db < -62.5:
        rng = np.random.default_rng(seed=2026480)
        white = rng.standard_normal(size=(n_samples, n_ch))
        sos_rt = signal.butter(2, [95.0, 5200.0], btype="bandpass", fs=sr, output="sos")
        room = signal.sosfilt(sos_rt, white, axis=0)
        room_rms = float(np.sqrt(np.mean(room ** 2))) + 1e-12
        target_lin = 10.0 ** (nominal_floor_dbfs / 20.0)
        room = room * (target_lin / room_rms)

        fade_n = min(int(0.025 * sr), n_samples // 4)
        if fade_n > 4:
            ramp = np.linspace(0.0, 1.0, fade_n)
            room[:fade_n] *= ramp[:, None]
            room[-fade_n:] *= ramp[::-1, None]

        out = audio + room
        mono_after = np.mean(out, axis=1)
        frm_after = 20.0 * np.log10(
            np.sqrt(np.mean(mono_after[: n_frm * win].reshape(n_frm, win) ** 2, axis=1) + 1e-24)
        )
        return out, round(float(np.percentile(frm_after, 10)), 2)

    return audio, round(p10_db, 2)


def measure_integrated_lufs(audio: np.ndarray, sr: int = 48_000) -> float:
    """ITU-R BS.1770-4 K-weighted gated integrated loudness."""
    arr = audio if audio.ndim == 2 else audio[:, np.newaxis]
    n_frames, n_ch = arr.shape
    if n_frames < int(0.4 * sr):
        rms = float(np.sqrt(np.mean(arr.astype(np.float64) ** 2)))
        return -70.0 if rms <= 1e-9 else max(-70.0, -0.691 + 20.0 * math.log10(rms))

    if pyln is not None:
        try:
            meter = pyln.Meter(sr)
            inp = arr[:, 0].astype(np.float64) if n_ch == 1 else arr.astype(np.float64)
            val = float(meter.integrated_loudness(inp))
            if math.isfinite(val):
                return max(-70.0, val)
        except Exception:
            pass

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

    ceiling_lin = 10.0 ** ((ceiling_dbtp - 0.05) / 20.0)

    tp_env = np.zeros(n_frames, dtype=np.float64)
    for ch in range(n_ch):
        up4 = np.abs(signal.resample_poly(arr[:, ch], 4, 1))
        up4_trimmed = up4[: n_frames * 4].reshape(n_frames, 4)
        tp_env = np.maximum(tp_env, np.max(up4_trimmed, axis=1))

    req_gain = np.where(tp_env > ceiling_lin, ceiling_lin / np.maximum(tp_env, 1e-12), 1.0)

    la_samples = max(8, int(round((lookahead_ms * 0.001) * sr)))
    half_la = la_samples // 2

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

    final_tp = 0.0
    for ch in range(n_ch):
        up = np.abs(signal.resample_poly(limited[:, ch], 4, 1))
        final_tp = max(final_tp, float(np.max(up)))

    hard_ceiling = 10.0 ** ((ceiling_dbtp - 0.01) / 20.0)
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
    reference_profile_path: Path | None = None,
    match_reference: bool = True,
    match_alpha: float = 0.75,
    max_match_db: float = 6.5,
    target_lufs: float = -16.0,
    true_peak_dbtp: float = -1.0,
    export_subtype: ExportSubtype = "PCM_24",
    use_silero_vad: bool = True,
) -> dict[str, Any]:
    raw_audio, sr = read_audio(input_path, target_sr=48_000, mono=False)

    # 1. Pre-mastering 78 Hz HPF + >2.3 kHz micro-click guard + sub-120 Hz plosive control
    work, cleanup_stats = _premaster_cleanup(raw_audio, sr, hpf_hz=78.0)

    # 2. Extract speech-only frames for LTAS & air analysis
    src_speech, used_silero = _extract_speech_samples(np.mean(work, axis=1), sr, use_silero_vad)

    # 3. 1/3-Octave LTAS Reference Spectral Matching (Custom Reference OR Default Broadcast Profile)
    ref_matched = False
    ref_source_label = "none"
    max_eq_db = 0.0
    profile_path = reference_profile_path or DEFAULT_PROFILE_PATH

    if match_reference and match_alpha > 0.005:
        centers_hz: np.ndarray | None = None
        target_rel_db: np.ndarray | None = None

        if reference_path is not None and reference_path.is_file():
            ref_audio, _ = read_audio(reference_path, target_sr=sr, mono=True)
            ref_speech, _ = _extract_speech_samples(ref_audio[:, 0], sr, use_silero_vad)
            centers_hz = np.geomspace(40.0, 18_000.0, 30)
            target_rel_db = _compute_30band_ltas_rel_db(ref_speech, sr, centers_hz)
            ref_source_label = f"custom:{reference_path.name}"
        elif profile_path.is_file():
            prof = json.loads(profile_path.read_text(encoding="utf-8"))
            ltas_block = prof.get("ltas_30_band_third_octave", {})
            c_list = ltas_block.get("centers_hz", [])
            t_list = ltas_block.get("target_rel_db", [])
            if len(c_list) >= 16 and len(c_list) == len(t_list):
                centers_hz = np.asarray(c_list, dtype=np.float64)
                target_rel_db = np.asarray(t_list, dtype=np.float64)
                ref_source_label = f"preset:{prof.get('profile_id', profile_path.name)}"

        if centers_hz is not None and target_rel_db is not None:
            src_rel_db = _compute_30band_ltas_rel_db(src_speech, sr, centers_hz)
            fir, max_eq_db = _build_minimum_phase_fir_from_ltas_diff(
                centers_hz,
                target_rel_db,
                src_rel_db,
                sr,
                strength=match_alpha,
                max_clamp_db=max_match_db,
                num_taps=1025,
            )
            matched = np.empty_like(work, dtype=np.float64)
            for ch in range(work.shape[1]):
                matched[:, ch] = signal.fftconvolve(work[:, ch], fir, mode="full")[: work.shape[0]]
            work = matched
            ref_matched = True

    # 4. Conditional Harmonic Air Extension if codec cutoff < 16 kHz
    work, air_extended = _conditional_harmonic_air_extension(work, src_speech, sr)

    # 5. Split-Band Arabic De-Esser (5.5 - 8.5 kHz)
    work, deesser_max_gr_db = _split_band_arabic_deesser(work, sr)

    # 6. Smooth Optical-Style Vocal Leveler (2.75:1, soft knee)
    work, optical_max_gr_db = _optical_vocal_leveler(work, sr)

    # 7. Closed-loop ITU-R BS.1770-4 Loudness Normalization + 4x True-Peak Limiter
    in_lufs = measure_integrated_lufs(work, sr)
    makeup_db = float(np.clip(target_lufs - in_lufs, -24.0, 24.0)) if in_lufs > -68.0 else 0.0

    driven = work * float(10.0 ** (makeup_db / 20.0))
    driven, pause_p10_dbfs = _ensure_organic_pause_floor(driven, sr, nominal_floor_dbfs=-60.5)

    master, out_tp_dbtp, max_gr_db = apply_true_peak_limiter_4x(
        driven, sr, ceiling_dbtp=true_peak_dbtp
    )
    out_lufs = measure_integrated_lufs(master, sr)

    if in_lufs > -68.0 and abs(target_lufs - out_lufs) > 0.08:
        extra_db = float(np.clip(target_lufs - out_lufs, -3.5, 3.5))
        refined = work * float(10.0 ** ((makeup_db + extra_db) / 20.0))
        refined, pause_p10_dbfs = _ensure_organic_pause_floor(refined, sr, nominal_floor_dbfs=-60.5)
        master, out_tp_dbtp, max_gr_db = apply_true_peak_limiter_4x(
            refined, sr, ceiling_dbtp=true_peak_dbtp
        )
        out_lufs = measure_integrated_lufs(master, sr)

    # 8. Atomic 48 kHz 24-bit WAV export with 1 LSB TPDF dithering
    write_audio(output_path, master, sr, subtype=export_subtype, tpdf_dither=True)
    return {
        "stage": "stage6_mastering",
        "engine": "BroadcastReferenceMastering_48K_24bit",
        "reference_matched": ref_matched,
        "reference_source": ref_source_label,
        "reference_match_strength": round(float(match_alpha), 3),
        "used_silero_vad": used_silero,
        "max_match_eq_db": round(max_eq_db, 2),
        "harmonic_air_extended": air_extended,
        "deesser_max_gr_db": deesser_max_gr_db,
        "optical_max_gr_db": optical_max_gr_db,
        "pause_floor_p10_dbfs": pause_p10_dbfs,
        "input_lufs": round(in_lufs, 2),
        "output_lufs": round(out_lufs, 2),
        "output_true_peak_dbtp": round(out_tp_dbtp, 3),
        "max_limiter_gr_db": round(max_gr_db, 2),
        "export_subtype": export_subtype,
        "tpdf_dither": export_subtype in {"PCM_16", "PCM_24"},
        **cleanup_stats,
    }


def main() -> None:
    parser = argparse.ArgumentParser(description="ENvoice Stage 6 Broadcast Reference Match & Mastering")
    parser.add_argument("--input", required=True, type=Path)
    parser.add_argument("--output", required=True, type=Path)
    parser.add_argument("--reference", type=Path, default=None)
    parser.add_argument("--reference-profile", type=Path, default=None)
    parser.add_argument("--no-reference-match", action="store_true")
    parser.add_argument("--match-alpha", type=float, default=0.75)
    parser.add_argument("--max-match-db", type=float, default=6.5)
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
        reference_profile_path=args.reference_profile,
        match_reference=not args.no_reference_match,
        match_alpha=args.match_alpha,
        max_match_db=args.max_match_db,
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
