"""Stage 3: Conditional Apollo Codec Artifact Restoration (48 kHz).

Measures spectral roll-off above 13.5 kHz to detect bandwidth-starved MP3/AAC/
WhatsApp clips. When explicitly enabled, runs `JusperLee/Apollo` neural codec
restoration. Under `strict_ai=True` (default), never silently substitutes DSP
exciters if Apollo fails to import or load.
"""

from __future__ import annotations

import argparse
import gc
import json
import math
import sys
from pathlib import Path
from typing import Any

import numpy as np
from scipy import signal

try:
    from backend.audio_io import read_audio, write_audio
    from backend.stages.ola_utils import process_with_ola
except ImportError:
    sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
    from audio_io import read_audio, write_audio
    from stages.ola_utils import process_with_ola


def measure_hf_deficit_db(mono: np.ndarray, sr: int, cutoff_hz: float = 13_500.0) -> float:
    """Compare energy above `cutoff_hz` against core vocal energy (500 Hz–4 kHz)."""
    freqs, psd = signal.welch(mono.astype(np.float64), fs=sr, nperseg=min(4096, len(mono)))
    core_mask = (freqs >= 500.0) & (freqs <= 4000.0)
    hf_mask = (freqs >= cutoff_hz) & (freqs <= min(20_000.0, sr * 0.45))
    core_e = float(np.mean(psd[core_mask])) if np.any(core_mask) else 1e-12
    hf_e = float(np.mean(psd[hf_mask])) if np.any(hf_mask) else 1e-12
    return 10.0 * math.log10(max(hf_e, 1e-14) / max(core_e, 1e-14))


def _gentle_harmonic_exciter(chunk: np.ndarray, sr: int) -> np.ndarray:
    """Explicit opt-in only (`--allow-dsp-fallback`) harmonic bandwidth pre-conditioner."""
    sos_src = signal.butter(2, [3500.0, 8000.0], btype="bandpass", fs=sr, output="sos")
    sos_air = signal.butter(2, 9500.0, btype="highpass", fs=sr, output="sos")
    out = np.empty_like(chunk, dtype=np.float32)
    for ch in range(chunk.shape[1]):
        x = chunk[:, ch].astype(np.float64)
        mid_hi = signal.sosfiltfilt(sos_src, x)
        harm = np.tanh(mid_hi * 2.2) - mid_hi * 0.9
        air = signal.sosfiltfilt(sos_air, harm)
        out[:, ch] = (x + 0.14 * air).astype(np.float32)
    return out


def run_stage3_apollo(
    input_path: Path,
    output_path: Path,
    *,
    force_apply: bool = False,
    chunk_sec: float = 15.0,
    overlap_sec: float = 1.5,
    strict_ai: bool = True,
) -> dict[str, Any]:
    audio, sr = read_audio(input_path, target_sr=48_000, mono=False)
    mono = np.mean(audio, axis=1)
    hf_deficit_db = measure_hf_deficit_db(mono, sr)

    if not force_apply and hf_deficit_db > -28.0:
        write_audio(output_path, audio, sr, subtype="FLOAT")
        return {
            "stage": "stage3_apollo",
            "applied": False,
            "engine": "Apollo_Skipped_CleanSpectrum",
            "reason": "clean_hf_spectrum",
            "hf_deficit_db": round(hf_deficit_db, 2),
        }

    engine = "Apollo (JusperLee/Apollo)"
    device = "cpu"
    try:
        import torch  # type: ignore
        import look2hear.models  # type: ignore

        model = look2hear.models.BaseModel.from_pretrain("JusperLee/Apollo").eval()
        device = "cuda" if torch.cuda.is_available() else "cpu"
        model = model.to(device)

        def _process_apollo(chunk: np.ndarray) -> np.ndarray:
            cols = []
            with torch.inference_mode():
                for ch in range(chunk.shape[1]):
                    g = math.gcd(sr, 44_100)
                    c44 = signal.resample_poly(chunk[:, ch].astype(np.float64), 44_100 // g, sr // g)
                    t_in = torch.from_numpy(c44.astype(np.float32)).unsqueeze(0).unsqueeze(0).to(device)
                    t_out = model(t_in).squeeze().detach().cpu().numpy()
                    c48 = signal.resample_poly(t_out.astype(np.float64), sr // g, 44_100 // g)
                    cols.append(c48[: chunk.shape[0]].astype(np.float32))
            if torch.cuda.is_available():
                torch.cuda.empty_cache()
            return np.stack(cols, axis=1)

        out = process_with_ola(
            audio, sr, _process_apollo, chunk_sec=chunk_sec, overlap_sec=overlap_sec
        )
        del model
        gc.collect()
        if torch.cuda.is_available():
            torch.cuda.empty_cache()
    except Exception as exc:
        if strict_ai:
            raise RuntimeError(
                f"STRICT_AI [Stage 3 Apollo (JusperLee/Apollo)] failed to load or execute: "
                f"{type(exc).__name__}: {exc}"
            ) from exc
        engine = "HarmonicRescue_ExplicitFallback"
        out = process_with_ola(
            audio,
            sr,
            lambda c: _gentle_harmonic_exciter(c, sr),
            chunk_sec=chunk_sec,
            overlap_sec=overlap_sec,
        )

    write_audio(output_path, out, sr, subtype="FLOAT")
    return {
        "stage": "stage3_apollo",
        "applied": True,
        "engine": engine,
        "device": device,
        "strict_ai": strict_ai,
        "hf_deficit_db": round(hf_deficit_db, 2),
    }


def main() -> None:
    parser = argparse.ArgumentParser(description="ENvoice Stage 3 Conditional Apollo Restoration")
    parser.add_argument("--input", required=True, type=Path)
    parser.add_argument("--output", required=True, type=Path)
    parser.add_argument("--force", action="store_true")
    parser.add_argument("--chunk-sec", type=float, default=15.0)
    parser.add_argument("--overlap-sec", type=float, default=1.5)
    parser.add_argument("--allow-dsp-fallback", action="store_true")
    parser.add_argument("--metrics-json", type=Path, default=None)
    args = parser.parse_args()

    metrics = run_stage3_apollo(
        args.input,
        args.output,
        force_apply=args.force,
        chunk_sec=args.chunk_sec,
        overlap_sec=args.overlap_sec,
        strict_ai=not args.allow_dsp_fallback,
    )
    if args.metrics_json:
        args.metrics_json.write_text(json.dumps(metrics, indent=2), encoding="utf-8")
    print(json.dumps(metrics))


if __name__ == "__main__":
    main()
