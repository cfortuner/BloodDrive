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
    BDClaude = 5,
    BDBedrock = 6
};
enum BDVoiceProvider {
    BDVoiceApple = 0,
    BDVoiceAzure = 1,
    BDVoiceOpenAI = 2
};
void bd_connections_show(void);
// Clear both in-memory routes on suspension/exit. Only Settings changes Keychain.
void bd_disconnect(void);
// Standalone startup only. Restore an explicit Save, preferring Codex on first run.
void bd_restore_connections(void);
// Select an available Codex without starting it or reading any saved settings.
int32_t bd_prefer_codex(void);
int32_t bd_provider(void);
// Shared by both routes. Increases even on a same-provider Save.
// Zero means no usable generation.
int32_t bd_provider_epoch(void);
int32_t bd_model_length(void);
int32_t bd_model_byte(int32_t index);

// A selected client must still match the file and path chosen for the session.
// Checking fixed install paths never opens a client or checks sign-in.
NSString * _Nullable bd_client_binary(int32_t choice);

// Native request preparation only. Nil for offline and client-managed sessions.
NSString * _Nullable bd_endpoint(void);
NSString * _Nullable bd_api_key(void);
NSString * _Nullable bd_bedrock_model(void);
NSString * _Nonnull bd_planner_label(void);

// VoiceStream alone requests this key, after independent per-session consent.
// Apple on-device recognition has no endpoint, model or key.
int32_t bd_voice_provider(void);
NSString * _Nullable bd_voice_endpoint(void);
NSString * _Nullable bd_voice_model(void);
NSString * _Nullable bd_voice_key(void);
