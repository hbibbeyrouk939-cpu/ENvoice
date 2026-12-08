#ifndef ATELIER_DSP_BIQUAD_HPP
#define ATELIER_DSP_BIQUAD_HPP

#include <algorithm>
#include <cmath>
#include <cstdint>

namespace atelier::dsp {

constexpr double kPi = 3.14159265358979323846;
constexpr double kTwoPi = 2.0 * kPi;
constexpr double kEpsilon = 1e-12;
constexpr float kMinDbfs = -120.0f;

inline float clampFloat(float value, float lo, float hi) noexcept {
  if (!std::isfinite(value)) {
    return lo;
  }
  return std::max(lo, std::min(hi, value));
}

inline int32_t clampInt(int32_t value, int32_t lo, int32_t hi) noexcept {
  return std::max(lo, std::min(hi, value));
}

inline double dbToLinear(double db) noexcept {
  return std::pow(10.0, db * 0.05);
}

inline double linearToDb(double linear_amp) noexcept {
  if (linear_amp <= kEpsilon || !std::isfinite(linear_amp)) {
    return static_cast<double>(kMinDbfs);
  }
  return std::max<double>(static_cast<double>(kMinDbfs), 20.0 * std::log10(linear_amp));
}

inline float linearToDbfs(double linear_amp) noexcept {
  return static_cast<float>(linearToDb(linear_amp));
}

inline double expCoeffFromMs(double time_ms, double sample_rate) noexcept {
  const double clamped_ms = std::max(0.05, time_ms);
  return std::exp(-1.0 / ((clamped_ms * 0.001) * sample_rate));
}

/* 1st-order DC Blocker (5 Hz high-pass, double precision). */
struct DcBlocker {
  double r = 0.999345;
  double x1 = 0.0;
  double y1 = 0.0;

  void configure(double sample_rate, double cutoff_hz = 5.0) noexcept {
    const double wc = kTwoPi * std::clamp(cutoff_hz, 1.0, 40.0) / sample_rate;
    r = std::clamp(1.0 - wc, 0.95, 0.99995);
  }

  void reset() noexcept {
    x1 = 0.0;
    y1 = 0.0;
  }

  inline double process(double x) noexcept {
    const double y = x - x1 + r * y1;
    x1 = x;
    y1 = y;
    return y;
  }
};

/* Double-precision Direct Form II Transposed Biquad (RBJ Audio EQ Cookbook). */
struct Biquad {
  double b0 = 1.0;
  double b1 = 0.0;
  double b2 = 0.0;
  double a1 = 0.0;
  double a2 = 0.0;
  double z1 = 0.0;
  double z2 = 0.0;
  bool active = false;

  void setBypass() noexcept {
    b0 = 1.0;
    b1 = 0.0;
    b2 = 0.0;
    a1 = 0.0;
    a2 = 0.0;
    active = false;
  }

  void reset() noexcept {
    z1 = 0.0;
    z2 = 0.0;
  }

  void configureHighPass(double sample_rate, double freq_hz, double q = 0.7071067811865476) noexcept {
    const double f = std::clamp(freq_hz, 10.0, sample_rate * 0.45);
    const double w0 = kTwoPi * f / sample_rate;
    const double cos_w0 = std::cos(w0);
    const double sin_w0 = std::sin(w0);
    const double alpha = sin_w0 / (2.0 * std::max(0.1, q));

    const double inv_a0 = 1.0 / (1.0 + alpha);
    b0 = ((1.0 + cos_w0) * 0.5) * inv_a0;
    b1 = -(1.0 + cos_w0) * inv_a0;
    b2 = ((1.0 + cos_w0) * 0.5) * inv_a0;
    a1 = (-2.0 * cos_w0) * inv_a0;
    a2 = (1.0 - alpha) * inv_a0;
    active = true;
  }

  void configureLowPass(double sample_rate, double freq_hz, double q = 0.7071067811865476) noexcept {
    const double f = std::clamp(freq_hz, 20.0, sample_rate * 0.45);
    const double w0 = kTwoPi * f / sample_rate;
    const double cos_w0 = std::cos(w0);
    const double sin_w0 = std::sin(w0);
    const double alpha = sin_w0 / (2.0 * std::max(0.1, q));

    const double inv_a0 = 1.0 / (1.0 + alpha);
    b0 = ((1.0 - cos_w0) * 0.5) * inv_a0;
    b1 = (1.0 - cos_w0) * inv_a0;
    b2 = ((1.0 - cos_w0) * 0.5) * inv_a0;
    a1 = (-2.0 * cos_w0) * inv_a0;
    a2 = (1.0 - alpha) * inv_a0;
    active = true;
  }

  /* Constant 0 dB peak-gain Band-Pass filter (ideal for sidechain detectors). */
  void configureBandPass(double sample_rate, double freq_hz, double q) noexcept {
    const double f = std::clamp(freq_hz, 20.0, sample_rate * 0.45);
    const double w0 = kTwoPi * f / sample_rate;
    const double cos_w0 = std::cos(w0);
    const double sin_w0 = std::sin(w0);
    const double alpha = sin_w0 / (2.0 * std::max(0.1, q));

    const double inv_a0 = 1.0 / (1.0 + alpha);
    b0 = alpha * inv_a0;
    b1 = 0.0;
    b2 = -alpha * inv_a0;
    a1 = (-2.0 * cos_w0) * inv_a0;
    a2 = (1.0 - alpha) * inv_a0;
    active = true;
  }

  void configurePeak(double sample_rate, double freq_hz, double q, double gain_db) noexcept {
    if (std::abs(gain_db) < 0.01) {
      setBypass();
      return;
    }
    const double f = std::clamp(freq_hz, 20.0, sample_rate * 0.45);
    const double a = std::pow(10.0, gain_db / 40.0);
    const double w0 = kTwoPi * f / sample_rate;
    const double cos_w0 = std::cos(w0);
    const double sin_w0 = std::sin(w0);
    const double alpha = sin_w0 / (2.0 * std::max(0.1, q));

    const double inv_a0 = 1.0 / (1.0 + alpha / a);
    b0 = (1.0 + alpha * a) * inv_a0;
    b1 = (-2.0 * cos_w0) * inv_a0;
    b2 = (1.0 - alpha * a) * inv_a0;
    a1 = (-2.0 * cos_w0) * inv_a0;
    a2 = (1.0 - alpha / a) * inv_a0;
    active = true;
  }

  void configureHighShelf(
      double sample_rate,
      double freq_hz,
      double gain_db,
      double q = 0.7071067811865476) noexcept {
    if (std::abs(gain_db) < 0.01) {
      setBypass();
      return;
    }
    const double f = std::clamp(freq_hz, 100.0, sample_rate * 0.45);
    const double a = std::pow(10.0, gain_db / 40.0);
    const double w0 = kTwoPi * f / sample_rate;
    const double cos_w0 = std::cos(w0);
    const double sin_w0 = std::sin(w0);
    const double alpha = sin_w0 / (2.0 * std::max(0.2, q));
    const double two_sqrt_a_alpha = 2.0 * std::sqrt(a) * alpha;

    const double a0 = (a + 1.0) - (a - 1.0) * cos_w0 + two_sqrt_a_alpha;
    const double inv_a0 = 1.0 / a0;
    b0 = (a * ((a + 1.0) + (a - 1.0) * cos_w0 + two_sqrt_a_alpha)) * inv_a0;
    b1 = (-2.0 * a * ((a - 1.0) + (a + 1.0) * cos_w0)) * inv_a0;
    b2 = (a * ((a + 1.0) + (a - 1.0) * cos_w0 - two_sqrt_a_alpha)) * inv_a0;
    a1 = (2.0 * ((a - 1.0) - (a + 1.0) * cos_w0)) * inv_a0;
    a2 = ((a + 1.0) - (a - 1.0) * cos_w0 - two_sqrt_a_alpha) * inv_a0;
    active = true;
  }

  inline double process(double x) noexcept {
    if (!active) {
      return x;
    }
    const double y = b0 * x + z1;
    z1 = b1 * x - a1 * y + z2;
    z2 = b2 * x - a2 * y;
    return y;
  }
};

}  // namespace atelier::dsp

#endif  // ATELIER_DSP_BIQUAD_HPP
