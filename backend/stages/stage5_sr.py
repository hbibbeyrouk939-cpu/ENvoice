"""Stage 5: MossFormer2_SR_48K 48 kHz Air & Harmonic Super-Resolution.

Restores crisp 12–20 kHz studio microphone air lost by phone MEMS capsules or
neural denoising, executed in an isolated GPU subprocess (`16 s / 2 s` OLA).

STRICT AI MODE (`strict_ai=True` default):
Never silently falls back to basic EQ high-shelf filters when `ClearVoice` or
`MossFormer2_SR_48K` fails to import or run.
"""

from __future__ import annotations

import argparse
import gc
import json
import sys
import tempfile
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


def _studio_air_shelf_fallback(chunk: np.ndarray, sr: int) -> np.ndarray:
    """Explicit opt-in only (`--allow-dsp-fallback`) +1.5 dB 10 kHz air shelf."""
    f0 = 10_000.0
    a = 10.0 ** (1.5 / 40.0)
    w0 = 2.0 * np.pi * f0 / sr
    cos_w0 = np.cos(w0)
    sin_w0 = np.sin(w0)
    alpha = sin_w0 / (2.0 * 0.70710678)
    two_sq_a = 2.0 * np.sqrt(a) * alpha

    b0 = a * ((a + 1.0) + (a - 1.0) * cos_w0 + two_sq_a)
    b1 = -2.0 * a * ((a - 1.0) + (a + 1.0) * cos_w0)
    b2 = a * ((a + 1.0) + (a - 1.0) * cos_w0 - two_sq_a)
    a0 = (a + 1.0) - (a - 1.0) * cos_w0 + two_sq_a
    a1 = 2.0 * ((a - 1.0) - (a + 1.0) * cos_w0)
    a2 = (a + 1.0) - (a - 1.0) * cos_w0 - two_sq_a
    b = np.array([b0, b1, b2]) / a0
    a_c = np.array([1.0, a1 / a0, a2 / a0])

    out = np.empty_like(chunk, dtype=np.float32)
    for ch in range(chunk.shape[1]):
        out[:, ch] = signal.lfilter(b, a_c, chunk[:, ch].astype(np.float64)).astype(np.float32)
    return out


def run_stage5_sr(
    input_path: Path,
    output_path: Path,
    *,
    chunk_sec: float = 16.0,
    overlap_sec: float = 2.0,
    strict_ai: bool = True,
) -> dict[str, Any]:
    audio, sr = read_audio(input_path, target_sr=48_000, mono=False)
    engine_used = "MossFormer2_SR_48K"
    device_used = "cpu"

    try:
        import torch  # type: ignore
        from clearvoice import ClearVoice  # type: ignore

        device_used = "cuda" if torch.cuda.is_available() else "cpu"
        cv = ClearVoice(task="speech_super_resolution", model_names=["MossFormer2_SR_48K"])

        def _process_sr_chunk(chunk: np.ndarray) -> np.ndarray:
            with tempfile.TemporaryDirectory() as td:
                in_w = Path(td) / "sr_in.wav"
                out_w = Path(td) / "sr_out.wav"
                cols = []
                for ch in range(chunk.shape[1]):
                    write_audio(in_w, chunk[:, ch : ch + 1], sr, subtype="FLOAT")
                    wav_out = cv(input_path=str(in_w), online_write=False)
                    cv.write(wav_out, output_path=str(out_w))
                    res_ch, _ = read_audio(out_w, target_sr=sr, mono=True)
                    cols.append(res_ch[:, 0])
                if torch.cuda.is_available():
                    torch.cuda.empty_cache()
                return np.stack(cols, axis=1)

        out = process_with_ola(
            audio, sr, _process_sr_chunk, chunk_sec=chunk_sec, overlap_sec=overlap_sec
        )
        del cv
        gc.collect()
        if torch.cuda.is_available():
            torch.cuda.empty_cache()
    except Exception as exc:
        if strict_ai:
            raise RuntimeError(
                f"STRICT_AI [Stage 5 MossFormer2_SR_48K] failed to load or execute: "
                f"{type(exc).__name__}: {exc}"
            ) from exc
        engine_used = "AirShelf_ExplicitFallback"
        out = process_with_ola(
            audio,
            sr,
            lambda c: _studio_air_shelf_fallback(c, sr),
            chunk_sec=chunk_sec,
            overlap_sec=overlap_sec,
        )

    write_audio(output_path, out, sr, subtype="FLOAT")
    return {
        "stage": "stage5_sr",
        "engine": engine_used,
        "device": device_used,
        "strict_ai": strict_ai,
        "frames": int(out.shape[0]),
        "channels": int(out.shape[1]),
    }


def main() -> None:
    parser = argparse.ArgumentParser(description="ENvoice Stage 5 MossFormer2_SR_48K")
    parser.add_argument("--input", required=True, type=Path)
    parser.add_argument("--output", required=True, type=Path)
    parser.add_argument("--chunk-sec", type=float, default=16.0)
    parser.add_argument("--overlap-sec", type=float, default=2.0)
    parser.add_argument("--allow-dsp-fallback", action="store_true")
    parser.add_argument("--metrics-json", type=Path, default=None)
    args = parser.parse_args()

    metrics = run_stage5_sr(
        args.input,
        args.output,
        chunk_sec=args.chunk_sec,
        overlap_sec=args.overlap_sec,
        strict_ai=not args.allow_dsp_fallback,
    )
    if args.metrics_json:
        args.metrics_json.write_text(json.dumps(metrics, indent=2), encoding="utf-8")
    print(json.dumps(metrics))


if __name__ == "__main__":
    main()
