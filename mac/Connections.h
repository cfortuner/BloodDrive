#pragma once
#import <Foundation/Foundation.h>
#include <stdint.h>

// Main thread only. Blood receives provider, generation and model, never keys.
enum BDProvider {
    BDOffline = 0,
    BDOpenAI = 1,
    BDAnthropic = 2,
    BDCustom = 3,
    BDCodex = 4,
    BDClaude = 5
};
void bd_connections_show(void);
void bd_disconnect(void);
// Standalone startup only. Select an available Codex without starting it.
int32_t bd_prefer_codex(void);
int32_t bd_provider(void);
// Increases even on a same-provider Save. Zero means no usable generation.
int32_t bd_provider_epoch(void);
int32_t bd_model_length(void);
int32_t bd_model_byte(int32_t index);

// A selected client must still match the file and path chosen for the session.
// Checking fixed install paths never opens a client or checks sign-in.
NSString * _Nullable bd_client_binary(int32_t choice);

// Native request preparation only. Nil for offline and client-managed sessions.
NSString * _Nullable bd_endpoint(void);
NSString * _Nullable bd_api_key(void);
// OpenAI Realtime transport only, after its independent voice consent prompt.
// No client, gateway, or other provider credential is eligible.
NSString * _Nullable bd_realtime_key(void);
