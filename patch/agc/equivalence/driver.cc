// Shared test driver for the AGC equivalence harness.
//
// Replicates WebRTCAGC.mm's buffering behavior exactly (frame size 80 at
// 8 kHz else 160, the strictly-greater-than loop condition that holds back
// the last buffered frame, and the flush that zero-pads to exactly one frame
// — which therefore emits nothing). The AGC calls themselves live in
// impl_old.cc (vendored MiniWebRTC API) and impl_new.cc (M149 API); this
// file is compiled into both binaries so any driver quirk cancels out.
//
// Usage: <bin> <sampleRate> <targetDB> <in.s16le> <out.s16le>

#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <vector>

// Implemented by impl_old.cc / impl_new.cc.
bool agc_ref_init(int sample_rate, int16_t target_level_dbfs);
bool agc_ref_process_frame(int16_t* frame, size_t samples);
void agc_ref_free();

int main(int argc, char** argv) {
  if (argc != 5) {
    std::fprintf(stderr, "usage: %s <sampleRate> <targetDB> <in.s16le> <out.s16le>\n", argv[0]);
    return 2;
  }
  const int sample_rate = std::atoi(argv[1]);
  const float target_db = std::fabs(std::atof(argv[2]));  // wrapper does fabsf

  if (!agc_ref_init(sample_rate, (int16_t)target_db)) {
    std::fprintf(stderr, "agc init failed\n");
    return 1;
  }

  std::FILE* in = std::fopen(argv[3], "rb");
  std::FILE* out = std::fopen(argv[4], "wb");
  if (!in || !out) {
    std::fprintf(stderr, "cannot open files\n");
    return 1;
  }

  const size_t frame_size = (sample_rate == 8000) ? 80 : 160;
  const size_t chunk_samples = 1600;  // arbitrary; framing is chunk-invariant

  std::vector<int16_t> buffer;
  std::vector<int16_t> chunk(chunk_samples);

  size_t n;
  while ((n = std::fread(chunk.data(), sizeof(int16_t), chunk_samples, in)) > 0) {
    buffer.insert(buffer.end(), chunk.begin(), chunk.begin() + n);
    // while (sampleCount > frameSize) — strictly greater, as in the wrapper.
    while (buffer.size() > frame_size) {
      if (!agc_ref_process_frame(buffer.data(), frame_size)) {
        std::fprintf(stderr, "agc process failed\n");
        return 1;
      }
      std::fwrite(buffer.data(), sizeof(int16_t), frame_size, out);
      buffer.erase(buffer.begin(), buffer.begin() + frame_size);
    }
  }

  // flush: zero-pad to exactly one frame; the > condition then emits nothing.
  if (!buffer.empty()) {
    buffer.resize(frame_size, 0);
    // buffer.size() > frame_size is false — no output, matching the wrapper.
  }

  agc_ref_free();
  std::fclose(in);
  std::fclose(out);
  return 0;
}
