// Even an erroneous request must not access the display or network in these
// drawing and input checks. The assistant test supplies scripted ports instead.
#import "Drive.h"
#include "NewPorts.h"

// None of the offline fixtures should control another app or play speech.
int32_t bd_control_bind(void) { return 0; }
int32_t bd_control_check(void) { return 0; }
int32_t bd_control_apply(int32_t kind, double x, double y, const uint8_t *text, uint64_t n, double expires) {
    (void)expires;
    (void)kind; (void)x; (void)y; (void)text; (void)n; abort();
}
void bd_control_clear(void) {}
int32_t bd_review(int32_t kind, double x, double y, const uint8_t *text, uint64_t n,
                  const uint8_t *reason, uint64_t rn) {
    (void)kind; (void)x; (void)y; (void)text; (void)n; (void)reason; (void)rn; abort();
}
int32_t bd_speak(const uint8_t *p, uint64_t n) { (void)p; (void)n; abort(); }
void bd_silence(void) {}

#ifndef BD_CLIENTS_MOCK
// The agent fixture scripts its own consent, screenshot and HTTP ports.
// Share only the inert features below with that fixture.
int32_t bd_client_info_length(int32_t which) { (void)which; return 0; }
int32_t bd_client_info_byte(int32_t i) { (void)i; return -1; }
void bd_client_cleanup(void) {}
int32_t bd_stream_length(void) { return 0; }
int32_t bd_stream_byte(int32_t i) { (void)i; return -1; }
int32_t bd_still_delta(void) { return 0; }
void bd_still_accept(void) {}
void bd_still_forget(void) {}
void bd_still_preview(void) {}
#ifndef BD_SCRIPTED_VOICE
int32_t bd_voice_start(void) { return -1; }
int32_t bd_voice_state(void) { return 0; }
int32_t bd_voice_length(void) { return 0; }
int32_t bd_voice_byte(int32_t i) { (void)i; return -1; }
void bd_voice_finish(void) {}
void bd_voice_cancel(void) {}
#endif

#ifndef BD_AGENT_MOCK
int32_t bd_path_length(void) { return 0; }
int32_t bd_path_byte(int32_t i) { (void)i; return -1; }
void bd_snippet(int32_t choice, const uint8_t *text, uint64_t n) {
    (void)choice; (void)text; (void)n; abort();
}
void bd_connections_show(void) { abort(); }
void bd_disconnect(void) {}
int32_t bd_provider(void) { return 0; }
int32_t bd_model_length(void) { return 0; }
int32_t bd_model_byte(int32_t i) { (void)i; return -1; }
int32_t bd_confirm(int32_t use, const uint8_t *prompt, uint64_t n) {
    (void)use; (void)prompt; (void)n; abort();
}
int32_t bd_still_start(void) { abort(); }
int32_t bd_still_state(void) { return 0; }
int32_t bd_still_length(void) { return 0; }
int32_t bd_still_byte(int32_t i) { (void)i; return -1; }
void bd_still_cancel(void) {}
int32_t bd_http_start(const uint8_t *body,uint64_t n) { (void)body; (void)n; abort(); }
int32_t bd_http_state(void) { return 0; }
int32_t bd_http_length(void) { return 0; }
int32_t bd_http_byte(int32_t i) { (void)i; return -1; }
void bd_http_cancel(void) {}
#endif // BD_AGENT_MOCK
#endif // BD_CLIENTS_MOCK
