#ifndef ATELIER_DSP_SPSC_RING_HPP
#define ATELIER_DSP_SPSC_RING_HPP

#include "atelier_dsp.h"
#include "dsp_biquad.hpp"

#include <algorithm>
#include <array>
#include <atomic>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <mutex>

namespace atelier::rt {

// =============================================================================
// Lock-Free Single-Producer Single-Consumer (SPSC) Ring Buffer
// Power-of-two capacity with strict acquire/release memory ordering.
// Safe for zero-allocation, zero-mutex Oboe onAudioReady() callbacks.
// =============================================================================
template <typename T, size_t kCapacity>
class SpscRingBuffer {
 public:
  static_assert((kCapacity & (kCapacity - 1)) == 0 && kCapacity >= 64,
                "SpscRingBuffer capacity must be a power of two >= 64.");

  void reset() noexcept {
    read_pos_.store(0, std::memory_order_relaxed);
    write_pos_.store(0, std::memory_order_release);
  }

  inline size_t capacity() const noexcept { return kCapacity; }

  inline size_t availableToRead() const noexcept {
    const size_t w = write_pos_.load(std::memory_order_acquire);
    const size_t r = read_pos_.load(std::memory_order_relaxed);
    return w - r;
  }

  inline size_t availableToWrite() const noexcept {
    const size_t r = read_pos_.load(std::memory_order_acquire);
    const size_t w = write_pos_.load(std::memory_order_relaxed);
    return kCapacity - (w - r);
  }

  /* Producer thread only: returns actual number of elements written. */
  size_t push(const T* src, size_t count) noexcept {
    if (src == nullptr || count == 0) {
      return 0;
    }
    const size_t w = write_pos_.load(std::memory_order_relaxed);
    const size_t r = read_pos_.load(std::memory_order_acquire);
    const size_t free_space = kCapacity - (w - r);
    const size_t to_write = std::min(count, free_space);
    if (to_write == 0) {
      return 0;
    }

    const size_t idx = w & kMask;
    const size_t first_part = std::min(to_write, kCapacity - idx);
    std::memcpy(buffer_.data() + idx, src, first_part * sizeof(T));
    const size_t second_part = to_write - first_part;
    if (second_part > 0) {
      std::memcpy(buffer_.data(), src + first_part, second_part * sizeof(T));
    }

    write_pos_.store(w + to_write, std::memory_order_release);
    return to_write;
  }

  /* Consumer thread only: returns actual number of elements popped. */
  size_t pop(T* dst, size_t count) noexcept {
    if (dst == nullptr || count == 0) {
      return 0;
    }
    const size_t r = read_pos_.load(std::memory_order_relaxed);
    const size_t w = write_pos_.load(std::memory_order_acquire);
    const size_t avail = w - r;
    const size_t to_read = std::min(count, avail);
    if (to_read == 0) {
      return 0;
    }

    const size_t idx = r & kMask;
    const size_t first_part = std::min(to_read, kCapacity - idx);
    std::memcpy(dst, buffer_.data() + idx, first_part * sizeof(T));
    const size_t second_part = to_read - first_part;
    if (second_part > 0) {
      std::memcpy(dst + first_part, buffer_.data(), second_part * sizeof(T));
    }

    read_pos_.store(r + to_read, std::memory_order_release);
    return to_read;
  }

 private:
  static constexpr size_t kMask = kCapacity - 1;
  alignas(64) std::atomic<size_t> write_pos_{0};
  alignas(64) std::atomic<size_t> read_pos_{0};
  std::array<T, kCapacity> buffer_{};
};

// =============================================================================
// 400 ms Digital Silence Watchdog (RMS < -90 dBFS OEM-Bug Guard)
// Protects against Android OEM ROMs where InputPreset::Unprocessed returns
// pure digital zeros by triggering automatic cascade fallback after 400 ms.
// =============================================================================
class SilenceWatchdog400ms {
 public:
  void configure(int32_t sample_rate, double window_ms = 400.0, double floor_dbfs = -90.0) noexcept {
    const int32_t sr = std::clamp(sample_rate, 8000, 192000);
    window_frames_ = static_cast<int64_t>(std::llround((window_ms * 0.001) * sr));
    const double lin = atelier::dsp::dbToLinear(floor_dbfs);
    rms_sq_threshold_ = lin * lin;
    reset();
  }

  void reset() noexcept {
    accum_frames_ = 0;
    accum_sum_sq_ = 0.0;
    resolved_ = false;
    digital_silence_detected_ = false;
  }

  /* Real-time callback feed: returns true on the exact block where 400 ms silence triggers. */
  bool feedBlock(const float* samples, int32_t num_frames) noexcept {
    if (resolved_ || samples == nullptr || num_frames <= 0) {
      return false;
    }

    double sum_sq = 0.0;
    for (int32_t i = 0; i < num_frames; ++i) {
      const double x = std::isfinite(samples[i]) ? static_cast<double>(samples[i]) : 0.0;
      sum_sq += x * x;
    }
    accum_sum_sq_ += sum_sq;
    accum_frames_ += num_frames;

    if (accum_frames_ < window_frames_) {
      return false;
    }

    const double mean_sq = accum_sum_sq_ / static_cast<double>(std::max<int64_t>(1, accum_frames_));
    resolved_ = true;
    if (mean_sq < rms_sq_threshold_) {
      digital_silence_detected_ = true;
      return true;
    }
    digital_silence_detected_ = false;
    return false;
  }

  bool isResolved() const noexcept { return resolved_; }
  bool silenceDetected() const noexcept { return digital_silence_detected_; }

 private:
  int64_t window_frames_ = 19200;  // 400 ms @ 48 kHz
  double rms_sq_threshold_ = 1e-9; // -90 dBFS squared
  int64_t accum_frames_ = 0;
  double accum_sum_sq_ = 0.0;
  bool resolved_ = false;
  bool digital_silence_detected_ = false;
};

// =============================================================================
// Wait-Free SeqLock Parameter Handoff (Dart UI Thread -> Real-Time Audio Thread)
// Real-time reader NEVER blocks, NEVER locks, and NEVER observes a torn struct.
// =============================================================================
class LockFreeParamsSlot {
 public:
  LockFreeParamsSlot() noexcept {
    atelier_dsp_default_params(&slot_);
  }

  void write(const AtelierDspParams& next) noexcept {
    std::lock_guard<std::mutex> lock(writer_mutex_);
    const uint64_t s = seq_.load(std::memory_order_relaxed);
    seq_.store(s + 1, std::memory_order_release);
    std::atomic_thread_fence(std::memory_order_acq_rel);
    slot_ = next;
    std::atomic_thread_fence(std::memory_order_release);
    seq_.store(s + 2, std::memory_order_release);
  }

  bool tryReadIfUpdated(uint64_t& last_seen_seq, AtelierDspParams& out_params) const noexcept {
    const uint64_t s1 = seq_.load(std::memory_order_acquire);
    if ((s1 & 1ULL) != 0ULL || s1 == last_seen_seq) {
      return false;
    }

    AtelierDspParams copy = slot_;
    std::atomic_thread_fence(std::memory_order_acquire);
    const uint64_t s2 = seq_.load(std::memory_order_acquire);
    if (s1 != s2) {
      return false;
    }

    out_params = copy;
    last_seen_seq = s1;
    return true;
  }

  AtelierDspParams readCopy() const noexcept {
    std::lock_guard<std::mutex> lock(writer_mutex_);
    return slot_;
  }

 private:
  mutable std::mutex writer_mutex_{};
  alignas(64) std::atomic<uint64_t> seq_{0};
  AtelierDspParams slot_{};
};

}  // namespace atelier::rt

#endif  // ATELIER_DSP_SPSC_RING_HPP
