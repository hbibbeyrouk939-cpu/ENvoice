"""Stage 4: Resemble Enhance Broadcast Mic Warmth + 15% Consonant Shield (48 kHz).

Runs Resemble Enhance (`nfe=128`, `tau=0.5`, `lambd=0.9`) inside an isolated GPU
subprocess with OLA chunking (`24 s / 2 s`) and blends back `consonant_mix`
(default 15%) of Stage-2's high-frequency band (`> 4.5 kHz`) to guarantee razor-
sharp Arabic & English fricatives (س، ش، ص، ف، ث، هـ، s, f, th).

STRICT AI MODE (`strict_ai=True` default):
Never silently falls back to basic saturation filters when Resemble Enhance
fails to import or execute. Includes a lightweight inference-only `deepspeed`
import guard so `resemble-enhance --no-deps` runs cleanly on Python 3.13.
"""

from __future__ import annotations

import argparse
import gc
import importlib.util
import json
import sys
import types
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


def _ensure_deepspeed_inference_shim() -> None:
    """Provide an inference-only module stub if `deepspeed` is not installed."""
    if "deepspeed" in sys.modules or importlib.util.find_spec("deepspeed") is not None:
        return

    stub_mod = types.ModuleType("deepspeed")

    class _StubObj:
        def __init__(self, *args: Any, **kwargs: Any) -> None:
            pass

        def __call__(self, *args: Any, **kwargs: Any) -> Any:
            return self

        def __getattr__(self, _name: str) -> Any:
            return self

    stub_mod.DeepSpeedConfig = _StubObj  # type: ignore[attr-defined]
    stub_mod.DeepSpeedEngine = _StubObj  # type: ignore[attr-defined]
    stub_mod.init_distributed = lambda *a, **kw: None  # type: ignore[attr-defined]
    stub_mod.__getattr__ = lambda _name: _StubObj  # type: ignore[attr-defined]
    sys.modules["deepspeed"] = stub_mod


def apply_consonant_shield(
    enhanced: np.ndarray,
    stage2_ref: np.ndarray,
    sr: int,
    *,
    consonant_mix: float = 0.15,
    hpf_hz: float = 4500.0,
) -> np.ndarray:
    """Blend clean Stage-2 highs (> 4.5 kHz) into Resemble output to protect diction."""
    alpha = float(np.clip(consonant_mix, 0.0, 0.45))
    if alpha <= 0.001:
        return enhanced

    n = min(enhanced.shape[0], stage2_ref.shape[0])
    ch_n = min(enhanced.shape[1], stage2_ref.shape[1])
    sos_hp = signal.butter(2, hpf_hz, btype="highpass", fs=sr, output="sos")

    out = enhanced[:n, :ch_n].astype(np.float64, copy=True)
    for ch in range(ch_n):
        hi_enh = signal.sosfiltfilt(sos_hp, out[:, ch])
        hi_ref = signal.sosfiltfilt(sos_hp, stage2_ref[:n, ch].astype(np.float64))
        rms_enh = float(np.sqrt(np.mean(hi_enh * hi_enh))) + 1e-9
        rms_ref = float(np.sqrt(np.mean(hi_ref * hi_ref))) + 1e-9
        scale = float(np.clip(rms_enh / rms_ref, 0.5, 2.0))
        out[:, ch] = (out[:, ch] - hi_enh) + ((1.0 - alpha) * hi_enh + alpha * hi_ref * scale)

    return out.astype(np.float32)


def _broadcast_warmth_fallback(chunk: np.ndarray, sr: int) -> np.ndarray:
    """Explicit opt-in only (`--allow-dsp-fallback`) studio preamp warmth."""
    sos_lo = signal.butter(2, [75.0, 180.0], btype="bandpass", fs=sr, output="sos")
    out = np.empty_like(chunk, dtype=np.float32)
    for ch in range(chunk.shape[1]):
        x = chunk[:, ch].astype(np.float64)
        lo = signal.sosfiltfilt(sos_lo, x)
        warm = np.tanh(lo * 1.6) * 0.10
        out[:, ch] = (x + warm).astype(np.float32)
    return out


def run_stage4_resemble(
    input_path: Path,
    output_path: Path,
    *,
    stage2_path: Path | None = None,
    nfe: int = 128,
    tau: float = 0.5,
    lambd: float = 0.9,
    consonant_mix: float = 0.15,
    chunk_sec: float = 24.0,
    overlap_sec: float = 2.0,
    strict_ai: bool = True,
) -> dict[str, Any]:
    audio, sr = read_audio(input_path, target_sr=48_000, mono=False)
    engine = "ResembleEnhance"
    device = "cpu"

    try:
        _ensure_deepspeed_inference_shim()
        import torch  # type: ignore
        from resemble_enhance.enhancer.inference import enhance  # type: ignore

        device = "cuda" if torch.cuda.is_available() else "cpu"
        engine = f"ResembleEnhance ({device.upper()}, nfe={int(nfe)})"

        def _process_resemble(chunk: np.ndarray) -> np.ndarray:
            cols = []
            for ch in range(chunk.shape[1]):
                t_in = torch.from_numpy(chunk[:, ch].astype(np.float32))
                wav_out, out_sr = enhance(
                    t_in,
                    sr,
                    device,
                    nfe=int(nfe),
                    solver="midpoint",
                    lambd=float(lambd),
                    tau=float(tau),
                )
                arr = wav_out.detach().cpu().numpy().astype(np.float32)
                if int(out_sr) != sr:
                    from math import gcd

                    g = gcd(int(out_sr), sr)
                    arr = signal.resample_poly(
                        arr.astype(np.float64), sr // g, int(out_sr) // g
                    ).astype(np.float32)
                cols.append(arr[: chunk.shape[0]])
            if torch.cuda.is_available():
                torch.cuda.empty_cache()
            return np.stack(cols, axis=1)

        out = process_with_ola(
            audio, sr, _process_resemble, chunk_sec=chunk_sec, overlap_sec=overlap_sec
        )
        gc.collect()
        if torch.cuda.is_available():
            torch.cuda.empty_cache()
    except Exception as exc:
        if strict_ai:
            raise RuntimeError(
                f"STRICT_AI [Stage 4 ResembleEnhance] failed to load or execute: "
                f"{type(exc).__name__}: {exc}"
            ) from exc
        engine = "PreampWarmth_ExplicitFallback"
        out = process_with_ola(
            audio,
            sr,
            lambda c: _broadcast_warmth_fallback(c, sr),
            chunk_sec=chunk_sec,
            overlap_sec=overlap_sec,
        )

    shield_applied = False
    if stage2_path is not None and stage2_path.is_file() and consonant_mix > 0.001:
        s2_audio, _ = read_audio(stage2_path, target_sr=sr, mono=False)
        out = apply_consonant_shield(out, s2_audio, sr, consonant_mix=consonant_mix)
        shield_applied = True

    write_audio(output_path, out, sr, subtype="FLOAT")
    return {
        "stage": "stage4_resemble",
        "engine": engine,
        "device": device,
        "strict_ai": strict_ai,
        "nfe": int(nfe),
        "tau": float(tau),
        "lambd": float(lambd),
        "consonant_shield_applied": shield_applied,
        "consonant_mix": float(consonant_mix),
    }


def main() -> None:
    parser = argparse.ArgumentParser(description="ENvoice Stage 4 Resemble Enhance + Consonant Shield")
    parser.add_argument("--input", required=True, type=Path)
    parser.add_argument("--output", required=True, type=Path)
    parser.add_argument("--stage2-ref", type=Path, default=None)
    parser.add_argument("--nfe", type=int, default=128)
    parser.add_argument("--tau", type=float, default=0.5)
    parser.add_argument("--lambd", type=float, default=0.9)
    parser.add_argument("--consonant-mix", type=float, default=0.15)
    parser.add_argument("--chunk-sec", type=float, default=24.0)
    parser.add_argument("--overlap-sec", type=float, default=2.0)
    parser.add_argument("--allow-dsp-fallback", action="store_true")
    parser.add_argument("--metrics-json", type=Path, default=None)
    args = parser.parse_args()

    metrics = run_stage4_resemble(
        args.input,
        args.output,
        stage2_path=args.stage2_ref,
        nfe=args.nfe,
        tau=args.tau,
        lambd=args.lambd,
        consonant_mix=args.consonant_mix,
        chunk_sec=args.chunk_sec,
        overlap_sec=args.overlap_sec,
        strict_ai=not args.allow_dsp_fallback,
    )
    if args.metrics_json:
        args.metrics_json.write_text(json.dumps(metrics, indent=2), encoding="utf-8")
    print(json.dumps(metrics))


if __name__ == "__main__":
    main()
