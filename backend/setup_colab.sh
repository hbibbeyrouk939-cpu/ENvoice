#!/usr/bin/env bash
# ==============================================================================
# ENvoice — Google Colab T4 Python 3.13 One-Click Environment Bootstrap
# Uses virtualenv --system-site-packages (inheriting Colab CUDA PyTorch) +
# --prefer-binary wheels + --no-deps ClearVoice & Resemble Enhance + strict
# end-of-setup import verification.
# ==============================================================================
set -euo pipefail

VENV_DIR="${ENVOICE_VENV_DIR:-/content/envoice_venv}"
echo "[1/6] Installing system audio tools (ffmpeg, libsndfile1)..."
apt-get update -qq
apt-get install -y -qq ffmpeg libsndfile1 curl git >/dev/null

echo "[2/6] Bootstrapping virtualenv --system-site-packages at $VENV_DIR..."
if ! command -v virtualenv >/dev/null 2>&1; then
  python3 -m pip install -q --prefer-binary virtualenv
fi
if [ ! -x "$VENV_DIR/bin/python" ]; then
  virtualenv --system-site-packages "$VENV_DIR"
fi

VENV_PY="$VENV_DIR/bin/python"
PIP="$VENV_DIR/bin/pip"
"$PIP" install -q --prefer-binary --upgrade pip wheel setuptools

echo "[3/6] Installing FastAPI server & binary audio DSP stack (--prefer-binary)..."
"$PIP" install -q --prefer-binary \
  "fastapi>=0.115.0" \
  "uvicorn[standard]>=0.32.0" \
  "python-multipart>=0.0.12" \
  "numpy>=1.26" \
  "scipy>=1.13" \
  "soundfile>=0.12.1" \
  "pyloudnorm>=0.1.1" \
  "pedalboard>=0.9.10" \
  "silero-vad>=5.1"

echo "[4/6] Installing lightweight neural inference dependencies (--prefer-binary)..."
"$PIP" install -q --prefer-binary \
  einops \
  omegaconf \
  pyyaml \
  yamlargparse \
  tqdm \
  huggingface_hub \
  librosa \
  resampy \
  rotary-embedding-torch \
  torch-complex \
  torchinfo \
  tabulate \
  rich \
  celluloid \
  ptflops \
  python_speech_features \
  soundfile \
  pyloudnorm \
  pedalboard

echo "[5/6] Installing ClearVoice & Resemble Enhance (--no-deps for Python 3.13 safety)..."
"$PIP" install -q --no-deps clearvoice resemble-enhance

# Resemble Enhance imports train.py -> deepspeed at import time even for single-GPU
# inference; install a lightweight inference-only shim if deepspeed is not present.
"$VENV_PY" - <<'PY'
import importlib.util
import pathlib
import sysconfig

if importlib.util.find_spec("deepspeed") is None:
    purelib = pathlib.Path(sysconfig.get_paths()["purelib"])
    ds_dir = purelib / "deepspeed"
    ds_dir.mkdir(parents=True, exist_ok=True)
    (ds_dir / "__init__.py").write_text(
        '"""Lightweight inference-only stub so resemble_enhance imports cleanly without DeepSpeed."""\n'
        "class DeepSpeedConfig:\n"
        "    def __init__(self, *args, **kwargs): pass\n"
        "class DeepSpeedEngine:\n"
        "    def __init__(self, *args, **kwargs): pass\n"
        "def initialize(*args, **kwargs):\n"
        "    raise RuntimeError('DeepSpeed training is not enabled in inference venv.')\n"
        "def init_distributed(*args, **kwargs): pass\n"
        "def __getattr__(name):\n"
        "    class _Stub:\n"
        "        def __init__(self, *a, **kw): pass\n"
        "        def __call__(self, *a, **kw): return self\n"
        "        def __getattr__(self, _): return self\n"
        "    return _Stub\n",
        encoding="utf-8",
    )
    print("Installed lightweight deepspeed inference stub in", ds_dir)
PY

echo "[6/6] Installing cloudflared & running strict AI model import verification..."
if ! command -v cloudflared >/dev/null 2>&1; then
  curl -fsSL https://github.com/cloudflare/cloudflared/releases/latest/download/cloudflared-linux-amd64 \
    -o /usr/local/bin/cloudflared
  chmod +x /usr/local/bin/cloudflared
fi

mkdir -p /content/work /content/models

"$VENV_PY" - <<'PY'
import sys

print("Python executable :", sys.executable)
print("Python version    :", sys.version.split()[0])

import numpy
import scipy
import soundfile
import pyloudnorm
import pedalboard
import torch
from clearvoice import ClearVoice
import resemble_enhance
from resemble_enhance.enhancer.inference import enhance, denoise

assert callable(ClearVoice), "ClearVoice is not callable"
assert callable(enhance) and callable(denoise), "resemble_enhance inference entrypoints missing"
print(f"PyTorch {torch.__version__} | CUDA available: {torch.cuda.is_available()}")
print("STRICT IMPORT VERIFICATION PASSED: ClearVoice + resemble_enhance + DSP stack ready.")
PY

echo "PASS: ENvoice Colab T4 environment ready! Run: bash backend/run_colab_server.sh"
