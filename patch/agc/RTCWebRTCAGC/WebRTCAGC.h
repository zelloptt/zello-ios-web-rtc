#import <Foundation/Foundation.h>

#import "sdk/objc/base/RTCMacros.h"

RTC_OBJC_EXPORT
@interface WebRTCAGC : NSObject

@property (nonatomic) NSInteger sampleRate;

- (instancetype)init NS_UNAVAILABLE;
- (instancetype)initWithSampleRate:(NSInteger)sampleRate targetDB:(float)targetDB;

- (NSData *)applyAutoGain:(NSData *)audioData;
- (NSData *)flush;

@end
