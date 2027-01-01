#pragma once
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// Transcription only. PCM is mono, 24 kHz, signed little-endian 16-bit.
// The model is a deployment name on Azure, a model ID on direct OpenAI.
NSString * _Nullable BDRTSessionUpdate(NSString *model);
NSString * _Nullable BDRTAppend(NSData *pcm);
NSString *BDRTCommit(void);

// Only validated input IDs, text, event names and fixed error codes leave the codec.
// Reject unsafe or malformed events, including any response or tool frame.
// The transport must match the item ID to its own committed audio turn.
NSDictionary<NSString *, id> * _Nullable BDRTDecode(NSString *json, NSString *model);

NS_ASSUME_NONNULL_END
