#ifndef ATELIER_DSP_WAV_IO_HPP
#define ATELIER_DSP_WAV_IO_HPP

#include "atelier_dsp.h"

#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <string>

namespace atelier::wav {

constexpr uint16_t kWavTagPcm = 1;
constexpr uint16_t kWavTagIeeeFloat = 3;
constexpr uint16_t kWavTagExtensible = 0xFFFE;

// Standard KSDATAFORMAT_SUBTYPE_PCM & IEEE_FLOAT GUIDs
constexpr std::array<uint8_t, 16> kGuidPcm = {
    0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x10, 0x00,
    0x80, 0x00, 0x00, 0xAA, 0x00, 0x38, 0x9B, 0x71};
constexpr std::array<uint8_t, 16> kGuidIeeeFloat = {
    0x03, 0x00, 0x00, 0x00, 0x00, 0x00, 0x10, 0x00,
    0x80, 0x00, 0x00, 0xAA, 0x00, 0x38, 0x9B, 0x71};

inline uint16_t readU16LE(const uint8_t* p) noexcept {
  return static_cast<uint16_t>(p[0]) | (static_cast<uint16_t>(p[1]) << 8);
}

inline uint32_t readU32LE(const uint8_t* p) noexcept {
  return static_cast<uint32_t>(p[0]) |
         (static_cast<uint32_t>(p[1]) << 8) |
         (static_cast<uint32_t>(p[2]) << 16) |
         (static_cast<uint32_t>(p[3]) << 24);
}

inline void writeU16LE(uint8_t* p, uint16_t v) noexcept {
  p[0] = static_cast<uint8_t>(v & 0xFFu);
  p[1] = static_cast<uint8_t>((v >> 8) & 0xFFu);
}

inline void writeU32LE(uint8_t* p, uint32_t v) noexcept {
  p[0] = static_cast<uint8_t>(v & 0xFFu);
  p[1] = static_cast<uint8_t>((v >> 8) & 0xFFu);
  p[2] = static_cast<uint8_t>((v >> 16) & 0xFFu);
  p[3] = static_cast<uint8_t>((v >> 24) & 0xFFu);
}

inline int64_t fileTell64(std::FILE* fp) noexcept {
#if defined(_WIN32)
  return static_cast<int64_t>(_ftelli64(fp));
#else
  return static_cast<int64_t>(ftello(fp));
#endif
}

inline bool fileSeek64(std::FILE* fp, int64_t offset, int origin) noexcept {
#if defined(_WIN32)
  return _fseeki64(fp, offset, origin) == 0;
#else
  return fseeko(fp, static_cast<off_t>(offset), origin) == 0;
#endif
}

// =============================================================================
// Streaming RIFF/WAVE Reader (PCM 16/24/32 + IEEE Float32 + WAVE_EXTENSIBLE)
// =============================================================================
class WavReader {
 public:
  WavReader() noexcept = default;
  ~WavReader() noexcept { close(); }

  WavReader(const WavReader&) = delete;
  WavReader& operator=(const WavReader&) = delete;

  /* Returns 0 on success, negative error code on failure. */
  int32_t open(const char* path) noexcept {
    close();
    if (path == nullptr || path[0] == '\0') {
      return -1;
    }

    fp_ = std::fopen(path, "rb");
    if (fp_ == nullptr) {
      return -2;
    }

    // Determine exact file size to guard against truncated/malformed chunk sizes
    if (!fileSeek64(fp_, 0, SEEK_END)) {
      close();
      return -3;
    }
    const int64_t file_size = fileTell64(fp_);
    if (file_size < 44 || !fileSeek64(fp_, 0, SEEK_SET)) {
      close();
      return -3;
    }

    uint8_t riff_hdr[12]{};
    if (std::fread(riff_hdr, 1, 12, fp_) != 12) {
      close();
      return -4;
    }
    if (std::memcmp(riff_hdr, "RIFF", 4) != 0 || std::memcmp(riff_hdr + 8, "WAVE", 4) != 0) {
      close();
      return -5;
    }

    bool found_fmt = false;
    bool found_data = false;

    while (fileTell64(fp_) + 8 <= file_size) {
      uint8_t chunk_hdr[8]{};
      if (std::fread(chunk_hdr, 1, 8, fp_) != 8) {
        break;
      }
      const uint32_t chunk_size = readU32LE(chunk_hdr + 4);
      const int64_t chunk_data_start = fileTell64(fp_);
      const int64_t next_chunk_pos = chunk_data_start + static_cast<int64_t>(chunk_size) +
                                     static_cast<int64_t>(chunk_size & 1u);

      if (std::memcmp(chunk_hdr, "fmt ", 4) == 0) {
        if (chunk_size < 16 || chunk_data_start + 16 > file_size) {
          close();
          return -6;
        }
        uint8_t fmt_buf[40]{};
        const size_t to_read = std::min<size_t>(chunk_size, sizeof(fmt_buf));
        if (std::fread(fmt_buf, 1, to_read, fp_) != to_read) {
          close();
          return -6;
        }

        uint16_t format_tag = readU16LE(fmt_buf + 0);
        const uint16_t channels = readU16LE(fmt_buf + 2);
        const uint32_t sample_rate = readU32LE(fmt_buf + 4);
        const uint16_t block_align = readU16LE(fmt_buf + 12);
        const uint16_t bits_per_sample = readU16LE(fmt_buf + 14);

        if (format_tag == kWavTagExtensible) {
          if (to_read < 40) {
            close();
            return -7;
          }
          if (std::memcmp(fmt_buf + 24, kGuidPcm.data(), 16) == 0) {
            format_tag = kWavTagPcm;
          } else if (std::memcmp(fmt_buf + 24, kGuidIeeeFloat.data(), 16) == 0) {
            format_tag = kWavTagIeeeFloat;
          } else {
            close();
            return -7;
          }
        }

        const bool valid_pcm = (format_tag == kWavTagPcm) &&
                               (bits_per_sample == 16 || bits_per_sample == 24 || bits_per_sample == 32);
        const bool valid_flt = (format_tag == kWavTagIeeeFloat) && (bits_per_sample == 32);

        if ((!valid_pcm && !valid_flt) || channels == 0 || channels > 8 ||
            sample_rate < 8000 || sample_rate > 192000) {
          close();
          return -8;
        }

        const uint32_t expected_align = static_cast<uint32_t>(channels) * (bits_per_sample / 8u);
        if (block_align < expected_align) {
          close();
          return -8;
        }

        info_.sample_rate = static_cast<int32_t>(sample_rate);
        info_.num_channels = static_cast<int32_t>(channels);
        info_.bits_per_sample = static_cast<int32_t>(bits_per_sample);
        info_.audio_format = static_cast<int32_t>(format_tag);
        block_align_ = block_align;
        found_fmt = true;
      } else if (std::memcmp(chunk_hdr, "data", 4) == 0) {
        data_offset_ = chunk_data_start;
        const int64_t avail_bytes = std::max<int64_t>(0, file_size - chunk_data_start);
        data_bytes_ = std::min<int64_t>(static_cast<int64_t>(chunk_size), avail_bytes);
        found_data = true;
        if (found_fmt) {
          break;
        }
      }

      if (next_chunk_pos > file_size || !fileSeek64(fp_, next_chunk_pos, SEEK_SET)) {
        break;
      }
    }

    if (!found_fmt || !found_data || block_align_ == 0) {
      close();
      return -9;
    }

    info_.total_frames = data_bytes_ / static_cast<int64_t>(block_align_);
    info_.duration_sec =
        static_cast<double>(info_.total_frames) / static_cast<double>(info_.sample_rate);
    frames_read_ = 0;

    if (!fileSeek64(fp_, data_offset_, SEEK_SET)) {
      close();
      return -10;
    }
    return 0;
  }

  void close() noexcept {
    if (fp_ != nullptr) {
      std::fclose(fp_);
      fp_ = nullptr;
    }
    info_ = AtelierWavInfo{};
    data_offset_ = 0;
    data_bytes_ = 0;
    block_align_ = 0;
    frames_read_ = 0;
  }

  const AtelierWavInfo& info() const noexcept { return info_; }

  /* Seeks cleanly to an exact PCM frame index inside the data chunk. */
  int32_t seekToFrame(int64_t frame_index) noexcept {
    if (fp_ == nullptr || block_align_ == 0) {
      return -1;
    }
    const int64_t clamped = std::clamp<int64_t>(frame_index, 0, info_.total_frames);
    const int64_t byte_pos = data_offset_ + clamped * static_cast<int64_t>(block_align_);
    if (!fileSeek64(fp_, byte_pos, SEEK_SET)) {
      return -2;
    }
    frames_read_ = clamped;
    return 0;
  }

  int64_t framesRead() const noexcept { return frames_read_; }

  /* Reads up to max_frames decoded to float32 into out_interleaved with target_channels (1 or 2).
   * Returns number of frames read (0 at EOF, negative on read error). */
  int32_t readFramesFloat(
      float* out_interleaved,
      int32_t max_frames,
      int32_t target_channels) noexcept {
    if (fp_ == nullptr || out_interleaved == nullptr || max_frames <= 0 ||
        target_channels < 1 || target_channels > ATELIER_MAX_CHANNELS) {
      return -1;
    }

    const int64_t remaining = info_.total_frames - frames_read_;
    if (remaining <= 0) {
      return 0;
    }

    const int32_t to_read_frames =
        static_cast<int32_t>(std::min<int64_t>(remaining, static_cast<int64_t>(max_frames)));
    const int32_t src_ch = info_.num_channels;
    const int32_t bytes_per_sample = info_.bits_per_sample / 8;

    int32_t total_decoded = 0;
    while (total_decoded < to_read_frames) {
      const int32_t chunk_cap = static_cast<int32_t>(raw_buf_.size() / block_align_);
      const int32_t batch = std::min<int32_t>(to_read_frames - total_decoded, std::max<int32_t>(1, chunk_cap));
      const size_t bytes_needed = static_cast<size_t>(batch) * static_cast<size_t>(block_align_);
      const size_t got = std::fread(raw_buf_.data(), 1, bytes_needed, fp_);
      const int32_t got_frames = static_cast<int32_t>(got / block_align_);
      if (got_frames <= 0) {
        break;
      }

      for (int32_t f = 0; f < got_frames; ++f) {
        const uint8_t* frame_ptr = raw_buf_.data() + static_cast<size_t>(f) * block_align_;
        float ch_vals[8]{};
        for (int32_t c = 0; c < src_ch; ++c) {
          ch_vals[c] = decodeSample(frame_ptr + c * bytes_per_sample);
        }

        const int32_t out_idx = (total_decoded + f) * target_channels;
        if (target_channels == 1) {
          if (src_ch == 1) {
            out_interleaved[out_idx] = ch_vals[0];
          } else {
            double sum = 0.0;
            for (int32_t c = 0; c < src_ch; ++c) {
              sum += static_cast<double>(ch_vals[c]);
            }
            out_interleaved[out_idx] = static_cast<float>(sum / static_cast<double>(src_ch));
          }
        } else {
          // target_channels == 2
          if (src_ch == 1) {
            out_interleaved[out_idx] = ch_vals[0];
            out_interleaved[out_idx + 1] = ch_vals[0];
          } else if (src_ch == 2) {
            out_interleaved[out_idx] = ch_vals[0];
            out_interleaved[out_idx + 1] = ch_vals[1];
          } else {
            // Downmix surround (>2ch) evenly into L/R
            double sum_l = 0.0;
            double sum_r = 0.0;
            int32_t cnt_l = 0;
            int32_t cnt_r = 0;
            for (int32_t c = 0; c < src_ch; ++c) {
              if ((c & 1) == 0) {
                sum_l += static_cast<double>(ch_vals[c]);
                ++cnt_l;
              } else {
                sum_r += static_cast<double>(ch_vals[c]);
                ++cnt_r;
              }
            }
            out_interleaved[out_idx] = static_cast<float>(sum_l / std::max(1, cnt_l));
            out_interleaved[out_idx + 1] = static_cast<float>(sum_r / std::max(1, cnt_r));
          }
        }
      }

      total_decoded += got_frames;
      frames_read_ += got_frames;
      if (got_frames < batch) {
        break;
      }
    }

    return total_decoded;
  }

 private:
  inline float decodeSample(const uint8_t* p) const noexcept {
    if (info_.audio_format == kWavTagIeeeFloat) {
      float f = 0.0f;
      std::memcpy(&f, p, sizeof(float));
      return std::isfinite(f) ? f : 0.0f;
    }
    if (info_.bits_per_sample == 16) {
      const int16_t s = static_cast<int16_t>(readU16LE(p));
      return static_cast<float>(s) / 32768.0f;
    }
    if (info_.bits_per_sample == 24) {
      int32_t v = static_cast<int32_t>(p[0]) |
                  (static_cast<int32_t>(p[1]) << 8) |
                  (static_cast<int32_t>(p[2]) << 16);
      if ((v & 0x00800000) != 0) {
        v |= static_cast<int32_t>(0xFF000000u);  // Sign-extend 24-bit two's complement
      }
      return static_cast<float>(static_cast<double>(v) / 8388608.0);
    }
    // 32-bit signed integer PCM
    const int32_t v = static_cast<int32_t>(readU32LE(p));
    return static_cast<float>(static_cast<double>(v) / 2147483648.0);
  }

  std::FILE* fp_ = nullptr;
  AtelierWavInfo info_{};
  int64_t data_offset_ = 0;
  int64_t data_bytes_ = 0;
  uint16_t block_align_ = 0;
  int64_t frames_read_ = 0;
  std::array<uint8_t, 32768> raw_buf_{};
};

// =============================================================================
// Atomic Streaming RIFF/WAVE Writer (PCM_16, PCM_24, IEEE FLOAT_32)
// Writes to `<path>.atelier_tmp` and atomically renames on finalize().
// =============================================================================
class WavWriter {
 public:
  WavWriter() noexcept = default;
  ~WavWriter() noexcept { abortAndCleanup(); }

  WavWriter(const WavWriter&) = delete;
  WavWriter& operator=(const WavWriter&) = delete;

  int32_t open(
      const char* final_path,
      int32_t sample_rate,
      int32_t num_channels,
      int32_t wav_format) noexcept {
    abortAndCleanup();
    if (final_path == nullptr || final_path[0] == '\0' ||
        sample_rate < 8000 || sample_rate > 192000 ||
        num_channels < 1 || num_channels > ATELIER_MAX_CHANNELS) {
      return -1;
    }

    if (wav_format != ATELIER_WAV_PCM16 &&
        wav_format != ATELIER_WAV_PCM24 &&
        wav_format != ATELIER_WAV_FLOAT32) {
      return -2;
    }

    final_path_ = final_path;
    tmp_path_ = final_path_ + ".atelier_tmp";
    sample_rate_ = sample_rate;
    num_channels_ = num_channels;
    wav_format_ = wav_format;
    bytes_per_sample_ = (wav_format == ATELIER_WAV_PCM16)
                            ? 2
                            : ((wav_format == ATELIER_WAV_PCM24) ? 3 : 4);
    frames_written_ = 0;

    fp_ = std::fopen(tmp_path_.c_str(), "wb");
    if (fp_ == nullptr) {
      tmp_path_.clear();
      return -3;
    }

    // Reserve header bytes (44 bytes for PCM, 58 bytes for IEEE_FLOAT with cbSize + fact chunk)
    const size_t hdr_size = (wav_format_ == ATELIER_WAV_FLOAT32) ? 58u : 44u;
    std::array<uint8_t, 58> zeros{};
    if (std::fwrite(zeros.data(), 1, hdr_size, fp_) != hdr_size) {
      abortAndCleanup();
      return -4;
    }
    return 0;
  }

  int32_t writeFramesFloat(const float* interleaved, int32_t num_frames) noexcept {
    if (fp_ == nullptr || interleaved == nullptr || num_frames < 0) {
      return -1;
    }
    if (num_frames == 0) {
      return 0;
    }

    const int32_t total_samples = num_frames * num_channels_;
    if (wav_format_ == ATELIER_WAV_FLOAT32) {
      if (std::fwrite(interleaved, sizeof(float), static_cast<size_t>(total_samples), fp_) !=
          static_cast<size_t>(total_samples)) {
        return -2;
      }
      frames_written_ += num_frames;
      return 0;
    }

    // Encode PCM_16 or PCM_24 into fixed scratch buffer in streaming batches
    int32_t idx = 0;
    const int32_t max_samples_per_batch = static_cast<int32_t>(raw_buf_.size() / bytes_per_sample_);
    while (idx < total_samples) {
      const int32_t batch = std::min<int32_t>(total_samples - idx, max_samples_per_batch);
      uint8_t* dst = raw_buf_.data();

      if (wav_format_ == ATELIER_WAV_PCM16) {
        for (int32_t i = 0; i < batch; ++i) {
          const float s = std::isfinite(interleaved[idx + i]) ? interleaved[idx + i] : 0.0f;
          const double clamped = std::clamp<double>(static_cast<double>(s), -1.0, 1.0);
          // Mastering-grade 1-LSB Triangular PDF (TPDF) dither eliminates quantization distortion
          const double dither = nextTpdfUnit();
          const int32_t q = std::clamp<int32_t>(
              static_cast<int32_t>(std::llround(clamped * 32767.0 + dither)), -32768, 32767);
          writeU16LE(dst, static_cast<uint16_t>(static_cast<int16_t>(q)));
          dst += 2;
        }
      } else {
        // ATELIER_WAV_PCM24 (24-bit signed little-endian with 1-LSB TPDF dither)
        for (int32_t i = 0; i < batch; ++i) {
          const float s = std::isfinite(interleaved[idx + i]) ? interleaved[idx + i] : 0.0f;
          const double clamped = std::clamp<double>(static_cast<double>(s), -1.0, 1.0);
          const double dither = nextTpdfUnit();
          const int32_t q = std::clamp<int32_t>(
              static_cast<int32_t>(std::llround(clamped * 8388607.0 + dither)), -8388608, 8388607);
          dst[0] = static_cast<uint8_t>(q & 0xFF);
          dst[1] = static_cast<uint8_t>((q >> 8) & 0xFF);
          dst[2] = static_cast<uint8_t>((q >> 16) & 0xFF);
          dst += 3;
        }
      }

      const size_t bytes_out = static_cast<size_t>(batch) * static_cast<size_t>(bytes_per_sample_);
      if (std::fwrite(raw_buf_.data(), 1, bytes_out, fp_) != bytes_out) {
        return -3;
      }
      idx += batch;
    }

    frames_written_ += num_frames;
    return 0;
  }

  int32_t finalize() noexcept {
    if (fp_ == nullptr) {
      return -1;
    }

    const uint64_t data_bytes_64 = static_cast<uint64_t>(frames_written_) *
                                   static_cast<uint64_t>(num_channels_) *
                                   static_cast<uint64_t>(bytes_per_sample_);
    // Standard RIFF/WAVE 32-bit size guard (< 4 GiB)
    if (data_bytes_64 > 0xFFFF0000ULL) {
      abortAndCleanup();
      return -2;
    }

    // Pad odd byte if needed per RIFF spec
    if ((data_bytes_64 & 1ULL) != 0ULL) {
      const uint8_t pad = 0;
      if (std::fwrite(&pad, 1, 1, fp_) != 1) {
        abortAndCleanup();
        return -3;
      }
    }

    const uint32_t data_bytes = static_cast<uint32_t>(data_bytes_64);
    const uint16_t block_align = static_cast<uint16_t>(num_channels_ * bytes_per_sample_);
    const uint32_t byte_rate = static_cast<uint32_t>(sample_rate_) * block_align;
    const uint16_t bits_per_sample = static_cast<uint16_t>(bytes_per_sample_ * 8);

    if (!fileSeek64(fp_, 0, SEEK_SET)) {
      abortAndCleanup();
      return -4;
    }

    if (wav_format_ == ATELIER_WAV_FLOAT32) {
      // 58-byte IEEE_FLOAT WAV header (RIFF + fmt[18] + fact[12] + data[8])
      std::array<uint8_t, 58> hdr{};
      std::memcpy(hdr.data() + 0, "RIFF", 4);
      writeU32LE(hdr.data() + 4, 50u + data_bytes + (data_bytes & 1u));
      std::memcpy(hdr.data() + 8, "WAVE", 4);

      std::memcpy(hdr.data() + 12, "fmt ", 4);
      writeU32LE(hdr.data() + 16, 18u);
      writeU16LE(hdr.data() + 20, kWavTagIeeeFloat);
      writeU16LE(hdr.data() + 22, static_cast<uint16_t>(num_channels_));
      writeU32LE(hdr.data() + 24, static_cast<uint32_t>(sample_rate_));
      writeU32LE(hdr.data() + 28, byte_rate);
      writeU16LE(hdr.data() + 32, block_align);
      writeU16LE(hdr.data() + 34, bits_per_sample);
      writeU16LE(hdr.data() + 36, 0u);  // cbSize = 0

      std::memcpy(hdr.data() + 38, "fact", 4);
      writeU32LE(hdr.data() + 42, 4u);
      writeU32LE(hdr.data() + 46, static_cast<uint32_t>(frames_written_));

      std::memcpy(hdr.data() + 50, "data", 4);
      writeU32LE(hdr.data() + 54, data_bytes);

      if (std::fwrite(hdr.data(), 1, hdr.size(), fp_) != hdr.size()) {
        abortAndCleanup();
        return -5;
      }
    } else {
      // Standard 44-byte PCM WAV header
      std::array<uint8_t, 44> hdr{};
      std::memcpy(hdr.data() + 0, "RIFF", 4);
      writeU32LE(hdr.data() + 4, 36u + data_bytes + (data_bytes & 1u));
      std::memcpy(hdr.data() + 8, "WAVE", 4);

      std::memcpy(hdr.data() + 12, "fmt ", 4);
      writeU32LE(hdr.data() + 16, 16u);
      writeU16LE(hdr.data() + 20, kWavTagPcm);
      writeU16LE(hdr.data() + 22, static_cast<uint16_t>(num_channels_));
      writeU32LE(hdr.data() + 24, static_cast<uint32_t>(sample_rate_));
      writeU32LE(hdr.data() + 28, byte_rate);
      writeU16LE(hdr.data() + 32, block_align);
      writeU16LE(hdr.data() + 34, bits_per_sample);

      std::memcpy(hdr.data() + 36, "data", 4);
      writeU32LE(hdr.data() + 40, data_bytes);

      if (std::fwrite(hdr.data(), 1, hdr.size(), fp_) != hdr.size()) {
        abortAndCleanup();
        return -5;
      }
    }

    if (std::fflush(fp_) != 0 || std::fclose(fp_) != 0) {
      fp_ = nullptr;
      std::remove(tmp_path_.c_str());
      tmp_path_.clear();
      return -6;
    }
    fp_ = nullptr;

    // Atomic replacement (on Windows remove target first if present)
#if defined(_WIN32)
    std::remove(final_path_.c_str());
#endif
    if (std::rename(tmp_path_.c_str(), final_path_.c_str()) != 0) {
      std::remove(tmp_path_.c_str());
      tmp_path_.clear();
      return -7;
    }
    tmp_path_.clear();
    return 0;
  }

  void abortAndCleanup() noexcept {
    if (fp_ != nullptr) {
      std::fclose(fp_);
      fp_ = nullptr;
    }
    if (!tmp_path_.empty()) {
      std::remove(tmp_path_.c_str());
      tmp_path_.clear();
    }
  }

  int64_t framesWritten() const noexcept { return frames_written_; }

 private:
  // Fast deterministic xorshift64* PRNG producing triangular PDF in [-1.0, +1.0] LSB
  inline double nextTpdfUnit() noexcept {
    const double u1 = nextUniformUnit();
    const double u2 = nextUniformUnit();
    return u1 - u2;
  }

  inline double nextUniformUnit() noexcept {
    uint64_t x = dither_state_;
    x ^= x >> 12;
    x ^= x << 25;
    x ^= x >> 27;
    dither_state_ = x;
    const uint64_t val = x * 2685821657736338717ULL;
    return static_cast<double>(val >> 11) * (1.0 / 9007199254740992.0);
  }

  std::FILE* fp_ = nullptr;
  uint64_t dither_state_ = 0x9E3779B97F4A7C15ULL;
  std::string final_path_{};
  std::string tmp_path_{};
  int32_t sample_rate_ = 48000;
  int32_t num_channels_ = 1;
  int32_t wav_format_ = ATELIER_WAV_FLOAT32;
  int32_t bytes_per_sample_ = 4;
  int64_t frames_written_ = 0;
  std::array<uint8_t, 32768> raw_buf_{};
};

}  // namespace atelier::wav

#endif  // ATELIER_DSP_WAV_IO_HPP
