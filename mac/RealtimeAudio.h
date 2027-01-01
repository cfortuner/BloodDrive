#pragma once
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// One process-wide capture lease. Only the main thread can claim or release
// it. The owner retains its own session object throughout device teardown.
FOUNDATION_EXPORT __weak id _Nullable BDMicrophoneOwner;

// Main-thread controls and callbacks. Authorize only after audio consent.
// Deliver 20 ms packets of mono 24 kHz PCM16LE. There is no playback path.
@interface BDRealtimeAudio : NSObject
@property(nonatomic) double expiresMS; // absolute monotonic grant deadline
@property(nonatomic, copy, nullable) void (^onset)(void); // before the first voiced packet
@property(nonatomic, copy, nullable) void (^localStop)(void); // previously authorized, on-device only
@property(nonatomic, readonly) BOOL talking; // clears after 500 ms of quiet
@property(nonatomic, readonly) double level; // recent input RMS, 0...1
+ (void)authorize:(void (^)(BOOL granted))completion;
- (BOOL)startWithInput:(void (^)(NSData *pcm24k))input failure:(void (^)(void))failure;
- (BOOL)refresh; // drain available packets before testing for safe dispatch
- (void)discardBufferedInput; // typed correction fences queued and in-flight audio
- (void)stop;
@end

NS_ASSUME_NONNULL_END
