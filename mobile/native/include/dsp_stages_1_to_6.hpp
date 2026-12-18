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
// Stage 3 Specification: 6 Studio Signature Vocal Curves (@ 48 kHz)
//   - NATURAL: 100% transparent unity reference (preserves raw capture/source)
//   - STANDARD / THUMP / AMPED / LYRIC / DEEP: unmistakable broadcast voicings
// =============================================================================
struct StyleEqBandSpec {
  enum class Type : uint8_t { kNone = 0, kPeak = 1, kHighShelf = 2 };
  Type type = Type::kNone;
  double freq_hz = 1000.0;
  double q = 1.0;
  double gain_db = 0.0;
};

struct StylePresetSpec {
  double hpf_hz = 50.0;
  double comp_ratio = 2.5;
  double comp_attack_ms = 12.0;
  double base_warmth = 0.0;
  double base_deesser = 0.0;
  double base_boost_level = 0.0;
  double deesser_sensitivity_boost_db = 0.0;
  std::array<StyleEqBandSpec, 4> bands{};
};

inline constexpr StylePresetSpec styleSpecFor(int32_t preset) noexcept {
  using T = StyleEqBandSpec::Type;
  switch (preset) {
    case ATELIER_STYLE_BROADCAST:
      // Flagship Broadcast Reference (calibrated to extracted Khaled Al-Najjar LTAS curve):
      // 78 Hz HPF, +1.2 dB @ 118 Hz chest anchor, -2.8 dB @ 250 Hz low-mid mud trim,
      // +2.5 dB @ 3.32 kHz Arabic presence bell, +2.0 dB @ 11.2 kHz condenser air shelf,
      // split-band 5.5-8.5 kHz de-esser, and smooth 2.8:1 optical leveling.
      return StylePresetSpec{
          .hpf_hz = 78.0,
          .comp_ratio = 2.8,
          .comp_attack_ms = 12.0,
          .base_warmth = 0.14,
          .base_deesser = 0.36,
          .base_boost_level = 2.4,
          .deesser_sensitivity_boost_db = 2.0,
          .bands = {{
              {T::kPeak, 118.0, 0.90, +1.2},
              {T::kPeak, 250.0, 1.15, -2.8},
              {T::kPeak, 3320.0, 0.80, +2.5},
              {T::kHighShelf, 11200.0, 0.7071, +2.0},
          }},
      };

    case ATELIER_STYLE_NATURAL:
      // Studio Reference: flat 0 dB tonal curve, gentle 42 Hz sub-rumble protection only
      return StylePresetSpec{
          .hpf_hz = 42.0,
          .comp_ratio = 1.8,
          .comp_attack_ms = 14.0,
          .base_warmth = 0.00,
          .deesser_sensitivity_boost_db = 0.0,
          .bands = {{
              {T::kNone, 1000.0, 1.0, 0.0},
              {T::kNone, 1000.0, 1.0, 0.0},
              {T::kNone, 1000.0, 1.0, 0.0},
              {T::kNone, 1000.0, 1.0, 0.0},
          }},
      };

    case ATELIER_STYLE_THUMP:
      // Punchy Chest: rich 105 Hz proximity weight, clean 320 Hz scoop, 4.2 kHz articulation
      return StylePresetSpec{
          .hpf_hz = 52.0,
          .comp_ratio = 2.9,
          .comp_attack_ms = 11.0,
          .base_warmth = 0.22,
          .deesser_sensitivity_boost_db = 0.0,
          .bands = {{
              {T::kPeak, 105.0, 0.85, +4.0},
              {T::kPeak, 320.0, 1.25, -2.5},
              {T::kPeak, 4200.0, 1.0, +2.0},
              {T::kHighShelf, 11500.0, 0.7071, +0.8},
          }},
      };

    case ATELIER_STYLE_AMPED:
      // High-Energy Broadcast: tight low punch, forward 3.2 kHz cut-through, airy 10 kHz top
      return StylePresetSpec{
          .hpf_hz = 65.0,
          .comp_ratio = 3.6,
          .comp_attack_ms = 8.0,
          .base_warmth = 0.14,
          .deesser_sensitivity_boost_db = 1.0,
          .bands = {{
              {T::kPeak, 115.0, 0.9, +2.5},
              {T::kPeak, 300.0, 1.15, -3.0},
              {T::kPeak, 3200.0, 0.95, +4.0},
              {T::kHighShelf, 10000.0, 0.7071, +3.0},
          }},
      };

    case ATELIER_STYLE_LYRIC:
      // Clear Articulation: intimate diction clarity, crisp consonant detail, protected sibilance
      return StylePresetSpec{
          .hpf_hz = 75.0,
          .comp_ratio = 2.2,
          .comp_attack_ms = 12.0,
          .base_warmth = 0.06,
          .deesser_sensitivity_boost_db = 2.5,
          .bands = {{
              {T::kPeak, 240.0, 1.2, -2.5},
              {T::kPeak, 2800.0, 1.0, +3.0},
              {T::kHighShelf, 9500.0, 0.7071, +2.4},
              {T::kNone, 1000.0, 1.0, 0.0},
          }},
      };

    case ATELIER_STYLE_DEEP:
      // Cinematic Trailer Baritone: commanding 90 Hz chest authority, velvet top rolloff
      return StylePresetSpec{
          .hpf_hz = 48.0,
          .comp_ratio = 2.7,
          .comp_attack_ms = 12.0,
          .base_warmth = 0.36,
          .deesser_sensitivity_boost_db = 0.0,
          .bands = {{
              {T::kPeak, 90.0, 0.80, +4.8},
              {T::kPeak, 210.0, 1.10, +1.5},
              {T::kPeak, 380.0, 1.20, -2.0},
              {T::kHighShelf, 9500.0, 0.7071, -1.8},
          }},
      };

    case ATELIER_STYLE_STANDARD:
    default:
      // Balanced Broadcast: clean boxiness removal + natural studio presence & silky air
      return StylePresetSpec{
          .hpf_hz = 58.0,
          .comp_ratio = 2.5,
          .comp_attack_ms = 12.0,
          .base_warmth = 0.08,
          .deesser_sensitivity_boost_db = 0.0,
          .bands = {{
              {T::kPeak, 280.0, 1.2, -2.0},
              {T::kPeak, 3400.0, 1.0, +2.2},
              {T::kHighShelf, 10500.0, 0.7071, +1.5},
              {T::kNone, 1000.0, 1.0, 0.0},
          }},
      };
  }
}

// =============================================================================
// Stage 2: 8-Band Spectral Noise Reduction + Impulsive Mouth-Click Suppressor
//          + >4.5 kHz Arabic/English Consonant Guard (Zero Heap Allocation)
//
// Upgrades single-band gate to an 8-band Linkwitz-Riley-style crossover bank
// (split frequencies: 160, 350, 750, 1500, 3000, 5200, 8500 Hz) where every
// band tracks its own adaptive minimum-statistics noise floor and applies a
// smooth Wiener spectral suppression curve — cleaning room hiss & hum EVEN
// DURING ACTIVE SPEECH without pumping, plus a fast-transient mouth-click
// detector (2.5-10 kHz impulse guard) that softens clicks without touching
// Arabic or English consonant pronunciation.
// =============================================================================
class Stage2NoiseReducer {
 public:
  static constexpr size_t kNumSplits = 7;
  static constexpr size_t kNumBands = kNumSplits + 1;  // 8 full-spectrum bands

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
    sample_rate_ = std::clamp(sample_rate, 8000.0, 96000.0);
    constexpr std::array<double, kNumSplits> kSplitHz = {
        160.0, 350.0, 750.0, 1500.0, 3000.0, 5200.0, 8500.0};

    for (size_t ch = 0; ch < ATELIER_MAX_CHANNELS; ++ch) {
      for (size_t s = 0; s < kNumSplits; ++s) {
        // 2nd-order Butterworth split pairs (complimentary LP + HP)
        split_lp_[ch][s].configureLowPass(sample_rate_, kSplitHz[s], 0.7071067811865476);
      }
      speech_band_[ch].configureBandPass(sample_rate_, 1200.0, 0.7);
      // Mouth-click detector band (2.8 - 10 kHz sharp transient focus)
      click_hp_[ch].configureHighPass(sample_rate_, 2800.0, 0.7071067811865476);
      click_lp_[ch].configureLowPass(sample_rate_, 10000.0, 0.7071067811865476);
#if defined(ATELIER_HAS_RNNOISE)
      if (rnnoise_states_[ch] == nullptr) {
        rnnoise_states_[ch] = rnnoise_create(nullptr);
      }
#endif
    }

    click_fast_c_ = expCoeffFromMs(0.35, sample_rate_);
    click_slow_c_ = expCoeffFromMs(14.0, sample_rate_);
    click_gain_att_ = expCoeffFromMs(0.25, sample_rate_);
    click_gain_rel_ = expCoeffFromMs(3.5, sample_rate_);
    reset();
  }

  void reset() noexcept {
    for (size_t ch = 0; ch < ATELIER_MAX_CHANNELS; ++ch) {
      for (size_t s = 0; s < kNumSplits; ++s) {
        split_lp_[ch][s].reset();
      }
      for (size_t b = 0; b < kNumBands; ++b) {
        band_noise_floor_db_[ch][b] = -64.0;
        band_floor_init_[ch][b] = false;
        band_smoothed_gain_[ch][b] = 1.0;
      }
      speech_band_[ch].reset();
      click_hp_[ch].reset();
      click_lp_[ch].reset();
      click_fast_env_[ch] = 1e-6;
      click_slow_env_[ch] = 1e-6;
      click_gain_state_[ch] = 1.0;
      broadband_floor_db_[ch] = -62.0;
      broadband_init_[ch] = false;
      expander_gain_[ch] = 1.0;
    }
  }

  /* Processes in-place across [num_frames x num_channels] interleaved stereo/mono.
   * Zero algorithmic latency & 100% bit-transparent when amount <= 0.005 (OFF). */
  void processInPlace(
      double* interleaved,
      int32_t num_frames,
      int32_t num_channels,
      float noise_reduction_amount) noexcept {
    const double amount = static_cast<double>(clampFloat(noise_reduction_amount, 0.0f, 1.0f));
    if (amount <= 0.005) {
      return;
    }

    // Calibrated 3-tier non-gating broadcast suppression profiles:
    // NEVER drops pauses to -96 dBFS digital silence; enforces a smooth, organic
    // attenuation floor settling naturally around -58 to -62 dBFS so breaths and
    // Arabic word endings stay intact.
    constexpr double kOrganicPauseFloorDb = -60.5;
    double wet_mix = 0.0;
    double max_atten_db = 0.0;
    double oversubtraction = 1.1;
    bool expander_enabled = false;
    double exp_thresh_db = -50.0;
    double exp_ratio = 1.35;
    double exp_release_ms = 125.0;
    double declick_strength = 0.0;

    if (amount <= 0.33) {
      const double t = (amount - 0.005) / 0.325;
      wet_mix = 0.45 + 0.25 * t;
      max_atten_db = -7.5;
      oversubtraction = 1.15;
      expander_enabled = false;
      declick_strength = 0.35 + 0.20 * t;
    } else if (amount <= 0.66) {
      const double t = (amount - 0.33) / 0.33;
      wet_mix = 0.72 + 0.16 * t;
      max_atten_db = -11.5;
      oversubtraction = 1.35;
      expander_enabled = true;
      exp_thresh_db = -47.0;
      exp_ratio = 1.35;
      exp_release_ms = 135.0;
      declick_strength = 0.58 + 0.20 * t;
    } else {
      const double t = (amount - 0.66) / 0.34;
      wet_mix = 0.88 + 0.10 * t;
      max_atten_db = -15.5;
      oversubtraction = 1.55;
      expander_enabled = true;
      exp_thresh_db = -44.0;
      exp_ratio = 1.55;
      exp_release_ms = 150.0;
      declick_strength = 0.78 + 0.22 * t;
    }

    const double gain_att_c = expCoeffFromMs(5.0, sample_rate_);
    const double gain_rel_c = expCoeffFromMs(65.0, sample_rate_);
    const double exp_att_c = expCoeffFromMs(8.0, sample_rate_);
    const double exp_rel_c = expCoeffFromMs(exp_release_ms, sample_rate_);

    const int32_t clamped_frames = std::min<int32_t>(num_frames, ATELIER_BLOCK_FRAMES);

    for (int32_t ch = 0; ch < num_channels; ++ch) {
      const size_t c = static_cast<size_t>(ch);

      // 1. Decompose chunk into 8 exact complementary bands (sum of bands == original sample!)
      std::array<double, kNumBands> band_sum_sq{};
      double full_sum_sq = 0.0;
      double speech_sum_sq = 0.0;

      for (int32_t i = 0; i < clamped_frames; ++i) {
        const double x = interleaved[i * num_channels + ch];
        full_sum_sq += x * x;
        const double sp = speech_band_[c].process(x);
        speech_sum_sq += sp * sp;

        double rem = x;
        for (size_t s = 0; s < kNumSplits; ++s) {
          const double lp = split_lp_[c][s].process(rem);
          band_buf_[s][static_cast<size_t>(i)] = lp;
          band_sum_sq[s] += lp * lp;
          rem -= lp;
        }
        band_buf_[kNumSplits][static_cast<size_t>(i)] = rem;
        band_sum_sq[kNumSplits] += rem * rem;
      }

      const double inv_n = 1.0 / static_cast<double>(std::max<int32_t>(1, clamped_frames));
      const double full_rms_db = linearToDb(std::sqrt(full_sum_sq * inv_n));
      const double speech_rms_db = linearToDb(std::sqrt(speech_sum_sq * inv_n));

      // Update broadband floor for pause expander
      if (!broadband_init_[c]) {
        broadband_floor_db_[c] = std::clamp(full_rms_db, -86.0, -34.0);
        broadband_init_[c] = true;
      } else if (full_rms_db < broadband_floor_db_[c]) {
        broadband_floor_db_[c] = 0.82 * broadband_floor_db_[c] + 0.18 * full_rms_db;
      } else if (full_rms_db < -32.0 && full_rms_db < broadband_floor_db_[c] + 10.0) {
        broadband_floor_db_[c] = 0.975 * broadband_floor_db_[c] + 0.025 * full_rms_db;
      }
      broadband_floor_db_[c] = std::clamp(broadband_floor_db_[c], -86.0, -32.0);

      const double global_snr_db = speech_rms_db - broadband_floor_db_[c];
      const double speech_prob = std::clamp((global_snr_db - 3.5) / 11.0, 0.0, 1.0);

      // Organic Pause Floor Guard: never push quiet pauses below kOrganicPauseFloorDb (-60.5 dBFS).
      // If input pause is already <= -59.5 dBFS, cap attenuation to a gentle -2.0 dB polish.
      double block_max_atten_db = max_atten_db;
      if (speech_prob < 0.30) {
        if (full_rms_db <= kOrganicPauseFloorDb + 1.0) {
          block_max_atten_db = -2.0;
        } else {
          block_max_atten_db = std::max(max_atten_db, kOrganicPauseFloorDb - full_rms_db);
        }
      }
      const double min_band_gain = dbToLinear(block_max_atten_db);

      // Compute per-band adaptive Wiener gain targets
      std::array<double, kNumBands> target_band_gain{};
      double mean_wiener_gain = 0.0;
      for (size_t b = 0; b < kNumBands; ++b) {
        const double b_rms_db = linearToDb(std::sqrt(band_sum_sq[b] * inv_n));

        if (!band_floor_init_[c][b]) {
          band_noise_floor_db_[c][b] = std::clamp(b_rms_db, -78.0, -36.0);
          band_floor_init_[c][b] = true;
        } else if (b_rms_db < band_noise_floor_db_[c][b]) {
          // Track downward smoothly to lock onto true quiet room noise floor
          band_noise_floor_db_[c][b] = 0.78 * band_noise_floor_db_[c][b] + 0.22 * b_rms_db;
        } else if (b_rms_db < band_noise_floor_db_[c][b] + 9.0 && b_rms_db < -34.0) {
          // Drift upward very slowly only during steady background noise
          band_noise_floor_db_[c][b] = 0.985 * band_noise_floor_db_[c][b] + 0.015 * b_rms_db;
        }
        band_noise_floor_db_[c][b] = std::clamp(band_noise_floor_db_[c][b], -78.0, -34.0);

        // Wiener spectral gain rule: G = max(G_min, 1 - alpha * (N / X))
        const double band_pwr = std::max(1e-12, band_sum_sq[b] * inv_n);
        const double noise_lin = dbToLinear(band_noise_floor_db_[c][b]);
        const double noise_pwr = noise_lin * noise_lin;

        // Gentler oversubtraction in speech core (bands 1..4) and consonant guard (bands 5..6 during speech)
        double band_alpha = oversubtraction;
        if (b >= 5 && speech_prob > 0.35) {
          // Protect >3 kHz Arabic/English fricatives (س، ش، ف، ث، s, f, t, k) during active diction
          band_alpha *= (1.0 - 0.50 * speech_prob);
        } else if (b == 0) {
          // Slightly stronger hum/AC rumble clean below 160 Hz
          band_alpha *= 1.15;
        }

        const double wiener = std::clamp(1.0 - band_alpha * (noise_pwr / band_pwr), 0.0, 1.0);
        // Smooth power-spectral floor shape (sqrt-Wiener avoids harsh musical gating)
        const double smooth_wiener = std::sqrt(wiener);
        const double g_band = std::max(min_band_gain, smooth_wiener);
        target_band_gain[b] = (1.0 - wet_mix) + wet_mix * g_band;
        mean_wiener_gain += target_band_gain[b];
      }
      mean_wiener_gain /= static_cast<double>(kNumBands);

      // Compute gentle organic pause cushion (never drops output below kOrganicPauseFloorDb!)
      double target_exp_gain = 1.0;
      if (expander_enabled && full_rms_db > kOrganicPauseFloorDb + 1.5) {
        const double adaptive_thresh = std::max(exp_thresh_db, broadband_floor_db_[c] + 4.5);
        if (full_rms_db < adaptive_thresh) {
          const double wiener_cut_db = linearToDb(std::max(mean_wiener_gain, 0.05));
          const double remaining_headroom_db =
              std::min(0.0, (kOrganicPauseFloorDb - full_rms_db) - wiener_cut_db);
          if (remaining_headroom_db < -0.2) {
            const double below_db = adaptive_thresh - full_rms_db;
            const double cut_db = std::clamp(
                -below_db * (exp_ratio - 1.0),
                std::max(-4.5, remaining_headroom_db),
                0.0);
            target_exp_gain = dbToLinear(cut_db);
          }
        }
      }

      // 2. Reconstruct cleaned multi-band signal + apply fast transient mouth-click suppressor
      for (int32_t i = 0; i < clamped_frames; ++i) {
        double y = 0.0;
        for (size_t b = 0; b < kNumBands; ++b) {
          const double g_t = target_band_gain[b];
          const double c_g = (g_t > band_smoothed_gain_[c][b]) ? gain_att_c : gain_rel_c;
          band_smoothed_gain_[c][b] = c_g * band_smoothed_gain_[c][b] + (1.0 - c_g) * g_t;
          y += band_buf_[b][static_cast<size_t>(i)] * band_smoothed_gain_[c][b];
        }

        // Smooth pause expander
        const double c_e = (target_exp_gain > expander_gain_[c]) ? exp_att_c : exp_rel_c;
        expander_gain_[c] = c_e * expander_gain_[c] + (1.0 - c_e) * target_exp_gain;
        y *= expander_gain_[c];

        // Zero-latency impulsive mouth-click guard (2.8 - 10 kHz narrow spike attenuation)
        if (declick_strength > 0.01) {
          const double hf = click_lp_[c].process(click_hp_[c].process(y));
          const double ahf = std::abs(hf);
          click_fast_env_[c] = click_fast_c_ * click_fast_env_[c] + (1.0 - click_fast_c_) * ahf;
          click_slow_env_[c] = click_slow_c_ * click_slow_env_[c] + (1.0 - click_slow_c_) * ahf;

          // Mouth clicks spike sharply (>4.2x / +12.5 dB above local 14 ms HF vocal bed)
          const double ratio = click_fast_env_[c] / std::max(click_slow_env_[c], 1e-5);
          double target_click_g = 1.0;
          if (ratio > 4.2 && click_fast_env_[c] > 0.004) {
            const double excess = std::clamp((ratio - 4.2) / 6.0, 0.0, 1.0);
            target_click_g = 1.0 - (0.82 * declick_strength * excess);
          }
          const double cc = (target_click_g < click_gain_state_[c]) ? click_gain_att_ : click_gain_rel_;
          click_gain_state_[c] = cc * click_gain_state_[c] + (1.0 - cc) * target_click_g;

          // Attenuate ONLY the isolated impulsive click band, preserving vowel/consonant body
          y -= hf * (1.0 - click_gain_state_[c]);
        }

        interleaved[i * num_channels + ch] = y;
      }
    }
  }

 private:
  double sample_rate_ = 48000.0;
  std::array<std::array<Biquad, kNumSplits>, ATELIER_MAX_CHANNELS> split_lp_{};
  std::array<std::array<double, ATELIER_BLOCK_FRAMES>, kNumBands> band_buf_{};
  std::array<std::array<double, kNumBands>, ATELIER_MAX_CHANNELS> band_noise_floor_db_{};
  std::array<std::array<bool, kNumBands>, ATELIER_MAX_CHANNELS> band_floor_init_{};
  std::array<std::array<double, kNumBands>, ATELIER_MAX_CHANNELS> band_smoothed_gain_{};

  std::array<Biquad, ATELIER_MAX_CHANNELS> speech_band_{};
  std::array<Biquad, ATELIER_MAX_CHANNELS> click_hp_{};
  std::array<Biquad, ATELIER_MAX_CHANNELS> click_lp_{};
  std::array<double, ATELIER_MAX_CHANNELS> click_fast_env_{1e-6, 1e-6};
  std::array<double, ATELIER_MAX_CHANNELS> click_slow_env_{1e-6, 1e-6};
  std::array<double, ATELIER_MAX_CHANNELS> click_gain_state_{1.0, 1.0};
  double click_fast_c_ = 0.94;
  double click_slow_c_ = 0.998;
  double click_gain_att_ = 0.92;
  double click_gain_rel_ = 0.994;

  std::array<double, ATELIER_MAX_CHANNELS> broadband_floor_db_{-62.0, -62.0};
  std::array<bool, ATELIER_MAX_CHANNELS> broadband_init_{false, false};
  std::array<double, ATELIER_MAX_CHANNELS> expander_gain_{1.0, 1.0};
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
// Stage 4: 3-Band Smart Tone EQ + Parallel Analog Tube Warmth (65-240 Hz)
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
    // Audible, lush analog warmth parallel bus: 0 when off, smoothly -18 dB .. -7.5 dB when active
    if (warmth_ <= 0.001) {
      warmth_blend_lin_ = 0.0;
    } else {
      const double blend_db = -18.5 + 11.0 * warmth_;
      warmth_blend_lin_ = dbToLinear(blend_db) * std::min(1.0, warmth_ * 4.0);
    }

    for (size_t ch = 0; ch < ATELIER_MAX_CHANNELS; ++ch) {
      // Bass: Musical Bell @ 115 Hz (Q=0.80, rich vocal chest resonance)
      bass_eq_[ch].configurePeak(sample_rate, 115.0, 0.80, bass_db);

      // Smart dual-mode Mids: negative cuts 310 Hz boxiness, positive boosts 1.35 kHz presence body
      if (mids_db < -0.01) {
        mids_eq_[ch].configurePeak(sample_rate, 310.0, 1.15, mids_db);
      } else if (mids_db > 0.01) {
        mids_eq_[ch].configurePeak(sample_rate, 1350.0, 0.85, mids_db);
      } else {
        mids_eq_[ch].setBypass();
      }

      // Treble: 70% Bell presence @ 3.8 kHz + 100% High-Shelf silk @ 10.5 kHz
      treble_presence_[ch].configurePeak(sample_rate, 3800.0, 0.95, treble_db * 0.70);
      treble_air_[ch].configureHighShelf(sample_rate, 10500.0, treble_db, 0.7071067811865476);

      // Parallel Analog Tube Warmth bus (extract 60-180 Hz -> even-harmonic saturation -> shape 70-260 Hz)
      warmth_in_hp_[ch].configureHighPass(sample_rate, 60.0, 0.7071067811865476);
      warmth_in_lp_[ch].configureLowPass(sample_rate, 180.0, 0.7071067811865476);
      warmth_out_hp_[ch].configureHighPass(sample_rate, 70.0, 0.7071067811865476);
      warmth_out_lp_[ch].configureLowPass(sample_rate, 260.0, 0.7071067811865476);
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
      // Asymmetric triode shaper generating rich 2nd + smooth 3rd harmonics
      constexpr double kBias = 0.22;
      const double drive = 2.2 + 3.2 * warmth_;
      const double shaped = std::tanh(drive * sub + kBias) - std::tanh(kBias);
      const double enriched = shaped + 0.45 * (sub * sub);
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
// Stage 5: Precision Split-Band Dynamic De-Esser (6.8 kHz, <= -10 dB)
// Isolates harsh 5.4-8.8 kHz sibilance with dual-stage sidechain clarity while
// leaving 10.5+ kHz studio air completely untouched.
// =============================================================================
class Stage5DynamicDeEsser {
 public:
  void configure(
      double sample_rate,
      double amount,
      double style_sensitivity_boost_db) noexcept {
    sample_rate_ = sample_rate;
    amount_ = std::clamp(amount, 0.0, 1.0);
    // Threshold tightens cleanly from -18 dBFS down to -34 dBFS; max cut capped to avoid lisp
    threshold_db_ = -18.0 - 16.0 * amount_ - style_sensitivity_boost_db;
    max_cut_db_ = -7.5 * amount_;
    attack_coeff_ = expCoeffFromMs(1.0, sample_rate_);
    release_coeff_ = expCoeffFromMs(40.0, sample_rate_);

    for (size_t ch = 0; ch < ATELIER_MAX_CHANNELS; ++ch) {
      // Q=1.85 @ 6.8 kHz isolates the exact 5.5 - 8.5 kHz Arabic sibilance band
      sib_band_[ch].configureBandPass(sample_rate_, 6800.0, 1.85);
      sib_det_band_[ch].configureBandPass(sample_rate_, 6800.0, 2.05);
      body_ref_lp_[ch].configureLowPass(sample_rate_, 3400.0, 0.7071067811865476);
    }
  }

  void reset() noexcept {
    for (size_t ch = 0; ch < ATELIER_MAX_CHANNELS; ++ch) {
      sib_band_[ch].reset();
      sib_det_band_[ch].reset();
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
    const double det_sib = sib_det_band_[ch].process(sib);
    const double body = body_ref_lp_[ch].process(x);
    const double abs_sib = std::abs(det_sib);
    const double abs_body = std::abs(body);

    const double c_sib = (abs_sib > sib_env_[ch]) ? attack_coeff_ : release_coeff_;
    sib_env_[ch] = c_sib * sib_env_[ch] + (1.0 - c_sib) * abs_sib;

    const double c_body = (abs_body > body_env_[ch]) ? attack_coeff_ : release_coeff_;
    body_env_[ch] = c_body * body_env_[ch] + (1.0 - c_body) * abs_body;

    const double sib_db = linearToDb(sib_env_[ch]);
    const double body_db = linearToDb(body_env_[ch]);

    double target_gr_db = 0.0;
    if (sib_db > threshold_db_ && sib_db > (body_db - 18.0)) {
      const double over_db = sib_db - threshold_db_;
      target_gr_db = std::clamp(-0.80 * over_db, max_cut_db_, 0.0);
    }

    const double c_gr = (target_gr_db < gr_db_state_[ch]) ? attack_coeff_ : release_coeff_;
    gr_db_state_[ch] = c_gr * gr_db_state_[ch] + (1.0 - c_gr) * target_gr_db;

    const double band_gain = dbToLinear(gr_db_state_[ch]);
    return x - sib * (1.0 - band_gain);
  }

  double lastGainReductionDb() const noexcept {
    return std::min(gr_db_state_[0], gr_db_state_[1]);
  }

 private:
  double sample_rate_ = 48000.0;
  double amount_ = 0.0;
  double threshold_db_ = -18.0;
  double max_cut_db_ = 0.0;
  double attack_coeff_ = 0.974;
  double release_coeff_ = 0.99945;
  std::array<Biquad, ATELIER_MAX_CHANNELS> sib_band_{};
  std::array<Biquad, ATELIER_MAX_CHANNELS> sib_det_band_{};
  std::array<Biquad, ATELIER_MAX_CHANNELS> body_ref_lp_{};
  std::array<double, ATELIER_MAX_CHANNELS> sib_env_{0.0, 0.0};
  std::array<double, ATELIER_MAX_CHANNELS> body_env_{0.0, 0.0};
  std::array<double, ATELIER_MAX_CHANNELS> gr_db_state_{0.0, 0.0};
};

// =============================================================================
// Stage 6: Optical Leveling Compressor + Boost Maximizer (0..+10) + Soft Clipper
//   - At Boost == 0.0: 100% transparent unity bypass (zero dynamic squashing!)
//   - At Boost > 0.0: progressive LA-2A style optical leveling + makeup gain
// =============================================================================
class Stage6OpticalMaximizer {
 public:
  void configure(
      double sample_rate,
      double boost_level,
      double style_comp_ratio,
      double style_attack_ms) noexcept {
    sample_rate_ = sample_rate;
    boost_level_ = std::clamp(boost_level, 0.0, 10.0);
    const double norm = boost_level_ * 0.1;  // 0.0 .. 1.0

    // Clean bypass when boost_level <= 0.01 so raw/imported files keep 100% original dynamics
    active_ = (boost_level_ > 0.01);

    // Progressive broadcast ranges:
    //   Threshold: -16 dBFS (low boost) .. -28 dBFS (Boost=10)
    //   Ratio:     1.3:1 -> style_ratio .. 4.5:1
    //   Makeup:    0.0 dB .. +11.5 dB
    threshold_db_ = -16.0 - 12.0 * norm;
    const double target_style_ratio = std::clamp(style_comp_ratio, 1.8, 3.6);
    const double low_ratio = 1.0 + (target_style_ratio - 1.0) * std::min(1.0, norm * 3.0);
    ratio_ = low_ratio + (4.5 - low_ratio) * norm;
    knee_db_ = 6.0;
    makeup_gain_lin_ = dbToLinear(11.5 * norm);
    attack_coeff_ = expCoeffFromMs(style_attack_ms, sample_rate_);
    release_coeff_ = expCoeffFromMs(115.0, sample_rate_);
    rms_coeff_ = expCoeffFromMs(10.0, sample_rate_);
  }

  void reset() noexcept {
    rms_sq_env_ = 0.0;
    gr_db_state_ = 0.0;
    block_max_gr_db_ = 0.0;
  }

  /* Stereo-linked processing across [num_frames x num_channels] interleaved buffer. */
  double processInPlace(double* interleaved, int32_t num_frames, int32_t num_channels) noexcept {
    if (!active_) {
      block_max_gr_db_ = 0.0;
      return 0.0;
    }

    const double half_knee = knee_db_ * 0.5;
    const double slope = 1.0 - (1.0 / std::max(1.0, ratio_));
    double max_gr_db = 0.0;

    for (int32_t frame = 0; frame < num_frames; ++frame) {
      const int32_t base = frame * num_channels;

      double det_abs = 0.0;
      for (int32_t ch = 0; ch < num_channels; ++ch) {
        det_abs = std::max(det_abs, std::abs(interleaved[base + ch]));
      }
      rms_sq_env_ = rms_coeff_ * rms_sq_env_ + (1.0 - rms_coeff_) * (det_abs * det_abs);
      const double level_db = linearToDb(std::sqrt(std::max(rms_sq_env_, kEpsilon * kEpsilon)));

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
  static inline double softClipTransparent(double x) noexcept {
    constexpr double kKneeStart = 0.78;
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
  double boost_level_ = 0.0;
  bool active_ = false;
  double threshold_db_ = -16.0;
  double ratio_ = 1.0;
  double knee_db_ = 6.0;
  double makeup_gain_lin_ = 1.0;
  double attack_coeff_ = 0.9982;
  double release_coeff_ = 0.9998;
  double rms_coeff_ = 0.9979;
  double rms_sq_env_ = 0.0;
  double gr_db_state_ = 0.0;
  double block_max_gr_db_ = 0.0;
};

}  // namespace atelier::dsp

#endif  // ATELIER_DSP_STAGES_1_TO_6_HPP
