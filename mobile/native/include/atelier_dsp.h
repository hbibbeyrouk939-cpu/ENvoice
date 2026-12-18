#ifndef ATELIER_DSP_H
#define ATELIER_DSP_H

#include <stdint.h>

#if defined(_WIN32)
  #if defined(ATELIER_BUILDING_DLL)
    #define ATELIER_API __declspec(dllexport)
  #else
    #define ATELIER_API __declspec(dllimport)
  #endif
#else
  #define ATELIER_API __attribute__((visibility("default")))
#endif

#ifdef __cplusplus
extern "C" {
#endif

/* ============================================================================
 * Atelier Voice — Native C++20 DSP & Oboe 1.11.2 Engine C ABI (v1)
 * Guarantees 100% digital parity between live Oboe preview and >50x offline
 * export via a single unified AtelierProcessor::processBlock() entry point.
 * ============================================================================ */

#define ATELIER_DSP_ABI_VERSION 1
#define ATELIER_SAMPLE_RATE 48000
#define ATELIER_BLOCK_FRAMES 480
#define ATELIER_MAX_CHANNELS 2

/* Signature vocal style presets (Stage 3, including flagship Broadcast Reference) */
typedef enum AtelierStylePreset {
  ATELIER_STYLE_STANDARD = 0,
  ATELIER_STYLE_NATURAL = 1,
  ATELIER_STYLE_THUMP = 2,
  ATELIER_STYLE_AMPED = 3,
  ATELIER_STYLE_LYRIC = 4,
  ATELIER_STYLE_DEEP = 5,
  ATELIER_STYLE_BROADCAST = 6
} AtelierStylePreset;

/* Studio Reverb spaces (Stage 7A — Dattorro Diffused Tank with 30-45 ms Pre-Delay) */
typedef enum AtelierReverbSpace {
  ATELIER_REVERB_OFF = 0,
  ATELIER_REVERB_ROOM = 1,
  ATELIER_REVERB_HALL = 2,
  ATELIER_REVERB_CATHEDRAL = 3
} AtelierReverbSpace;

/* Supported WAV output bit depths for offline bounce (Phase 3.3) */
typedef enum AtelierWavFormat {
  ATELIER_WAV_PCM16 = 1,
  ATELIER_WAV_PCM24 = 2,
  ATELIER_WAV_FLOAT32 = 3
} AtelierWavFormat;

/* Opaque handle to C++20 AtelierProcessor instance */
typedef struct AtelierDspHandle AtelierDspHandle;

/* Fixed-layout parameter block shared between Dart FFI and C++20 DSP */
typedef struct AtelierDspParams {
  int32_t style_preset;       /* 0..6 (AtelierStylePreset) */
  float bass_db;              /* -6.0 .. +6.0 dB (115 Hz Bell) */
  float mids_db;              /* -6.0 .. +6.0 dB (-310 Hz mud cut / +1.2 kHz body) */
  float treble_db;            /* -6.0 .. +6.0 dB (4 kHz presence + 11 kHz air) */
  float warmth_amount;        /* 0.0 .. 1.0 (Sub-Harmonic Warmth parallel bus) */
  float deesser_amount;       /* 0.0 .. 1.0 (6.8 kHz Dynamic De-Esser) */
  float boost_level;          /* 0.0 .. 10.0 (Maximizer + True-Peak Limiter) */
  float noise_reduction;      /* 0.0 .. 1.0 (RNNoise v0.2 + Expander) */
  int32_t reverb_space;       /* 0..3 (AtelierReverbSpace) */
  float reverb_mix;           /* 0.0 .. 1.0 (Wet mix) */
  float reverb_decay;         /* 0.0 .. 1.0 (Normalized RT60 inside space bounds) */
  int32_t echo_enabled;       /* 0 = off, 1 = on (Cinematic Ducking Echo) */
  float echo_time_ms;         /* 280.0 .. 500.0 ms */
  float echo_feedback;        /* 0.0 .. 0.65 */
  float echo_ducking_depth;   /* 0.0 .. 1.0 (Sidechain ducking strength) */
  float echo_mix;             /* 0.0 .. 1.0 (Pre-ducking wet mix) */
  int32_t bypass_all;         /* 0 = active DSP, 1 = dry A/B bypass */
} AtelierDspParams;

/* Real-time metering snapshot for 60-120 FPS Flutter reactive waveform UI */
typedef struct AtelierDspMeters {
  float input_peak_dbfs;
  float output_peak_dbfs;
  float rms_dbfs;
  float momentary_lufs;
  float gain_reduction_db;
  int32_t processed_blocks;
} AtelierDspMeters;

/* WAV container metadata returned by atelier_dsp_probe_wav / extract_waveform */
typedef struct AtelierWavInfo {
  int32_t sample_rate;
  int32_t num_channels;
  int32_t bits_per_sample;
  int32_t audio_format;       /* 1 = PCM, 3 = IEEE_FLOAT */
  int64_t total_frames;
  double duration_sec;
} AtelierWavInfo;

/* Telemetry report returned by atelier_dsp_export_wav (>50x offline bounce) */
typedef struct AtelierExportReport {
  int64_t input_frames;
  int64_t output_frames;
  int32_t sample_rate;
  int32_t num_channels;
  float output_peak_dbfs;
  float rms_dbfs;
  float momentary_lufs;
  float max_gain_reduction_db;
  double elapsed_ms;
  double realtime_speed_x;
} AtelierExportReport;

/* Live Oboe 48 kHz recorder telemetry (Phase 3.4) */
typedef struct AtelierRecordStatus {
  int32_t is_recording;
  int32_t active_input_preset;  /* 9=Unprocessed, 6=VoiceRec, 10=VoicePerf, 1=Generic */
  int32_t fallback_count;       /* Increments if 400 ms silence guard triggered fallback */
  int32_t sample_rate;
  int32_t ring_overruns;
  int32_t last_error;
  int64_t captured_frames;
  float input_peak_dbfs;
  float input_rms_dbfs;
  double duration_sec;
} AtelierRecordStatus;

/* Live Oboe 48 kHz playback + real-time DSP preview telemetry (Phase 3.4) */
typedef struct AtelierPlaybackStatus {
  int32_t is_loaded;
  int32_t is_playing;
  int32_t is_looping;
  int32_t sample_rate;
  int32_t num_channels;
  int32_t last_error;
  int64_t position_frames;
  int64_t total_frames;
  double position_sec;
  double duration_sec;
  AtelierDspMeters meters;
} AtelierPlaybackStatus;

/* --- Diagnostics & ABI Discovery --- */
ATELIER_API int32_t atelier_dsp_abi_version(void);
ATELIER_API int32_t atelier_dsp_sample_rate(void);
ATELIER_API int32_t atelier_dsp_block_frames(void);
ATELIER_API int32_t atelier_dsp_self_test(void);

/* --- Processor Lifecycle & Control --- */
ATELIER_API AtelierDspHandle* atelier_dsp_create(int32_t sample_rate);
ATELIER_API void atelier_dsp_destroy(AtelierDspHandle* handle);
ATELIER_API void atelier_dsp_reset(AtelierDspHandle* handle);
ATELIER_API void atelier_dsp_default_params(AtelierDspParams* out_params);
ATELIER_API int32_t atelier_dsp_set_params(
    AtelierDspHandle* handle,
    const AtelierDspParams* params);

/* --- Unified Real-Time & Offline Audio Processing --- */
ATELIER_API int32_t atelier_dsp_process_block(
    AtelierDspHandle* handle,
    const float* input_interleaved,
    float* output_interleaved,
    int32_t num_frames,
    int32_t num_channels);

ATELIER_API int32_t atelier_dsp_get_meters(
    const AtelierDspHandle* handle,
    AtelierDspMeters* out_meters);

ATELIER_API float atelier_dsp_get_integrated_lufs(
    const AtelierDspHandle* handle);

/* --- Streaming WAV I/O, >50x Offline Bounce & Waveform Extraction --- */
ATELIER_API int32_t atelier_dsp_probe_wav(
    const char* wav_path,
    AtelierWavInfo* out_info);

ATELIER_API int32_t atelier_dsp_extract_waveform(
    const char* wav_path,
    float* out_peaks,
    int32_t num_bins,
    AtelierWavInfo* out_info);

ATELIER_API int32_t atelier_dsp_export_wav(
    const char* input_wav_path,
    const char* output_wav_path,
    const AtelierDspParams* params,
    int32_t output_format,
    int32_t force_stereo,
    int32_t extra_tail_ms,
    AtelierExportReport* out_report);

/* --- Live 48 kHz Oboe 1.11.2 Recorder & Real-Time DSP Player (Phase 3.4) --- */
ATELIER_API int32_t atelier_audio_has_oboe(void);

ATELIER_API int32_t atelier_recorder_start(
    const char* output_wav_path,
    int32_t preferred_device_id,
    const int32_t* preset_cascade,
    int32_t cascade_len,
    int32_t target_sample_rate);

ATELIER_API int32_t atelier_recorder_stop(AtelierRecordStatus* out_final_status);
ATELIER_API int32_t atelier_recorder_get_status(AtelierRecordStatus* out_status);

ATELIER_API int32_t atelier_player_load(const char* wav_path);
ATELIER_API int32_t atelier_player_set_params(const AtelierDspParams* params);
ATELIER_API int32_t atelier_player_play(void);
ATELIER_API int32_t atelier_player_pause(void);
ATELIER_API int32_t atelier_player_stop(void);
ATELIER_API int32_t atelier_player_seek_frames(int64_t target_frame);
ATELIER_API int32_t atelier_player_set_looping(int32_t looping);
ATELIER_API int32_t atelier_player_get_status(AtelierPlaybackStatus* out_status);
ATELIER_API void atelier_player_unload(void);

#ifdef __cplusplus
} /* extern "C" */
#endif

#endif /* ATELIER_DSP_H */
