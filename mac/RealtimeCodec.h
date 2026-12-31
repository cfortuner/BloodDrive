#pragma once
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// Pure wire helpers for the serial WebSocket callbacks. No I/O or credentials.
// PCM is mono, 24 kHz, signed little-endian 16-bit. Truncation uses time
// actually played in the current audio content part, never received bytes.
NSString * _Nullable BDRTSessionUpdate(void); // audio only
NSString * _Nullable BDRTSessionUpdateWithScreen(BOOL screen);
// The caller must authorize this one frame. Raw standard base64, no URI prefix.
// This adds user context only. It never asks the server to start a reply.
NSString * _Nullable BDRTImage(const uint8_t * _Nullable jpeg64, uint64_t n);
// For an isolated planner replay. The acknowledgment references this item ID.
// Encoding a frame grants no permission to send or request a response.
NSString * _Nullable BDRTTaggedImage(const uint8_t * _Nullable jpeg64, uint64_t n, NSString *itemID);
NSString * _Nullable BDRTAppend(NSData *pcm);
NSString * _Nullable BDRTTruncate(NSString *itemID, NSInteger contentIndex, NSInteger audioEndMs);
NSString * _Nullable BDRTCancel(NSString *responseID);

// The transport tracks active IDs. Keys are type (the wire event name),
// itemID, responseID, contentIndex (NSNumber), audio (NSData), text, status
// and code, as appropriate. Unknown notifications return type "ignored".
// Malformed and unsafe frames return nil. Error messages are never relayed.
NSDictionary<NSString *, id> * _Nullable BDRTDecode(NSString *json);

NS_ASSUME_NONNULL_END
