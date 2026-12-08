#!/usr/bin/env bash
# ==============================================================================
# ENvoice — Google Colab T4 One-Click Environment Bootstrap
# Installs isolated venv + CUDA PyTorch + ClearerVoice-Studio + Resemble Enhance
# + Silero VAD + FastAPI/Uvicorn + cloudflared tunnel binary.
# ==============================================================================
set -euo pipefail

VENV_DIR="${ENVOICE_VENV_DIR:-/content/envoice_venv}"
echo "[1/5] Installing system audio tools (ffmpeg, libsndfile1)..."
apt-get update -qq
apt-get install -y -qq ffmpeg libsndfile1 curl git >/dev/null

echo "[2/5] Creating isolated Python virtual environment at $VENV_DIR..."
if [ ! -x "$VENV_DIR/bin/python" ]; then
  python3 -m venv "$VENV_DIR" --system-site-packages
fi
PIP="$VENV_DIR/bin/pip"
"$PIP" install -q --upgrade pip wheel setuptools

echo "[3/5] Installing FastAPI server & DSP scientific stack..."
"$PIP" install -q \
  "fastapi>=0.115.0" \
  "uvicorn[standard]>=0.32.0" \
  "python-multipart>=0.0.12" \
  "numpy>=1.26,<2.2" \
  "scipy>=1.13" \
  "soundfile>=0.12.1" \
  "silero-vad>=5.1"

echo "[4/5] Installing AI audio restoration models (ClearerVoice-Studio & Resemble Enhance)..."
"$PIP" install -q clearvoice || echo "WARN: clearvoice install failed; Stage 2/5 will use fallback."
"$PIP" install -q resemble-enhance || echo "WARN: resemble-enhance install failed; Stage 4 will use fallback."

echo "[5/5] Installing cloudflared for HTTPS trycloudflare.com tunnel..."
if ! command -v cloudflared >/dev/null 2>&1; then
  curl -fsSL https://github.com/cloudflare/cloudflared/releases/latest/download/cloudflared-linux-amd64 \
    -o /usr/local/bin/cloudflared
  chmod +x /usr/local/bin/cloudflared
fi

mkdir -p /content/work /content/models
echo "PASS: ENvoice Colab T4 environment ready! Run: bash backend/run_colab_server.sh"
