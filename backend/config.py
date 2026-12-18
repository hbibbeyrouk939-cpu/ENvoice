"""Central configuration for the ENvoice Colab T4 6-Stage AI Broadcast Backend.

All paths, stage hyperparameters, memory/OLA windowing limits, strict AI rules,
default Broadcast Reference Profile paths, and FastAPI server settings are
unified here so `server.py`, `pipeline.py`, and every isolated stage subprocess
share identical invariants.
"""

from __future__ import annotations

import os
from dataclasses import dataclass, field
from pathlib import Path


BACKEND_DIR = Path(__file__).resolve().parent
PRESETS_DIR = BACKEND_DIR / "presets"


@dataclass(frozen=True)
class PathConfig:
    """Filesystem locations (defaults tuned for Google Colab `/content`)."""

    work_root: Path = field(
        default_factory=lambda: Path(os.environ.get("ENVOICE_WORK_ROOT", "/content/work"))
    )
    models_root: Path = field(
        default_factory=lambda: Path(os.environ.get("ENVOICE_MODELS_ROOT", "/content/models"))
    )
    venv_python: Path = field(
        default_factory=lambda: Path(
            os.environ.get("ENVOICE_VENV_PYTHON", "/content/envoice_venv/bin/python")
        )
    )
    broadcast_reference_profile: Path = field(
        default_factory=lambda: PRESETS_DIR / "broadcast_reference_profile.json"
    )
    broadcast_reference_wav: Path = field(
        default_factory=lambda: PRESETS_DIR / "broadcast_reference_clean.wav"
    )

    def job_dir(self, job_id: str) -> Path:
        return self.work_root / job_id


@dataclass(frozen=True)
class ServerConfig:
    """FastAPI & tunnel-resilient async job queue configuration."""

    host: str = os.environ.get("ENVOICE_HOST", "0.0.0.0")
    port: int = int(os.environ.get("ENVOICE_PORT", "8000"))
    studio_pin: str = os.environ.get("ENVOICE_STUDIO_PIN", "4829")
    poll_hint_seconds: int = 5
    max_upload_mb: int = 500
    max_queued_jobs: int = 16
    strict_ai_default: bool = os.environ.get("ENVOICE_STRICT_AI", "1") != "0"


@dataclass(frozen=True)
class AudioConfig:
    """Canonical internal studio audio representation (48 kHz Float32)."""

    sample_rate: int = 48_000
    peak_headroom_dbfs: float = -3.0
    dc_hpf_hz: float = 20.0


@dataclass(frozen=True)
class Stage1DeclickConfig:
    """Stage 1: 3-Layer Surgical Mouth-Click, Saliva & Plosive Removal."""

    num_bands: int = 20
    low_freq_hz: float = 150.0
    high_freq_hz: float = 16_000.0
    click_threshold_db: float = 9.5
    max_click_ms: float = 12.0
    adeclick_min_hz: float = 2200.0
    plosive_cutoff_hz: float = 120.0
    plosive_max_cut_db: float = 12.0
    use_silero_vad: bool = True


@dataclass(frozen=True)
class Stage2SeConfig:
    """Stage 2: MossFormer2_SE_48K Spectral Cleaning (OLA windowed < 5 GB VRAM)."""

    model_id: str = "MossFormer2_SE_48K"
    chunk_sec: float = 18.0
    overlap_sec: float = 2.0


@dataclass(frozen=True)
class Stage3ApolloConfig:
    """Stage 3: Conditional Apollo Codec Artifact Restoration."""

    chunk_sec: float = 15.0
    overlap_sec: float = 1.5
    hf_rolloff_trigger_hz: float = 13_500.0
    hf_deficit_trigger_db: float = -28.0


@dataclass(frozen=True)
class Stage4ResembleConfig:
    """Stage 4: Resemble Enhance Broadcast Mic Warmth + 15% Consonant Shield."""

    nfe: int = 128
    tau: float = 0.5
    lambd: float = 0.9
    stage2_consonant_mix: float = 0.15
    consonant_hpf_hz: float = 4500.0
    chunk_sec: float = 24.0
    overlap_sec: float = 2.0


@dataclass(frozen=True)
class Stage5SrConfig:
    """Stage 5: MossFormer2_SR_48K 48 kHz Air & Harmonic Super-Resolution."""

    model_id: str = "MossFormer2_SR_48K"
    chunk_sec: float = 16.0
    overlap_sec: float = 2.0


@dataclass(frozen=True)
class Stage6MasteringConfig:
    """Stage 6: 1/3-Octave LTAS Broadcast Reference Match + Studio Mastering."""

    default_match_alpha: float = 0.75
    max_eq_boost_db: float = 6.5
    max_eq_cut_db: float = -6.5
    fir_taps: int = 1025
    hpf_hz: float = 78.0
    pause_floor_nominal_dbfs: float = -60.5
    target_lufs: float = -16.0
    true_peak_dbtp: float = -1.0
    export_subtype: str = "PCM_24"


@dataclass(frozen=True)
class PipelineConfig:
    """Aggregate immutable configuration passed throughout backend."""

    paths: PathConfig = field(default_factory=PathConfig)
    server: ServerConfig = field(default_factory=ServerConfig)
    audio: AudioConfig = field(default_factory=AudioConfig)
    stage1: Stage1DeclickConfig = field(default_factory=Stage1DeclickConfig)
    stage2: Stage2SeConfig = field(default_factory=Stage2SeConfig)
    stage3: Stage3ApolloConfig = field(default_factory=Stage3ApolloConfig)
    stage4: Stage4ResembleConfig = field(default_factory=Stage4ResembleConfig)
    stage5: Stage5SrConfig = field(default_factory=Stage5SrConfig)
    stage6: Stage6MasteringConfig = field(default_factory=Stage6MasteringConfig)


DEFAULT_CONFIG = PipelineConfig()
