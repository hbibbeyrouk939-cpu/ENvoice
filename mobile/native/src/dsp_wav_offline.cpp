#include "atelier_dsp.h"
#include "dsp_biquad.hpp"
#include "dsp_wav_io.hpp"

#include <algorithm>
#include <array>
#include <chrono>
#include <cmath>
#include <cstdint>

namespace {

constexpr int32_t kOfflineChunkFrames = ATELIER_BLOCK_FRAMES * 8;  // 3,840 frames (80 ms)

}  // namespace

extern "C" {

ATELIER_API int32_t atelier_dsp_probe_wav(
    const char* wav_path,
    AtelierWavInfo* out_info) {
  if (wav_path == nullptr || out_info == nullptr) {
    return -1;
  }
  atelier::wav::WavReader reader;
  const int32_t rc = reader.open(wav_path);
  if (rc != 0) {
    return rc;
  }
  *out_info = reader.info();
  return 0;
}

ATELIER_API int32_t atelier_dsp_extract_waveform(
    const char* wav_path,
    float* out_peaks,
    int32_t num_bins,
    AtelierWavInfo* out_info) {
  if (wav_path == nullptr || out_peaks == nullptr || num_bins <= 0) {
    return -1;
  }

  atelier::wav::WavReader reader;
  const int32_t rc = reader.open(wav_path);
  if (rc != 0) {
    return rc;
  }

  const AtelierWavInfo info = reader.info();
  if (out_info != nullptr) {
    *out_info = info;
  }

  for (int32_t i = 0; i < num_bins; ++i) {
    out_peaks[i] = 0.0f;
  }

  if (info.total_frames <= 0) {
    return 0;
  }

  // Stream mono peak envelope in fixed 3,840-frame chunks (15 KB stack buffer)
  std::array<float, kOfflineChunkFrames> chunk{};
  int64_t frame_cursor = 0;
  const double bins_per_frame =
      static_cast<double>(num_bins) / static_cast<double>(info.total_frames);

  while (true) {
    const int32_t got = reader.readFramesFloat(chunk.data(), kOfflineChunkFrames, 1);
    if (got < 0) {
      return -20;
    }
    if (got == 0) {
      break;
    }

    for (int32_t f = 0; f < got; ++f) {
      const int32_t bin = std::clamp<int32_t>(
          static_cast<int32_t>(static_cast<double>(frame_cursor + f) * bins_per_frame),
          0,
          num_bins - 1);
      const float a = std::abs(chunk[static_cast<size_t>(f)]);
      if (a > out_peaks[bin]) {
        out_peaks[bin] = a;
      }
    }
    frame_cursor += got;
  }

  // Clamp normalized peaks to [0.0, 1.0] for Flutter CustomPainter rendering
  for (int32_t i = 0; i < num_bins; ++i) {
    out_peaks[i] = std::clamp(out_peaks[i], 0.0f, 1.0f);
  }
  return 0;
}

ATELIER_API int32_t atelier_dsp_export_wav(
    const char* input_wav_path,
    const char* output_wav_path,
    const AtelierDspParams* params,
    int32_t output_format,
    int32_t force_stereo,
    int32_t extra_tail_ms,
    AtelierExportReport* out_report) {
  if (input_wav_path == nullptr || output_wav_path == nullptr || params == nullptr) {
    return -1;
  }

  const auto t_start = std::chrono::steady_clock::now();

  atelier::wav::WavReader reader;
  const int32_t open_in_rc = reader.open(input_wav_path);
  if (open_in_rc != 0) {
    return -100 + open_in_rc;
  }

  const AtelierWavInfo in_info = reader.info();
  if (in_info.total_frames <= 0) {
    return -120;
  }

  const int32_t out_channels =
      (force_stereo != 0 || in_info.num_channels >= 2) ? 2 : 1;

  atelier::wav::WavWriter writer;
  const int32_t open_out_rc = writer.open(
      output_wav_path, in_info.sample_rate, out_channels, output_format);
  if (open_out_rc != 0) {
    return -200 + open_out_rc;
  }

  // Allocate a dedicated AtelierDspHandle executing the EXACT same processBlock()
  // as live Oboe playback -> guaranteed 100% digital parity!
  AtelierDspHandle* dsp = atelier_dsp_create(in_info.sample_rate);
  if (dsp == nullptr) {
    writer.abortAndCleanup();
    return -300;
  }

  if (atelier_dsp_set_params(dsp, params) != 0) {
    atelier_dsp_destroy(dsp);
    writer.abortAndCleanup();
    return -301;
  }

  std::array<float, kOfflineChunkFrames * ATELIER_MAX_CHANNELS> in_buf{};
  std::array<float, kOfflineChunkFrames * ATELIER_MAX_CHANNELS> out_buf{};

  double max_peak = 0.0;
  double sum_sq = 0.0;
  double max_gr_db = 0.0;
  float last_lufs = atelier::dsp::kMinDbfs;
  int64_t total_out_frames = 0;

  auto runAndWriteChunk = [&](int32_t n_frames, bool is_tail) noexcept -> int32_t {
    const int32_t proc_rc = atelier_dsp_process_block(
        dsp, in_buf.data(), out_buf.data(), n_frames, out_channels);
    if (proc_rc != 0) {
      return -310 + proc_rc;
    }

    const int32_t write_rc = writer.writeFramesFloat(out_buf.data(), n_frames);
    if (write_rc != 0) {
      return -320 + write_rc;
    }

    const int32_t n_samples = n_frames * out_channels;
    for (int32_t i = 0; i < n_samples; ++i) {
      const double y = static_cast<double>(out_buf[static_cast<size_t>(i)]);
      max_peak = std::max(max_peak, std::abs(y));
      sum_sq += y * y;
    }

    AtelierDspMeters m{};
    if (atelier_dsp_get_meters(dsp, &m) == 0) {
      max_gr_db = std::min(max_gr_db, static_cast<double>(m.gain_reduction_db));
      if (!is_tail) {
        last_lufs = m.momentary_lufs;
      }
    }

    total_out_frames += n_frames;
    return 0;
  };

  // 1. Stream all input frames through unified 8-stage DSP
  while (true) {
    const int32_t got = reader.readFramesFloat(in_buf.data(), kOfflineChunkFrames, out_channels);
    if (got < 0) {
      atelier_dsp_destroy(dsp);
      writer.abortAndCleanup();
      return -330;
    }
    if (got == 0) {
      break;
    }
    const int32_t rc = runAndWriteChunk(got, false);
    if (rc != 0) {
      atelier_dsp_destroy(dsp);
      writer.abortAndCleanup();
      return rc;
    }
  }

  // Close reader before tail & atomic rename so even in-place export (input == output) is safe
  reader.close();

  // 2. Optional tail ring-out (for Dattorro Studio Reverb & Cinematic Ducking Echo tails)
  const int32_t clamped_tail_ms = std::clamp<int32_t>(extra_tail_ms, 0, 10000);
  int64_t tail_frames_left =
      (static_cast<int64_t>(clamped_tail_ms) * static_cast<int64_t>(in_info.sample_rate)) / 1000;
  if (tail_frames_left > 0) {
    in_buf.fill(0.0f);
    while (tail_frames_left > 0) {
      const int32_t batch =
          static_cast<int32_t>(std::min<int64_t>(tail_frames_left, kOfflineChunkFrames));
      const int32_t rc = runAndWriteChunk(batch, true);
      if (rc != 0) {
        atelier_dsp_destroy(dsp);
        writer.abortAndCleanup();
        return rc;
      }
      tail_frames_left -= batch;
    }
  }

  // Query exact ITU-R BS.1770-4 two-pass gated Integrated LUFS across entire file
  // (never returns -120.0 when track ends with silence or reverb tail!)
  const float integrated_lufs = atelier_dsp_get_integrated_lufs(dsp);
  if (integrated_lufs > atelier::dsp::kMinDbfs + 1.0f) {
    last_lufs = integrated_lufs;
  }

  atelier_dsp_destroy(dsp);

  const int32_t fin_rc = writer.finalize();
  if (fin_rc != 0) {
    return -340 + fin_rc;
  }

  const auto t_end = std::chrono::steady_clock::now();
  const double elapsed_ms =
      std::chrono::duration<double, std::milli>(t_end - t_start).count();
  const double audio_ms =
      (static_cast<double>(total_out_frames) / static_cast<double>(in_info.sample_rate)) * 1000.0;

  if (out_report != nullptr) {
    const double total_samples =
        static_cast<double>(std::max<int64_t>(1, total_out_frames)) *
        static_cast<double>(out_channels);
    const double rms = std::sqrt(sum_sq / total_samples);

    out_report->input_frames = in_info.total_frames;
    out_report->output_frames = total_out_frames;
    out_report->sample_rate = in_info.sample_rate;
    out_report->num_channels = out_channels;
    out_report->output_peak_dbfs = atelier::dsp::linearToDbfs(max_peak);
    out_report->rms_dbfs = atelier::dsp::linearToDbfs(rms);
    out_report->momentary_lufs = last_lufs;
    out_report->max_gain_reduction_db = static_cast<float>(max_gr_db);
    out_report->elapsed_ms = elapsed_ms;
    out_report->realtime_speed_x = (elapsed_ms > 0.001) ? (audio_ms / elapsed_ms) : 0.0;
  }

  return 0;
}

}  // extern "C"
