# ENvoice — Native 48 kHz Android Voiceover Studio & Colab T4 AI Backend

ENvoice combines an offline-first native Android voiceover studio (`mobile/`) with an optional 6-stage GPU broadcast restoration server (`backend/`) designed for free Google Colab T4 sessions.

## Project Structure

- **`mobile/`** — Flutter + C++20 (`libatelier_dsp.so`) + Google Oboe `1.11.2` + Kotlin `VideoRemuxManager` (zero FFmpeg binaries, 16 KB ELF aligned for Android 15+, `arm64-v8a`, Velvet Crimson & Liquid Gold UI over `#000000` / `#FFFFFF`).
- **`backend/`** — FastAPI asynchronous job queue (`POST /jobs`, 5 s polling, atomic downloads) running 6 subprocess-isolated stages (`Stage 1` surgical 3-layer mouth-click & plosive removal, `Stage 2` MossFormer2_SE_48K, `Stage 3` conditional Apollo, `Stage 4` Resemble Enhance + 15% consonant shield, `Stage 5` MossFormer2_SR_48K, `Stage 6` Silero VAD minimum-phase FIR reference matching & `-16 LUFS / -1.0 dBTP` mastering).
- **`.github/workflows/android-release.yml`** — Automated ARM64 release APK builder with automatic adaptive icon generation, Oboe `1.11.2` fetch, `flutter analyze --fatal-infos`, and strict `16 KB` (`2**14`) ELF/zipalign verification.

## Quick Start

### 1. Build the Android APK on GitHub Actions
Push this repository to `main`, open the **Actions** tab, and download the **`envoice-arm64-release-apk`** artifact.

### 2. Launch the Optional Colab T4 AI Server
In a Google Colab T4 notebook:
```bash
bash backend/setup_colab.sh
bash backend/run_colab_server.sh
```
Copy the printed `https://xxxx.trycloudflare.com` URL and Studio PIN (`4829`) into **ENvoice → Settings** or **Colab T4 AI Broadcast Restore**.
