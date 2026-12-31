// Even an erroneous request must not access the display or network in these
// drawing and input checks. The assistant test supplies scripted ports instead.
#import "Drive.h"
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
