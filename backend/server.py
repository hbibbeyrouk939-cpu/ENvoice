"""FastAPI Asynchronous Job Server for ENvoice AI Backend (Colab T4).

Designed for free Cloudflare Tunnel (`trycloudflare.com`) and ngrok reliability:
every HTTP request completes in < 2 seconds by decoupling uploads from long-
running GPU restoration:
  1. POST /jobs               -> streams upload to disk, returns 202 + job_id
  2. GET  /jobs/{id}/status   -> polled every 5 s for live stage, AI model & progress %
  3. GET  /jobs/{id}/download -> streams 48 kHz 24-bit TPDF WAV master when completed
  4. DELETE /jobs/{id}        -> cancels queued/running job (& optional purge)
  5. GET  /health             -> public health, strict AI model readiness & GPU queue status
"""

from __future__ import annotations

import hmac
import importlib.util
import re
import shutil
import sys
import uuid
from contextlib import asynccontextmanager
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

from fastapi import Depends, FastAPI, File, Form, Header, HTTPException, Query, UploadFile, status
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import FileResponse

try:
    from backend.config import DEFAULT_CONFIG, PipelineConfig
    from backend.pipeline import JobManager, JobOptions
except ImportError:
    sys.path.insert(0, str(Path(__file__).resolve().parent))
    from config import DEFAULT_CONFIG, PipelineConfig
    from pipeline import JobManager, JobOptions


ALLOWED_MEDIA_EXTENSIONS = frozenset(
    {".wav", ".flac", ".mp3", ".m4a", ".aac", ".ogg", ".opus", ".aiff", ".mp4", ".mov", ".mkv", ".webm"}
)
_SAFE_FILENAME_RE = re.compile(r"[^A-Za-z0-9._-]+")
_CHUNK_BYTES = 1024 * 1024  # 1 MiB streaming upload buffer


def _sanitize_extension(filename: str | None) -> str:
    """Validate and return lowercase file extension, defaulting safely to .wav."""
    if not filename:
        return ".wav"
    ext = Path(filename).suffix.lower()
    if ext not in ALLOWED_MEDIA_EXTENSIONS:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=(
                f"Unsupported media extension '{ext or '(none)'}'. "
                f"Allowed: {', '.join(sorted(ALLOWED_MEDIA_EXTENSIONS))}"
            ),
        )
    return ext


def _safe_download_stem(filename: str) -> str:
    stem = Path(filename).stem or "envoice"
    cleaned = _SAFE_FILENAME_RE.sub("_", stem).strip("._-")
    return (cleaned or "envoice")[:80]


async def _stream_upload_to_disk(
    upload: UploadFile,
    dest_path: Path,
    max_bytes: int,
) -> int:
    """Stream multipart upload to disk in 1 MiB chunks while enforcing max size."""
    dest_path.parent.mkdir(parents=True, exist_ok=True)
    total_written = 0
    try:
        with open(dest_path, "wb") as out_fh:
            while True:
                chunk = await upload.read(_CHUNK_BYTES)
                if not chunk:
                    break
                total_written += len(chunk)
                if total_written > max_bytes:
                    raise HTTPException(
                        status_code=status.HTTP_413_REQUEST_ENTITY_TOO_LARGE,
                        detail=f"File exceeds maximum limit of {max_bytes // (1024 * 1024)} MB.",
                    )
                out_fh.write(chunk)
    except Exception:
        dest_path.unlink(missing_ok=True)
        raise
    finally:
        await upload.close()

    if total_written == 0:
        dest_path.unlink(missing_ok=True)
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Uploaded file is empty.",
        )
    return total_written


def _detect_gpu_name() -> str | None:
    try:
        import torch

        if torch.cuda.is_available():
            return str(torch.cuda.get_device_name(0))
    except Exception:
        pass
    return None


def _probe_ai_engines() -> dict[str, bool]:
    return {
        "MossFormer2_ClearVoice": importlib.util.find_spec("clearvoice") is not None,
        "ResembleEnhance": importlib.util.find_spec("resemble_enhance") is not None,
        "SileroVAD": importlib.util.find_spec("silero_vad") is not None,
    }


def create_app(cfg: PipelineConfig = DEFAULT_CONFIG) -> FastAPI:
    """Create and wire the FastAPI application with an isolated GPU JobManager."""
    manager = JobManager(cfg=cfg)
    max_upload_bytes = cfg.server.max_upload_mb * 1024 * 1024

    @asynccontextmanager
    async def lifespan(_app: FastAPI):
        manager.start()
        try:
            yield
        finally:
            manager.stop()

    app = FastAPI(
        title="ENvoice — AI Broadcast Studio API",
        version="2.1.0",
        lifespan=lifespan,
    )
    app.state.job_manager = manager
    app.state.config = cfg

    app.add_middleware(
        CORSMiddleware,
        allow_origins=["*"],
        allow_credentials=False,
        allow_methods=["GET", "POST", "DELETE", "OPTIONS"],
        allow_headers=["*"],
    )

    def verify_studio_pin(
        x_studio_pin: str | None = Header(default=None, alias="X-Studio-Pin"),
        pin: str | None = Query(default=None),
    ) -> None:
        provided = x_studio_pin if x_studio_pin is not None else pin
        if not provided or not hmac.compare_digest(str(provided), cfg.server.studio_pin):
            raise HTTPException(
                status_code=status.HTTP_401_UNAUTHORIZED,
                detail="Invalid or missing Studio PIN (pass X-Studio-Pin header).",
            )

    @app.get("/health")
    async def health() -> dict[str, Any]:
        engines = _probe_ai_engines()
        return {
            "status": "ok",
            "service": "envoice-ai",
            "gpu": _detect_gpu_name(),
            "strict_ai": cfg.server.strict_ai_default,
            "broadcast_reference_ready": cfg.paths.broadcast_reference_profile.is_file(),
            "engines": engines,
            "poll_interval_sec": cfg.server.poll_hint_seconds,
            "max_upload_mb": cfg.server.max_upload_mb,
            **manager.queue_stats(),
        }

    @app.post(
        "/jobs",
        status_code=status.HTTP_202_ACCEPTED,
        dependencies=[Depends(verify_studio_pin)],
    )
    async def create_job(
        file: UploadFile = File(..., description="Primary voiceover audio or MP4 video file."),
        reference_file: UploadFile | None = File(
            default=None,
            description="Optional custom reference voiceover track (defaults to Broadcast Reference Profile).",
        ),
        preserve_stereo: bool = Form(default=False),
        skip_declick: bool = Form(default=False),
        skip_sr: bool = Form(default=False),
        enable_apollo: bool = Form(default=False),
        nfe: int = Form(default=cfg.stage4.nfe),
        tau: float = Form(default=cfg.stage4.tau),
        lambd: float = Form(default=cfg.stage4.lambd),
        consonant_mix: float = Form(default=cfg.stage4.stage2_consonant_mix),
        match_reference: bool = Form(default=True),
        match_alpha: float = Form(default=cfg.stage6.default_match_alpha),
        reference_match_strength: float | None = Form(default=None),
        target_lufs: float = Form(default=cfg.stage6.target_lufs),
        true_peak: float = Form(default=cfg.stage6.true_peak_dbtp),
        export_subtype: str = Form(default=cfg.stage6.export_subtype),
        strict_ai: bool = Form(default=True),
    ) -> dict[str, Any]:
        if strict_ai:
            engines = _probe_ai_engines()
            missing = [
                name
                for name, ok in (
                    ("ClearVoice (MossFormer2_SE_48K / SR_48K)", engines["MossFormer2_ClearVoice"]),
                    ("ResembleEnhance", engines["ResembleEnhance"]),
                )
                if not ok
            ]
            if missing:
                raise HTTPException(
                    status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
                    detail=(
                        f"STRICT_AI error: required neural engines are not installed in the active "
                        f"Colab runtime ({', '.join(missing)}). Run `bash backend/setup_colab.sh`."
                    ),
                )

        effective_strength = (
            reference_match_strength if reference_match_strength is not None else match_alpha
        )
        try:
            options = JobOptions(
                preserve_stereo=preserve_stereo,
                skip_declick=skip_declick,
                skip_sr=skip_sr,
                enable_apollo=enable_apollo,
                nfe=nfe,
                tau=tau,
                lambd=lambd,
                consonant_mix=consonant_mix,
                match_reference=match_reference,
                match_alpha=effective_strength,
                reference_match_strength=effective_strength,
                target_lufs=target_lufs,
                true_peak=true_peak,
                export_subtype=export_subtype,
                use_silero_vad=True,
                require_ffmpeg=False,
                strict_ai=strict_ai,
            )
        except ValueError as exc:
            raise HTTPException(
                status_code=status.HTTP_422_UNPROCESSABLE_ENTITY,
                detail=str(exc),
            ) from exc

        in_ext = _sanitize_extension(file.filename)
        ref_ext = _sanitize_extension(reference_file.filename) if reference_file is not None else None

        job_id = (
            f"job_{datetime.now(timezone.utc).strftime('%Y%m%d_%H%M%S')}_{uuid.uuid4().hex[:8]}"
        )
        job_dir = cfg.paths.job_dir(job_id)
        job_dir.mkdir(parents=True, exist_ok=True)

        input_dest = job_dir / f"input{in_ext}"
        ref_dest: Path | None = None

        try:
            await _stream_upload_to_disk(file, input_dest, max_upload_bytes)
            if reference_file is not None and ref_ext is not None:
                ref_dest = job_dir / f"reference{ref_ext}"
                await _stream_upload_to_disk(reference_file, ref_dest, max_upload_bytes)
        except Exception:
            shutil.rmtree(job_dir, ignore_errors=True)
            raise

        job_status = manager.submit_job(
            input_path=input_dest,
            options=options,
            reference_path=ref_dest,
            job_id=job_id,
        )
        return {
            "job_id": job_status.job_id,
            "status": job_status.status,
            "strict_ai": options.strict_ai,
            "poll_interval_sec": cfg.server.poll_hint_seconds,
            "status_url": f"/jobs/{job_status.job_id}/status",
            "download_url": f"/jobs/{job_status.job_id}/download",
        }

    @app.get("/jobs", dependencies=[Depends(verify_studio_pin)])
    async def list_jobs(limit: int = Query(default=20, ge=1, le=100)) -> dict[str, Any]:
        return {"jobs": [j.to_dict() for j in manager.list_jobs(limit=limit)]}

    @app.get("/jobs/{job_id}/status", dependencies=[Depends(verify_studio_pin)])
    async def get_job_status(job_id: str) -> dict[str, Any]:
        try:
            job_status = manager.get_status(job_id)
        except ValueError as exc:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST, detail=str(exc)
            ) from exc

        if job_status is None:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail=f"Job '{job_id}' not found.",
            )
        return job_status.to_dict()

    @app.get("/jobs/{job_id}/download", dependencies=[Depends(verify_studio_pin)])
    async def download_job_output(job_id: str) -> FileResponse:
        try:
            job_status = manager.get_status(job_id)
        except ValueError as exc:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST, detail=str(exc)
            ) from exc

        if job_status is None:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail=f"Job '{job_id}' not found.",
            )
        if job_status.status != "completed" or not job_status.output_path:
            detail = (
                f"Job '{job_id}' failed: {job_status.error}"
                if job_status.status == "failed" and job_status.error
                else f"Job '{job_id}' is currently '{job_status.status}' and not ready for download."
            )
            raise HTTPException(
                status_code=status.HTTP_409_CONFLICT,
                detail=detail,
            )

        out_file = Path(job_status.output_path)
        if not out_file.is_file():
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail="Mastered output WAV file is missing from disk.",
            )

        stem = _safe_download_stem(job_status.input_filename or job_id)
        return FileResponse(
            path=str(out_file),
            media_type="audio/wav",
            filename=f"{stem}_envoice_master_48k.wav",
        )

    @app.delete("/jobs/{job_id}", dependencies=[Depends(verify_studio_pin)])
    async def delete_or_cancel_job(
        job_id: str,
        purge: bool = Query(default=False, description="Also delete checkpoint files on disk."),
    ) -> dict[str, Any]:
        try:
            job_status = manager.cancel_job(job_id, purge_files=purge)
        except ValueError as exc:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST, detail=str(exc)
            ) from exc

        if job_status is None:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail=f"Job '{job_id}' not found.",
            )
        return {"job_id": job_id, "status": job_status.status, "purged": purge}

    return app


app = create_app()


if __name__ == "__main__":
    import uvicorn

    uvicorn.run(
        app,
        host=DEFAULT_CONFIG.server.host,
        port=DEFAULT_CONFIG.server.port,
        log_level="info",
    )
