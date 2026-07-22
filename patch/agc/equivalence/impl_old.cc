// Reference implementation: vendored MiniWebRTC legacy AGC (old API).
// Mirrors the original WebRTCAGC.mm call sequence: VirtualMic -> 9-arg
// Process, captureLevel threaded between frames. The vendored AudioBuffer is
// bypassed: at 80/160 samples it is a single-band passthrough (verified —
// NumBandsFromSamplesPerChannel returns 1 below 320 samples).

#include <cstdint>
#include <cstdio>

#include "modules/audio_processing/agc/legacy/gain_control.h"

static void* g_agc = nullptr;
static int32_t g_capture_level = 0;

bool agc_ref_init(int sample_rate, int16_t target_level_dbfs) {
  WebRtcAgcConfig config;
  config.targetLevelDbfs = target_level_dbfs;
  config.compressionGaindB = 25;
  config.limiterEnable = 1;

  g_agc = WebRtcAgc_Create();
  if (WebRtcAgc_Init(g_agc, 0, 255, kAgcModeAdaptiveDigital, (uint32_t)sample_rate) != 0) {
    return false;
  }
  if (WebRtcAgc_set_config(g_agc, config) != 0) {
    return false;
  }
  g_capture_level = 0;
  return true;
}

bool agc_ref_process_frame(int16_t* frame, size_t samples) {
  int16_t* bands[1] = {frame};

  int32_t level_out = g_capture_level;
  if (WebRtcAgc_VirtualMic(g_agc, bands, 1, samples, g_capture_level, &level_out)) {
    std::fprintf(stderr, "VirtualMic failed\n");
    return false;
  }

  int32_t adjusted_level_out = level_out;
  uint8_t saturated = 0;
  if (WebRtcAgc_Process(g_agc, bands, 1, samples, bands, level_out, &adjusted_level_out, 0, &saturated)) {
    std::fprintf(stderr, "Process failed\n");
    return false;
  }

  g_capture_level = adjusted_level_out;
  return true;
}

void agc_ref_free() {
  if (g_agc) {
    WebRtcAgc_Free(g_agc);
    g_agc = nullptr;
  }
}
