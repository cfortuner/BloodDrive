// Inert ports for desktop fixtures that must never touch live services.
#pragma once
#include "Drive.h"
#ifndef BD_CLIENTS_MOCK
void bd_client_watch(int32_t pid) { (void)pid; }
#endif
#ifndef BD_QA_LIVE
#ifndef BD_SCRIPTED_VOICE
int32_t bd_voice_level(void) { return -1; }
#endif
int32_t bd_voice_next(void) { abort(); }
int32_t bd_speaking(void) { return 0; }
int32_t bd_stream_screen_start(void) { abort(); }
void bd_stream_screen_stop(void) {}
#endif
#ifndef BD_QA_CROSS_APP
int32_t bd_apps_length(void) { abort(); }
int32_t bd_apps_byte(int32_t i) { (void)i; abort(); }
int32_t bd_control_switch(const uint8_t *text, uint64_t n, double expires) { (void)expires; (void)text; (void)n; abort(); }
int32_t bd_control_auto_pin(int32_t kind, double x, double y, const uint8_t *text, uint64_t n) {
    (void)kind; (void)x; (void)y; (void)text; (void)n; abort();
}
#endif
#ifndef BD_QA_REALTIME
int32_t bd_rt_start(void) { abort(); }
int32_t bd_rt_with_screen(void) { return 0; }
int32_t bd_rt_image(const uint8_t *jpeg64, uint64_t n) { (void)jpeg64; (void)n; abort(); }
int32_t bd_rt_state(void) { return 0; }
int32_t bd_rt_phase(void) { return 0; }
int32_t bd_rt_level(void) { return -1; }
int32_t bd_rt_text_length(void) { abort(); }
int32_t bd_rt_text_byte(int32_t i) { (void)i; abort(); }
void bd_rt_stop(void) {}
#endif
