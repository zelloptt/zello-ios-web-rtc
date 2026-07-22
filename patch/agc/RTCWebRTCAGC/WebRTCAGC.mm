#include <stddef.h>
#include "modules/audio_processing/agc/legacy/gain_control.h"

#import "WebRTCAGC.h"

using namespace webrtc;

@interface WebRTCAGC ()

@property (nonatomic) float targetDB;
@property (nonatomic) int32_t captureLevel;
/// Frequently the incoming data doesn't match the required frame size for the AGC algorithm. Buffer
/// to deal with that.
@property (nonatomic, strong) NSMutableData *buffer;

@end

@implementation WebRTCAGC {
  WebRtcAgcConfig _agcConfig;
  void *_agc;
}

- (instancetype)initWithSampleRate:(NSInteger)sampleRate targetDB:(float)targetDB {
  if (sampleRate < 0 || sampleRate > UINT32_MAX) {
    return nil;
  }
  if (targetDB < INT16_MIN || targetDB > INT16_MAX) {
    return nil;
  }
  targetDB = fabsf(targetDB);

  self = [super init];
  if (self) {
    _sampleRate = sampleRate;
    _targetDB = targetDB;

    _agcConfig.targetLevelDbfs = (int16_t)targetDB;
    _agcConfig.compressionGaindB = 25; // WebRTC default compressor gain
    _agcConfig.limiterEnable = 1; // enables limiter
    _agc = WebRtcAgc_Create();
    if (WebRtcAgc_Init(_agc, 0, UINT8_MAX, kAgcModeAdaptiveDigital, (uint32_t)sampleRate) != 0) {
      WebRtcAgc_Free(_agc);
      _agc = NULL;
      NSLog(@"[AGC] Failed to init AGC");
      return nil;
    }
    if (WebRtcAgc_set_config(_agc, _agcConfig) != 0) {
      WebRtcAgc_Free(_agc);
      _agc = NULL;
      NSLog(@"[AGC] Failed to set AGC config");
      return nil;
    }
    _buffer = [[NSMutableData alloc] init];
  }
  return self;
}

- (void)dealloc {
  if (_agc != NULL) {
    WebRtcAgc_Free(_agc);
  }
}

#pragma mark - Public

- (NSData *)applyAutoGain:(NSData *)audioData {
  [self.buffer appendData:audioData];
  NSMutableData *out = [NSMutableData data];
  NSInteger frameSize = (self.sampleRate == 8000) ? 80 : 160;
  NSInteger sampleCount = self.buffer.length / sizeof(SInt16);
  while (sampleCount > frameSize) {
    // Mono, single band: 80/160 samples per 10 ms frame never triggers the
    // two/three-band split, so the frame is fed to the AGC directly.
    SInt16 frame[160];
    SInt16 *data = (SInt16 *)self.buffer.bytes;
    memcpy(frame, data, frameSize * sizeof(SInt16));
    int16_t *bands[1] = {frame};

    int32_t levelOut = self.captureLevel;
    if (WebRtcAgc_VirtualMic(_agc, bands, 1, frameSize, self.captureLevel, &levelOut)) {
      NSLog(@"[AGC] Error calling VirtualMic");
      self.buffer.length = 0;
      return audioData;
    }

    int32_t adjustedLevelOut = levelOut;
    uint8_t saturated = 0;
    int32_t gains[11];
    if (WebRtcAgc_Analyze(_agc, bands, 1, frameSize, levelOut, &adjustedLevelOut, 0, &saturated, gains)) {
      NSLog(@"[AGC] Error calling WebRtcAgc_Analyze");
      self.buffer.length = 0;
      return audioData;
    }

    if (WebRtcAgc_Process(_agc, gains, bands, 1, bands)) {
      NSLog(@"[AGC] Error calling WebRtcAgc_Process");
      self.buffer.length = 0;
      return audioData;
    }

    [out appendBytes:frame length:frameSize * sizeof(SInt16)];
    self.captureLevel = adjustedLevelOut;
    [self.buffer replaceBytesInRange:NSMakeRange(0, frameSize * sizeof(SInt16)) withBytes:NULL length:0];
    sampleCount = self.buffer.length / sizeof(SInt16);
  }

  return out;
}

- (NSData *)flush {
  NSMutableData *flushed = [NSMutableData data];

  if (self.buffer.length > 0) {
    // Pad with zeroes and run what's left through the auto-gain
    NSInteger frameSize = (self.sampleRate == 8000) ? 80 : 160;
    NSInteger requiredSamples = frameSize * sizeof(SInt16);
    self.buffer.length = requiredSamples;

    [flushed appendData:[self applyAutoGain:[NSData data]]];
  }

  return flushed;
}

@end
