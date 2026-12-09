# ENvoice — Native 48 kHz Android Voiceover Studio & Colab T4 AI Backend

ENvoice combines an offline-first native Android voiceover studio (`mobile/`) with an optional 6-stage GPU broadcast restoration server (`backend/`) built for Google Colab T4 sessions.

## Key Capabilities

- **Audiophile 48 kHz Capture & Playback (`mobile/native/`):** Isolated C++20 8-stage DSP engine (`libatelier_dsp.so`) + Google Oboe `1.11.2` with `ContentType::Music`, `SampleRateConversionQuality::Best`, `Unprocessed -> VoicePerformance -> Generic` capture cascade, bit-exact transparent neutral reference mode, 8-band spectral noise reduction + impulsive mouth-click suppression, ITU-R BS.1770-4 gated Integrated LUFS metering, and 1-LSB TPDF dithered WAV exports.
- **Lossless Video Stream-Copy (`VideoRemuxManager.kt`):** Zero-FFmpeg MP4 audio extraction via a 32-tap Kaiser-windowed sinc resampler (`beta = 7.0`) and byte-for-byte video passthrough with 48 kHz `320 kbps` AAC-LC mastering.
- **Public Device Storage & Native Sharing (`StudioStorageManager.kt`):** Automatic public saving to `Download/ENvoice` via Android MediaStore, persistent user-selectable custom export folders via SAF (`ACTION_OPEN_DOCUMENT_TREE`), and native `FileProvider` sharing to WhatsApp, CapCut, Drive, and other apps.
- **VELVET EDITORIAL & VELVET NOIR Dual Theme (`mobile/lib/theme/`):** Centralized design token system with Warm Ivory (`#F1EBDD`) light mode, Deep Charcoal (`#171514`) dark mode, Deep Oxblood (`#56152B`), Muted Champagne Gold (`#C5A66D`), persistent `Light / Dark / System` theme selection, photorealistic studio feature thumbnails, and isolated 30 Hz metering for zero-jitter scrolling.
- **Multi-ABI Release Pipeline (`.github/workflows/android-release.yml`):** Automated GitHub Actions build producing both `envoice-armeabi-v7a-release-apk` (32-bit Android OS devices) and `envoice-arm64-release-apk` (64-bit Android 15+ 16 KB ELF aligned) with `flutter analyze --fatal-infos`.

## Quick Start

### 1. Build Release APKs on GitHub Actions
Push this repository to `main`, open the **Actions** tab, and download:
- **`envoice-armeabi-v7a-release-apk`** for 32-bit Android OS devices (e.g., Samsung Galaxy A13 `SM-A137F` running `armv8l`).
- **`envoice-arm64-release-apk`** for 64-bit Android devices (full 16 KB ELF page-alignment verified).

### 2. Launch the Optional Colab T4 AI Server
In a Google Colab T4 notebook:
```bash
bash backend/setup_colab.sh
bash backend/run_colab_server.sh
```
Copy the printed `https://xxxx.trycloudflare.com` URL and Studio PIN (`4829`) into **ENvoice → Settings** or **AI Broadcast Restore**.
