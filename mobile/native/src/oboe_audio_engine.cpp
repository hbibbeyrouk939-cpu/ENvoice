#include "atelier_dsp.h"
#include "dsp_biquad.hpp"
#include "dsp_spsc_ring.hpp"
#include "dsp_wav_io.hpp"

#include <algorithm>
#include <array>
#include <atomic>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

#if defined(ATELIER_HAS_OBOE)
#include <oboe/Oboe.h>
#endif

namespace atelier::audio {
namespace {

using atelier::dsp::kMinDbfs;
using atelier::dsp::linearToDbfs;
using atelier::rt::LockFreeParamsSlot;
using atelier::rt::SilenceWatchdog400ms;
using atelier::rt::SpscRingBuffer;
using atelier::wav::WavReader;
using atelier::wav::WavWriter;

constexpr int32_t kPresetGeneric = 1;
constexpr int32_t kPresetVoiceRecognition = 6;
constexpr int32_t kPresetVoiceCommunication = 7;  // PERMANENTLY BANNED
constexpr int32_t kPresetUnprocessed = 9;
constexpr int32_t kPresetVoicePerformance = 10;

// 65,536 mono floats (~1.36 s @ 48 kHz) for capture, 65,536 stereo floats (~0.68 s @ 48 kHz) for playback
constexpr size_t kRecordRingCapacity = 262144;
constexpr size_t kPlayRingCapacity = 262144;

std::vector<int32_t> sanitizePresetCascade(const int32_t* raw, int32_t len) noexcept {
  std::vector<int32_t> out;
  out.reserve(4);
  if (raw != nullptr && len > 0) {
    const int32_t capped = std::min<int32_t>(len, 8);
    for (int32_t i = 0; i < capped; ++i) {
      const int32_t p = raw[i];
      if (p == kPresetVoiceCommunication) {
        continue;  // Never permit VOICE_COMMUNICATION (prevents 16 kHz / SCO degradation)
      }
      if (p == kPresetUnprocessed || p == kPresetVoiceRecognition ||
          p == kPresetVoicePerformance || p == kPresetGeneric) {
        if (std::find(out.begin(), out.end(), p) == out.end()) {
          out.push_back(p);
        }
      }
    }
  }
  if (out.empty()) {
    out.push_back(kPresetUnprocessed);
    out.push_back(kPresetVoicePerformance);
    out.push_back(kPresetGeneric);
    out.push_back(kPresetVoiceRecognition);
  }
  return out;
}

#if defined(ATELIER_HAS_OBOE)
inline oboe::InputPreset toOboeInputPreset(int32_t preset) noexcept {
  switch (preset) {
    case kPresetUnprocessed:
      return oboe::InputPreset::Unprocessed;
    case kPresetVoiceRecognition:
      return oboe::InputPreset::VoiceRecognition;
    case kPresetVoicePerformance:
      return oboe::InputPreset::VoicePerformance;
    case kPresetGeneric:
    default:
      return oboe::InputPreset::Generic;
  }
}
#endif

// =============================================================================
// Live 48 kHz Recorder Engine (Oboe 1.11.2 + 400 ms Silence Guard + SPSC Writer)
// Allocated as a process-lifetime singleton per Google Oboe crash-safety guidelines.
// =============================================================================
class StudioRecorderEngine
#if defined(ATELIER_HAS_OBOE)
    : public oboe::AudioStreamDataCallback,
      public oboe::AudioStreamErrorCallback
#endif
{
 public:
  StudioRecorderEngine() noexcept = default;
  ~StudioRecorderEngine() noexcept {
    AtelierRecordStatus ignored{};
    stop(&ignored);
  }

  StudioRecorderEngine(const StudioRecorderEngine&) = delete;
  StudioRecorderEngine& operator=(const StudioRecorderEngine&) = delete;

  int32_t start(
      const char* output_wav_path,
      int32_t preferred_device_id,
      const int32_t* preset_cascade,
      int32_t cascade_len,
      int32_t target_sample_rate) noexcept {
    std::lock_guard<std::mutex> lock(control_mutex_);
    if (is_recording_.load(std::memory_order_acquire)) {
      return -10;
    }
    if (output_wav_path == nullptr || output_wav_path[0] == '\0') {
      return -1;
    }

    sample_rate_ = std::clamp(target_sample_rate, 8000, 96000);
    preferred_device_id_ = preferred_device_id;
    preset_cascade_ = sanitizePresetCascade(preset_cascade, cascade_len);
    cascade_index_ = 0;
    fallback_count_.store(0, std::memory_order_relaxed);
    ring_overruns_.store(0, std::memory_order_relaxed);
    captured_frames_.store(0, std::memory_order_relaxed);
    input_peak_dbfs_.store(kMinDbfs, std::memory_order_relaxed);
    input_rms_dbfs_.store(kMinDbfs, std::memory_order_relaxed);
    last_error_.store(0, std::memory_order_relaxed);
    silence_fallback_requested_.store(false, std::memory_order_relaxed);
    stream_error_restart_requested_.store(false, std::memory_order_relaxed);

    ring_.reset();
    stop_requested_.store(false, std::memory_order_release);

    // Open hardware input stream FIRST (paused) so we lock the WAV header to the
    // EXACT hardware sample rate negotiated by AAudio/Oboe (zero pitch/speed drift).
    const int32_t open_rc = openInputStreamForCurrentPreset(/*start_immediately=*/false);
    if (open_rc != 0) {
      last_error_.store(open_rc, std::memory_order_release);
      return open_rc;
    }

    watchdog_.configure(sample_rate_, 450.0, -92.0);
    const int32_t wav_rc = writer_.open(output_wav_path, sample_rate_, 1, ATELIER_WAV_FLOAT32);
    if (wav_rc != 0) {
      closeInputStream();
      last_error_.store(-20 + wav_rc, std::memory_order_release);
      return -20 + wav_rc;
    }

    const int32_t start_rc = startOpenedInputStreamLocked();
    if (start_rc != 0) {
      closeInputStream();
      writer_.abortAndCleanup();
      last_error_.store(start_rc, std::memory_order_release);
      return start_rc;
    }

    is_recording_.store(true, std::memory_order_release);
    writer_thread_ = std::thread(&StudioRecorderEngine::writerSupervisorLoop, this);
    return 0;
  }

  int32_t stop(AtelierRecordStatus* out_final_status) noexcept {
    std::lock_guard<std::mutex> lock(control_mutex_);
    if (!is_recording_.load(std::memory_order_acquire) && !writer_thread_.joinable()) {
      if (out_final_status != nullptr) {
        *out_final_status = snapshotStatusLocked();
      }
      return 0;
    }

    stop_requested_.store(true, std::memory_order_release);
    closeInputStream();

    if (writer_thread_.joinable()) {
      writer_thread_.join();
    }

    drainRingToWav();
    const int32_t fin_rc = writer_.finalize();
    if (fin_rc != 0) {
      last_error_.store(-40 + fin_rc, std::memory_order_release);
    }

    is_recording_.store(false, std::memory_order_release);
    if (out_final_status != nullptr) {
      *out_final_status = snapshotStatusLocked();
    }
    return fin_rc;
  }

  void getStatus(AtelierRecordStatus* out_status) const noexcept {
    if (out_status == nullptr) {
      return;
    }
    *out_status = snapshotStatusLocked();
  }

  void handleCapturedFrames(const float* samples, int32_t num_frames) noexcept {
    if (samples == nullptr || num_frames <= 0 || stop_requested_.load(std::memory_order_relaxed)) {
      return;
    }

    double peak = 0.0;
    double sum_sq = 0.0;
    for (int32_t i = 0; i < num_frames; ++i) {
      const double x = std::isfinite(samples[i]) ? static_cast<double>(samples[i]) : 0.0;
      peak = std::max(peak, std::abs(x));
      sum_sq += x * x;
    }
    const double rms = std::sqrt(sum_sq / static_cast<double>(num_frames));
    input_peak_dbfs_.store(linearToDbfs(peak), std::memory_order_relaxed);
    input_rms_dbfs_.store(linearToDbfs(rms), std::memory_order_relaxed);

    if (watchdog_.feedBlock(samples, num_frames)) {
      silence_fallback_requested_.store(true, std::memory_order_release);
    }

    const size_t pushed = ring_.push(samples, static_cast<size_t>(num_frames));
    if (pushed < static_cast<size_t>(num_frames)) {
      ring_overruns_.fetch_add(1, std::memory_order_relaxed);
    }
    captured_frames_.fetch_add(static_cast<int64_t>(pushed), std::memory_order_relaxed);
  }

#if defined(ATELIER_HAS_OBOE)
  oboe::DataCallbackResult onAudioReady(
      oboe::AudioStream* /*stream*/,
      void* audio_data,
      int32_t num_frames) override {
    if (stop_requested_.load(std::memory_order_relaxed)) {
      return oboe::DataCallbackResult::Stop;
    }
    handleCapturedFrames(static_cast<const float*>(audio_data), num_frames);
    return oboe::DataCallbackResult::Continue;
  }

  void onErrorAfterClose(oboe::AudioStream* /*stream*/, oboe::Result error) override {
    if (!stop_requested_.load(std::memory_order_acquire)) {
      last_error_.store(static_cast<int32_t>(error), std::memory_order_release);
      stream_error_restart_requested_.store(true, std::memory_order_release);
    }
  }
#endif

 private:
  int32_t openInputStreamForCurrentPreset(bool start_immediately = true) noexcept {
    while (cascade_index_ < preset_cascade_.size()) {
      const int32_t preset = preset_cascade_[cascade_index_];
      active_preset_.store(preset, std::memory_order_release);
      watchdog_.reset();

#if defined(ATELIER_HAS_OBOE)
      oboe::AudioStreamBuilder builder;
      builder.setDirection(oboe::Direction::Input)
          ->setPerformanceMode(oboe::PerformanceMode::LowLatency)
          ->setSharingMode(oboe::SharingMode::Shared)
          ->setFormat(oboe::AudioFormat::Float)
          ->setFormatConversionAllowed(true)
          ->setChannelCount(oboe::ChannelCount::Mono)
          ->setSampleRate(sample_rate_)
          ->setSampleRateConversionQuality(oboe::SampleRateConversionQuality::Best)
          ->setInputPreset(toOboeInputPreset(preset))
          ->setDataCallback(this)
          ->setErrorCallback(this);

      if (preferred_device_id_ > 0) {
        builder.setDeviceId(preferred_device_id_);
      }

      std::shared_ptr<oboe::AudioStream> next_stream;
      oboe::Result res = builder.openStream(next_stream);
      if (res != oboe::Result::OK && preferred_device_id_ > 0) {
        builder.setDeviceId(oboe::kUnspecified);
        res = builder.openStream(next_stream);
      }

      if (res == oboe::Result::OK && next_stream) {
        next_stream->setDelayBeforeCloseMillis(20);
        const int32_t negotiated_sr = next_stream->getSampleRate();
        if (negotiated_sr >= 8000 && negotiated_sr <= 96000) {
          sample_rate_ = negotiated_sr;
        }
        if (!start_immediately) {
          input_stream_ = std::move(next_stream);
          return 0;
        }
        const oboe::Result start_res = next_stream->requestStart();
        if (start_res == oboe::Result::OK) {
          input_stream_ = std::move(next_stream);
          return 0;
        }
        next_stream->close();
      }
      ++cascade_index_;
      fallback_count_.fetch_add(1, std::memory_order_relaxed);
#else
      if (start_immediately) {
        startHostSimCaptureLocked(preset);
      }
      return 0;
#endif
    }
    return -30;
  }

  int32_t startOpenedInputStreamLocked() noexcept {
#if defined(ATELIER_HAS_OBOE)
    if (!input_stream_) {
      return -31;
    }
    const oboe::Result start_res = input_stream_->requestStart();
    if (start_res != oboe::Result::OK) {
      return -32;
    }
    return 0;
#else
    const int32_t preset = active_preset_.load(std::memory_order_relaxed);
    startHostSimCaptureLocked(preset);
    return 0;
#endif
  }

  void closeInputStream() noexcept {
#if defined(ATELIER_HAS_OBOE)
    if (input_stream_) {
      input_stream_->requestStop();
      input_stream_->close();
    }
#else
    stopHostSimCaptureLocked();
#endif
  }

#if !defined(ATELIER_HAS_OBOE)
  void startHostSimCaptureLocked(int32_t preset) noexcept {
    stopHostSimCaptureLocked();
    host_sim_stop_.store(false, std::memory_order_release);
    host_sim_thread_ = std::thread([this, preset]() {
      std::array<float, ATELIER_BLOCK_FRAMES> buf{};
      int64_t sample_idx = 0;
      const double sr = static_cast<double>(sample_rate_);
      while (!host_sim_stop_.load(std::memory_order_acquire) &&
             !stop_requested_.load(std::memory_order_acquire)) {
        const bool sim_silent_bug =
            (preferred_device_id_ == -99 && preset == kPresetUnprocessed);
        if (sim_silent_bug) {
          buf.fill(0.0f);
        } else {
          for (int32_t i = 0; i < ATELIER_BLOCK_FRAMES; ++i) {
            const double t = static_cast<double>(sample_idx++) / sr;
            buf[static_cast<size_t>(i)] =
                static_cast<float>(0.25 * std::sin(atelier::dsp::kTwoPi * 440.0 * t));
          }
        }
        handleCapturedFrames(buf.data(), ATELIER_BLOCK_FRAMES);
        std::this_thread::sleep_for(std::chrono::milliseconds(4));
      }
    });
  }

  void stopHostSimCaptureLocked() noexcept {
    host_sim_stop_.store(true, std::memory_order_release);
    if (host_sim_thread_.joinable()) {
      host_sim_thread_.join();
    }
  }
#endif

  void drainRingToWav() noexcept {
    std::array<float, 2048> drain_buf{};
    while (true) {
      const size_t n = ring_.pop(drain_buf.data(), drain_buf.size());
      if (n == 0) {
        break;
      }
      const int32_t rc = writer_.writeFramesFloat(drain_buf.data(), static_cast<int32_t>(n));
      if (rc != 0) {
        last_error_.store(-50 + rc, std::memory_order_release);
        break;
      }
    }
  }

  void writerSupervisorLoop() noexcept {
    while (!stop_requested_.load(std::memory_order_acquire)) {
      drainRingToWav();

      if (silence_fallback_requested_.exchange(false, std::memory_order_acq_rel)) {
        if (cascade_index_ + 1 < preset_cascade_.size()) {
          closeInputStream();
          ++cascade_index_;
          fallback_count_.fetch_add(1, std::memory_order_relaxed);
          const int32_t rc = openInputStreamForCurrentPreset();
          if (rc != 0) {
            last_error_.store(rc, std::memory_order_release);
          }
        }
      }

      if (stream_error_restart_requested_.exchange(false, std::memory_order_acq_rel)) {
        closeInputStream();
        const int32_t rc = openInputStreamForCurrentPreset();
        if (rc != 0) {
          last_error_.store(rc, std::memory_order_release);
        }
      }

      std::this_thread::sleep_for(std::chrono::milliseconds(5));
    }
    drainRingToWav();
  }

  AtelierRecordStatus snapshotStatusLocked() const noexcept {
    AtelierRecordStatus s{};
    const int64_t frames = captured_frames_.load(std::memory_order_relaxed);
    const int32_t sr = std::max(1, sample_rate_);
    s.is_recording = is_recording_.load(std::memory_order_acquire) ? 1 : 0;
    s.active_input_preset = active_preset_.load(std::memory_order_relaxed);
    s.fallback_count = fallback_count_.load(std::memory_order_relaxed);
    s.sample_rate = sample_rate_;
    s.ring_overruns = ring_overruns_.load(std::memory_order_relaxed);
    s.last_error = last_error_.load(std::memory_order_relaxed);
    s.captured_frames = frames;
    s.input_peak_dbfs = input_peak_dbfs_.load(std::memory_order_relaxed);
    s.input_rms_dbfs = input_rms_dbfs_.load(std::memory_order_relaxed);
    s.duration_sec = static_cast<double>(frames) / static_cast<double>(sr);
    return s;
  }

  std::mutex control_mutex_{};
  std::atomic<bool> is_recording_{false};
  std::atomic<bool> stop_requested_{false};
  std::atomic<bool> silence_fallback_requested_{false};
  std::atomic<bool> stream_error_restart_requested_{false};

  int32_t sample_rate_ = ATELIER_SAMPLE_RATE;
  int32_t preferred_device_id_ = -1;
  std::vector<int32_t> preset_cascade_{};
  size_t cascade_index_ = 0;

  std::atomic<int32_t> active_preset_{kPresetUnprocessed};
  std::atomic<int32_t> fallback_count_{0};
  std::atomic<int32_t> ring_overruns_{0};
  std::atomic<int32_t> last_error_{0};
  std::atomic<int64_t> captured_frames_{0};
  std::atomic<float> input_peak_dbfs_{kMinDbfs};
  std::atomic<float> input_rms_dbfs_{kMinDbfs};

  SpscRingBuffer<float, kRecordRingCapacity> ring_{};
  SilenceWatchdog400ms watchdog_{};
  WavWriter writer_{};
  std::thread writer_thread_{};

#if defined(ATELIER_HAS_OBOE)
  std::shared_ptr<oboe::AudioStream> input_stream_{};
#else
  std::atomic<bool> host_sim_stop_{false};
  std::thread host_sim_thread_{};
#endif
};

// =============================================================================
// Live 48 kHz Playback Engine + Real-Time 8-Stage DSP Preview (Usage::Media)
// Background reader thread streams WAV -> SPSC ring -> Oboe onAudioReady ->
// unified atelier_dsp_process_block() -> Stereo Output!
// =============================================================================
class StudioPlayerEngine
#if defined(ATELIER_HAS_OBOE)
    : public oboe::AudioStreamDataCallback,
      public oboe::AudioStreamErrorCallback
#endif
{
 public:
  StudioPlayerEngine() noexcept = default;
  ~StudioPlayerEngine() noexcept { unload(); }

  StudioPlayerEngine(const StudioPlayerEngine&) = delete;
  StudioPlayerEngine& operator=(const StudioPlayerEngine&) = delete;

  int32_t load(const char* wav_path) noexcept {
    std::lock_guard<std::mutex> lock(control_mutex_);
    stopPlaybackLocked();
    stopFeederThreadLocked();
    reader_.close();
    if (dsp_handle_ != nullptr) {
      atelier_dsp_destroy(dsp_handle_);
      dsp_handle_ = nullptr;
    }

    const int32_t rc = reader_.open(wav_path);
    if (rc != 0) {
      is_loaded_.store(false, std::memory_order_release);
      last_error_.store(rc, std::memory_order_release);
      return rc;
    }

    wav_info_ = reader_.info();
    out_channels_ = 2;

    dsp_handle_ = atelier_dsp_create(wav_info_.sample_rate);
    if (dsp_handle_ == nullptr) {
      reader_.close();
      is_loaded_.store(false, std::memory_order_release);
      return -10;
    }

    const AtelierDspParams cur = params_slot_.readCopy();
    atelier_dsp_set_params(dsp_handle_, &cur);
    last_applied_param_seq_ = 0;

    play_ring_.reset();
    position_frames_.store(0, std::memory_order_release);
    eof_reached_.store(false, std::memory_order_release);
    pending_seek_frame_.store(-1, std::memory_order_release);
    dsp_reset_requested_.store(false, std::memory_order_release);
    last_error_.store(0, std::memory_order_release);
    is_loaded_.store(true, std::memory_order_release);

    feeder_stop_.store(false, std::memory_order_release);
    feeder_thread_ = std::thread(&StudioPlayerEngine::feederLoop, this);
    return 0;
  }

  int32_t setParams(const AtelierDspParams* params) noexcept {
    if (params == nullptr) {
      return -1;
    }
    params_slot_.write(*params);
    return 0;
  }

  int32_t play() noexcept {
    std::lock_guard<std::mutex> lock(control_mutex_);
    if (!is_loaded_.load(std::memory_order_acquire)) {
      return -1;
    }
    if (is_playing_.load(std::memory_order_acquire)) {
      return 0;
    }

    if (position_frames_.load(std::memory_order_acquire) >= wav_info_.total_frames) {
      requestSeekInternal(0);
    }

    for (int i = 0; i < 8 && play_ring_.availableToRead() < 1920 &&
                    !eof_reached_.load(std::memory_order_acquire);
         ++i) {
      std::this_thread::sleep_for(std::chrono::milliseconds(5));
    }

    const int32_t rc = openAndStartOutputStreamLocked();
    if (rc != 0) {
      last_error_.store(rc, std::memory_order_release);
      return rc;
    }
    is_playing_.store(true, std::memory_order_release);
    return 0;
  }

  int32_t pause() noexcept {
    std::lock_guard<std::mutex> lock(control_mutex_);
    stopPlaybackLocked();
    return 0;
  }

  int32_t stop() noexcept {
    std::lock_guard<std::mutex> lock(control_mutex_);
    stopPlaybackLocked();
    if (is_loaded_.load(std::memory_order_acquire)) {
      requestSeekInternal(0);
    }
    return 0;
  }

  int32_t seekFrames(int64_t target_frame) noexcept {
    std::lock_guard<std::mutex> lock(control_mutex_);
    if (!is_loaded_.load(std::memory_order_acquire)) {
      return -1;
    }
    const int64_t clamped = std::clamp<int64_t>(target_frame, 0, wav_info_.total_frames);
    const bool was_playing = is_playing_.load(std::memory_order_acquire);
    if (was_playing) {
      stopPlaybackLocked();
    }
    requestSeekInternal(clamped);
    if (was_playing) {
      const int32_t rc = openAndStartOutputStreamLocked();
      if (rc != 0) {
        return rc;
      }
      is_playing_.store(true, std::memory_order_release);
    }
    return 0;
  }

  void setLooping(bool looping) noexcept {
    is_looping_.store(looping, std::memory_order_release);
  }

  void getStatus(AtelierPlaybackStatus* out_status) const noexcept {
    if (out_status == nullptr) {
      return;
    }
    AtelierPlaybackStatus s{};
    const bool loaded = is_loaded_.load(std::memory_order_acquire);
    const int32_t sr = loaded ? std::max(1, wav_info_.sample_rate) : ATELIER_SAMPLE_RATE;
    const int64_t pos = position_frames_.load(std::memory_order_relaxed);
    const int64_t tot = loaded ? wav_info_.total_frames : 0;

    s.is_loaded = loaded ? 1 : 0;
    s.is_playing = is_playing_.load(std::memory_order_acquire) ? 1 : 0;
    s.is_looping = is_looping_.load(std::memory_order_relaxed) ? 1 : 0;
    s.sample_rate = loaded ? wav_info_.sample_rate : 0;
    s.num_channels = loaded ? out_channels_ : 0;
    s.last_error = last_error_.load(std::memory_order_relaxed);
    s.position_frames = pos;
    s.total_frames = tot;
    s.position_sec = static_cast<double>(pos) / static_cast<double>(sr);
    s.duration_sec = static_cast<double>(tot) / static_cast<double>(sr);

    s.meters.input_peak_dbfs = meter_in_peak_.load(std::memory_order_relaxed);
    s.meters.output_peak_dbfs = meter_out_peak_.load(std::memory_order_relaxed);
    s.meters.rms_dbfs = meter_rms_.load(std::memory_order_relaxed);
    s.meters.momentary_lufs = meter_lufs_.load(std::memory_order_relaxed);
    s.meters.gain_reduction_db = meter_gr_.load(std::memory_order_relaxed);
    s.meters.processed_blocks = meter_blocks_.load(std::memory_order_relaxed);
    *out_status = s;
  }

  void unload() noexcept {
    std::lock_guard<std::mutex> lock(control_mutex_);
    stopPlaybackLocked();
    stopFeederThreadLocked();
    reader_.close();
    if (dsp_handle_ != nullptr) {
      atelier_dsp_destroy(dsp_handle_);
      dsp_handle_ = nullptr;
    }
    is_loaded_.store(false, std::memory_order_release);
    position_frames_.store(0, std::memory_order_release);
  }

  bool renderOutputFrames(float* out_interleaved, int32_t num_frames) noexcept {
    if (out_interleaved == nullptr || num_frames <= 0) {
      return false;
    }

    const int32_t channels = out_channels_;
    if (!is_playing_.load(std::memory_order_acquire) || dsp_handle_ == nullptr) {
      std::memset(out_interleaved, 0, static_cast<size_t>(num_frames * channels) * sizeof(float));
      return false;
    }

    if (dsp_reset_requested_.exchange(false, std::memory_order_acq_rel)) {
      atelier_dsp_reset(dsp_handle_);
    }
    AtelierDspParams next_params{};
    if (params_slot_.tryReadIfUpdated(last_applied_param_seq_, next_params)) {
      atelier_dsp_set_params(dsp_handle_, &next_params);
    }

    int32_t offset = 0;
    bool hit_end = false;
    while (offset < num_frames) {
      const int32_t batch = std::min<int32_t>(ATELIER_BLOCK_FRAMES, num_frames - offset);
      const size_t needed_samples = static_cast<size_t>(batch * channels);
      const size_t popped = play_ring_.pop(cb_in_scratch_.data(), needed_samples);

      if (popped < needed_samples) {
        std::memset(
            cb_in_scratch_.data() + popped, 0, (needed_samples - popped) * sizeof(float));
        if (eof_reached_.load(std::memory_order_acquire) &&
            !is_looping_.load(std::memory_order_relaxed)) {
          hit_end = true;
        }
      }

      atelier_dsp_process_block(
          dsp_handle_,
          cb_in_scratch_.data(),
          out_interleaved + static_cast<size_t>(offset * channels),
          batch,
          channels);

      const int64_t popped_frames = static_cast<int64_t>(popped / static_cast<size_t>(channels));
      int64_t next_pos = position_frames_.load(std::memory_order_relaxed) + popped_frames;
      if (is_looping_.load(std::memory_order_relaxed) && wav_info_.total_frames > 0) {
        next_pos %= wav_info_.total_frames;
      } else if (next_pos > wav_info_.total_frames) {
        next_pos = wav_info_.total_frames;
      }
      position_frames_.store(next_pos, std::memory_order_relaxed);

      offset += batch;
    }

    AtelierDspMeters m{};
    if (atelier_dsp_get_meters(dsp_handle_, &m) == 0) {
      meter_in_peak_.store(m.input_peak_dbfs, std::memory_order_relaxed);
      meter_out_peak_.store(m.output_peak_dbfs, std::memory_order_relaxed);
      meter_rms_.store(m.rms_dbfs, std::memory_order_relaxed);
      meter_lufs_.store(m.momentary_lufs, std::memory_order_relaxed);
      meter_gr_.store(m.gain_reduction_db, std::memory_order_relaxed);
      meter_blocks_.store(m.processed_blocks, std::memory_order_relaxed);
    }

    if (hit_end) {
      is_playing_.store(false, std::memory_order_release);
      return false;
    }
    return true;
  }

#if defined(ATELIER_HAS_OBOE)
  oboe::DataCallbackResult onAudioReady(
      oboe::AudioStream* /*stream*/,
      void* audio_data,
      int32_t num_frames) override {
    const bool keep_going = renderOutputFrames(static_cast<float*>(audio_data), num_frames);
    return keep_going ? oboe::DataCallbackResult::Continue : oboe::DataCallbackResult::Stop;
  }

  void onErrorAfterClose(oboe::AudioStream* /*stream*/, oboe::Result error) override {
    if (is_playing_.load(std::memory_order_acquire)) {
      last_error_.store(static_cast<int32_t>(error), std::memory_order_release);
      is_playing_.store(false, std::memory_order_release);
    }
  }
#endif

 private:
  void requestSeekInternal(int64_t frame_index) noexcept {
    pending_seek_frame_.store(frame_index, std::memory_order_release);
    for (int i = 0; i < 40 && pending_seek_frame_.load(std::memory_order_acquire) >= 0; ++i) {
      std::this_thread::sleep_for(std::chrono::milliseconds(2));
    }
    position_frames_.store(frame_index, std::memory_order_release);
    dsp_reset_requested_.store(true, std::memory_order_release);
  }

  void feederLoop() noexcept {
    std::array<float, 2048 * ATELIER_MAX_CHANNELS> read_buf{};

    while (!feeder_stop_.load(std::memory_order_acquire)) {
      const int64_t seek_req = pending_seek_frame_.load(std::memory_order_acquire);
      if (seek_req >= 0) {
        play_ring_.reset();
        reader_.seekToFrame(seek_req);
        eof_reached_.store(false, std::memory_order_release);
        pending_seek_frame_.store(-1, std::memory_order_release);
      }

      const size_t free_samples = play_ring_.availableToWrite();
      const size_t ch = static_cast<size_t>(out_channels_);
      const int32_t max_frames =
          static_cast<int32_t>(std::min<size_t>(free_samples / ch, 2048));

      if (max_frames < 256) {
        std::this_thread::sleep_for(std::chrono::milliseconds(3));
        continue;
      }

      const int32_t got = reader_.readFramesFloat(read_buf.data(), max_frames, out_channels_);
      if (got > 0) {
        play_ring_.push(read_buf.data(), static_cast<size_t>(got) * ch);
      } else if (got == 0) {
        if (is_looping_.load(std::memory_order_acquire) && wav_info_.total_frames > 0) {
          reader_.seekToFrame(0);
        } else {
          eof_reached_.store(true, std::memory_order_release);
          std::this_thread::sleep_for(std::chrono::milliseconds(6));
        }
      } else {
        last_error_.store(-60, std::memory_order_release);
        eof_reached_.store(true, std::memory_order_release);
        std::this_thread::sleep_for(std::chrono::milliseconds(10));
      }
    }
  }

  void stopFeederThreadLocked() noexcept {
    feeder_stop_.store(true, std::memory_order_release);
    if (feeder_thread_.joinable()) {
      feeder_thread_.join();
    }
  }

  int32_t openAndStartOutputStreamLocked() noexcept {
#if defined(ATELIER_HAS_OBOE)
    oboe::AudioStreamBuilder builder;
    builder.setDirection(oboe::Direction::Output)
        ->setUsage(oboe::Usage::Media)
        ->setContentType(oboe::ContentType::Music)
        ->setPerformanceMode(oboe::PerformanceMode::LowLatency)
        ->setSharingMode(oboe::SharingMode::Shared)
        ->setFormat(oboe::AudioFormat::Float)
        ->setFormatConversionAllowed(true)
        ->setChannelCount(oboe::ChannelCount::Stereo)
        ->setSampleRate(wav_info_.sample_rate)
        ->setSampleRateConversionQuality(oboe::SampleRateConversionQuality::Best)
        ->setDataCallback(this)
        ->setErrorCallback(this);

    std::shared_ptr<oboe::AudioStream> next_stream;
    const oboe::Result res = builder.openStream(next_stream);
    if (res != oboe::Result::OK || !next_stream) {
      return -70;
    }
    next_stream->setDelayBeforeCloseMillis(20);
    is_playing_.store(true, std::memory_order_release);
    const oboe::Result start_res = next_stream->requestStart();
    if (start_res != oboe::Result::OK) {
      is_playing_.store(false, std::memory_order_release);
      next_stream->close();
      return -71;
    }
    output_stream_ = std::move(next_stream);
    return 0;
#else
    is_playing_.store(true, std::memory_order_release);
    host_play_stop_.store(false, std::memory_order_release);
    host_play_thread_ = std::thread([this]() {
      std::array<float, ATELIER_BLOCK_FRAMES * ATELIER_MAX_CHANNELS> sink{};
      while (!host_play_stop_.load(std::memory_order_acquire) &&
             is_playing_.load(std::memory_order_acquire)) {
        if (!renderOutputFrames(sink.data(), ATELIER_BLOCK_FRAMES)) {
          break;
        }
        std::this_thread::sleep_for(std::chrono::milliseconds(2));
      }
    });
    return 0;
#endif
  }

  void stopPlaybackLocked() noexcept {
    is_playing_.store(false, std::memory_order_release);
#if defined(ATELIER_HAS_OBOE)
    if (output_stream_) {
      output_stream_->requestStop();
      output_stream_->close();
    }
#else
    host_play_stop_.store(true, std::memory_order_release);
    if (host_play_thread_.joinable()) {
      host_play_thread_.join();
    }
#endif
  }

  std::mutex control_mutex_{};
  std::atomic<bool> is_loaded_{false};
  std::atomic<bool> is_playing_{false};
  std::atomic<bool> is_looping_{false};
  std::atomic<bool> eof_reached_{false};
  std::atomic<bool> feeder_stop_{false};
  std::atomic<bool> dsp_reset_requested_{false};
  std::atomic<int64_t> pending_seek_frame_{-1};
  std::atomic<int64_t> position_frames_{0};
  std::atomic<int32_t> last_error_{0};

  std::atomic<float> meter_in_peak_{kMinDbfs};
  std::atomic<float> meter_out_peak_{kMinDbfs};
  std::atomic<float> meter_rms_{kMinDbfs};
  std::atomic<float> meter_lufs_{kMinDbfs};
  std::atomic<float> meter_gr_{0.0f};
  std::atomic<int32_t> meter_blocks_{0};

  AtelierWavInfo wav_info_{};
  int32_t out_channels_ = 2;
  WavReader reader_{};
  AtelierDspHandle* dsp_handle_ = nullptr;
  LockFreeParamsSlot params_slot_{};
  uint64_t last_applied_param_seq_ = 0;

  SpscRingBuffer<float, kPlayRingCapacity> play_ring_{};
  std::array<float, ATELIER_BLOCK_FRAMES * ATELIER_MAX_CHANNELS> cb_in_scratch_{};
  std::thread feeder_thread_{};

#if defined(ATELIER_HAS_OBOE)
  std::shared_ptr<oboe::AudioStream> output_stream_{};
#else
  std::atomic<bool> host_play_stop_{false};
  std::thread host_play_thread_{};
#endif
};

StudioRecorderEngine& recorderSingleton() noexcept {
  static StudioRecorderEngine instance;
  return instance;
}

StudioPlayerEngine& playerSingleton() noexcept {
  static StudioPlayerEngine instance;
  return instance;
}

}  // namespace
}  // namespace atelier::audio

extern "C" {

ATELIER_API int32_t atelier_audio_has_oboe(void) {
#if defined(ATELIER_HAS_OBOE)
  return 1;
#else
  return 0;
#endif
}

ATELIER_API int32_t atelier_recorder_start(
    const char* output_wav_path,
    int32_t preferred_device_id,
    const int32_t* preset_cascade,
    int32_t cascade_len,
    int32_t target_sample_rate) {
  return atelier::audio::recorderSingleton().start(
      output_wav_path, preferred_device_id, preset_cascade, cascade_len, target_sample_rate);
}

ATELIER_API int32_t atelier_recorder_stop(AtelierRecordStatus* out_final_status) {
  return atelier::audio::recorderSingleton().stop(out_final_status);
}

ATELIER_API int32_t atelier_recorder_get_status(AtelierRecordStatus* out_status) {
  if (out_status == nullptr) {
    return -1;
  }
  atelier::audio::recorderSingleton().getStatus(out_status);
  return 0;
}

ATELIER_API int32_t atelier_player_load(const char* wav_path) {
  return atelier::audio::playerSingleton().load(wav_path);
}

ATELIER_API int32_t atelier_player_set_params(const AtelierDspParams* params) {
  return atelier::audio::playerSingleton().setParams(params);
}

ATELIER_API int32_t atelier_player_play(void) {
  return atelier::audio::playerSingleton().play();
}

ATELIER_API int32_t atelier_player_pause(void) {
  return atelier::audio::playerSingleton().pause();
}

ATELIER_API int32_t atelier_player_stop(void) {
  return atelier::audio::playerSingleton().stop();
}

ATELIER_API int32_t atelier_player_seek_frames(int64_t target_frame) {
  return atelier::audio::playerSingleton().seekFrames(target_frame);
}

ATELIER_API int32_t atelier_player_set_looping(int32_t looping) {
  atelier::audio::playerSingleton().setLooping(looping != 0);
  return 0;
}

ATELIER_API int32_t atelier_player_get_status(AtelierPlaybackStatus* out_status) {
  if (out_status == nullptr) {
    return -1;
  }
  atelier::audio::playerSingleton().getStatus(out_status);
  return 0;
}

ATELIER_API void atelier_player_unload(void) {
  atelier::audio::playerSingleton().unload();
}

}  // extern "C"
