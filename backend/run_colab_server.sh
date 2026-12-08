#!/usr/bin/env bash
# ==============================================================================
# ENvoice — Launch FastAPI GPU Job Server + HTTPS Cloudflare Quick Tunnel
# Prints the live `https://xxxx.trycloudflare.com` URL and Studio PIN for ENvoice.
# ==============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
VENV_PY="${ENVOICE_VENV_PYTHON:-/content/envoice_venv/bin/python}"
if [ ! -x "$VENV_PY" ]; then
  VENV_PY="$(command -v python3)"
fi

export ENVOICE_STUDIO_PIN="${ENVOICE_STUDIO_PIN:-4829}"
export ENVOICE_PORT="${ENVOICE_PORT:-8000}"
export ENVOICE_WORK_ROOT="${ENVOICE_WORK_ROOT:-/content/work}"
export ENVOICE_VENV_PYTHON="$VENV_PY"
export PYTHONPATH="$REPO_ROOT:${PYTHONPATH:-}"

LOG_SERVER="/tmp/envoice_server.log"
LOG_TUNNEL="/tmp/envoice_tunnel.log"
rm -f "$LOG_SERVER" "$LOG_TUNNEL"

cleanup() {
  echo ""
  echo "Stopping ENvoice server & tunnel..."
  [ -n "${TUNNEL_PID:-}" ] && kill "$TUNNEL_PID" 2>/dev/null || true
  [ -n "${SERVER_PID:-}" ] && kill "$SERVER_PID" 2>/dev/null || true
}
trap cleanup EXIT INT TERM

echo "Starting ENvoice FastAPI GPU server on port $ENVOICE_PORT..."
"$VENV_PY" -m uvicorn backend.server:app \
  --host 0.0.0.0 \
  --port "$ENVOICE_PORT" \
  --log-level info >"$LOG_SERVER" 2>&1 &
SERVER_PID=$!

# Wait for /health to come online
for _ in $(seq 1 30); do
  if curl -fsS "http://127.0.0.1:$ENVOICE_PORT/health" >/dev/null 2>&1; then
    break
  fi
  sleep 1
done

echo "Starting Cloudflare HTTPS tunnel..."
cloudflared tunnel --no-autoupdate --url "http://127.0.0.1:$ENVOICE_PORT" \
  >"$LOG_TUNNEL" 2>&1 &
TUNNEL_PID=$!

TUNNEL_URL=""
for _ in $(seq 1 30); do
  TUNNEL_URL="$(grep -Eo 'https://[A-Za-z0-9-]+\.trycloudflare\.com' "$LOG_TUNNEL" | head -n1 || true)"
  if [ -n "$TUNNEL_URL" ]; then
    break
  fi
  sleep 1
done

echo "======================================================================"
echo "  ENvoice Colab T4 AI Broadcast Backend is ONLINE"
echo "  HTTPS URL  : ${TUNNEL_URL:-Check /tmp/envoice_tunnel.log}"
echo "  Studio PIN : $ENVOICE_STUDIO_PIN"
echo "  Paste this URL into ENvoice -> Settings or Cloud AI Restore."
echo "======================================================================"
tail -f "$LOG_SERVER"
