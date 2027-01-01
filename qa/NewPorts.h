// Inert ports for desktop fixtures that must never touch live services.
#pragma once
#include "Drive.h"
#ifndef BD_NATIVE_SETUP
int32_t bd_setup(int32_t page) { (void)page; abort(); }
#endif
#ifndef BD_QA_VISIBLE
int32_t bd_visible(int32_t kind, int32_t target, int32_t revision,
                   const uint8_t *text, uint64_t n, double expires) {
    (void)target; (void)revision; (void)text; (void)n; (void)expires;
    if (kind != BD_VISIBLE_RESET) abort();
    return 0;
}
#endif
#ifndef BD_QA_VOICE_SUPERSEDE
int32_t bd_voice_supersede(void) { return 0; }
#endif
#ifndef BD_QA_FRAME
int32_t bd_capture_window(double after, double expires) { (void)after; (void)expires; return 1; }
double bd_frame(int32_t field) { (void)field; return 0; }
#endif
#ifndef BD_QA_PROVIDER_EPOCH
int32_t bd_provider_epoch(void) { return 1; }
#endif
int32_t bd_provider_pending(void) { return 0; }
int32_t bd_search_browser(const uint8_t *name, uint64_t n) {
    (void)name; (void)n; return 0;
}
#ifndef BD_QA_STILL_COPY
int32_t bd_still_copy(uint8_t *data, uint64_t n) {
    if (!data || !n || n > 6291456 || bd_still_length() != (int32_t)n) return -1;
    for (int32_t i = 0; i < (int32_t)n; ++i) {
        int32_t value = bd_still_byte(i);
        if (value < 0 || value > 255) return -1;
        data[i] = (uint8_t)value;
    }
    return (int32_t)n;
}
#endif
#ifndef BD_QA_TIMING
void bd_timing(int32_t event) { (void)event; }
#endif
int32_t bd_control_browser_pin(int32_t kind, const uint8_t *text, uint64_t n) {
    (void)kind; (void)text; (void)n; return 0;
}
#ifndef BD_QA_CLICK
int32_t bd_control_enable_navigation(void) { return 0; }
int32_t bd_control_navigate(int32_t kind,double x,double y) { (void)kind; (void)x; (void)y; abort(); }
int32_t bd_click_review(int32_t kind,double x,double y) { (void)x; (void)y; return kind ? -10 : 0; }
#endif
#ifndef BD_QA_DRAG
int32_t bd_drag_review(double x, double y, double endX, double endY, double expires) {
    (void)x; (void)y; (void)endX; (void)endY; (void)expires;
    return -10;
}
int32_t bd_drag_apply(double x, double y, double endX, double endY, double expires) {
    (void)x; (void)y; (void)endX; (void)endY; (void)expires;
    abort();
}
#endif
#ifndef BD_QA_PROOF
int32_t bd_control_proof(int32_t kind, const uint8_t *expected, uint64_t n) {
    (void)kind; (void)expected; (void)n;
    return 0;
}
#endif
#ifndef BD_QA_OBSERVE
#ifndef BD_QA_RUNTIME
int32_t bd_intervention(int32_t armed) { (void)armed; return 0; }
#endif
// Non-controller fixtures keep their synthetic frame stable between polls.
int32_t bd_observe(int32_t armed) { return armed == 2 ? 1 : 0; }
int32_t bd_control_focus(void) { return 0; }
#endif
#ifndef BD_CLIENTS_MOCK
void bd_client_watch(int32_t pid) { (void)pid; }
#endif
#ifndef BD_QA_LIVE
#ifndef BD_SCRIPTED_VOICE
int32_t bd_voice_level(void) { return -1; }
int32_t bd_voice_next(void) { abort(); }
#endif
int32_t bd_stream_screen_start(void) { abort(); }
void bd_stream_screen_stop(void) {}
#endif
#ifndef BD_QA_CROSS_APP
int32_t bd_apps_length(void) { abort(); }
int32_t bd_apps_byte(int32_t i) { (void)i; abort(); }
int32_t bd_control_auto_pin(int32_t kind, double x, double y, const uint8_t *text, uint64_t n) {
    (void)kind; (void)x; (void)y; (void)text; (void)n; abort();
}
#endif

#ifndef BD_QA_RUNTIME
#ifndef BD_QA_VOICE_SIGNAL
int32_t bd_voice_signal(void) { return 0; }
#endif
int32_t bd_app_state(void) { abort(); }
int32_t bd_app_target_is_front(void) { abort(); }
int32_t bd_app_close(void) { abort(); }
void bd_app_reset(void) {}
int32_t bd_transfer_start(int32_t mode, const uint8_t *p, uint64_t n) { (void)mode; (void)p; (void)n; abort(); }
int32_t bd_transfer_state(void) { abort(); }
void bd_transfer_reset(void) {}
int32_t bd_dock_locate(const uint8_t *p, uint64_t n) { (void)p; (void)n; return -1; }
double bd_dock_x(void) { abort(); }
double bd_dock_y(void) { abort(); }
#endif
