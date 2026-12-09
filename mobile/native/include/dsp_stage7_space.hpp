#ifndef ATELIER_DSP_STAGE7_SPACE_HPP
#define ATELIER_DSP_STAGE7_SPACE_HPP

#include "atelier_dsp.h"
#include "dsp_biquad.hpp"

#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>

namespace atelier::dsp {

// =============================================================================
// Fixed-Capacity Zero-Allocation Circular Delay Line (Float32 storage, Double I/O)
// =============================================================================
template <size_t kCapacity>
class FixedDelayLine {
 public:
  static_assert(kCapacity >= 16, "Delay line capacity too small.");

  void reset() noexcept {
    buffer_.fill(0.0f);
    write_pos_ = 0;
  }

  inline void push(double x) noexcept {
    buffer_[write_pos_] = static_cast<float>(x);
    if (++write_pos_ >= kCapacity) {
      write_pos_ = 0;
    }
  }

  /* Integer sample tap (delay_samples >= 1). */
  inline double readInt(size_t delay_samples) const noexcept {
    const size_t d = std::clamp<size_t>(delay_samples, 1, kCapacity - 1);
    const size_t idx = (write_pos_ + kCapacity - d) % kCapacity;
    return static_cast<double>(buffer_[idx]);
  }

  /* Linearly interpolated fractional tap for modulation & smooth delay sweeps. */
  inline double readFrac(double delay_samples) const noexcept {
    const double d = std::clamp(delay_samples, 1.0, static_cast<double>(kCapacity - 2));
    const size_t i0 = static_cast<size_t>(d);
    const double frac = d - static_cast<double>(i0);
    const size_t idx0 = (write_pos_ + kCapacity - i0) % kCapacity;
    const size_t idx1 = (idx0 == 0) ? (kCapacity - 1) : (idx0 - 1);
    const double s0 = static_cast<double>(buffer_[idx0]);
    const double s1 = static_cast<double>(buffer_[idx1]);
    return s0 + (s1 - s0) * frac;
  }

 private:
  std::array<float, kCapacity> buffer_{};
  size_t write_pos_ = 0;
};

// =============================================================================
// Stage 7A: Studio Reverb — Jon Dattorro Figure-of-Eight Diffused Tank
//   - 4 Input All-Pass diffusers (eliminates metallic ringing of Freeverb)
//   - 30 / 38 / 45 ms Pre-Delay for Room / Hall / Cathedral so vocals stay upfront
//   - Input Low-Cut (220 / 200 / 180 Hz) & Tank HF Damp (6.5 / 5.5 / 4.5 kHz)
//   - Subtle LFO tank modulation to prevent periodic flutter on sustained vowels
// =============================================================================
class Stage7StudioReverb {
 public:
  void configure(
      double sample_rate,
      int32_t reverb_space,
      double mix,
      double decay_norm) noexcept {
    sample_rate_ = std::clamp(sample_rate, 8000.0, 96000.0);
    space_ = clampInt(reverb_space, ATELIER_REVERB_OFF, ATELIER_REVERB_CATHEDRAL);
    wet_mix_ = (space_ == ATELIER_REVERB_OFF) ? 0.0 : std::clamp(mix, 0.0, 1.0);
    const double decay_t = std::clamp(decay_norm, 0.0, 1.0);

    // Blueprint exact space presets (@ 48 kHz: 30 ms = 1440, 38 ms = 1824, 45 ms = 2160)
    double pre_delay_ms = 30.0;
    double rt60_min = 0.6;
    double rt60_max = 0.9;
    double low_cut_hz = 220.0;
    double hf_damp_hz = 6500.0;

    switch (space_) {
      case ATELIER_REVERB_HALL:
        pre_delay_ms = 38.0;
        rt60_min = 1.4;
        rt60_max = 2.2;
        low_cut_hz = 200.0;
        hf_damp_hz = 5500.0;
        break;
      case ATELIER_REVERB_CATHEDRAL:
        pre_delay_ms = 45.0;
        rt60_min = 3.0;
        rt60_max = 4.8;
        low_cut_hz = 180.0;
        hf_damp_hz = 4500.0;
        break;
      case ATELIER_REVERB_ROOM:
      default:
        pre_delay_ms = 30.0;
        rt60_min = 0.6;
        rt60_max = 0.9;
        low_cut_hz = 220.0;
        hf_damp_hz = 6500.0;
        break;
    }

    const double sr_scale = sample_rate_ / 29761.0;  // Dattorro (1997) reference rate
    pre_delay_samples_ = std::clamp<size_t>(
        static_cast<size_t>(std::llround((pre_delay_ms * 0.001) * sample_rate_)),
        1,
        kMaxPreDelay - 1);

    // Input 4-stage All-Pass diffuser lengths scaled from Dattorro (142, 107, 379, 277)
    in_ap_len_[0] = scaleLen(142, sr_scale, kInApCap - 1);
    in_ap_len_[1] = scaleLen(107, sr_scale, kInApCap - 1);
    in_ap_len_[2] = scaleLen(379, sr_scale, kInApCap - 1);
    in_ap_len_[3] = scaleLen(277, sr_scale, kInApCap - 1);

    // Tank lengths scaled from Dattorro (672/4453/1800/3720 and 908/4217/2656/3163)
    tank_ap1_len_[0] = scaleLen(672, sr_scale, kTankAp1Cap - 32);
    tank_ap1_len_[1] = scaleLen(908, sr_scale, kTankAp1Cap - 32);
    tank_d1_len_[0] = scaleLen(4453, sr_scale, kTankD1Cap - 1);
    tank_d1_len_[1] = scaleLen(4217, sr_scale, kTankD1Cap - 1);
    tank_ap2_len_[0] = scaleLen(1800, sr_scale, kTankAp2Cap - 1);
    tank_ap2_len_[1] = scaleLen(2656, sr_scale, kTankAp2Cap - 1);
    tank_d2_len_[0] = scaleLen(3720, sr_scale, kTankD2Cap - 1);
    tank_d2_len_[1] = scaleLen(3163, sr_scale, kTankD2Cap - 1);

    // Output decorrelation taps scaled from Dattorro Table 2
    tap_l_[0] = scaleLen(266, sr_scale, tank_d1_len_[1] - 1);
    tap_l_[1] = scaleLen(2974, sr_scale, tank_d1_len_[1] - 1);
    tap_l_[2] = scaleLen(1913, sr_scale, tank_ap2_len_[1] - 1);
    tap_l_[3] = scaleLen(1996, sr_scale, tank_d2_len_[1] - 1);
    tap_l_[4] = scaleLen(1990, sr_scale, tank_d1_len_[0] - 1);
    tap_l_[5] = scaleLen(187, sr_scale, tank_ap2_len_[0] - 1);
    tap_l_[6] = scaleLen(1066, sr_scale, tank_d2_len_[0] - 1);

    tap_r_[0] = scaleLen(353, sr_scale, tank_d1_len_[0] - 1);
    tap_r_[1] = scaleLen(3627, sr_scale, tank_d1_len_[0] - 1);
    tap_r_[2] = scaleLen(1228, sr_scale, tank_ap2_len_[0] - 1);
    tap_r_[3] = scaleLen(2673, sr_scale, tank_d2_len_[0] - 1);
    tap_r_[4] = scaleLen(2111, sr_scale, tank_d1_len_[1] - 1);
    tap_r_[5] = scaleLen(335, sr_scale, tank_ap2_len_[1] - 1);
    tap_r_[6] = scaleLen(121, sr_scale, tank_d2_len_[1] - 1);

    // Physical RT60 -> Dattorro applies tank_decay_ twice per half-loop (g_half = tank_decay_^2)
    // so tank_decay_ = sqrt(10^(-3 * T_half / RT60)) = 10^(-1.5 * T_half / RT60).
    const double rt60_sec = rt60_min + (rt60_max - rt60_min) * decay_t;
    const double avg_half_samples = 0.5 * static_cast<double>(
        tank_ap1_len_[0] + tank_d1_len_[0] + tank_ap2_len_[0] + tank_d2_len_[0] +
        tank_ap1_len_[1] + tank_d1_len_[1] + tank_ap2_len_[1] + tank_d2_len_[1]);
    const double t_half_sec = avg_half_samples / sample_rate_;
    tank_decay_ = std::clamp(std::pow(10.0, -1.5 * t_half_sec / std::max(0.25, rt60_sec)), 0.25, 0.97);

    // Input Low-Cut HPF & 1-pole HF damping coefficient (exact cutoff mapping)
    in_low_cut_.configureHighPass(sample_rate_, low_cut_hz, 0.7071067811865476);
    in_bw_alpha_ = 1.0 - std::exp(-kTwoPi * std::min(12000.0, sample_rate_ * 0.42) / sample_rate_);
    hf_damp_alpha_ = 1.0 - std::exp(-kTwoPi * std::min(hf_damp_hz, sample_rate_ * 0.42) / sample_rate_);
    lfo_inc_0_ = kTwoPi * 0.70 / sample_rate_;
    lfo_inc_1_ = kTwoPi * 0.91 / sample_rate_;
    mod_excursion_ = 8.0 * sr_scale;
  }

  void reset() noexcept {
    pre_delay_.reset();
    in_low_cut_.reset();
    for (auto& ap : in_ap_) {
      ap.reset();
    }
    for (size_t s = 0; s < 2; ++s) {
      tank_ap1_[s].reset();
      tank_d1_[s].reset();
      tank_ap2_[s].reset();
      tank_d2_[s].reset();
      tank_damp_state_[s] = 0.0;
      tank_out_state_[s] = 0.0;
    }
    in_bw_state_ = 0.0;
    lfo_phase_0_ = 0.0;
    lfo_phase_1_ = 1.2;
  }

  inline bool isActive() const noexcept {
    return space_ != ATELIER_REVERB_OFF && wet_mix_ > 0.001;
  }

  /* Processes mono input send -> decorrelated stereo wet return (out_l, out_r). */
  inline void processSample(double mono_in, double& out_l, double& out_r) noexcept {
    if (!isActive()) {
      out_l = 0.0;
      out_r = 0.0;
      return;
    }

    // 1. Input Low-Cut (180-220 Hz) + Pre-Delay (30/38/45 ms) + Input Bandwidth LPF
    const double clean_in = in_low_cut_.process(mono_in);
    pre_delay_.push(clean_in);
    const double pre_delayed = pre_delay_.readInt(pre_delay_samples_);
    in_bw_state_ += in_bw_alpha_ * (pre_delayed - in_bw_state_);

    // 2. Four Input All-Pass Diffusers (Dattorro coefficients: 0.75, 0.75, 0.625, 0.625)
    constexpr std::array<double, 4> kInApGains = {0.75, 0.75, 0.625, 0.625};
    double diffused = in_bw_state_;
    for (size_t i = 0; i < 4; ++i) {
      const double d_out = in_ap_[i].readInt(in_ap_len_[i]);
      const double v = diffused - kInApGains[i] * d_out;
      in_ap_[i].push(v);
      diffused = d_out + kInApGains[i] * v;
    }

    // 3. Figure-of-Eight Modulated Tank (Left half fed by Right tail, Right half by Left tail)
    lfo_phase_0_ += lfo_inc_0_;
    if (lfo_phase_0_ >= kTwoPi) {
      lfo_phase_0_ -= kTwoPi;
    }
    lfo_phase_1_ += lfo_inc_1_;
    if (lfo_phase_1_ >= kTwoPi) {
      lfo_phase_1_ -= kTwoPi;
    }

    const std::array<double, 2> mod_offset = {
        std::sin(lfo_phase_0_) * mod_excursion_,
        std::sin(lfo_phase_1_) * mod_excursion_,
    };

    const double decay_diff1 = 0.70;
    const double decay_diff2 = std::clamp(tank_decay_ + 0.15, 0.25, 0.50);

    const std::array<double, 2> cross_in = {
        diffused + tank_decay_ * tank_out_state_[1],
        diffused + tank_decay_ * tank_out_state_[0],
    };

    for (size_t s = 0; s < 2; ++s) {
      // Modulated Decay Diffuser 1 (all-pass)
      const double ap1_d = tank_ap1_[s].readFrac(
          static_cast<double>(tank_ap1_len_[s]) + mod_offset[s]);
      const double ap1_v = cross_in[s] + decay_diff1 * ap1_d;
      tank_ap1_[s].push(ap1_v);
      const double ap1_out = ap1_d - decay_diff1 * ap1_v;

      // Delay 1
      tank_d1_[s].push(ap1_out);
      const double d1_out = tank_d1_[s].readInt(tank_d1_len_[s]);

      // 1-pole HF Damping LPF inside the tank
      tank_damp_state_[s] += hf_damp_alpha_ * (d1_out - tank_damp_state_[s]);
      const double damped = tank_damp_state_[s] * tank_decay_;

      // Decay Diffuser 2 (all-pass)
      const double ap2_d = tank_ap2_[s].readInt(tank_ap2_len_[s]);
      const double ap2_v = damped - decay_diff2 * ap2_d;
      tank_ap2_[s].push(ap2_v);
      const double ap2_out = ap2_d + decay_diff2 * ap2_v;

      // Delay 2
      tank_d2_[s].push(ap2_out);
      tank_out_state_[s] = tank_d2_[s].readInt(tank_d2_len_[s]);
    }

    // 4. Dattorro Multi-Tap Decorrelated Stereo Readout
    double wet_l = 0.0;
    wet_l += tank_d1_[1].readInt(tap_l_[0]);
    wet_l += tank_d1_[1].readInt(tap_l_[1]);
    wet_l -= tank_ap2_[1].readInt(tap_l_[2]);
    wet_l += tank_d2_[1].readInt(tap_l_[3]);
    wet_l -= tank_d1_[0].readInt(tap_l_[4]);
    wet_l -= tank_ap2_[0].readInt(tap_l_[5]);
    wet_l -= tank_d2_[0].readInt(tap_l_[6]);

    double wet_r = 0.0;
    wet_r += tank_d1_[0].readInt(tap_r_[0]);
    wet_r += tank_d1_[0].readInt(tap_r_[1]);
    wet_r -= tank_ap2_[0].readInt(tap_r_[2]);
    wet_r += tank_d2_[0].readInt(tap_r_[3]);
    wet_r -= tank_d1_[1].readInt(tap_r_[4]);
    wet_r -= tank_ap2_[1].readInt(tap_r_[5]);
    wet_r -= tank_d2_[1].readInt(tap_r_[6]);

    // Scale multi-tap sum cleanly so wet_mix feels natural across 6-24% studio ranges
    const double gain = 0.46 * wet_mix_;
    out_l = wet_l * gain;
    out_r = wet_r * gain;
  }

 private:
  static inline size_t scaleLen(int32_t base_29761, double sr_scale, size_t max_len) noexcept {
    const size_t scaled = static_cast<size_t>(std::llround(static_cast<double>(base_29761) * sr_scale));
    return std::clamp<size_t>(scaled, 4, max_len);
  }

  // Capacities sized for up to 96 kHz (48 kHz uses ~50% of capacity, zero dynamic alloc)
  static constexpr size_t kMaxPreDelay = 4800;   // up to 50 ms @ 96 kHz
  static constexpr size_t kInApCap = 1400;
  static constexpr size_t kTankAp1Cap = 3200;
  static constexpr size_t kTankD1Cap = 14800;
  static constexpr size_t kTankAp2Cap = 8800;
  static constexpr size_t kTankD2Cap = 12400;

  double sample_rate_ = 48000.0;
  int32_t space_ = ATELIER_REVERB_OFF;
  double wet_mix_ = 0.0;
  size_t pre_delay_samples_ = 1440;
  double tank_decay_ = 0.65;
  double in_bw_alpha_ = 0.78;
  double hf_damp_alpha_ = 0.55;
  double in_bw_state_ = 0.0;
  double lfo_phase_0_ = 0.0;
  double lfo_phase_1_ = 1.2;
  double lfo_inc_0_ = 0.0;
  double lfo_inc_1_ = 0.0;
  double mod_excursion_ = 12.0;

  Biquad in_low_cut_{};
  FixedDelayLine<kMaxPreDelay> pre_delay_{};
  std::array<FixedDelayLine<kInApCap>, 4> in_ap_{};
  std::array<size_t, 4> in_ap_len_{229, 173, 611, 447};

  std::array<FixedDelayLine<kTankAp1Cap>, 2> tank_ap1_{};
  std::array<FixedDelayLine<kTankD1Cap>, 2> tank_d1_{};
  std::array<FixedDelayLine<kTankAp2Cap>, 2> tank_ap2_{};
  std::array<FixedDelayLine<kTankD2Cap>, 2> tank_d2_{};
  std::array<size_t, 2> tank_ap1_len_{1084, 1464};
  std::array<size_t, 2> tank_d1_len_{7182, 6801};
  std::array<size_t, 2> tank_ap2_len_{2903, 4284};
  std::array<size_t, 2> tank_d2_len_{6000, 5101};
  std::array<double, 2> tank_damp_state_{0.0, 0.0};
  std::array<double, 2> tank_out_state_{0.0, 0.0};

  std::array<size_t, 7> tap_l_{};
  std::array<size_t, 7> tap_r_{};
};

// =============================================================================
// Stage 7B: Cinematic Ducking Echo (Stereo/Ping-Pong + Band-Pass + Sidechain Ducker)
//   - Delay Time: 280-500 ms (13,440-24,000 samples @ 48 kHz)
//   - Feedback:   0-65% with gentle tape saturation
//   - Band-Pass:  300 Hz - 3.2 kHz (2nd-order Butterworth 12 dB/oct -> -23 dB @ 80 Hz & -22 dB @ 10 kHz)
//   - Sidechain:  Dry vocal HPF @ 150 Hz, Thresh -28..-22 dBFS, Depth -12..-24 dB,
//                 Ratio 8:1-12:1, Attack 8 ms, Hold 45 ms, Release 320 ms
// =============================================================================
class Stage7CinematicDuckingEcho {
 public:
  void configure(
      double sample_rate,
      bool enabled,
      double delay_time_ms,
      double feedback,
      double ducking_depth,
      double mix) noexcept {
    sample_rate_ = std::clamp(sample_rate, 8000.0, 96000.0);
    enabled_ = enabled;
    wet_mix_ = enabled_ ? std::clamp(mix, 0.0, 1.0) : 0.0;
    feedback_ = std::clamp(feedback, 0.0, 0.65);
    ducking_depth_ = std::clamp(ducking_depth, 0.0, 1.0);

    const double clamped_ms = std::clamp(delay_time_ms, 280.0, 500.0);
    target_delay_samples_ = std::clamp(
        (clamped_ms * 0.001) * sample_rate_,
        1.0,
        static_cast<double>(kMaxDelayCap - 2));
    if (!delay_initialized_) {
      current_delay_samples_ = target_delay_samples_;
      delay_initialized_ = true;
    }
    delay_smooth_coeff_ = expCoeffFromMs(25.0, sample_rate_);

    // Exact 2nd-order Butterworth 300 Hz - 3.2 kHz Band-Pass on both stereo channels
    for (size_t ch = 0; ch < 2; ++ch) {
      bp_hp_[ch].configureHighPass(sample_rate_, 300.0, 0.7071067811865476);
      bp_lp_[ch].configureLowPass(sample_rate_, 3200.0, 0.7071067811865476);
    }

    // Sidechain detector: dry vocal high-pass filtered at 150 Hz (fast peak follower)
    sc_hpf_.configureHighPass(sample_rate_, 150.0, 0.7071067811865476);
    sc_env_att_ = expCoeffFromMs(0.5, sample_rate_);
    sc_env_rel_ = expCoeffFromMs(45.0, sample_rate_);

    // Sidechain Ducker ballistics (blueprint: Attack 5-12 ms, Hold 35-60 ms, Release 240-420 ms)
    duck_thresh_db_ = -22.0 - 6.0 * ducking_depth_;        // -22 .. -28 dBFS
    duck_max_cut_db_ = (ducking_depth_ <= 0.001)
                           ? 0.0
                           : -(12.0 + 12.0 * ducking_depth_);  // -12 .. -24 dB
    duck_ratio_ = 8.0 + 4.0 * ducking_depth_;                  // 8:1 .. 12:1
    duck_attack_coeff_ = expCoeffFromMs(8.0, sample_rate_);
    duck_release_coeff_ = expCoeffFromMs(320.0, sample_rate_);
    duck_hold_samples_ = static_cast<int32_t>(std::llround(0.045 * sample_rate_));  // 45 ms
  }

  void reset() noexcept {
    delay_l_.reset();
    delay_r_.reset();
    for (size_t ch = 0; ch < 2; ++ch) {
      bp_hp_[ch].reset();
      bp_lp_[ch].reset();
    }
    sc_hpf_.reset();
    sc_env_ = 0.0;
    duck_gr_db_ = 0.0;
    hold_counter_ = 0;
    delay_initialized_ = false;
  }

  inline bool isActive() const noexcept {
    return enabled_ && wet_mix_ > 0.001;
  }

  inline double lastDuckingGrDb() const noexcept { return duck_gr_db_; }

  /* Processes dry vocal send -> band-passed, sidechain-ducked stereo ping-pong echo. */
  inline void processSample(
      double dry_l,
      double dry_r,
      double& out_l,
      double& out_r) noexcept {
    if (!isActive()) {
      out_l = 0.0;
      out_r = 0.0;
      return;
    }

    // 1. Smooth delay-time interpolation (zero zipper noise when sliding 280-500 ms)
    current_delay_samples_ = delay_smooth_coeff_ * current_delay_samples_ +
                             (1.0 - delay_smooth_coeff_) * target_delay_samples_;

    // 2. Feedforward Sidechain Ducker driven by 150 Hz HPF dry vocal envelope
    const double dry_mono = 0.5 * (dry_l + dry_r);
    const double sc_sig = std::abs(sc_hpf_.process(dry_mono));
    const double sc_c = (sc_sig > sc_env_) ? sc_env_att_ : sc_env_rel_;
    sc_env_ = sc_c * sc_env_ + (1.0 - sc_c) * sc_sig;
    const double sc_db = linearToDb(sc_env_);

    double target_gr_db = 0.0;
    if (ducking_depth_ > 0.001 && sc_db > duck_thresh_db_) {
      const double over_db = sc_db - duck_thresh_db_;
      // Broadcast ducker transfer curve: reaches full depth (-12..-24 dB) on active speech
      const double slope = (1.0 - (1.0 / duck_ratio_)) * 1.45;
      target_gr_db = std::clamp(-slope * over_db, duck_max_cut_db_, 0.0);
    }

    if (target_gr_db < duck_gr_db_) {
      // Attack: duck rapidly while speaker talks and reload 45 ms hold timer
      duck_gr_db_ = duck_attack_coeff_ * duck_gr_db_ + (1.0 - duck_attack_coeff_) * target_gr_db;
      hold_counter_ = duck_hold_samples_;
    } else if (hold_counter_ > 0) {
      // Hold: stay ducked across micro-pauses between syllables
      --hold_counter_;
    } else {
      // Release: bloom echo cleanly in pauses between sentences (320 ms)
      duck_gr_db_ = duck_release_coeff_ * duck_gr_db_ + (1.0 - duck_release_coeff_) * target_gr_db;
    }
    const double duck_gain = dbToLinear(duck_gr_db_);

    // 3. Band-pass input (300 Hz - 3.2 kHz) before entering ping-pong delay
    const double send_l = bp_lp_[0].process(bp_hp_[0].process(dry_l));
    const double send_r = bp_lp_[1].process(bp_hp_[1].process(dry_r));

    // Read delayed stereo taps (ping-pong L <-> R feedback with gentle tape saturation)
    const double tap_l = delay_l_.readFrac(current_delay_samples_);
    const double tap_r = delay_r_.readFrac(current_delay_samples_);

    const double fb_l = tapeSaturate(tap_r * feedback_);
    const double fb_r = tapeSaturate(tap_l * feedback_);

    // Slight initial L/R asymmetry (send mono -> L first, then ping-pong to R)
    delay_l_.push(0.5 * (send_l + send_r) + fb_l);
    delay_r_.push(0.35 * send_r + fb_r);

    // Apply pre-ducking wet mix * dynamic sidechain ducker gain
    const double total_wet_gain = wet_mix_ * duck_gain;
    out_l = tap_l * total_wet_gain;
    out_r = tap_r * total_wet_gain;
  }

 private:
  static inline double tapeSaturate(double x) noexcept {
    constexpr double kDrive = 1.15;
    constexpr double kInvNorm = 1.0 / 0.8177540779702877;  // 1 / tanh(1.15)
    return std::tanh(x * kDrive) * kInvNorm;
  }

  // Up to 500 ms @ 96 kHz = 48,000 samples (24,000 @ 48 kHz)
  static constexpr size_t kMaxDelayCap = 49152;

  double sample_rate_ = 48000.0;
  bool enabled_ = false;
  double wet_mix_ = 0.0;
  double feedback_ = 0.32;
  double ducking_depth_ = 0.75;

  double target_delay_samples_ = 17280.0;
  double current_delay_samples_ = 17280.0;
  double delay_smooth_coeff_ = 0.999;
  bool delay_initialized_ = false;

  FixedDelayLine<kMaxDelayCap> delay_l_{};
  FixedDelayLine<kMaxDelayCap> delay_r_{};
  std::array<Biquad, 2> bp_hp_{};
  std::array<Biquad, 2> bp_lp_{};

  Biquad sc_hpf_{};
  double sc_env_ = 0.0;
  double sc_env_att_ = 0.99;
  double sc_env_rel_ = 0.999;
  double duck_thresh_db_ = -26.5;
  double duck_max_cut_db_ = -21.0;
  double duck_ratio_ = 11.0;
  double duck_attack_coeff_ = 0.997;
  double duck_release_coeff_ = 0.9999;
  int32_t duck_hold_samples_ = 2160;
  int32_t hold_counter_ = 0;
  double duck_gr_db_ = 0.0;
};

}  // namespace atelier::dsp

#endif  // ATELIER_DSP_STAGE7_SPACE_HPP
