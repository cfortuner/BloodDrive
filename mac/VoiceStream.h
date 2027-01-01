#pragma once
#include <stdint.h>

// Private to Voice.m. Main thread, same status codes and UTF-8 snapshot
// contract as bd_voice_*. Only start() can present a new audio grant.
int32_t bd_voice_stream_start(void);
int32_t bd_voice_stream_state(void);
int32_t bd_voice_stream_level(void);
int32_t bd_voice_stream_signal(void);
int32_t bd_voice_stream_length(void);
int32_t bd_voice_stream_byte(int32_t index);
// Zero unless the exact draft is current and still being spoken.
uint64_t bd_voice_stream_revision(void);
int32_t bd_voice_stream_next(void);
int32_t bd_voice_stream_supersede(void);
void bd_voice_stream_cancel(void);

#ifdef __OBJC__
@class NSString;
// Shared modal presentation only. The stream still owns the grant deadline
// and checks the provider generation before any credential or microphone use.
int32_t bd_confirm_voice(int32_t choice, NSString *endpoint, NSString *model);
#endif
