"""Studio-grade 48 kHz Float32 Audio I/O & Pre-Conditioning for ENvoice Backend.

Supports:
  - Native WAV reading/writing (`PCM_16`, `PCM_24`, `PCM_32`, `FLOAT` 32-bit)
    via `soundfile` when installed, with a pure-Python RIFF/WAVE fallback so
    core audio utilities work cleanly even in minimal environments.
  - Automatic decoding of compressed audio & MP4/MOV video containers via
    `ffmpeg` into 48 kHz 32-bit float WAV.
  - Polyphase resampling (`scipy.signal.resample_poly`) to exact 48,000 Hz.
  - Atomic file writing (`.tmp` + `os.replace`) so checkpoints never corrupt.
"""

from __future__ import annotations

import math
import os
import shutil
import struct
import subprocess
import tempfile
from dataclasses import dataclass
from pathlib import Path
from typing import Literal

import numpy as np
from scipy import signal

try:
    import soundfile as sf  # type: ignore
except ImportError:
    sf = None


TARGET_SR = 48_000
ExportSubtype = Literal["PCM_16", "PCM_24", "FLOAT"]


@dataclass(frozen=True)
class AudioMetadata:
    sample_rate: int
    channels: int
    frames: int
    duration_sec: float
    subtype: str


def _ensure_2d(audio: np.ndarray) -> np.ndarray:
    """Normalize audio array to shape `(frames, channels)` float64/float32."""
    arr = np.asarray(audio, dtype=np.float32)
    if arr.ndim == 1:
        return arr[:, np.newaxis]
    if arr.ndim == 2:
        return arr
    raise ValueError(f"Expected 1D or 2D audio array, got shape {arr.shape}")


def _read_wav_pure_python(path: Path) -> tuple[np.ndarray, int, str]:
    """Pure-Python RIFF/WAVE reader supporting PCM_16, PCM_24, PCM_32 & IEEE Float32."""
    data = path.read_bytes()
    if len(data) < 44 or data[:4] != b"RIFF" or data[8:12] != b"WAVE":
        raise ValueError(f"Not a valid RIFF/WAVE file: {path}")

    pos = 12
    fmt_tag = None
    channels = None
    sr = None
    bits = None
    block_align = None
    raw_pcm = None

    while pos + 8 <= len(data):
        cid = data[pos : pos + 4]
        csize = struct.unpack_from("<I", data, pos + 4)[0]
        cstart = pos + 8
        cend = min(len(data), cstart + csize)
        if cid == b"fmt " and cend - cstart >= 16:
            fmt_tag, channels, sr, _br, block_align, bits = struct.unpack_from(
                "<HHIIHH", data, cstart
            )
            if fmt_tag == 0xFFFE and cend - cstart >= 40:
                fmt_tag = struct.unpack_from("<H", data, cstart + 24)[0]
        elif cid == b"data":
            raw_pcm = data[cstart:cend]
        pos = cstart + csize + (csize & 1)

    if fmt_tag is None or raw_pcm is None or channels is None or sr is None or bits is None or block_align is None:
        raise ValueError(f"Incomplete WAV chunks in {path}")

    n_frames = len(raw_pcm) // block_align
    trimmed = raw_pcm[: n_frames * block_align]

    if fmt_tag == 3 and bits == 32:
        arr = np.frombuffer(trimmed, dtype="<f4").astype(np.float32)
        subtype = "FLOAT"
    elif fmt_tag == 1 and bits == 16:
        arr = np.frombuffer(trimmed, dtype="<i2").astype(np.float32) / 32768.0
        subtype = "PCM_16"
    elif fmt_tag == 1 and bits == 24:
        b = np.frombuffer(trimmed, dtype=np.uint8).reshape(-1, 3)
        vals = (
            b[:, 0].astype(np.int32)
            | (b[:, 1].astype(np.int32) << 8)
            | (b[:, 2].astype(np.int32) << 16)
        )
        vals = np.where((vals & 0x800000) != 0, vals | ~0xFFFFFF, vals)
        arr = (vals.astype(np.float64) / 8388608.0).astype(np.float32)
        subtype = "PCM_24"
    elif fmt_tag == 1 and bits == 32:
        arr = (np.frombuffer(trimmed, dtype="<i4").astype(np.float64) / 2147483648.0).astype(np.float32)
        subtype = "PCM_32"
    else:
        raise ValueError(f"Unsupported WAV format tag={fmt_tag}, bits={bits}")

    arr = np.nan_to_num(arr, nan=0.0, posinf=0.0, neginf=0.0)
    return arr.reshape(n_frames, channels), int(sr), subtype


def _write_wav_pure_python(
    path: Path,
    audio: np.ndarray,
    sample_rate: int,
    subtype: ExportSubtype = "FLOAT",
) -> None:
    """Pure-Python atomic RIFF/WAVE writer (PCM_16, PCM_24, FLOAT)."""
    arr = _ensure_2d(audio)
    arr = np.nan_to_num(arr, nan=0.0, posinf=0.0, neginf=0.0)
    n_frames, channels = arr.shape

    if subtype == "FLOAT":
        raw = np.ascontiguousarray(arr, dtype="<f4").tobytes()
        fmt_tag, bits, bps = 3, 32, 4
    elif subtype == "PCM_16":
        rng = np.random.default_rng(seed=48016)
        tpdf = (rng.uniform(-0.5, 0.5, size=arr.shape) + rng.uniform(-0.5, 0.5, size=arr.shape)) / 32768.0
        q = np.clip(np.round(np.clip(arr.astype(np.float64) + tpdf, -1.0, 32767.0 / 32768.0) * 32768.0), -32768, 32767).astype("<i2")
        raw = np.ascontiguousarray(q).tobytes()
        fmt_tag, bits, bps = 1, 16, 2
    elif subtype == "PCM_24":
        rng = np.random.default_rng(seed=48024)
        tpdf = (rng.uniform(-0.5, 0.5, size=arr.shape) + rng.uniform(-0.5, 0.5, size=arr.shape)) / 8388608.0
        q = np.clip(np.round(np.clip(arr.astype(np.float64) + tpdf, -1.0, 8388607.0 / 8388608.0) * 8388608.0), -8388608, 8388607).astype(np.int32)
        flat = q.reshape(-1)
        out_b = np.empty((flat.size, 3), dtype=np.uint8)
        out_b[:, 0] = flat & 0xFF
        out_b[:, 1] = (flat >> 8) & 0xFF
        out_b[:, 2] = (flat >> 16) & 0xFF
        raw = out_b.tobytes()
        fmt_tag, bits, bps = 1, 24, 3
    else:
        raise ValueError(f"Unsupported export subtype: {subtype}")

    block_align = channels * bps
    byte_rate = sample_rate * block_align
    data_bytes = len(raw)
    pad = b"\x00" if (data_bytes & 1) else b""

    if fmt_tag == 3:
        fmt_chunk = struct.pack(
            "<4sIHHIIHHH",
            b"fmt ",
            18,
            fmt_tag,
            channels,
            sample_rate,
            byte_rate,
            block_align,
            bits,
            0,
        )
        fact_chunk = struct.pack("<4sII", b"fact", 4, n_frames)
        data_chunk = struct.pack("<4sI", b"data", data_bytes) + raw + pad
        body = b"WAVE" + fmt_chunk + fact_chunk + data_chunk
    else:
        fmt_chunk = struct.pack(
            "<4sIHHIIHH",
            b"fmt ",
            16,
            fmt_tag,
            channels,
            sample_rate,
            byte_rate,
            block_align,
            bits,
        )
        data_chunk = struct.pack("<4sI", b"data", data_bytes) + raw + pad
        body = b"WAVE" + fmt_chunk + data_chunk

    header = struct.pack("<4sI", b"RIFF", len(body))
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp_path = path.with_name(f"{path.name}.tmp")
    try:
        with open(tmp_path, "wb") as fh:
            fh.write(header)
            fh.write(body)
            fh.flush()
            os.fsync(fh.fileno())
        os.replace(tmp_path, path)
    except Exception:
        tmp_path.unlink(missing_ok=True)
        raise


def _decode_via_ffmpeg(input_path: Path, target_sr: int) -> tuple[np.ndarray, int]:
    """Decode any audio/video container (MP4, MOV, MP3, M4A, OGG) using ffmpeg."""
    ffmpeg_bin = shutil.which("ffmpeg")
    if not ffmpeg_bin:
        raise RuntimeError(
            f"ffmpeg is required to decode '{input_path.suffix}' containers."
        )

    with tempfile.NamedTemporaryFile(suffix=".wav", delete=False) as tmp:
        tmp_wav = Path(tmp.name)

    try:
        cmd = [
            ffmpeg_bin,
            "-y",
            "-v",
            "error",
            "-i",
            str(input_path),
            "-vn",
            "-acodec",
            "pcm_f32le",
            "-ar",
            str(target_sr),
            str(tmp_wav),
        ]
        res = subprocess.run(cmd, capture_output=True, text=True, check=False)
        if res.returncode != 0:
            raise RuntimeError(f"ffmpeg decode failed: {res.stderr.strip()}")
        audio, sr, _ = _read_wav_pure_python(tmp_wav)
        return audio, sr
    finally:
        tmp_wav.unlink(missing_ok=True)


def resample_audio(audio: np.ndarray, src_sr: int, dst_sr: int) -> np.ndarray:
    """High-precision polyphase resampling preserving shape `(frames, channels)`."""
    arr = _ensure_2d(audio)
    if src_sr == dst_sr or arr.shape[0] == 0:
        return arr.astype(np.float32, copy=False)

    g = math.gcd(int(src_sr), int(dst_sr))
    up = int(dst_sr) // g
    down = int(src_sr) // g
    resampled_cols = [
        signal.resample_poly(arr[:, ch].astype(np.float64), up, down).astype(np.float32)
        for ch in range(arr.shape[1])
    ]
    return np.stack(resampled_cols, axis=1)


def read_audio(
    path: str | Path,
    *,
    target_sr: int | None = TARGET_SR,
    mono: bool = False,
) -> tuple[np.ndarray, int]:
    """Read any WAV/audio/video file as float32 `(frames, channels)`."""
    src_path = Path(path)
    if not src_path.is_file():
        raise FileNotFoundError(f"Audio file not found: {src_path}")

    ext = src_path.suffix.lower()
    if ext == ".wav":
        if sf is not None:
            raw, sr = sf.read(str(src_path), dtype="float32", always_2d=True)
            audio = np.nan_to_num(raw, nan=0.0, posinf=0.0, neginf=0.0)
        else:
            audio, sr, _ = _read_wav_pure_python(src_path)
    elif sf is not None and ext in {".flac", ".ogg", ".aiff"}:
        raw, sr = sf.read(str(src_path), dtype="float32", always_2d=True)
        audio = np.nan_to_num(raw, nan=0.0, posinf=0.0, neginf=0.0)
    else:
        decode_sr = target_sr if target_sr is not None else TARGET_SR
        audio, sr = _decode_via_ffmpeg(src_path, decode_sr)

    audio = _ensure_2d(audio)
    if mono and audio.shape[1] > 1:
        audio = np.mean(audio, axis=1, keepdims=True, dtype=np.float32)

    if target_sr is not None and sr != target_sr:
        audio = resample_audio(audio, sr, target_sr)
        sr = target_sr

    return audio.astype(np.float32, copy=False), int(sr)


def write_audio(
    path: str | Path,
    audio: np.ndarray,
    sample_rate: int = TARGET_SR,
    subtype: ExportSubtype = "FLOAT",
    *,
    tpdf_dither: bool = True,
) -> Path:
    """Atomically write `(frames, channels)` or 1D float32 audio to WAV (with TPDF dither for PCM)."""
    dest = Path(path)
    arr = _ensure_2d(audio)
    arr = np.nan_to_num(arr, nan=0.0, posinf=0.0, neginf=0.0)

    if tpdf_dither and subtype in {"PCM_16", "PCM_24"}:
        lsb = (1.0 / 8388608.0) if subtype == "PCM_24" else (1.0 / 32768.0)
        max_pos = 1.0 - lsb
        rng = np.random.default_rng(seed=2026048)
        dither = (rng.uniform(-0.5, 0.5, size=arr.shape) + rng.uniform(-0.5, 0.5, size=arr.shape)) * lsb
        quant = np.round(np.clip(arr.astype(np.float64) + dither, -1.0, max_pos) / lsb) * lsb
        arr = np.clip(quant, -1.0, max_pos).astype(np.float32)

    if sf is not None:
        dest.parent.mkdir(parents=True, exist_ok=True)
        tmp_path = dest.with_name(f"{dest.name}.tmp")
        try:
            sf.write(str(tmp_path), arr, int(sample_rate), subtype=subtype, format="WAV")
            os.replace(tmp_path, dest)
        except Exception:
            tmp_path.unlink(missing_ok=True)
            raise
    else:
        _write_wav_pure_python(dest, arr, int(sample_rate), subtype=subtype)

    return dest


def precondition_audio(
    audio: np.ndarray,
    sample_rate: int = TARGET_SR,
    *,
    preserve_stereo: bool = False,
    dc_hpf_hz: float = 20.0,
    peak_ceiling_dbfs: float = -3.0,
) -> tuple[np.ndarray, dict[str, float]]:
    """Stage 0 pre-conditioning: mono/stereo lock, 20 Hz DC HPF, and -3 dBFS headroom."""
    arr = _ensure_2d(audio).astype(np.float64)
    if not preserve_stereo and arr.shape[1] > 1:
        arr = np.mean(arr, axis=1, keepdims=True)
    elif preserve_stereo and arr.shape[1] > 2:
        arr = arr[:, :2]

    # Remove DC offset & infrasonic rumble (< 20 Hz) via zero-phase 2nd-order Butterworth HPF
    if arr.shape[0] > 32 and dc_hpf_hz > 0.0:
        sos = signal.butter(2, dc_hpf_hz, btype="highpass", fs=sample_rate, output="sos")
        arr = signal.sosfiltfilt(sos, arr, axis=0)

    # Guard peak headroom at -3.0 dBFS so downstream neural stages never clip internally
    in_peak = float(np.max(np.abs(arr))) if arr.size else 0.0
    ceiling_lin = 10.0 ** (peak_ceiling_dbfs / 20.0)
    gain = 1.0
    if in_peak > ceiling_lin and in_peak > 1e-12:
        gain = ceiling_lin / in_peak
        arr = arr * gain

    out = arr.astype(np.float32)
    out_peak = float(np.max(np.abs(out))) if out.size else 0.0
    stats = {
        "input_peak_dbfs": 20.0 * math.log10(max(in_peak, 1e-12)),
        "output_peak_dbfs": 20.0 * math.log10(max(out_peak, 1e-12)),
        "headroom_gain_db": 20.0 * math.log10(max(gain, 1e-12)),
        "duration_sec": float(out.shape[0]) / float(sample_rate),
    }
    return out, stats
