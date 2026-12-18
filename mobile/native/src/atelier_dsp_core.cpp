#include "atelier_dsp.h"
#include "dsp_biquad.hpp"
#include "dsp_stages_1_to_6.hpp"
#include "dsp_stage7_space.hpp"
#include "dsp_stage8_limiter_lufs.hpp"

#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <memory>
#include <new>

namespace atelier {
namespace {

using namespace atelier::dsp;

/* Transparent Studio Reference defaults so recorded and imported audio/video
 * play back at 100% original fidelity until the user engages any effect. */
inline AtelierDspParams makeDefaultParams() noexcept {
  AtelierDspParams p{};
  p.style_preset = ATELIER_STYLE_NATURAL;
  p.bass_db = 0.0f;
  p.mids_db = 0.0f;
  p.treble_db = 0.0f;
  p.warmth_amount = 0.0f;
  p.deesser_amount = 0.0f;
  p.boost_level = 0.0f;
  p.noise_reduction = 0.0f;
  p.reverb_space = ATELIER_REVERB_OFF;
  p.reverb_mix = 0.0f;
  p.reverb_decay = 0.45f;
  p.echo_enabled = 0;
  p.echo_time_ms = 360.0f;
  p.echo_feedback = 0.32f;
  p.echo_ducking_depth = 0.75f;
  p.echo_mix = 0.22f;
  p.bypass_all = 0;
  return p;
}

inline AtelierDspParams sanitizeParams(const AtelierDspParams& raw) noexcept {
  AtelierDspParams p{};
  p.style_preset = clampInt(raw.style_preset, ATELIER_STYLE_STANDARD, ATELIER_STYLE_BROADCAST);
  p.bass_db = clampFloat(raw.bass_db, -6.0f, 6.0f);
  p.mids_db = clampFloat(raw.mids_db, -6.0f, 6.0f);
  p.treble_db = clampFloat(raw.treble_db, -6.0f, 6.0f);
  p.warmth_amount = clampFloat(raw.warmth_amount, 0.0f, 1.0f);
  p.deesser_amount = clampFloat(raw.deesser_amount, 0.0f, 1.0f);
  p.boost_level = clampFloat(raw.boost_level, 0.0f, 10.0f);
  p.noise_reduction = clampFloat(raw.noise_reduction, 0.0f, 1.0f);
  p.reverb_space = clampInt(raw.reverb_space, ATELIER_REVERB_OFF, ATELIER_REVERB_CATHEDRAL);
  p.reverb_mix = clampFloat(raw.reverb_mix, 0.0f, 1.0f);
  p.reverb_decay = clampFloat(raw.reverb_decay, 0.0f, 1.0f);
  p.echo_enabled = raw.echo_enabled != 0 ? 1 : 0;
  p.echo_time_ms = clampFloat(raw.echo_time_ms, 280.0f, 500.0f);
  p.echo_feedback = clampFloat(raw.echo_feedback, 0.0f, 0.65f);
  p.echo_ducking_depth = clampFloat(raw.echo_ducking_depth, 0.0f, 1.0f);
  p.echo_mix = clampFloat(raw.echo_mix, 0.0f, 1.0f);
  p.bypass_all = raw.bypass_all != 0 ? 1 : 0;
  return p;
}

class AtelierProcessor {
 public:
  explicit AtelierProcessor(int32_t sample_rate) noexcept
      : sample_rate_(clampInt(sample_rate, 8000, 96000)),
        params_(makeDefaultParams()),
        meters_{kMinDbfs, kMinDbfs, kMinDbfs, kMinDbfs, 0.0f, 0} {
    const double sr = static_cast<double>(sample_rate_);
    stage2_nr_.configure(sr);
    stage8_limiter_lufs_.configure(sr, -1.0, 5.0, 65.0);
    reconfigureAllStages();
  }

  void reset() noexcept {
    for (auto& dc : stage1_dc_) {
      dc.reset();
    }
    for (auto& hp : stage1_hpf_) {
      hp.reset();
    }
    stage2_nr_.reset();
    stage3_style_eq_.reset();
    stage4_tone_warmth_.reset();
    stage5_deesser_.reset();
    stage6_maximizer_.reset();
    stage7a_reverb_.reset();
    stage7b_echo_.reset();
    stage8_limiter_lufs_.reset();
    meters_ = {kMinDbfs, kMinDbfs, kMinDbfs, kMinDbfs, 0.0f, 0};
  }

  void setParams(const AtelierDspParams& next) noexcept {
    params_ = sanitizeParams(next);
    reconfigureAllStages();
  }

  /* Returns true when every active processing stage is at unity neutral
   * (Natural preset + all EQ/Warmth/De-Esser/Boost/NR/Space off). */
  bool isUnityTransparent() const noexcept {
    return params_.style_preset == ATELIER_STYLE_NATURAL &&
           std::abs(params_.bass_db) < 0.01f &&
           std::abs(params_.mids_db) < 0.01f &&
           std::abs(params_.treble_db) < 0.01f &&
           params_.warmth_amount <= 0.005f &&
           params_.deesser_amount <= 0.005f &&
           params_.boost_level <= 0.01f &&
           params_.noise_reduction <= 0.005f &&
           (params_.reverb_space == ATELIER_REVERB_OFF || params_.reverb_mix <= 0.005f) &&
           (params_.echo_enabled == 0 || params_.echo_mix <= 0.005f);
  }

  /* Zero-allocation, lock-free unified 8-stage DSP block processor.
   * Slices arbitrarily sized caller buffers into <= 480-frame (10 ms) sub-blocks
   * so live Oboe callbacks and offline bounce produce 100% bit-exact output. */
  int32_t processBlock(
      const float* input_interleaved,
      float* output_interleaved,
      int32_t num_frames,
      int32_t num_channels) noexcept {
    if (input_interleaved == nullptr || output_interleaved == nullptr) {
      return -1;
    }
    if (num_frames <= 0 || num_channels < 1 || num_channels > ATELIER_MAX_CHANNELS) {
      return -2;
    }

    double in_peak = 0.0;
    double out_peak = 0.0;
    double out_sum_sq = 0.0;
    double block_max_gr_db = 0.0;
    const bool bypass = (params_.bypass_all != 0);
    const bool unity_transparent = !bypass && isUnityTransparent();

    int32_t frame_offset = 0;
    while (frame_offset < num_frames) {
      const int32_t chunk_frames = std::min<int32_t>(
          ATELIER_BLOCK_FRAMES, num_frames - frame_offset);
      const int32_t sample_offset = frame_offset * num_channels;

      if (bypass || unity_transparent) {
        // Bit-transparent audiophile passthrough: 0 coloring, 0 dynamic compression,
        // while keeping ITU-R BS.1770-4 K-weighted LUFS metering 100% live & accurate.
        for (int32_t i = 0; i < chunk_frames * num_channels; ++i) {
          const float raw = input_interleaved[sample_offset + i];
          const double x = std::isfinite(raw) ? static_cast<double>(raw) : 0.0;
          in_peak = std::max(in_peak, std::abs(x));
          out_peak = std::max(out_peak, std::abs(x));
          out_sum_sq += x * x;
          output_interleaved[sample_offset + i] = static_cast<float>(x);
        }
        stage8_limiter_lufs_.measureBypassOnly(
            output_interleaved + sample_offset, chunk_frames, num_channels);
        frame_offset += chunk_frames;
        continue;
      }

      // Stage 1: Copy to double scratch + DC Blocker (5 Hz) + Tailored Protective HPF
      for (int32_t f = 0; f < chunk_frames; ++f) {
        const int32_t local_base = f * num_channels;
        const int32_t global_base = sample_offset + local_base;
        for (int32_t ch = 0; ch < num_channels; ++ch) {
          const float raw = input_interleaved[global_base + ch];
          const double x = std::isfinite(raw) ? static_cast<double>(raw) : 0.0;
          in_peak = std::max(in_peak, std::abs(x));

          double y = stage1_dc_[static_cast<size_t>(ch)].process(x);
          y = stage1_hpf_[static_cast<size_t>(ch)].process(y);
          scratch_[static_cast<size_t>(local_base + ch)] = y;
        }
      }

      // Stage 2: 8-Band Spectral Noise Reduction + Impulsive Mouth-Click Suppressor
      stage2_nr_.processInPlace(
          scratch_.data(), chunk_frames, num_channels, params_.noise_reduction);

      // Stages 3, 4, 5: Style EQ -> Tone EQ + Analog Warmth -> Split-Band De-Esser (6.8 kHz)
      for (int32_t f = 0; f < chunk_frames; ++f) {
        const int32_t local_base = f * num_channels;
        for (int32_t ch = 0; ch < num_channels; ++ch) {
          const size_t c = static_cast<size_t>(ch);
          double y = scratch_[static_cast<size_t>(local_base + ch)];
          y = stage3_style_eq_.processSample(c, y);
          y = stage4_tone_warmth_.processSample(c, y);
          y = stage5_deesser_.processSample(c, y);
          scratch_[static_cast<size_t>(local_base + ch)] = y;
        }
      }

      // Stage 6: Optical Leveling Compressor + Boost Maximizer (0..+10) + Soft Clipper
      const double comp_gr = stage6_maximizer_.processInPlace(
          scratch_.data(), chunk_frames, num_channels);
      block_max_gr_db = std::min(block_max_gr_db, comp_gr);

      // Stage 7: Two Independent Parallel Aux Send Buses (Summed BEFORE Stage 8 Limiter)
      //   7A: Studio Reverb (Dattorro Diffused Tank with 30-45 ms Pre-Delay)
      //   7B: Cinematic Ducking Echo (300 Hz - 3.2 kHz Band-Pass + 150 Hz Sidechain Ducker)
      const bool reverb_on = stage7a_reverb_.isActive();
      const bool echo_on = stage7b_echo_.isActive();
      if (reverb_on || echo_on) {
        for (int32_t f = 0; f < chunk_frames; ++f) {
          const int32_t local_base = f * num_channels;
          const double dry_l = scratch_[static_cast<size_t>(local_base)];
          const double dry_r = (num_channels == 2)
                                   ? scratch_[static_cast<size_t>(local_base + 1)]
                                   : dry_l;
          const double dry_mono = 0.5 * (dry_l + dry_r);

          double rev_l = 0.0;
          double rev_r = 0.0;
          if (reverb_on) {
            stage7a_reverb_.processSample(dry_mono, rev_l, rev_r);
          }

          double echo_l = 0.0;
          double echo_r = 0.0;
          if (echo_on) {
            stage7b_echo_.processSample(dry_l, dry_r, echo_l, echo_r);
          }

          if (num_channels == 2) {
            scratch_[static_cast<size_t>(local_base)] = dry_l + rev_l + echo_l;
            scratch_[static_cast<size_t>(local_base + 1)] = dry_r + rev_r + echo_r;
          } else {
            scratch_[static_cast<size_t>(local_base)] =
                dry_l + 0.5 * (rev_l + rev_r) + 0.5 * (echo_l + echo_r);
          }
        }
      }

      // Stage 8: 4x Oversampled (192 kHz) 5.0 ms Lookahead True-Peak Limiter (-1.0 dBTP)
      //          + ITU-R BS.1770-4 K-weighted Momentary & Integrated LUFS Meter
      const double lim_gr = stage8_limiter_lufs_.processInPlace(
          scratch_.data(), chunk_frames, num_channels);
      block_max_gr_db = std::min(block_max_gr_db, lim_gr);

      // Commit float32 output & update real-time meters
      for (int32_t i = 0; i < chunk_frames * num_channels; ++i) {
        const double y = scratch_[static_cast<size_t>(i)];
        out_peak = std::max(out_peak, std::abs(y));
        out_sum_sq += y * y;
        output_interleaved[sample_offset + i] = static_cast<float>(y);
      }

      frame_offset += chunk_frames;
    }

    const double total_samples = static_cast<double>(num_frames) * static_cast<double>(num_channels);
    const double rms = std::sqrt(out_sum_sq / std::max(1.0, total_samples));
    const float rms_dbfs = linearToDbfs(rms);

    meters_.input_peak_dbfs = linearToDbfs(in_peak);
    meters_.output_peak_dbfs = linearToDbfs(out_peak);
    meters_.rms_dbfs = rms_dbfs;
    meters_.momentary_lufs = stage8_limiter_lufs_.momentaryLufs();
    meters_.gain_reduction_db = static_cast<float>(block_max_gr_db);
    meters_.processed_blocks += 1;
    return 0;
  }

  AtelierDspMeters getMeters() const noexcept { return meters_; }
  float getIntegratedLufs() const noexcept { return stage8_limiter_lufs_.integratedLufs(); }

 private:
  void reconfigureAllStages() noexcept {
    const double sr = static_cast<double>(sample_rate_);
    const StylePresetSpec spec = styleSpecFor(params_.style_preset);

    for (size_t ch = 0; ch < ATELIER_MAX_CHANNELS; ++ch) {
      stage1_dc_[ch].configure(sr, 5.0);
      stage1_hpf_[ch].configureHighPass(sr, spec.hpf_hz, 0.7071067811865476);
    }

    stage3_style_eq_.configure(sr, params_.style_preset);

    const double effective_warmth = std::clamp(
        std::max(static_cast<double>(params_.warmth_amount), spec.base_warmth),
        0.0,
        1.0);
    stage4_tone_warmth_.configure(
        sr,
        static_cast<double>(params_.bass_db),
        static_cast<double>(params_.mids_db),
        static_cast<double>(params_.treble_db),
        effective_warmth);

    const double effective_deesser = std::clamp(
        std::max(static_cast<double>(params_.deesser_amount), spec.base_deesser),
        0.0,
        1.0);
    stage5_deesser_.configure(
        sr,
        effective_deesser,
        spec.deesser_sensitivity_boost_db);

    const double effective_boost = std::clamp(
        static_cast<double>(params_.boost_level) + spec.base_boost_level,
        0.0,
        10.0);
    stage6_maximizer_.configure(
        sr,
        effective_boost,
        spec.comp_ratio,
        spec.comp_attack_ms);

    stage7a_reverb_.configure(
        sr,
        params_.reverb_space,
        static_cast<double>(params_.reverb_mix),
        static_cast<double>(params_.reverb_decay));

    stage7b_echo_.configure(
        sr,
        params_.echo_enabled != 0,
        static_cast<double>(params_.echo_time_ms),
        static_cast<double>(params_.echo_feedback),
        static_cast<double>(params_.echo_ducking_depth),
        static_cast<double>(params_.echo_mix));
  }

  int32_t sample_rate_;
  AtelierDspParams params_;
  AtelierDspMeters meters_;

  std::array<DcBlocker, ATELIER_MAX_CHANNELS> stage1_dc_{};
  std::array<Biquad, ATELIER_MAX_CHANNELS> stage1_hpf_{};
  Stage2NoiseReducer stage2_nr_{};
  Stage3StyleEq stage3_style_eq_{};
  Stage4ToneAndWarmth stage4_tone_warmth_{};
  Stage5DynamicDeEsser stage5_deesser_{};
  Stage6OpticalMaximizer stage6_maximizer_{};
  Stage7StudioReverb stage7a_reverb_{};
  Stage7CinematicDuckingEcho stage7b_echo_{};
  Stage8TruePeakLimiterAndLufs stage8_limiter_lufs_{};

  std::array<double, ATELIER_BLOCK_FRAMES * ATELIER_MAX_CHANNELS> scratch_{};
};

}  // namespace
}  // namespace atelier

struct AtelierDspHandle {
  atelier::AtelierProcessor processor;

  explicit AtelierDspHandle(int32_t sample_rate) noexcept : processor(sample_rate) {}
};

extern "C" {

ATELIER_API int32_t atelier_dsp_abi_version(void) {
  return ATELIER_DSP_ABI_VERSION;
}

ATELIER_API int32_t atelier_dsp_sample_rate(void) {
  return ATELIER_SAMPLE_RATE;
}

ATELIER_API int32_t atelier_dsp_block_frames(void) {
  return ATELIER_BLOCK_FRAMES;
}

ATELIER_API int32_t atelier_dsp_self_test(void) {
  // Heap-allocate processor so Android UI thread stack stays tiny (< 4 KB)
  std::unique_ptr<atelier::AtelierProcessor> proc(
      new (std::nothrow) atelier::AtelierProcessor(ATELIER_SAMPLE_RATE));
  if (!proc) {
    return -9;
  }

  // Test 1: Unity-transparent default pass preserves signal bit-for-bit & measures LUFS
  AtelierDspParams p_unity = atelier::makeDefaultParams();
  proc->setParams(p_unity);

  std::array<float, ATELIER_BLOCK_FRAMES> in_buf{};
  std::array<float, ATELIER_BLOCK_FRAMES> out_buf{};
  for (int32_t i = 0; i < ATELIER_BLOCK_FRAMES; ++i) {
    const double t = static_cast<double>(i) / static_cast<double>(ATELIER_SAMPLE_RATE);
    in_buf[static_cast<size_t>(i)] =
        static_cast<float>(0.35 * std::sin(atelier::dsp::kTwoPi * 1000.0 * t));
  }
  if (proc->processBlock(in_buf.data(), out_buf.data(), ATELIER_BLOCK_FRAMES, 1) != 0) {
    return -8;
  }
  for (int32_t i = 0; i < ATELIER_BLOCK_FRAMES; ++i) {
    if (std::abs(in_buf[static_cast<size_t>(i)] - out_buf[static_cast<size_t>(i)]) > 1e-6f) {
      return -7;
    }
  }

  // Test 2: Full 8-stage active chain (DC removal, 8-band NR, Style, Reverb, Echo, True-Peak, Integrated LUFS)
  proc->reset();
  AtelierDspParams p = atelier::makeDefaultParams();
  p.style_preset = ATELIER_STYLE_STANDARD;
  p.boost_level = 2.0f;
  p.noise_reduction = 0.35f;
  p.deesser_amount = 0.30f;
  p.warmth_amount = 0.20f;
  p.reverb_space = ATELIER_REVERB_ROOM;
  p.reverb_mix = 0.14f;
  p.echo_enabled = 1;
  p.echo_mix = 0.20f;
  proc->setParams(p);

  // Feed 60 blocks (600 ms) of DC + 1 kHz vocal test tone so 400 ms BS.1770-4 gated blocks fill
  constexpr int32_t kNumBlocks = 60;
  for (int32_t blk = 0; blk < kNumBlocks; ++blk) {
    for (int32_t i = 0; i < ATELIER_BLOCK_FRAMES; ++i) {
      const double t = static_cast<double>(blk * ATELIER_BLOCK_FRAMES + i) /
                       static_cast<double>(ATELIER_SAMPLE_RATE);
      in_buf[static_cast<size_t>(i)] =
          static_cast<float>(0.25 + 0.4 * std::sin(atelier::dsp::kTwoPi * 1000.0 * t));
    }
    if (proc->processBlock(in_buf.data(), out_buf.data(), ATELIER_BLOCK_FRAMES, 1) != 0) {
      return -10;
    }
  }

  double mean = 0.0;
  double sum_sq = 0.0;
  double peak = 0.0;
  for (float s : out_buf) {
    if (!std::isfinite(s)) {
      return -11;
    }
    mean += static_cast<double>(s);
    sum_sq += static_cast<double>(s) * static_cast<double>(s);
    peak = std::max(peak, std::abs(static_cast<double>(s)));
  }
  mean /= static_cast<double>(ATELIER_BLOCK_FRAMES);
  const double rms = std::sqrt(sum_sq / static_cast<double>(ATELIER_BLOCK_FRAMES));

  if (std::abs(mean) > 0.04) {
    return -12;
  }
  if (rms < 0.15 || rms > 0.70) {
    return -13;
  }
  if (peak > 0.892) {  // Strictly <= -1.0 dBTP ceiling
    return -15;
  }

  const AtelierDspMeters meters = proc->getMeters();
  if (meters.processed_blocks != kNumBlocks) {
    return -14;
  }
  const float int_lufs = proc->getIntegratedLufs();
  if (!std::isfinite(int_lufs) || int_lufs < -30.0f || int_lufs > 0.0f) {
    return -16;
  }

  // Test 3: Flagship Broadcast Reference preset + Non-Gating Organic Pause Floor Guard
  proc->reset();
  AtelierDspParams p_bcast = atelier::makeDefaultParams();
  p_bcast.style_preset = ATELIER_STYLE_BROADCAST;
  p_bcast.noise_reduction = 0.85f;
  proc->setParams(p_bcast);

  // Feed -50 dBFS room pause tone (amp ~ 0.00316) and confirm it is NEVER gated to -96 dBFS
  for (int32_t blk = 0; blk < 20; ++blk) {
    for (int32_t i = 0; i < ATELIER_BLOCK_FRAMES; ++i) {
      const double t = static_cast<double>(blk * ATELIER_BLOCK_FRAMES + i) /
                       static_cast<double>(ATELIER_SAMPLE_RATE);
      in_buf[static_cast<size_t>(i)] =
          static_cast<float>(0.00316 * std::sin(atelier::dsp::kTwoPi * 440.0 * t));
    }
    if (proc->processBlock(in_buf.data(), out_buf.data(), ATELIER_BLOCK_FRAMES, 1) != 0) {
      return -17;
    }
  }
  double pause_sq = 0.0;
  for (float s : out_buf) {
    pause_sq += static_cast<double>(s) * static_cast<double>(s);
  }
  const double pause_rms_db = atelier::dsp::linearToDb(
      std::sqrt(pause_sq / static_cast<double>(ATELIER_BLOCK_FRAMES)));
  if (pause_rms_db < -66.0) {  // Must never crush pauses to -96 dBFS digital silence
    return -18;
  }

  return 0;
}

ATELIER_API AtelierDspHandle* atelier_dsp_create(int32_t sample_rate) {
  return new (std::nothrow) AtelierDspHandle(sample_rate);
}

ATELIER_API void atelier_dsp_destroy(AtelierDspHandle* handle) {
  delete handle;
}

ATELIER_API void atelier_dsp_reset(AtelierDspHandle* handle) {
  if (handle != nullptr) {
    handle->processor.reset();
  }
}

ATELIER_API void atelier_dsp_default_params(AtelierDspParams* out_params) {
  if (out_params != nullptr) {
    *out_params = atelier::makeDefaultParams();
  }
}

ATELIER_API int32_t atelier_dsp_set_params(
    AtelierDspHandle* handle,
    const AtelierDspParams* params) {
  if (handle == nullptr || params == nullptr) {
    return -1;
  }
  handle->processor.setParams(*params);
  return 0;
}

ATELIER_API int32_t atelier_dsp_process_block(
    AtelierDspHandle* handle,
    const float* input_interleaved,
    float* output_interleaved,
    int32_t num_frames,
    int32_t num_channels) {
  if (handle == nullptr) {
    return -1;
  }
  return handle->processor.processBlock(
      input_interleaved, output_interleaved, num_frames, num_channels);
}

ATELIER_API int32_t atelier_dsp_get_meters(
    const AtelierDspHandle* handle,
    AtelierDspMeters* out_meters) {
  if (handle == nullptr || out_meters == nullptr) {
    return -1;
  }
  *out_meters = handle->processor.getMeters();
  return 0;
}

ATELIER_API float atelier_dsp_get_integrated_lufs(
    const AtelierDspHandle* handle) {
  if (handle == nullptr) {
    return atelier::dsp::kMinDbfs;
  }
  return handle->processor.getIntegratedLufs();
}

}  // extern "C"
