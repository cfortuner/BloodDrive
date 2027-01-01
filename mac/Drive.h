#pragma once
#import <AppKit/AppKit.h>
#include <stdint.h>
#include <stdbool.h>

// Coordinates are display-local points, with y increasing down from the display's top edge.
enum BDEvent {
  BD_TICK = 0, BD_QUIT = 1, BD_TOGGLE = 2, BD_DOWN = 3, BD_DRAG = 4, BD_UP = 5,
  BD_RETURN = 6, BD_ESCAPE = 7, BD_SCREEN = 8, BD_CLOSE_NOTE = 9, BD_FOCUS_LOST = 10,
  BD_TOUR = 11, BD_POINTER = 12, BD_ARROW = 13, BD_RING = 14, BD_HIGHLIGHT = 15,
  BD_BOX = 16, BD_NOTE = 17, BD_CLEAR = 18, BD_HELP = 19, BD_NEXT = 20,
  BD_PAUSE = 21, BD_REPEAT = 22, BD_VOICE = 23, BD_FOCUS = 24,
  BD_INVERT = 25, BD_REDUCE = 26, BD_STOP = 27, BD_WINDOW = 28, BD_HERE = 29,
  BD_PLACE_LABEL = 30, BD_CONNECTIONS = 31, BD_ASK = 32, BD_SEE = 33, BD_SUSPEND = 34,
  BD_SAMPLE = 35, BD_FOLLOW = 36, BD_PREVIEW = 37, BD_DICTATE = 38, BD_NEW_CHAT = 39, BD_CONTROL = 41, BD_READ_ALOUD = 42,
  BD_LIVE_VISION = 43, BD_CROSS_APP = 45, BD_REVEAL = 46, BD_HIDE = 47
};
int32_t bd_open(void); // 0 exit, 1 normal, 2 first run, 3 repair desktop access
int32_t bd_setup(int32_t page);
int32_t bd_setup_start(void);
NSString *bd_shortcut_name(void);
int32_t bd_poll(int32_t delay_ms);
void bd_send(int32_t event, double x, double y);
double bd_now(void); // monotonic ms
double bd_x(void); // pointer x/y for down, drag, up, otherwise current mouse location
double bd_y(void);
double bd_width(void);
double bd_height(void);
double bd_safe_top(void); // minimum bar top including menu bar
double bd_safe_bottom(void); // max bottom y above dock
int32_t bd_reduce(void);
uint32_t bd_display_id(void);
// Pre-consent only. Select the target's display and return its normal window ID.
CGWindowID bd_select_target_screen(pid_t pid);
void bd_prepare_prompt(int32_t kind);
int32_t bd_path_length(void);
int32_t bd_path_byte(int32_t index);
void bd_snippet(int32_t choice, const uint8_t *text, uint64_t n);
void bd_connections_show(void);
pid_t bd_target_pid(void);
int32_t bd_control_bind(void);
int32_t bd_control_check(void);
int32_t bd_control_focus(void);
// Visible operator ABI. Kind 0 resets pending work even after expiry.
// Borrowed UTF-8 text is valid only for this call, n bytes, no terminator.
// expires is an absolute bd_now() deadline in monotonic milliseconds.
// An acknowledgement alone never proves the effect reached its target.
// Poll a pending step with identical arguments. Begin a revision with
// RESOLVE to discard stale pins. Negative results terminate the step.
enum BDVisibleTarget { BD_VISIBLE_APP = 1 };
enum BDVisibleStep {
    BD_VISIBLE_RESET = 0, BD_VISIBLE_RESOLVE = 1, BD_VISIBLE_TRAVEL = 2,
    BD_VISIBLE_CLICK = 3, BD_VISIBLE_FOCUS = 4, BD_VISIBLE_HOLD = 10
};
enum BDVisibleStatus {
    BD_VISIBLE_PENDING = 1, BD_VISIBLE_COMPLETE = 2,
    BD_VISIBLE_NO_APP = -1, BD_VISIBLE_PERMISSION = -2, BD_VISIBLE_MANUAL = -3,
    BD_VISIBLE_TAKEOVER = -4, BD_VISIBLE_CHANGED = -5, BD_VISIBLE_UNVERIFIED = -6,
    BD_VISIBLE_EXPIRED = -7, BD_VISIBLE_CANCELLED = -8,
    BD_VISIBLE_UNCERTAIN = -9, // posted before revocation, never retry
    BD_VISIBLE_POST_DENIED = -10, BD_VISIBLE_SECURE_INPUT = -11
};
int32_t bd_search_browser(const uint8_t *name, uint64_t n);
int32_t bd_visible(int32_t kind, int32_t target, int32_t revision,
                   const uint8_t *text, uint64_t n, double expires);
int32_t bd_control_enable_navigation(void);
int32_t bd_control_navigate(int32_t kind,double x,double y);
// 1 means this exact browser action was pinned, 0 still requires review.
int32_t bd_control_browser_pin(int32_t kind,const uint8_t *text,uint64_t n);
int32_t bd_click_review(int32_t kind,double x,double y);
// Keep both normalized points and the absolute bd_now() deadline identical
// on every poll, from review through release. 2 pending, 1 approved/sent,
// 0 cancelled, -3 changed, -5 invalid, -10 unable to present.
// bd_click_review(0,0,0) cancels review. bd_control_clear() ends input.
int32_t bd_drag_review(double x, double y, double endX, double endY, double expires);
int32_t bd_drag_apply(double x, double y, double endX, double endY, double expires);
int32_t bd_intervention(int32_t armed);
// 0 disarm, 1 arm/poll local revision, 2 check readiness only
// (1 ready, -1 measuring, -2 changed, -3 no current grant or accepted frame).
int32_t bd_observe(int32_t armed);
void bd_timing(int32_t event);
int32_t bd_control_pin(int32_t kind, double x, double y);
// 2 means a partial type, pointer step or pending switch to an approved app.
// Poll the event queue before continuing the same approval.
int32_t bd_control_apply(int32_t kind, double x, double y, const uint8_t *text, uint64_t n, double expires);
// Query once after a new accepted frame. 3 compares exact field text.
// 4 also requires a search field and rechecks the value before Return.
// 20/21 check a checked/unchecked box with the exact expected title.
// Borrow 1..300 UTF-8 bytes for this call. 1 confirmed, 0 no proof, -1 mismatch.
int32_t bd_control_proof(int32_t kind, const uint8_t *expected, uint64_t n);
void bd_control_clear(void);
int32_t bd_review(int32_t kind, double x, double y, const uint8_t *text, uint64_t n, const uint8_t *reason, uint64_t rn);
int32_t bd_speak(const uint8_t *p, uint64_t n);
void bd_silence(void);
int32_t bd_client_info_length(int32_t which);
int32_t bd_client_info_byte(int32_t i);
void bd_client_cleanup(void);
void bd_client_watch(int32_t pid);
void bd_client_quit(void);
int32_t bd_stream_length(void);
int32_t bd_stream_byte(int32_t i);
// Bind the next capture to (after, expires) in bd_now() milliseconds.
// 1 accepted, negative terminal, zero reserved. Only read metadata while
// holding the current sample.
int32_t bd_capture_window(double after, double expires);
enum BDFrameField {
    BD_FRAME_ID = 0, BD_FRAME_ACQUIRED_MS = 1, BD_FRAME_DISPLAY = 2,
    BD_FRAME_PIXEL_WIDTH = 3, BD_FRAME_PIXEL_HEIGHT = 4,
    BD_FRAME_CONTENT_X = 5, BD_FRAME_CONTENT_Y = 6,
    BD_FRAME_CONTENT_WIDTH = 7, BD_FRAME_CONTENT_HEIGHT = 8,
    BD_FRAME_DISPLAY_X = 9, BD_FRAME_DISPLAY_Y = 10,
    BD_FRAME_DISPLAY_WIDTH = 11, BD_FRAME_DISPLAY_HEIGHT = 12,
    BD_FRAME_SCALE = 13
};
double bd_frame(int32_t field);
int32_t bd_still_delta(void);
void bd_still_accept(void);
void bd_still_forget(void);
void bd_still_preview(void);
// Local-only tools. 1 pending, 2 observed, negatives fail closed.
// Only a finalized, explicit user request can start a native action.
int32_t bd_app_state(void);
int32_t bd_app_target_is_front(void);
bool bd_app_rebind_display(pid_t pid, uint32_t next);
int32_t bd_app_close(void);
void bd_app_reset(void);
int32_t bd_transfer_start(int32_t mode, const uint8_t *draft, uint64_t n);
int32_t bd_transfer_state(void);
void bd_transfer_reset(void);
int32_t bd_dock_locate(const uint8_t *name, uint64_t n);
double bd_dock_x(void);
double bd_dock_y(void);
// A typed submit invalidates prior utterance callbacks. 1 if rotated,
// 0 if unavailable.
int32_t bd_voice_supersede(void);
int32_t bd_voice_signal(void);
// Native posting guard for every target. Pass zero for the reserved argument.
int32_t bd_voice_input_blocked(int32_t reserved);
int32_t bd_voice_start(void);
int32_t bd_voice_next(void);
int32_t bd_voice_level(void); // -3 waiting for macOS, -1 no live input, 0..1000 live RMS
int32_t bd_speaking(void);
int32_t bd_stream_screen_start(void);
void bd_stream_screen_stop(void);
NSArray<NSRunningApplication *> *bd_control_candidates(void);
int32_t bd_control_authorize(NSArray<NSRunningApplication *> *selected);
int32_t bd_apps_length(void);
int32_t bd_apps_byte(int32_t i);
int32_t bd_control_auto_pin(int32_t kind, double x, double y, const uint8_t *text, uint64_t n);
int32_t bd_voice_state(void);
int32_t bd_voice_length(void);
int32_t bd_voice_byte(int32_t i);
void bd_voice_cancel(void);
void bd_disconnect(void);
int32_t bd_provider(void);
// Local generation changes on account selection, Save or disconnect.
// Zero is unavailable. A stale generation cannot authorize a new send.
int32_t bd_provider_epoch(void);
int32_t bd_provider_pending(void);
int32_t bd_model_length(void);
int32_t bd_model_byte(int32_t index);
int32_t bd_confirm(int32_t use, const uint8_t *prompt, uint64_t n);
int32_t bd_still_start(void);
int32_t bd_still_state(void);
int32_t bd_still_length(void);
int32_t bd_still_byte(int32_t index);
// Borrow a caller-owned buffer for this call only, exactly the current
// base64 byte count (1..6291456). Return that count or fail negative.
// Discard and clear the buffer on any mismatch or cancellation.
int32_t bd_still_copy(uint8_t *data, uint64_t n);
void bd_still_cancel(void);
int32_t bd_http_start(const uint8_t *body, uint64_t n);
int32_t bd_http_state(void);
int32_t bd_http_length(void);
int32_t bd_http_byte(int32_t index);
void bd_http_cancel(void);
// Layout flags: 1 visible, 2 typing, 4 note X, 8 status, 16 focus field once,
// 32 light caption preference, 64 reduced motion preference, 128 aiming
// at the user's pointer during a timed placement across displays,
// 4096 read answers aloud.
// 512 the global shortcut stops an active task.
// 8192 microphone armed, 16384 microphone has received a level sample,
// 32768 compact Thinking spinner (the accessible name stays textual).
NSString *bd_bar_feedback(int32_t flags);
// 256 only the bar and status interiors have changed since the last frame.
void bd_layout(double cx, double top, double width, double status_width, double close_x, double close_y, int32_t flags);
void bd_present(void);
void bd_shutdown(void);
void bd_input_init(void);
NSMenu *bd_overlay_menu(bool dock);
int32_t bd_preference_flags(void);
void bd_input_preferences(int32_t flags);
void bd_input_update(NSPanel *panel, bool active, NSRect frame);
void bd_input_dispose(void);
int32_t bd_has_draft(void); // 0 empty, 1 fits compact editor, 2 needs wide editor
int32_t bd_input_length(void);
int32_t bd_input_byte(int32_t index);
void bd_paint_begin(void);
void bd_paint_end(void);
void bd_paint_replay(double backingScale);
void bd_box(double,double,double,double,double,uint64_t,uint64_t,double);
void bd_shadow(double,double,double,double,double,double,double,uint64_t);
void bd_oval(double,double,double,double,uint64_t,uint64_t,double);
void bd_line(double,double,double,double,double,uint64_t);
void bd_curve(double,double,double,double,double,double,double,double,double,uint64_t);
void bd_triangle(double,double,double,double,double,double,double,uint64_t,uint64_t,double);
void bd_label(const uint8_t *,uint64_t,double,double,double,int32_t,uint64_t);
double bd_measure(const uint8_t *,uint64_t,double,int32_t);

CGRect bd_paint_bounds(void);
void bd_input_focus(void);
void bd_input_accepted(void);
void bd_group_begin(double x,double y,double w,double h,double opacity);
void bd_group_end(void);
