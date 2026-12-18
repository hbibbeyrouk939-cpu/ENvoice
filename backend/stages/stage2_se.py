"""Stage 2: MossFormer2_SE_48K Neural Spectral Cleaning (Isolated GPU Subprocess).

Uses ClearerVoice-Studio `MossFormer2_SE_48K` at native 48 kHz with Constant
Overlap-Add (18 s chunks / 2 s crossfade) to keep peak VRAM strictly under
5 GB on Colab T4 GPUs.

STRICT AI MODE (`strict_ai=True` default):
Never silently falls back to basic SciPy/Wiener filtering when `ClearVoice` or
`MossFormer2_SE_48K` fails to import or run — surfaces the exact error so
`status.json` and the HTTP API report real model execution or fail loudly.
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


def _spectral_wiener_fallback(chunk: np.ndarray, sr: int) -> np.ndarray:
    """Explicit opt-in only (`--allow-dsp-fallback`) non-gating Wiener cleaner."""
    out = np.empty_like(chunk, dtype=np.float32)
    nperseg = 1024
    noverlap = 768
    for ch in range(chunk.shape[1]):
        x = chunk[:, ch].astype(np.float64)
        _, _, Z = signal.stft(x, fs=sr, nperseg=nperseg, noverlap=noverlap)
        mag = np.abs(Z)
        pwr = mag * mag
        noise_pwr = np.percentile(pwr, 12, axis=1, keepdims=True)
        snr = np.maximum(pwr - noise_pwr, 0.0) / np.maximum(noise_pwr, 1e-12)
        gain = np.clip(snr / (snr + 1.0), 0.32, 1.0)
        freqs = np.fft.rfftfreq(nperseg, d=1.0 / sr)
        hi_mask = freqs >= 4500.0
        gain[hi_mask, :] = np.maximum(gain[hi_mask, :], 0.45)
        _, y = signal.istft(Z * gain, fs=sr, nperseg=nperseg, noverlap=noverlap)
        out[:, ch] = y[: len(x)].astype(np.float32)
    return out


def run_stage2_se(
    input_path: Path,
    output_path: Path,
    *,
    chunk_sec: float = 18.0,
    overlap_sec: float = 2.0,
    strict_ai: bool = True,
) -> dict[str, Any]:
    audio, sr = read_audio(input_path, target_sr=48_000, mono=False)
    engine_used = "MossFormer2_SE_48K"
    device_used = "cpu"

    try:
        import torch  # type: ignore
        from clearvoice import ClearVoice  # type: ignore

        device_used = "cuda" if torch.cuda.is_available() else "cpu"
        cv = ClearVoice(task="speech_enhancement", model_names=["MossFormer2_SE_48K"])

        def _process_gpu_chunk(chunk: np.ndarray) -> np.ndarray:
            with tempfile.TemporaryDirectory() as td:
                in_w = Path(td) / "chunk_in.wav"
                out_w = Path(td) / "chunk_out.wav"
                out_cols = []
                for ch in range(chunk.shape[1]):
                    write_audio(in_w, chunk[:, ch : ch + 1], sr, subtype="FLOAT")
                    wav_out = cv(input_path=str(in_w), online_write=False)
                    cv.write(wav_out, output_path=str(out_w))
                    cleaned_ch, _ = read_audio(out_w, target_sr=sr, mono=True)
                    out_cols.append(cleaned_ch[:, 0])
                if torch.cuda.is_available():
                    torch.cuda.empty_cache()
                return np.stack(out_cols, axis=1)

        cleaned = process_with_ola(
            audio, sr, _process_gpu_chunk, chunk_sec=chunk_sec, overlap_sec=overlap_sec
        )
        del cv
        gc.collect()
        if torch.cuda.is_available():
            torch.cuda.empty_cache()
    except Exception as exc:
        if strict_ai:
            raise RuntimeError(
                f"STRICT_AI [Stage 2 MossFormer2_SE_48K] failed to load or execute: "
                f"{type(exc).__name__}: {exc}"
            ) from exc
        engine_used = "WienerSpectral_ExplicitFallback"
        cleaned = process_with_ola(
            audio,
            sr,
            lambda c: _spectral_wiener_fallback(c, sr),
            chunk_sec=chunk_sec,
            overlap_sec=overlap_sec,
        )

    write_audio(output_path, cleaned, sr, subtype="FLOAT")
    return {
        "stage": "stage2_se",
        "engine": engine_used,
        "device": device_used,
        "strict_ai": strict_ai,
        "frames": int(cleaned.shape[0]),
        "channels": int(cleaned.shape[1]),
    }


def main() -> None:
    parser = argparse.ArgumentParser(description="ENvoice Stage 2 MossFormer2_SE_48K")
    parser.add_argument("--input", required=True, type=Path)
    parser.add_argument("--output", required=True, type=Path)
    parser.add_argument("--chunk-sec", type=float, default=18.0)
    parser.add_argument("--overlap-sec", type=float, default=2.0)
    parser.add_argument(
        "--allow-dsp-fallback",
        action="store_true",
        help="Disable strict_ai and permit non-neural DSP fallback (for offline tests only).",
    )
    parser.add_argument("--metrics-json", type=Path, default=None)
    args = parser.parse_args()

    metrics = run_stage2_se(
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
