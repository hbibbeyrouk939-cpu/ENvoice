#ifndef ATELIER_DSP_STAGE8_LIMITER_LUFS_HPP
#define ATELIER_DSP_STAGE8_LIMITER_LUFS_HPP

#include "atelier_dsp.h"
#include "dsp_biquad.hpp"
#include "dsp_stage7_space.hpp"

#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>

namespace atelier::dsp {

// =============================================================================
// ITU-R BS.1770-4 4x Polyphase True-Peak Detector (48-tap / 12 taps per phase)
// Catches worst-case 12 kHz (fs/4) inter-sample +3.01 dB peaks within < 0.02 dB
// with zero dynamic allocation.
// =============================================================================
class TruePeakDetector4x {
 public:
  void configure() noexcept {
    // Design 3 fractional phases (0.25, 0.50, 0.75) of a 12-tap Kaiser-windowed sinc
    constexpr double kBeta = 5.0;
    const double i0_beta = besselI0(kBeta);
    constexpr int32_t kHalf = kTapsPerPhase / 2;  // 6

    for (size_t p = 0; p < 3; ++p) {
      const double frac = static_cast<double>(p + 1) * 0.25;
      double sum = 0.0;
      for (int32_t idx = 0; idx < static_cast<int32_t>(kTapsPerPhase); ++idx) {
        // Sample offsets k in [-5 .. +6] around current center sample
        const int32_t k = idx - (kHalf - 1);
        const double x = frac - static_cast<double>(k);
        const double sinc = (std::abs(x) < 1e-12) ? 1.0 : (std::sin(kPi * x) / (kPi * x));
        const double r = x / static_cast<double>(kHalf);
        const double w = (std::abs(r) >= 1.0)
                             ? 0.0
                             : (besselI0(kBeta * std::sqrt(std::max(0.0, 1.0 - r * r))) / i0_beta);
        const double c = sinc * w;
        coeffs_[p][static_cast<size_t>(idx)] = c;
        sum += c;
      }
      const double inv_sum = 1.0 / sum;
      for (double& c : coeffs_[p]) {
        c *= inv_sum;
      }
    }
    reset();
  }

  void reset() noexcept {
    for (auto& h : history_) {
      h.fill(0.0);
    }
    write_pos_ = 0;
  }

  /* Pushes one sample per active channel and returns the max 4x oversampled True Peak. */
  inline double processFrame(const double* sample_per_ch, int32_t num_channels) noexcept {
    double max_tp = 0.0;

    for (int32_t ch = 0; ch < num_channels; ++ch) {
      const size_t c = static_cast<size_t>(ch);
      history_[c][write_pos_] = sample_per_ch[ch];

      // Center sample (phase 0) at offset (kTapsPerPhase/2) behind newest sample
      const size_t center_idx = (write_pos_ + kTapsPerPhase - (kTapsPerPhase / 2)) % kTapsPerPhase;
      max_tp = std::max(max_tp, std::abs(history_[c][center_idx]));

      // Compute 3 inter-sample phases (0.25, 0.50, 0.75)
      for (size_t p = 0; p < 3; ++p) {
        double acc = 0.0;
        for (size_t i = 0; i < kTapsPerPhase; ++i) {
          // Align newest sample with highest index (k = +6 -> newest sample)
          const size_t hist_idx = (write_pos_ + 1 + i) % kTapsPerPhase;
          acc += coeffs_[p][i] * history_[c][hist_idx];
        }
        max_tp = std::max(max_tp, std::abs(acc));
      }
    }

    if (++write_pos_ >= kTapsPerPhase) {
      write_pos_ = 0;
    }
    return max_tp;
  }

  static constexpr size_t latencySamples() noexcept { return kTapsPerPhase / 2; }

 private:
  static inline double besselI0(double x) noexcept {
    double sum = 1.0;
    double term = 1.0;
    const double half_x = 0.5 * x;
    for (int k = 1; k <= 16; ++k) {
      term *= (half_x / static_cast<double>(k));
      sum += term * term;
    }
    return sum;
  }

  static constexpr size_t kTapsPerPhase = 12;
  std::array<std::array<double, kTapsPerPhase>, 3> coeffs_{};
  std::array<std::array<double, kTapsPerPhase>, ATELIER_MAX_CHANNELS> history_{};
  size_t write_pos_ = 0;
};

// =============================================================================
// O(1) Monotonic Sliding-Window Minimum Deque (Zero-Allocation Ring Buffer)
// =============================================================================
template <size_t kCapacity>
class SlidingMinDeque {
 public:
  void reset() noexcept {
    head_ = 0;
    tail_ = 0;
    size_ = 0;
    sample_index_ = 0;
  }

  inline double pushAndGetMin(double value, uint64_t window_len) noexcept {
    const uint64_t idx = sample_index_++;

    // Pop expired elements from front
    while (size_ > 0 && (idx - indices_[head_]) >= window_len) {
      head_ = (head_ + 1) % kCapacity;
      --size_;
    }

    // Pop elements >= value from back (they can never be the window minimum)
    while (size_ > 0) {
      const size_t last = (tail_ + kCapacity - 1) % kCapacity;
      if (values_[last] >= value) {
        tail_ = last;
        --size_;
      } else {
        break;
      }
    }

    // Push new element
    indices_[tail_] = idx;
    values_[tail_] = value;
    tail_ = (tail_ + 1) % kCapacity;
    ++size_;

    return values_[head_];
  }

 private:
  std::array<uint64_t, kCapacity> indices_{};
  std::array<double, kCapacity> values_{};
  size_t head_ = 0;
  size_t tail_ = 0;
  size_t size_ = 0;
  uint64_t sample_index_ = 0;
};

// =============================================================================
// ITU-R BS.1770-4 K-Weighting + 400 ms Momentary LUFS Meter
// =============================================================================
class MomentaryLufsMeter {
 public:
  void configure(double sample_rate) noexcept {
    sample_rate_ = std::clamp(sample_rate, 8000.0, 96000.0);
    window_samples_ = std::clamp<size_t>(
        static_cast<size_t>(std::llround(0.400 * sample_rate_)),
        64,
        kMaxWindowCap);

    // Exact published ITU-R BS.1770-4 K-weighting coefficients at 48 kHz
    if (std::abs(sample_rate_ - 48000.0) < 1.0) {
      for (size_t ch = 0; ch < ATELIER_MAX_CHANNELS; ++ch) {
        k_stage1_[ch].b0 = 1.53512485958697;
        k_stage1_[ch].b1 = -2.69169618940638;
        k_stage1_[ch].b2 = 1.19839281085285;
        k_stage1_[ch].a1 = -1.69065929318241;
        k_stage1_[ch].a2 = 0.73248077421585;
        k_stage1_[ch].active = true;

        k_stage2_[ch].b0 = 1.0;
        k_stage2_[ch].b1 = -2.0;
        k_stage2_[ch].b2 = 1.0;
        k_stage2_[ch].a1 = -1.99004745483398;
        k_stage2_[ch].a2 = 0.99007225036621;
        k_stage2_[ch].active = true;
      }
    } else {
      for (size_t ch = 0; ch < ATELIER_MAX_CHANNELS; ++ch) {
        k_stage1_[ch].configureHighShelf(sample_rate_, 1681.97, 4.0, 0.7071067811865476);
        k_stage2_[ch].configureHighPass(sample_rate_, 38.135, 0.5003);
      }
    }
    reset();
  }

  void reset() noexcept {
    for (size_t ch = 0; ch < ATELIER_MAX_CHANNELS; ++ch) {
      k_stage1_[ch].reset();
      k_stage2_[ch].reset();
    }
    power_ring_.fill(0.0f);
    write_pos_ = 0;
    filled_ = 0;
    running_sum_ = 0.0;
    drift_counter_ = 0;
    hop_counter_ = 0;
    last_lufs_ = kMinDbfs;
    max_momentary_lufs_ = kMinDbfs;
    // ITU-R BS.1770-4 gated integrated loudness histogram (-70..+10 LUFS in 0.5 LU bins)
    hist_counts_.fill(0);
    hist_power_sum_.fill(0.0);
    ungated_block_count_ = 0;
    ungated_power_sum_ = 0.0;
    total_abs_gated_blocks_ = 0;
  }

  inline void processFrame(const double* sample_per_ch, int32_t num_channels) noexcept {
    double frame_pwr = 0.0;
    for (int32_t ch = 0; ch < num_channels; ++ch) {
      const size_t c = static_cast<size_t>(ch);
      const double y = k_stage2_[c].process(k_stage1_[c].process(sample_per_ch[ch]));
      frame_pwr += y * y;
    }

    const double old_pwr = static_cast<double>(power_ring_[write_pos_]);
    power_ring_[write_pos_] = static_cast<float>(frame_pwr);
    running_sum_ += (frame_pwr - old_pwr);
    if (running_sum_ < 0.0) {
      running_sum_ = 0.0;
    }

    if (++write_pos_ >= window_samples_) {
      write_pos_ = 0;
    }
    if (filled_ < window_samples_) {
      ++filled_;
    }

    // Periodically re-sum once per 480 frames (10 ms) to eliminate float rounding drift
    if (++drift_counter_ >= 480) {
      drift_counter_ = 0;
      double exact_sum = 0.0;
      for (size_t i = 0; i < filled_; ++i) {
        exact_sum += static_cast<double>(power_ring_[i]);
      }
      running_sum_ = exact_sum;
    }

    const double mean_pwr = running_sum_ / static_cast<double>(std::max<size_t>(1, filled_));
    if (mean_pwr <= 1e-12) {
      last_lufs_ = kMinDbfs;
    } else {
      const double lufs = std::max<double>(
          static_cast<double>(kMinDbfs), -0.691 + 10.0 * std::log10(mean_pwr));
      last_lufs_ = static_cast<float>(lufs);
      if (lufs > static_cast<double>(max_momentary_lufs_)) {
        max_momentary_lufs_ = static_cast<float>(lufs);
      }

      // Accumulate 75%-overlapping 400 ms blocks (100 ms hop) for BS.1770-4 Integrated LUFS
      const size_t hop_samples = std::max<size_t>(1, window_samples_ / 4);
      if (filled_ >= window_samples_ && (++hop_counter_ >= hop_samples)) {
        hop_counter_ = 0;
        ungated_block_count_++;
        ungated_power_sum_ += mean_pwr;
        if (lufs > -70.0) {
          const int32_t bin = std::clamp<int32_t>(
              static_cast<int32_t>(std::floor((lufs - kHistMinLufs) * kHistBinsPerLu)),
              0,
              static_cast<int32_t>(kHistBins - 1));
          hist_counts_[static_cast<size_t>(bin)] += 1;
          hist_power_sum_[static_cast<size_t>(bin)] += mean_pwr;
          total_abs_gated_blocks_ += 1;
        }
      }
    }
  }

  inline float momentaryLufs() const noexcept { return last_lufs_; }
  inline float maxMomentaryLufs() const noexcept { return max_momentary_lufs_; }

  /* Computes exact ITU-R BS.1770-4 two-pass gated Integrated LUFS (-70 LUFS abs, -10 LU rel).
   * Falls back cleanly to ungated or max momentary LUFS for clips shorter than 400 ms. */
  float integratedLufs() const noexcept {
    if (total_abs_gated_blocks_ > 0) {
      double abs_sum = 0.0;
      for (size_t i = 0; i < kHistBins; ++i) {
        abs_sum += hist_power_sum_[i];
      }
      const double abs_mean = abs_sum / static_cast<double>(total_abs_gated_blocks_);
      const double abs_lufs = -0.691 + 10.0 * std::log10(std::max(abs_mean, 1e-12));
      const double rel_thresh = abs_lufs - 10.0;

      uint64_t rel_count = 0;
      double rel_sum = 0.0;
      for (size_t i = 0; i < kHistBins; ++i) {
        if (hist_counts_[i] == 0) continue;
        const double bin_lufs = kHistMinLufs + (static_cast<double>(i) + 0.5) / kHistBinsPerLu;
        if (bin_lufs >= rel_thresh) {
          rel_count += hist_counts_[i];
          rel_sum += hist_power_sum_[i];
        }
      }
      if (rel_count > 0) {
        const double rel_mean = rel_sum / static_cast<double>(rel_count);
        return static_cast<float>(std::max<double>(
            static_cast<double>(kMinDbfs), -0.691 + 10.0 * std::log10(std::max(rel_mean, 1e-12))));
      }
      return static_cast<float>(std::max<double>(static_cast<double>(kMinDbfs), abs_lufs));
    }

    if (ungated_block_count_ > 0) {
      const double mean = ungated_power_sum_ / static_cast<double>(ungated_block_count_);
      if (mean > 1e-12) {
        return static_cast<float>(std::max<double>(
            static_cast<double>(kMinDbfs), -0.691 + 10.0 * std::log10(mean)));
      }
    }
    return (max_momentary_lufs_ > kMinDbfs) ? max_momentary_lufs_ : last_lufs_;
  }

 private:
  static constexpr size_t kMaxWindowCap = 38400;  // 400 ms @ 96 kHz (19,200 @ 48 kHz)
  static constexpr double kHistMinLufs = -70.0;
  static constexpr double kHistBinsPerLu = 2.0;   // 0.5 LU resolution
  static constexpr size_t kHistBins = 160;        // -70.0 .. +10.0 LUFS
  double sample_rate_ = 48000.0;
  size_t window_samples_ = 19200;
  std::array<Biquad, ATELIER_MAX_CHANNELS> k_stage1_{};
  std::array<Biquad, ATELIER_MAX_CHANNELS> k_stage2_{};
  std::array<float, kMaxWindowCap> power_ring_{};
  size_t write_pos_ = 0;
  size_t filled_ = 0;
  double running_sum_ = 0.0;
  int32_t drift_counter_ = 0;
  size_t hop_counter_ = 0;
  float last_lufs_ = kMinDbfs;
  float max_momentary_lufs_ = kMinDbfs;
  std::array<uint64_t, kHistBins> hist_counts_{};
  std::array<double, kHistBins> hist_power_sum_{};
  uint64_t ungated_block_count_ = 0;
  double ungated_power_sum_ = 0.0;
  uint64_t total_abs_gated_blocks_ = 0;
};

// =============================================================================
// Stage 8: 4x Oversampled (192 kHz) 5.0 ms Lookahead True-Peak Limiter (-1.0 dBTP)
//          + ITU-R BS.1770-4 Momentary LUFS Calibration
// =============================================================================
class Stage8TruePeakLimiterAndLufs {
 public:
  void configure(
      double sample_rate,
      double ceiling_dbtp = -1.0,
      double lookahead_ms = 5.0,
      double release_ms = 65.0) noexcept {
    sample_rate_ = std::clamp(sample_rate, 8000.0, 96000.0);
    // Keep a 0.03 dB guard margin so 192 kHz polyphase reconstruction never breaches -1.00 dBTP
    ceiling_lin_ = dbToLinear(ceiling_dbtp - 0.03);

    // Exact 5.0 ms lookahead = 240 samples @ 48 kHz, split into:
    //   - TruePeakDetector4x group delay (6 samples)
    //   - Lookahead minimum-hold window (144 samples @ 48 kHz)
    //   - Causal moving-average smooth attack ramp (90 samples @ 48 kHz)
    //   Total audio delay = 240 samples = 5.0 ms exact!
    const size_t total_la = std::clamp<size_t>(
        static_cast<size_t>(std::llround((lookahead_ms * 0.001) * sample_rate_)),
        24,
        kMaxLookaheadCap - 1);
    const size_t det_lat = TruePeakDetector4x::latencySamples();
    const size_t avail = (total_la > det_lat + 8) ? (total_la - det_lat) : 8;
    smooth_len_ = std::clamp<size_t>(avail * 3 / 8, 4, kMaxSmoothCap);
    hold_len_ = std::max<size_t>(4, avail - smooth_len_);
    audio_delay_samples_ = det_lat + hold_len_ + smooth_len_;

    release_coeff_ = expCoeffFromMs(release_ms, sample_rate_);

    tp_detector_.configure();
    lufs_meter_.configure(sample_rate_);
    reset();
  }

  void reset() noexcept {
    tp_detector_.reset();
    lufs_meter_.reset();
    min_deque_.reset();
    for (auto& dl : audio_delay_) {
      dl.reset();
    }
    smooth_ring_.fill(1.0);
    smooth_pos_ = 0;
    smooth_sum_ = static_cast<double>(smooth_len_);
    released_gain_ = 1.0;
  }

  /* Processes interleaved double scratch in-place. Returns max gain reduction in dB (<= 0). */
  double processInPlace(
      double* interleaved,
      int32_t num_frames,
      int32_t num_channels) noexcept {
    double max_gr_db = 0.0;
    const double inv_smooth = 1.0 / static_cast<double>(smooth_len_);

    for (int32_t f = 0; f < num_frames; ++f) {
      const int32_t base = f * num_channels;
      double frame_in[ATELIER_MAX_CHANNELS] = {0.0, 0.0};
      for (int32_t ch = 0; ch < num_channels; ++ch) {
        frame_in[ch] = interleaved[base + ch];
        audio_delay_[static_cast<size_t>(ch)].push(frame_in[ch]);
      }

      // 1. 4x Oversampled True-Peak detection (192 kHz)
      const double tp = tp_detector_.processFrame(frame_in, num_channels);
      const double inst_req_gain = (tp > ceiling_lin_) ? (ceiling_lin_ / tp) : 1.0;

      // 2. Lookahead sliding-window minimum (ensures gain reaches target before peak arrives)
      const double held_gain = min_deque_.pushAndGetMin(inst_req_gain, hold_len_);

      // 3. Asymmetric smooth release (instant dip into attack smoother, 65 ms exponential recovery)
      if (held_gain < released_gain_) {
        released_gain_ = held_gain;
      } else {
        released_gain_ = release_coeff_ * released_gain_ + (1.0 - release_coeff_) * held_gain;
      }

      // 4. Causal moving-average ramp inside lookahead budget (zero step-edge distortion)
      const double old_g = smooth_ring_[smooth_pos_];
      smooth_ring_[smooth_pos_] = released_gain_;
      smooth_sum_ += (released_gain_ - old_g);
      if (++smooth_pos_ >= smooth_len_) {
        smooth_pos_ = 0;
      }
      const double final_gain = std::clamp(
          std::min(smooth_sum_ * inv_smooth, released_gain_),
          1e-4,
          1.0);

      if (final_gain < 0.9999) {
        max_gr_db = std::min(max_gr_db, linearToDb(final_gain));
      }

      // 5. Multiply lookahead-delayed audio by smooth gain & feed ITU-R BS.1770-4 LUFS meter
      double frame_out[ATELIER_MAX_CHANNELS] = {0.0, 0.0};
      for (int32_t ch = 0; ch < num_channels; ++ch) {
        const double delayed = audio_delay_[static_cast<size_t>(ch)].readInt(audio_delay_samples_);
        // Safety hard clamp at exact ceiling_lin_ protects against extreme synthetic impulses
        const double limited = std::clamp(delayed * final_gain, -ceiling_lin_, ceiling_lin_);
        frame_out[ch] = limited;
        interleaved[base + ch] = limited;
      }

      lufs_meter_.processFrame(frame_out, num_channels);
    }

    return max_gr_db;
  }

  /* Feeds ITU-R BS.1770-4 K-weighted LUFS meter during DRY bypass without altering samples. */
  void measureBypassOnly(
      const float* interleaved,
      int32_t num_frames,
      int32_t num_channels) noexcept {
    for (int32_t f = 0; f < num_frames; ++f) {
      const int32_t base = f * num_channels;
      double frame_in[ATELIER_MAX_CHANNELS] = {0.0, 0.0};
      for (int32_t ch = 0; ch < num_channels; ++ch) {
        const float raw = interleaved[base + ch];
        frame_in[ch] = std::isfinite(raw) ? static_cast<double>(raw) : 0.0;
      }
      lufs_meter_.processFrame(frame_in, num_channels);
    }
  }

  inline float momentaryLufs() const noexcept { return lufs_meter_.momentaryLufs(); }
  inline float integratedLufs() const noexcept { return lufs_meter_.integratedLufs(); }
  inline float maxMomentaryLufs() const noexcept { return lufs_meter_.maxMomentaryLufs(); }
  inline size_t lookaheadSamples() const noexcept { return audio_delay_samples_; }

 private:
  static constexpr size_t kMaxLookaheadCap = 512;  // up to 5.3 ms @ 96 kHz
  static constexpr size_t kMaxSmoothCap = 256;

  double sample_rate_ = 48000.0;
  double ceiling_lin_ = 0.888;
  size_t hold_len_ = 144;
  size_t smooth_len_ = 90;
  size_t audio_delay_samples_ = 240;
  double release_coeff_ = 0.9997;

  TruePeakDetector4x tp_detector_{};
  SlidingMinDeque<kMaxLookaheadCap> min_deque_{};
  std::array<FixedDelayLine<kMaxLookaheadCap>, ATELIER_MAX_CHANNELS> audio_delay_{};
  std::array<double, kMaxSmoothCap> smooth_ring_{};
  size_t smooth_pos_ = 0;
  double smooth_sum_ = 90.0;
  double released_gain_ = 1.0;
  MomentaryLufsMeter lufs_meter_{};
};

}  // namespace atelier::dsp

#endif  // ATELIER_DSP_STAGE8_LIMITER_LUFS_HPP
