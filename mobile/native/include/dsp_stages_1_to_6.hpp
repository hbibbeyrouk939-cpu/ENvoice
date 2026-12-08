#ifndef ATELIER_DSP_STAGES_1_TO_6_HPP
#define ATELIER_DSP_STAGES_1_TO_6_HPP

#include "atelier_dsp.h"
#include "dsp_biquad.hpp"

#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>

#if defined(ATELIER_HAS_RNNOISE)
#include "rnnoise.h"
#endif

namespace atelier::dsp {

// =============================================================================
// Stage 3 Specification: 6 Dolby On-Style Signature Curves (@ 48 kHz)
// =============================================================================
struct StyleEqBandSpec {
  enum class Type : uint8_t { kNone = 0, kPeak = 1, kHighShelf = 2 };
  Type type = Type::kNone;
  double freq_hz = 1000.0;
  double q = 1.0;
  double gain_db = 0.0;
};

struct StylePresetSpec {
  double hpf_hz = 60.0;
  double comp_ratio = 2.5;
  double comp_attack_ms = 12.0;
  double base_warmth = 0.05;
  double deesser_sensitivity_boost_db = 0.0;
  std::array<StyleEqBandSpec, 4> bands{};
};

inline constexpr StylePresetSpec styleSpecFor(int32_t preset) noexcept {
  using T = StyleEqBandSpec::Type;
  switch (preset) {
    case ATELIER_STYLE_NATURAL:
      return StylePresetSpec{
          .hpf_hz = 60.0,
          .comp_ratio = 1.8,
          .comp_attack_ms = 12.0,
          .base_warmth = 0.00,
          .deesser_sensitivity_boost_db = 0.0,
          .bands = {{
              {T::kPeak, 280.0, 1.3, -1.0},
              {T::kPeak, 4000.0, 1.1, +1.0},
              {T::kNone, 1000.0, 1.0, 0.0},
              {T::kNone, 1000.0, 1.0, 0.0},
          }},
      };

    case ATELIER_STYLE_THUMP:
      return StylePresetSpec{
          .hpf_hz = 55.0,
          .comp_ratio = 2.8,
          .comp_attack_ms = 12.0,
          .base_warmth = 0.18,
          .deesser_sensitivity_boost_db = 0.0,
          .bands = {{
              {T::kPeak, 100.0, 0.9, +3.5},
              {T::kPeak, 320.0, 1.2, -2.0},
              {T::kPeak, 4500.0, 1.0, +1.5},
              {T::kNone, 1000.0, 1.0, 0.0},
          }},
      };

    case ATELIER_STYLE_AMPED:
      return StylePresetSpec{
          .hpf_hz = 65.0,
          .comp_ratio = 3.5,
          .comp_attack_ms = 8.0,
          .base_warmth = 0.12,
          .deesser_sensitivity_boost_db = 0.0,
          .bands = {{
              {T::kPeak, 110.0, 0.9, +2.0},
              {T::kPeak, 300.0, 1.1, -2.5},
              {T::kPeak, 3500.0, 1.0, +3.5},
              {T::kHighShelf, 11000.0, 0.7071, +2.5},
          }},
      };

    case ATELIER_STYLE_LYRIC:
      return StylePresetSpec{
          .hpf_hz = 80.0,
          .comp_ratio = 2.2,
          .comp_attack_ms = 12.0,
          .base_warmth = 0.04,
          .deesser_sensitivity_boost_db = 2.0,
          .bands = {{
              {T::kPeak, 250.0, 1.2, -2.0},
              {T::kPeak, 2800.0, 1.0, +2.5},
              {T::kHighShelf, 10000.0, 0.7071, +2.0},
              {T::kNone, 1000.0, 1.0, 0.0},
          }},
      };

    case ATELIER_STYLE_DEEP:
      return StylePresetSpec{
          .hpf_hz = 55.0,
          .comp_ratio = 2.6,
          .comp_attack_ms = 12.0,
          .base_warmth = 0.30,
          .deesser_sensitivity_boost_db = 0.0,
          .bands = {{
              {T::kPeak, 95.0, 0.85, +4.0},
              {T::kPeak, 350.0, 1.1, -1.5},
              {T::kPeak, 3500.0, 1.0, -1.0},
              {T::kHighShelf, 12000.0, 0.7071, -1.5},
          }},
      };

    case ATELIER_STYLE_STANDARD:
    default:
      return StylePresetSpec{
          .hpf_hz = 60.0,
          .comp_ratio = 2.5,
          .comp_attack_ms = 12.0,
          .base_warmth = 0.05,
          .deesser_sensitivity_boost_db = 0.0,
          .bands = {{
              {T::kPeak, 300.0, 1.2, -1.5},
              {T::kPeak, 3500.0, 1.0, +1.5},
              {T::kHighShelf, 10000.0, 0.7071, +1.0},
              {T::kNone, 1000.0, 1.0, 0.0},
          }},
      };
  }
}

// =============================================================================
// Stage 2: Manual Noise Reduction (RNNoise v0.2 Hook + Downward Expander +
//          >4.5 kHz Arabic/English Consonant Guard, 480-sample 10 ms frames)
// =============================================================================
class Stage2NoiseReducer {
 public:
  Stage2NoiseReducer() noexcept = default;

  ~Stage2NoiseReducer() noexcept {
#if defined(ATELIER_HAS_RNNOISE)
    for (auto*& st : rnnoise_states_) {
      if (st != nullptr) {
        rnnoise_destroy(st);
        st = nullptr;
      }
    }
#endif
  }

  Stage2NoiseReducer(const Stage2NoiseReducer&) = delete;
  Stage2NoiseReducer& operator=(const Stage2NoiseReducer&) = delete;

  void configure(double sample_rate) noexcept {
    sample_rate_ = sample_rate;
    for (size_t ch = 0; ch < ATELIER_MAX_CHANNELS; ++ch) {
      // Split voice core (<= 4.5 kHz) and fricative/consonant guard (> 4.5 kHz)
      consonant_lp_[ch].configureLowPass(sample_rate_, 4500.0, 0.7071067811865476);
      speech_band_[ch].configureBandPass(sample_rate_, 1200.0, 0.7);
#if defined(ATELIER_HAS_RNNOISE)
      if (rnnoise_states_[ch] == nullptr) {
        rnnoise_states_[ch] = rnnoise_create(nullptr);
      }
#endif
    }
    reset();
  }

  void reset() noexcept {
    for (size_t ch = 0; ch < ATELIER_MAX_CHANNELS; ++ch) {
      consonant_lp_[ch].reset();
      speech_band_[ch].reset();
      noise_floor_db_[ch] = -58.0;
      floor_initialized_[ch] = false;
      smoothed_gain_[ch] = 1.0;
      speech_env_db_[ch] = -70.0;
    }
  }

  /* Processes in-place across [num_frames x num_channels] interleaved stereo/mono.
   * Zero algorithmic latency when amount <= 0.005 (OFF tier). */
  void processInPlace(
      double* interleaved,
      int32_t num_frames,
      int32_t num_channels,
      float noise_reduction_amount) noexcept {
    const double amount = static_cast<double>(clampFloat(noise_reduction_amount, 0.0f, 1.0f));
    if (amount <= 0.005) {
      // Tier 0: OFF — full bypass with 0 ms algorithmic latency
      return;
    }

    // Map 0..1 onto exact blueprint tiers:
    //   Gentle (0.01..0.33): wet 35-55%, max atten -10 dB, expander OFF
    //   Medium (0.34..0.66): wet 60-80%, max atten -18 dB, expander -48 dBFS / 2.0:1 / 120 ms
    //   Strong (0.67..1.00): wet 85-100%, max atten -28 dB, expander -42 dBFS / 3.5:1 / 140 ms
    double wet_mix = 0.0;
    double max_atten_db = 0.0;
    bool expander_enabled = false;
    double exp_thresh_db = -48.0;
    double exp_ratio = 2.0;
    double exp_release_ms = 120.0;

    if (amount <= 0.33) {
      const double t = (amount - 0.005) / 0.325;
      wet_mix = 0.35 + 0.20 * t;
      max_atten_db = -10.0;
      expander_enabled = false;
    } else if (amount <= 0.66) {
      const double t = (amount - 0.33) / 0.33;
      wet_mix = 0.60 + 0.20 * t;
      max_atten_db = -18.0;
      expander_enabled = true;
      exp_thresh_db = -48.0;
      exp_ratio = 2.0;
      exp_release_ms = 120.0;
    } else {
      const double t = (amount - 0.66) / 0.34;
      wet_mix = 0.85 + 0.15 * t;
      max_atten_db = -28.0;
      expander_enabled = true;
      exp_thresh_db = -42.0;
      exp_ratio = 3.5;
      exp_release_ms = 140.0;
    }

    const double attack_coeff = expCoeffFromMs(5.0, sample_rate_);
    const double release_coeff = expCoeffFromMs(exp_release_ms, sample_rate_);
    const double min_gain_lin = dbToLinear(max_atten_db);

    for (int32_t ch = 0; ch < num_channels; ++ch) {
      const size_t c = static_cast<size_t>(ch);

      // Compute block RMS in speech-core band and fullband for 10 ms frame tracking
      double sum_sq_full = 0.0;
      double sum_sq_speech = 0.0;
      for (int32_t i = 0; i < num_frames; ++i) {
        const double x = interleaved[i * num_channels + ch];
        sum_sq_full += x * x;
        const double sp = speech_band_[c].process(x);
        sum_sq_speech += sp * sp;
      }
      const double inv_n = 1.0 / static_cast<double>(std::max<int32_t>(1, num_frames));
      const double full_rms_db = linearToDb(std::sqrt(sum_sq_full * inv_n));
      const double speech_rms_db = linearToDb(std::sqrt(sum_sq_speech * inv_n));

      // Minimum-statistics adaptive noise floor tracker (fast down, steady-state upward drift)
      if (!floor_initialized_[c]) {
        noise_floor_db_[c] = std::clamp(full_rms_db, -85.0, -34.0);
        floor_initialized_[c] = true;
      } else if (full_rms_db < noise_floor_db_[c]) {
        noise_floor_db_[c] = 0.80 * noise_floor_db_[c] + 0.20 * full_rms_db;
      } else if (full_rms_db < -34.0 && full_rms_db < noise_floor_db_[c] + 12.0) {
        noise_floor_db_[c] = 0.96 * noise_floor_db_[c] + 0.04 * full_rms_db;
      }
      noise_floor_db_[c] = std::clamp(noise_floor_db_[c], -85.0, -32.0);

      // Smooth speech activity envelope
      const double env_alpha = (speech_rms_db > speech_env_db_[c]) ? 0.55 : 0.90;
      speech_env_db_[c] = env_alpha * speech_env_db_[c] + (1.0 - env_alpha) * speech_rms_db;

      // Estimate posterior SNR and speech presence probability (0..1)
      const double snr_db = full_rms_db - noise_floor_db_[c];
      const double speech_prob = std::clamp((snr_db - 3.0) / 12.0, 0.0, 1.0);

      // Neural/Wiener-style gain reduction capped at tier max_atten_db
      double nr_gain_db = (1.0 - speech_prob) * max_atten_db;
      if (expander_enabled && full_rms_db < exp_thresh_db) {
        const double below_db = exp_thresh_db - full_rms_db;
        const double exp_cut_db = -below_db * (exp_ratio - 1.0);
        nr_gain_db = std::min(nr_gain_db, exp_cut_db);
      }
      nr_gain_db = std::clamp(nr_gain_db, max_atten_db, 0.0);
      const double target_gain = std::max(min_gain_lin, dbToLinear(nr_gain_db));

      // Consonant guard above 4.5 kHz ONLY during active speech above the expander threshold
      const bool speech_active =
          (speech_prob > 0.35) && (!expander_enabled || full_rms_db > exp_thresh_db);
      const double consonant_guard_boost =
          speech_active ? (0.65 + 0.35 * speech_prob) : 0.0;

#if defined(ATELIER_HAS_RNNOISE)
      const bool use_rnnoise = (rnnoise_states_[c] != nullptr && num_frames == ATELIER_BLOCK_FRAMES);
      if (use_rnnoise) {
        std::array<float, ATELIER_BLOCK_FRAMES> rnn_frame{};
        for (int32_t i = 0; i < ATELIER_BLOCK_FRAMES; ++i) {
          // RNNoise expects 16-bit PCM scale (-32768..+32767)
          rnn_frame[static_cast<size_t>(i)] =
              static_cast<float>(interleaved[i * num_channels + ch] * 32768.0);
        }
        const float vad_prob = rnnoise_process_frame(
            rnnoise_states_[c], rnn_frame.data(), rnn_frame.data());
        const double active_guard = (vad_prob > 0.40f) ? 1.0 : consonant_guard_boost;

        for (int32_t i = 0; i < num_frames; ++i) {
          const double dry = interleaved[i * num_channels + ch];
          const double denoised = static_cast<double>(rnn_frame[static_cast<size_t>(i)]) / 32768.0;

          // Enforce attenuation cap + dry/wet mix
          const double mixed = dry * (1.0 - wet_mix) + denoised * wet_mix;

          // Smooth expander gate on pauses if Medium/Strong
          const double env_coeff = (target_gain < smoothed_gain_[c]) ? attack_coeff : release_coeff;
          smoothed_gain_[c] = env_coeff * smoothed_gain_[c] + (1.0 - env_coeff) * target_gain;
          const double exp_mult = expander_enabled ? smoothed_gain_[c] : 1.0;

          const double low_part = consonant_lp_[c].process(mixed);
          const double dry_hi = dry - consonant_lp_[c].process(dry);
          const double high_part = mixed - low_part;
          const double guarded_hi = high_part * (1.0 - 0.5 * active_guard) +
                                    dry_hi * (0.5 * active_guard);

          interleaved[i * num_channels + ch] = (low_part + guarded_hi) * exp_mult;
        }
        continue;
      }
#endif

      // Built-in zero-allocation real-time noise suppressor + expander + >4.5 kHz consonant guard
      for (int32_t i = 0; i < num_frames; ++i) {
        const double dry = interleaved[i * num_channels + ch];
        const double coeff = (target_gain > smoothed_gain_[c]) ? attack_coeff : release_coeff;
        smoothed_gain_[c] = coeff * smoothed_gain_[c] + (1.0 - coeff) * target_gain;

        // Blend dry/wet according to tier
        const double effective_gain = (1.0 - wet_mix) + wet_mix * smoothed_gain_[c];

        // Split around 4.5 kHz so speech consonants stay protected during vocal activity
        const double low_4k5 = consonant_lp_[c].process(dry);
        const double high_4k5 = dry - low_4k5;
        const double hi_gain =
            effective_gain + (1.0 - effective_gain) * consonant_guard_boost;

        interleaved[i * num_channels + ch] = low_4k5 * effective_gain + high_4k5 * hi_gain;
      }
    }
  }

 private:
  double sample_rate_ = 48000.0;
  std::array<Biquad, ATELIER_MAX_CHANNELS> consonant_lp_{};
  std::array<Biquad, ATELIER_MAX_CHANNELS> speech_band_{};
  std::array<double, ATELIER_MAX_CHANNELS> noise_floor_db_{-58.0, -58.0};
  std::array<bool, ATELIER_MAX_CHANNELS> floor_initialized_{false, false};
  std::array<double, ATELIER_MAX_CHANNELS> smoothed_gain_{1.0, 1.0};
  std::array<double, ATELIER_MAX_CHANNELS> speech_env_db_{-70.0, -70.0};
#if defined(ATELIER_HAS_RNNOISE)
  std::array<DenoiseState*, ATELIER_MAX_CHANNELS> rnnoise_states_{nullptr, nullptr};
#endif
};

// =============================================================================
// Stage 3: Style Preset Parametric EQ Bank (4 Biquads per channel)
// =============================================================================
class Stage3StyleEq {
 public:
  void configure(double sample_rate, int32_t style_preset) noexcept {
    const StylePresetSpec spec = styleSpecFor(style_preset);
    for (size_t ch = 0; ch < ATELIER_MAX_CHANNELS; ++ch) {
      for (size_t b = 0; b < 4; ++b) {
        const auto& s = spec.bands[b];
        if (s.type == StyleEqBandSpec::Type::kPeak) {
          bands_[ch][b].configurePeak(sample_rate, s.freq_hz, s.q, s.gain_db);
        } else if (s.type == StyleEqBandSpec::Type::kHighShelf) {
          bands_[ch][b].configureHighShelf(sample_rate, s.freq_hz, s.gain_db, s.q);
        } else {
          bands_[ch][b].setBypass();
        }
      }
    }
  }

  void reset() noexcept {
    for (auto& ch_bands : bands_) {
      for (auto& bq : ch_bands) {
        bq.reset();
      }
    }
  }

  inline double processSample(size_t ch, double x) noexcept {
    double y = x;
    for (auto& bq : bands_[ch]) {
      y = bq.process(y);
    }
    return y;
  }

 private:
  std::array<std::array<Biquad, 4>, ATELIER_MAX_CHANNELS> bands_{};
};

// =============================================================================
// Stage 4: 3-Band Smart Tone EQ + Parallel Sub-Harmonic Warmth (60-140 -> 70-220 Hz)
// =============================================================================
class Stage4ToneAndWarmth {
 public:
  void configure(
      double sample_rate,
      double bass_db,
      double mids_db,
      double treble_db,
      double effective_warmth) noexcept {
    warmth_ = std::clamp(effective_warmth, 0.0, 1.0);
    // Warmth parallel blend: 0 when off, smoothly -24 dB .. -12 dB when active
    if (warmth_ <= 0.001) {
      warmth_blend_lin_ = 0.0;
    } else {
      const double blend_db = -24.0 + 12.0 * warmth_;
      warmth_blend_lin_ = dbToLinear(blend_db) * std::min(1.0, warmth_ * 5.0);
    }

    for (size_t ch = 0; ch < ATELIER_MAX_CHANNELS; ++ch) {
      // Bass: Bell @ 115 Hz (Q=0.85, covers 85-160 Hz, protected by Stage 1 HPF)
      bass_eq_[ch].configurePeak(sample_rate, 115.0, 0.85, bass_db);

      // Smart dual-mode Mids: negative cuts 310 Hz mud (Q=1.2), positive boosts 1.2 kHz body (Q=0.9)
      if (mids_db < -0.01) {
        mids_eq_[ch].configurePeak(sample_rate, 310.0, 1.2, mids_db);
      } else if (mids_db > 0.01) {
        mids_eq_[ch].configurePeak(sample_rate, 1200.0, 0.9, mids_db);
      } else {
        mids_eq_[ch].setBypass();
      }

      // Treble: 65% Bell presence @ 4.0 kHz (Q=1.0) + 100% High-Shelf air @ 11.0 kHz (Q=0.707)
      treble_presence_[ch].configurePeak(sample_rate, 4000.0, 1.0, treble_db * 0.65);
      treble_air_[ch].configureHighShelf(sample_rate, 11000.0, treble_db, 0.7071067811865476);

      // Parallel Sub-Harmonic Warmth bus filters (extract 60-140 Hz -> saturate -> shape 70-220 Hz)
      warmth_in_hp_[ch].configureHighPass(sample_rate, 60.0, 0.7071067811865476);
      warmth_in_lp_[ch].configureLowPass(sample_rate, 140.0, 0.7071067811865476);
      warmth_out_hp_[ch].configureHighPass(sample_rate, 70.0, 0.7071067811865476);
      warmth_out_lp_[ch].configureLowPass(sample_rate, 220.0, 0.7071067811865476);
    }
  }

  void reset() noexcept {
    for (size_t ch = 0; ch < ATELIER_MAX_CHANNELS; ++ch) {
      bass_eq_[ch].reset();
      mids_eq_[ch].reset();
      treble_presence_[ch].reset();
      treble_air_[ch].reset();
      warmth_in_hp_[ch].reset();
      warmth_in_lp_[ch].reset();
      warmth_out_hp_[ch].reset();
      warmth_out_lp_[ch].reset();
    }
  }

  inline double processSample(size_t ch, double x) noexcept {
    double y = bass_eq_[ch].process(x);
    y = mids_eq_[ch].process(y);
    y = treble_presence_[ch].process(y);
    y = treble_air_[ch].process(y);

    if (warmth_blend_lin_ > 0.0) {
      const double sub = warmth_in_lp_[ch].process(warmth_in_hp_[ch].process(y));
      // Asymmetric soft tanh shaper generates warm even (2nd) + gentle odd (3rd) transformer harmonics
      constexpr double kBias = 0.18;
      const double drive = 1.8 + 2.8 * warmth_;
      const double shaped = std::tanh(drive * sub + kBias) - std::tanh(kBias);
      // Even-harmonic quadratic enrichment (filtered cleanly inside 70-220 Hz, DC removed by HPF)
      const double enriched = shaped + 0.35 * (sub * sub);
      const double harm = warmth_out_lp_[ch].process(warmth_out_hp_[ch].process(enriched));
      y += harm * warmth_blend_lin_;
    }

    return y;
  }

 private:
  double warmth_ = 0.0;
  double warmth_blend_lin_ = 0.0;
  std::array<Biquad, ATELIER_MAX_CHANNELS> bass_eq_{};
  std::array<Biquad, ATELIER_MAX_CHANNELS> mids_eq_{};
  std::array<Biquad, ATELIER_MAX_CHANNELS> treble_presence_{};
  std::array<Biquad, ATELIER_MAX_CHANNELS> treble_air_{};
  std::array<Biquad, ATELIER_MAX_CHANNELS> warmth_in_hp_{};
  std::array<Biquad, ATELIER_MAX_CHANNELS> warmth_in_lp_{};
  std::array<Biquad, ATELIER_MAX_CHANNELS> warmth_out_hp_{};
  std::array<Biquad, ATELIER_MAX_CHANNELS> warmth_out_lp_{};
};

// =============================================================================
// Stage 5: Dynamic De-Esser (6.8 kHz Q=2.2, 5.5-9.5 kHz, 1 ms / 40 ms, <= -8 dB)
// Keeps 10-12 kHz air untouched by attenuating only the isolated sibilance band.
// =============================================================================
class Stage5DynamicDeEsser {
 public:
  void configure(
      double sample_rate,
      double amount,
      double style_sensitivity_boost_db) noexcept {
    sample_rate_ = sample_rate;
    amount_ = std::clamp(amount, 0.0, 1.0);
    // Threshold tightens with amount (from -18 dBFS down to -34 dBFS), plus Lyric +2 dB sensitivity
    threshold_db_ = -18.0 - 16.0 * amount_ - style_sensitivity_boost_db;
    max_cut_db_ = -8.0 * amount_;
    attack_coeff_ = expCoeffFromMs(1.0, sample_rate_);
    release_coeff_ = expCoeffFromMs(40.0, sample_rate_);

    for (size_t ch = 0; ch < ATELIER_MAX_CHANNELS; ++ch) {
      // Exact 6.8 kHz (Q=2.2 -> bandwidth ~3.1 kHz, ~5.4-8.5 kHz) sidechain & split-band filters
      sib_band_[ch].configureBandPass(sample_rate_, 6800.0, 2.2);
      // Compare against broadband vocal body (200-3500 Hz) so loud vowels never trigger false cuts
      body_ref_lp_[ch].configureLowPass(sample_rate_, 3500.0, 0.7071067811865476);
    }
  }

  void reset() noexcept {
    for (size_t ch = 0; ch < ATELIER_MAX_CHANNELS; ++ch) {
      sib_band_[ch].reset();
      body_ref_lp_[ch].reset();
      sib_env_[ch] = 0.0;
      body_env_[ch] = 0.0;
      gr_db_state_[ch] = 0.0;
    }
  }

  inline double processSample(size_t ch, double x) noexcept {
    if (amount_ <= 0.005) {
      return x;
    }

    const double sib = sib_band_[ch].process(x);
    const double body = body_ref_lp_[ch].process(x);
    const double abs_sib = std::abs(sib);
    const double abs_body = std::abs(body);

    // 1 ms attack / 40 ms release envelope followers
    const double c_sib = (abs_sib > sib_env_[ch]) ? attack_coeff_ : release_coeff_;
    sib_env_[ch] = c_sib * sib_env_[ch] + (1.0 - c_sib) * abs_sib;

    const double c_body = (abs_body > body_env_[ch]) ? attack_coeff_ : release_coeff_;
    body_env_[ch] = c_body * body_env_[ch] + (1.0 - c_body) * abs_body;

    const double sib_db = linearToDb(sib_env_[ch]);
    const double body_db = linearToDb(body_env_[ch]);

    // Trigger when sibilance exceeds absolute threshold AND stands out relative to vocal body
    double target_gr_db = 0.0;
    if (sib_db > threshold_db_ && sib_db > (body_db - 16.0)) {
      const double over_db = sib_db - threshold_db_;
      // Smooth 4:1 ratio above threshold, hard-capped at max_cut_db_ (up to -8 dB)
      target_gr_db = std::clamp(-0.75 * over_db, max_cut_db_, 0.0);
    }

    const double c_gr = (target_gr_db < gr_db_state_[ch]) ? attack_coeff_ : release_coeff_;
    gr_db_state_[ch] = c_gr * gr_db_state_[ch] + (1.0 - c_gr) * target_gr_db;

    // Split-band attenuation: subtract only the excess from the 6.8 kHz band,
    // leaving 10-12 kHz studio air completely intact!
    const double band_gain = dbToLinear(gr_db_state_[ch]);
    return x - sib * (1.0 - band_gain);
  }

  double lastGainReductionDb() const noexcept {
    return std::min(gr_db_state_[0], gr_db_state_[1]);
  }

 private:
  double sample_rate_ = 48000.0;
  double amount_ = 0.35;
  double threshold_db_ = -23.6;
  double max_cut_db_ = -2.8;
  double attack_coeff_ = 0.979;
  double release_coeff_ = 0.99948;
  std::array<Biquad, ATELIER_MAX_CHANNELS> sib_band_{};
  std::array<Biquad, ATELIER_MAX_CHANNELS> body_ref_lp_{};
  std::array<double, ATELIER_MAX_CHANNELS> sib_env_{0.0, 0.0};
  std::array<double, ATELIER_MAX_CHANNELS> body_env_{0.0, 0.0};
  std::array<double, ATELIER_MAX_CHANNELS> gr_db_state_{0.0, 0.0};
};

// =============================================================================
// Stage 6: Optical Leveling Compressor + Boost Maximizer (0..+10) + Soft Clipper
// =============================================================================
class Stage6OpticalMaximizer {
 public:
  void configure(
      double sample_rate,
      double boost_level,
      double style_comp_ratio,
      double style_attack_ms) noexcept {
    sample_rate_ = sample_rate;
    const double norm = std::clamp(boost_level, 0.0, 10.0) * 0.1;  // 0.0 .. 1.0

    // Blueprint ranges:
    //   Threshold: -18 dBFS (Boost=0) .. -28 dBFS (Boost=10)
    //   Ratio:     max(style_ratio, 2.0) .. 4.5:1
    //   Soft knee: 6.0 dB | Attack: 12 ms (8 ms for Amped) | Release: 120 ms
    //   Makeup:    0.0 dB .. +10.0 dB
    threshold_db_ = -18.0 - 10.0 * norm;
    const double min_ratio = std::clamp(style_comp_ratio, 1.8, 3.5);
    ratio_ = min_ratio + (4.5 - min_ratio) * norm;
    knee_db_ = 6.0;
    makeup_gain_lin_ = dbToLinear(10.0 * norm);
    attack_coeff_ = expCoeffFromMs(style_attack_ms, sample_rate_);
    release_coeff_ = expCoeffFromMs(120.0, sample_rate_);
    rms_coeff_ = expCoeffFromMs(10.0, sample_rate_);
  }

  void reset() noexcept {
    rms_sq_env_ = 0.0;
    gr_db_state_ = 0.0;
    block_max_gr_db_ = 0.0;
  }

  /* Stereo-linked processing across [num_frames x num_channels] interleaved buffer. */
  double processInPlace(double* interleaved, int32_t num_frames, int32_t num_channels) noexcept {
    const double half_knee = knee_db_ * 0.5;
    const double slope = 1.0 - (1.0 / std::max(1.0, ratio_));
    double max_gr_db = 0.0;

    for (int32_t frame = 0; frame < num_frames; ++frame) {
      const int32_t base = frame * num_channels;

      // Stereo-linked detector energy (max abs squared across channels)
      double det_abs = 0.0;
      for (int32_t ch = 0; ch < num_channels; ++ch) {
        det_abs = std::max(det_abs, std::abs(interleaved[base + ch]));
      }
      rms_sq_env_ = rms_coeff_ * rms_sq_env_ + (1.0 - rms_coeff_) * (det_abs * det_abs);
      const double level_db = linearToDb(std::sqrt(std::max(rms_sq_env_, kEpsilon * kEpsilon)));

      // Soft-knee optical gain computer (6 dB knee)
      const double diff = level_db - threshold_db_;
      double target_gr_db = 0.0;
      if (diff > -half_knee && diff < half_knee) {
        const double x_k = diff + half_knee;
        target_gr_db = -slope * (x_k * x_k) / (2.0 * knee_db_);
      } else if (diff >= half_knee) {
        target_gr_db = -slope * diff;
      }

      const double env_c = (target_gr_db < gr_db_state_) ? attack_coeff_ : release_coeff_;
      gr_db_state_ = env_c * gr_db_state_ + (1.0 - env_c) * target_gr_db;
      max_gr_db = std::min(max_gr_db, gr_db_state_);

      const double total_gain = dbToLinear(gr_db_state_) * makeup_gain_lin_;

      for (int32_t ch = 0; ch < num_channels; ++ch) {
        const double driven = interleaved[base + ch] * total_gain;
        interleaved[base + ch] = softClipTransparent(driven);
      }
    }

    block_max_gr_db_ = max_gr_db;
    return max_gr_db;
  }

 private:
  /* Transparent soft clipper: bit-linear below -2.5 dBFS (~0.75), smooth tanh knee up to -0.3 dBFS (~0.966). */
  static inline double softClipTransparent(double x) noexcept {
    constexpr double kKneeStart = 0.75;
    constexpr double kCeiling = 0.966;
    constexpr double kHeadroom = kCeiling - kKneeStart;
    const double ax = std::abs(x);
    if (ax <= kKneeStart) {
      return x;
    }
    const double excess = (ax - kKneeStart) / kHeadroom;
    const double shaped = kKneeStart + kHeadroom * std::tanh(excess);
    return (x >= 0.0) ? shaped : -shaped;
  }

  double sample_rate_ = 48000.0;
  double threshold_db_ = -23.0;
  double ratio_ = 3.5;
  double knee_db_ = 6.0;
  double makeup_gain_lin_ = 1.778;
  double attack_coeff_ = 0.9982;
  double release_coeff_ = 0.9998;
  double rms_coeff_ = 0.9979;
  double rms_sq_env_ = 0.0;
  double gr_db_state_ = 0.0;
  double block_max_gr_db_ = 0.0;
};

}  // namespace atelier::dsp

#endif  // ATELIER_DSP_STAGES_1_TO_6_HPP
