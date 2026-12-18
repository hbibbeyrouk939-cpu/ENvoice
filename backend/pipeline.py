"""Subprocess-Isolated 6-Stage GPU Job Manager & Checkpoint Pipeline for ENvoice.

Every heavy GPU stage (`stage1_declick` .. `stage6_mastering`) executes inside a
dedicated child Python process (`subprocess.Popen` in its own process group) so
PyTorch CUDA memory is 100% reclaimed by the OS between stages (guaranteeing
peak VRAM < 5 GB on Colab T4 even for multi-hour recordings).

STRICT AI ENFORCEMENT (`strict_ai=True` default):
Never silently falls back to basic SciPy/Wiener filters when neural models fail
to load — reports exact active AI engine names (`MossFormer2_SE_48K`,
`ResembleEnhance`, `MossFormer2_SR_48K`, etc.) or fails loudly with the exact
exception persisted in `status.json`.
"""

from __future__ import annotations

import json
import os
import queue
import re
import shutil
import signal
import subprocess
import sys
import threading
import uuid
from dataclasses import asdict, dataclass, field
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, Literal

try:
    from backend.audio_io import precondition_audio, read_audio, write_audio
    from backend.config import DEFAULT_CONFIG, PipelineConfig
except ImportError:
    sys.path.insert(0, str(Path(__file__).resolve().parent))
    from audio_io import precondition_audio, read_audio, write_audio
    from config import DEFAULT_CONFIG, PipelineConfig


JobState = Literal["queued", "running", "completed", "failed", "cancelled"]
_SAFE_JOB_ID_RE = re.compile(r"^[A-Za-z0-9_-]{4,80}$")

STAGE_PROGRESS_MAP: dict[str, tuple[int, str, str]] = {
    "queued": (0, "Queued for GPU processing", "Queue"),
    "stage0_prep": (5, "Stage 0: 48 kHz / 32-bit float pre-conditioning", "PreConditioner_48K"),
    "stage1_declick": (15, "Stage 1: Paul-L + Silero VAD de-click & plosive guard", "PaulL_SileroVAD_DeClick"),
    "stage2_se": (30, "Stage 2: MossFormer2_SE_48K neural spectral cleaning", "MossFormer2_SE_48K"),
    "stage3_apollo": (35, "Stage 3: Apollo (JusperLee/Apollo) codec rescue", "Apollo"),
    "stage4_resemble": (75, "Stage 4: ResembleEnhance broadcast condenser warmth", "ResembleEnhance"),
    "stage5_sr": (90, "Stage 5: MossFormer2_SR_48K 48 kHz super-resolution", "MossFormer2_SR_48K"),
    "stage6_mastering": (
        98,
        "Stage 6: Broadcast Reference 1/3-oct LTAS match & True-Peak master",
        "BroadcastReferenceMastering_48K_24bit",
    ),
    "done": (100, "Completed — 48 kHz 24-bit Broadcast Master Ready", "Completed"),
}


def _utc_now_iso() -> str:
    return datetime.now(timezone.utc).isoformat()


def _validate_job_id(job_id: str) -> str:
    if not _SAFE_JOB_ID_RE.match(job_id):
        raise ValueError(f"Invalid job_id format: '{job_id}'")
    return job_id


@dataclass
class JobOptions:
    """Validated per-job restoration parameters (`strict_ai=True` enforced by default)."""

    preserve_stereo: bool = False
    skip_declick: bool = False
    skip_sr: bool = False
    enable_apollo: bool = False
    nfe: int = 128
    tau: float = 0.5
    lambd: float = 0.9
    consonant_mix: float = 0.15
    match_reference: bool = True
    match_alpha: float = 0.75
    reference_match_strength: float | None = None
    target_lufs: float = -16.0
    true_peak: float = -1.0
    export_subtype: str = "PCM_24"
    use_silero_vad: bool = True
    require_ffmpeg: bool = False
    strict_ai: bool = True

    def __post_init__(self) -> None:
        if self.reference_match_strength is not None:
            self.match_alpha = float(self.reference_match_strength)
        else:
            self.reference_match_strength = float(self.match_alpha)

        if not (16 <= int(self.nfe) <= 256):
            raise ValueError("nfe must be between 16 and 256.")
        if not (0.0 <= float(self.tau) <= 1.0):
            raise ValueError("tau must be between 0.0 and 1.0.")
        if not (0.0 <= float(self.lambd) <= 1.0):
            raise ValueError("lambd must be between 0.0 and 1.0.")
        if not (0.0 <= float(self.consonant_mix) <= 0.45):
            raise ValueError("consonant_mix must be between 0.0 and 0.45.")
        if not (0.0 <= float(self.match_alpha) <= 1.0):
            raise ValueError("reference_match_strength / match_alpha must be between 0.0 and 1.0.")
        if not (-24.0 <= float(self.target_lufs) <= -9.0):
            raise ValueError("target_lufs must be between -24.0 and -9.0.")
        if not (-3.0 <= float(self.true_peak) <= -0.1):
            raise ValueError("true_peak must be between -3.0 and -0.1 dBTP.")
        if self.export_subtype not in {"PCM_16", "PCM_24", "FLOAT"}:
            raise ValueError("export_subtype must be PCM_16, PCM_24, or FLOAT.")


@dataclass
class JobStatus:
    """Persistent job status schema saved to `/content/work/{job_id}/status.json`."""

    job_id: str
    status: JobState
    current_stage: str
    current_stage_label: str
    progress_percent: int
    created_at: str
    updated_at: str
    active_engine: str = "Queue"
    started_at: str | None = None
    finished_at: str | None = None
    input_filename: str = ""
    reference_filename: str | None = None
    output_path: str | None = None
    options: dict[str, Any] = field(default_factory=dict)
    stages: dict[str, dict[str, Any]] = field(default_factory=dict)
    error: str | None = None

    def to_dict(self) -> dict[str, Any]:
        return asdict(self)

    @classmethod
    def from_dict(cls, data: dict[str, Any]) -> "JobStatus":
        return cls(
            job_id=str(data["job_id"]),
            status=data["status"],
            current_stage=str(data.get("current_stage", "queued")),
            current_stage_label=str(data.get("current_stage_label", "")),
            progress_percent=int(data.get("progress_percent", 0)),
            created_at=str(data.get("created_at", _utc_now_iso())),
            updated_at=str(data.get("updated_at", _utc_now_iso())),
            active_engine=str(data.get("active_engine", "")),
            started_at=data.get("started_at"),
            finished_at=data.get("finished_at"),
            input_filename=str(data.get("input_filename", "")),
            reference_filename=data.get("reference_filename"),
            output_path=data.get("output_path"),
            options=dict(data.get("options") or {}),
            stages=dict(data.get("stages") or {}),
            error=data.get("error"),
        )


def resolve_worker_python(cfg: PipelineConfig = DEFAULT_CONFIG) -> Path:
    """Return isolated venv Python on Colab, falling back to current interpreter locally."""
    if cfg.paths.venv_python.is_file():
        return cfg.paths.venv_python
    return Path(sys.executable)


def _terminate_process_group(proc: subprocess.Popen[str]) -> None:
    """Gracefully terminate a subprocess and its entire child process group."""
    if proc.poll() is not None:
        return
    try:
        if os.name == "posix":
            os.killpg(os.getpgid(proc.pid), signal.SIGTERM)
        else:
            proc.terminate()
        proc.wait(timeout=5.0)
    except Exception:
        try:
            if os.name == "posix":
                os.killpg(os.getpgid(proc.pid), signal.SIGKILL)
            else:
                proc.kill()
            proc.wait(timeout=3.0)
        except Exception:
            pass


class _JobCancelledError(RuntimeError):
    pass


class JobManager:
    """Single-GPU sequential worker executing isolated 6-stage restoration jobs."""

    def __init__(self, cfg: PipelineConfig = DEFAULT_CONFIG) -> None:
        self.cfg = cfg
        self._lock = threading.Lock()
        self._jobs: dict[str, JobStatus] = {}
        self._cancel_flags: dict[str, threading.Event] = {}
        self._queue: queue.Queue[tuple[str, Path, Path | None, JobOptions] | None] = queue.Queue()
        self._worker_thread: threading.Thread | None = None
        self._stop_event = threading.Event()
        self._active_job_id: str | None = None
        self._active_proc: subprocess.Popen[str] | None = None

    def start(self) -> None:
        self.cfg.paths.work_root.mkdir(parents=True, exist_ok=True)
        self._load_persisted_jobs()
        if self._worker_thread is None or not self._worker_thread.is_alive():
            self._stop_event.clear()
            self._worker_thread = threading.Thread(
                target=self._worker_loop, name="envoice-gpu-worker", daemon=True
            )
            self._worker_thread.start()

    def stop(self) -> None:
        self._stop_event.set()
        with self._lock:
            if self._active_proc is not None:
                _terminate_process_group(self._active_proc)
        self._queue.put(None)
        if self._worker_thread is not None and self._worker_thread.is_alive():
            self._worker_thread.join(timeout=5.0)

    def _load_persisted_jobs(self) -> None:
        if not self.cfg.paths.work_root.is_dir():
            return
        for status_file in sorted(self.cfg.paths.work_root.glob("*/status.json")):
            try:
                data = json.loads(status_file.read_text(encoding="utf-8"))
                st = JobStatus.from_dict(data)
                if st.status in {"queued", "running"}:
                    st.status = "failed"
                    st.error = "Interrupted by server restart."
                    st.updated_at = _utc_now_iso()
                    self._write_status_file(st)
                self._jobs[st.job_id] = st
            except Exception:
                continue

    def _status_file(self, job_id: str) -> Path:
        return self.cfg.paths.job_dir(job_id) / "status.json"

    def _write_status_file(self, status: JobStatus) -> None:
        path = self._status_file(status.job_id)
        path.parent.mkdir(parents=True, exist_ok=True)
        tmp = path.with_suffix(".json.tmp")
        tmp.write_text(json.dumps(status.to_dict(), indent=2), encoding="utf-8")
        os.replace(tmp, path)

    def queue_stats(self) -> dict[str, Any]:
        with self._lock:
            queued_count = sum(1 for j in self._jobs.values() if j.status == "queued")
            return {
                "worker_alive": bool(self._worker_thread and self._worker_thread.is_alive()),
                "active_job_id": self._active_job_id,
                "queued_jobs": queued_count,
            }

    def submit_job(
        self,
        *,
        input_path: Path,
        options: JobOptions,
        reference_path: Path | None = None,
        job_id: str | None = None,
    ) -> JobStatus:
        resolved_id = _validate_job_id(
            job_id
            or f"job_{datetime.now(timezone.utc).strftime('%Y%m%d_%H%M%S')}_{uuid.uuid4().hex[:8]}"
        )
        now = _utc_now_iso()
        ref_label = (
            reference_path.name
            if reference_path is not None
            else ("broadcast_reference_profile.json" if options.match_reference else None)
        )
        status = JobStatus(
            job_id=resolved_id,
            status="queued",
            current_stage="queued",
            current_stage_label=STAGE_PROGRESS_MAP["queued"][1],
            active_engine=STAGE_PROGRESS_MAP["queued"][2],
            progress_percent=0,
            created_at=now,
            updated_at=now,
            input_filename=input_path.name,
            reference_filename=ref_label,
            options=asdict(options),
        )
        with self._lock:
            self._jobs[resolved_id] = status
            self._cancel_flags[resolved_id] = threading.Event()
            self._write_status_file(status)

        self._queue.put((resolved_id, input_path, reference_path, options))
        return status

    def get_status(self, job_id: str) -> JobStatus | None:
        _validate_job_id(job_id)
        with self._lock:
            if job_id in self._jobs:
                return self._jobs[job_id]
        sf = self._status_file(job_id)
        if sf.is_file():
            return JobStatus.from_dict(json.loads(sf.read_text(encoding="utf-8")))
        return None

    def list_jobs(self, limit: int = 20) -> list[JobStatus]:
        with self._lock:
            all_jobs = sorted(
                self._jobs.values(),
                key=lambda j: j.created_at,
                reverse=True,
            )
            return all_jobs[:limit]

    def cancel_job(self, job_id: str, *, purge_files: bool = False) -> JobStatus | None:
        _validate_job_id(job_id)
        with self._lock:
            st = self._jobs.get(job_id)
            if st is None:
                return None
            flag = self._cancel_flags.setdefault(job_id, threading.Event())
            flag.set()

            if self._active_job_id == job_id and self._active_proc is not None:
                _terminate_process_group(self._active_proc)

            if st.status in {"queued", "running"}:
                st.status = "cancelled"
                st.finished_at = _utc_now_iso()
                st.updated_at = st.finished_at
                st.error = "Cancelled by user."
                self._write_status_file(st)

            if purge_files:
                shutil.rmtree(self.cfg.paths.job_dir(job_id), ignore_errors=True)
                self._jobs.pop(job_id, None)
            return st

    def _worker_loop(self) -> None:
        while not self._stop_event.is_set():
            item = self._queue.get()
            if item is None:
                break
            job_id, input_path, ref_path, options = item
            try:
                self._run_job(job_id, input_path, ref_path, options)
            finally:
                with self._lock:
                    self._active_job_id = None
                    self._active_proc = None
                self._queue.task_done()

    def _run_job(
        self,
        job_id: str,
        input_path: Path,
        reference_path: Path | None,
        options: JobOptions,
    ) -> None:
        with self._lock:
            status = self._jobs.get(job_id)
            cancel_ev = self._cancel_flags.setdefault(job_id, threading.Event())
            if status is None or cancel_ev.is_set() or status.status == "cancelled":
                return
            self._active_job_id = job_id
            now = _utc_now_iso()
            status.status = "running"
            status.started_at = now
            status.updated_at = now
            status.current_stage = "stage0_prep"
            status.current_stage_label = STAGE_PROGRESS_MAP["stage0_prep"][1]
            status.active_engine = STAGE_PROGRESS_MAP["stage0_prep"][2]
            status.progress_percent = 0
            self._write_status_file(status)

        job_dir = self.cfg.paths.job_dir(job_id)
        stages_dir = Path(__file__).resolve().parent / "stages"
        worker_py = str(resolve_worker_python(self.cfg))

        ckpt0 = job_dir / "ckpt0_prep.wav"
        ckpt1 = job_dir / "ckpt1_declick.wav"
        ckpt2 = job_dir / "ckpt2_se.wav"
        ckpt3 = job_dir / "ckpt3_apollo.wav"
        ckpt4 = job_dir / "ckpt4_resemble.wav"
        ckpt5 = job_dir / "ckpt5_sr.wav"
        final_wav = job_dir / "master_48k.wav"

        def _save_status() -> None:
            with self._lock:
                status.updated_at = _utc_now_iso()
                self._write_status_file(status)

        def _check_cancel() -> None:
            if self._stop_event.is_set() or cancel_ev.is_set():
                raise _JobCancelledError("Cancelled by user.")

        def _exec_stage(
            stage_key: str,
            script_path: Path,
            extra_args: list[str],
            expected_out: Path,
        ) -> dict[str, Any]:
            _check_cancel()
            pct, label, default_engine = STAGE_PROGRESS_MAP[stage_key]
            status.current_stage = stage_key
            status.current_stage_label = label
            status.active_engine = default_engine
            _save_status()

            metrics_file = job_dir / f"{stage_key}_metrics.json"
            cmd = [
                worker_py,
                str(script_path),
                *extra_args,
                "--metrics-json",
                str(metrics_file),
            ]
            env = os.environ.copy()
            repo_root = str(Path(__file__).resolve().parents[1])
            sep = ";" if os.name == "nt" else ":"
            env["PYTHONPATH"] = f"{repo_root}{sep}{env.get('PYTHONPATH', '')}".rstrip(sep)

            proc = subprocess.Popen(
                cmd,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                text=True,
                env=env,
                start_new_session=(os.name == "posix"),
            )
            with self._lock:
                self._active_proc = proc

            stdout, stderr = proc.communicate()
            with self._lock:
                self._active_proc = None

            _check_cancel()
            if proc.returncode != 0:
                err_tail = (stderr or stdout or "unknown error").strip()[-1200:]
                raise RuntimeError(f"{stage_key} [{default_engine}] failed (rc={proc.returncode}): {err_tail}")
            if not expected_out.is_file():
                raise RuntimeError(f"{stage_key} [{default_engine}] completed without creating {expected_out.name}")

            stage_metrics: dict[str, Any] = {}
            if metrics_file.is_file():
                try:
                    stage_metrics = json.loads(metrics_file.read_text(encoding="utf-8"))
                except Exception:
                    stage_metrics = {}

            reported_engine = str(stage_metrics.get("engine") or default_engine)
            if options.strict_ai and "Fallback" in reported_engine:
                raise RuntimeError(
                    f"STRICT_AI violation in {stage_key}: unexpected fallback engine '{reported_engine}'."
                )

            status.active_engine = reported_engine
            status.stages[stage_key] = stage_metrics
            status.progress_percent = pct
            _save_status()
            return stage_metrics

        try:
            # Stage 0: 48 kHz Float32 decode + DC HPF + -3 dBFS headroom
            _check_cancel()
            raw_audio, sr = read_audio(
                input_path, target_sr=self.cfg.audio.sample_rate, mono=not options.preserve_stereo
            )
            prepped, prep_stats = precondition_audio(
                raw_audio,
                sr,
                preserve_stereo=options.preserve_stereo,
                dc_hpf_hz=self.cfg.audio.dc_hpf_hz,
                peak_ceiling_dbfs=self.cfg.audio.peak_headroom_dbfs,
            )
            write_audio(ckpt0, prepped, sr, subtype="FLOAT")
            status.stages["stage0_prep"] = {"engine": "PreConditioner_48K", **prep_stats}
            status.progress_percent = STAGE_PROGRESS_MAP["stage0_prep"][0]
            _save_status()

            # Stage 1: Surgical 3-layer mouth-click & plosive removal
            if options.skip_declick:
                shutil.copy2(ckpt0, ckpt1)
                status.stages["stage1_declick"] = {"skipped": True, "reason": "skip_declick_flag"}
                status.progress_percent = STAGE_PROGRESS_MAP["stage1_declick"][0]
                _save_status()
            else:
                s1_args = ["--input", str(ckpt0), "--output", str(ckpt1)]
                if not options.use_silero_vad:
                    s1_args.append("--no-silero-vad")
                if options.require_ffmpeg:
                    s1_args.append("--require-ffmpeg")
                _exec_stage("stage1_declick", stages_dir / "stage1_declick.py", s1_args, ckpt1)

            # Stage 2: MossFormer2_SE_48K spectral cleaning
            s2_args = [
                "--input",
                str(ckpt1),
                "--output",
                str(ckpt2),
                "--chunk-sec",
                str(self.cfg.stage2.chunk_sec),
                "--overlap-sec",
                str(self.cfg.stage2.overlap_sec),
            ]
            if not options.strict_ai:
                s2_args.append("--allow-dsp-fallback")
            _exec_stage("stage2_se", stages_dir / "stage2_se.py", s2_args, ckpt2)

            # Stage 3 (Conditional): Apollo codec restoration
            if options.enable_apollo:
                s3_args = [
                    "--input",
                    str(ckpt2),
                    "--output",
                    str(ckpt3),
                    "--force",
                    "--chunk-sec",
                    str(self.cfg.stage3.chunk_sec),
                    "--overlap-sec",
                    str(self.cfg.stage3.overlap_sec),
                ]
                if not options.strict_ai:
                    s3_args.append("--allow-dsp-fallback")
                _exec_stage("stage3_apollo", stages_dir / "stage3_apollo.py", s3_args, ckpt3)
                stage4_input = ckpt3
            else:
                _check_cancel()
                status.stages["stage3_apollo"] = {
                    "applied": False,
                    "skipped_reason": "not_requested",
                }
                status.progress_percent = STAGE_PROGRESS_MAP["stage3_apollo"][0]
                _save_status()
                stage4_input = ckpt2

            # Stage 4: Resemble Enhance + 15% Stage-2 Consonant Shield
            s4_args = [
                "--input",
                str(stage4_input),
                "--output",
                str(ckpt4),
                "--stage2-ref",
                str(ckpt2),
                "--nfe",
                str(options.nfe),
                "--tau",
                str(options.tau),
                "--lambd",
                str(options.lambd),
                "--consonant-mix",
                str(options.consonant_mix),
                "--chunk-sec",
                str(self.cfg.stage4.chunk_sec),
                "--overlap-sec",
                str(self.cfg.stage4.overlap_sec),
            ]
            if not options.strict_ai:
                s4_args.append("--allow-dsp-fallback")
            _exec_stage("stage4_resemble", stages_dir / "stage4_resemble.py", s4_args, ckpt4)

            # Stage 5: MossFormer2_SR_48K 48 kHz Air Super-Resolution
            if options.skip_sr:
                shutil.copy2(ckpt4, ckpt5)
                status.stages["stage5_sr"] = {"skipped": True, "reason": "skip_sr_flag"}
                status.progress_percent = STAGE_PROGRESS_MAP["stage5_sr"][0]
                _save_status()
            else:
                s5_args = [
                    "--input",
                    str(ckpt4),
                    "--output",
                    str(ckpt5),
                    "--chunk-sec",
                    str(self.cfg.stage5.chunk_sec),
                    "--overlap-sec",
                    str(self.cfg.stage5.overlap_sec),
                ]
                if not options.strict_ai:
                    s5_args.append("--allow-dsp-fallback")
                _exec_stage("stage5_sr", stages_dir / "stage5_sr.py", s5_args, ckpt5)

            # Stage 6: 1/3-Octave LTAS Broadcast Reference Match & 24-bit TPDF Mastering
            s6_args = [
                "--input",
                str(ckpt5),
                "--output",
                str(final_wav),
                "--reference-profile",
                str(self.cfg.paths.broadcast_reference_profile),
                "--match-alpha",
                str(options.match_alpha),
                "--max-match-db",
                str(self.cfg.stage6.max_eq_boost_db),
                "--target-lufs",
                str(options.target_lufs),
                "--true-peak",
                str(options.true_peak),
                "--export-subtype",
                str(options.export_subtype),
            ]
            if not options.match_reference:
                s6_args.append("--no-reference-match")
            if reference_path is not None and reference_path.is_file():
                s6_args.extend(["--reference", str(reference_path)])
            if not options.use_silero_vad:
                s6_args.append("--no-silero-vad")
            _exec_stage("stage6_mastering", stages_dir / "stage6_mastering.py", s6_args, final_wav)

            # Mark completed cleanly
            status.status = "completed"
            status.current_stage = "done"
            status.current_stage_label = STAGE_PROGRESS_MAP["done"][1]
            status.active_engine = STAGE_PROGRESS_MAP["done"][2]
            status.progress_percent = 100
            status.output_path = str(final_wav)
            status.finished_at = _utc_now_iso()
            _save_status()

        except _JobCancelledError:
            status.status = "cancelled"
            status.finished_at = _utc_now_iso()
            status.error = "Cancelled by user."
            _save_status()
        except Exception as exc:
            status.status = "failed"
            status.finished_at = _utc_now_iso()
            status.error = str(exc)
            _save_status()
