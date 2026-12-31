#pragma once
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

#define BD_REALTIME_LOCAL_INPUT 1

// One process-wide capture lease. Only the main thread can claim or release
// it. The owner retains its own session object throughout device teardown.
FOUNDATION_EXPORT __weak id _Nullable BDMicrophoneOwner;

// All methods and callbacks run on the main thread. The transport obtains a
// user decision for this session before calling +authorize: or starting audio.
// Audio is raw, little-endian PCM16, mono, 24 kHz in both directions.
@interface BDRealtimeAudio : NSObject
// Install before starting. Onset precedes delivery of the triggering packet.
// The transport can sample playedFrames and interrupt before remote VAD.
// Local Stop is revoke-only and requires approved on-device recognition.
@property(nonatomic) double expiresMS; // absolute monotonic deadline of the approval
@property(nonatomic, copy, nullable) void (^onset)(void);
@property(nonatomic, copy, nullable) void (^localStop)(void);
+ (void)authorize:(void (^)(BOOL granted))completion;
- (BOOL)startWithInput:(void (^)(NSData *pcm24k))input failure:(void (^)(void))failure;
- (BOOL)enqueue:(NSData *)pcm24k;
- (void)interrupt; // discard queued playback and reset the response counters
- (void)stop;      // stop both directions and discard all pending audio
@property(nonatomic, readonly) double level; // recent input RMS, 0...1
@property(nonatomic, readonly) NSUInteger playedFrames;
@property(nonatomic, readonly) NSUInteger pendingFrames;
@end

NS_ASSUME_NONNULL_END
