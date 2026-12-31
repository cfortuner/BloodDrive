// Test port for qa/agent.sh. The Blood --mcp event loop runs as written.
// This host never opens a window or accesses a screen, keychain, or network.
#import "Drive.h"
#include <poll.h>
#include <unistd.h>

enum { Width = 1024, Height = 640, Busy = 1, Ready = 2 };
enum { Success = 1, ClientCancel, DisplayChange, EndOfFile };
static int tick, prompts, captures, state, started, cancelled;
static bool granted, disconnected;
static bool stopOutput, active, stopped;
static int blocked;
static NSUInteger bytesRead;
static NSData *jpeg, *jpeg64;

static void check(bool ok, const char *reason) {
    if (ok) return;
    fprintf(stderr, "agent [prompt %d, capture %d]: %s\n", prompts, captures, reason);
    exit(1);
}

int32_t bd_open(void) {
    @autoreleasepool {
        stopOutput = getenv("BD_QA_STOP_OUTPUT") != NULL;
        NSBitmapImageRep *bitmap = [[NSBitmapImageRep alloc]
            initWithBitmapDataPlanes:NULL pixelsWide:Width pixelsHigh:Height
            bitsPerSample:8 samplesPerPixel:3 hasAlpha:NO isPlanar:NO
            colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:Width*3 bitsPerPixel:24];
        check(bitmap.bitmapData != NULL, "bitmap allocation");
        // Fine synthetic stripes keep the JPEG larger than the stdout pipe.
        uint8_t *rgb = bitmap.bitmapData;
        for (int i = 0; i < Width * Height * 3; ++i)
            rgb[i] = (uint8_t)(i * 71 + (i / 41) * 17);
        jpeg = [bitmap representationUsingType:NSBitmapImageFileTypeJPEG
            properties:@{ NSImageCompressionFactor:@0.85 }];
        jpeg64 = [jpeg base64EncodedDataWithOptions:0];
        check(jpeg64.length > 262144, "missing or undersized JPEG fixture");
    }
    return 1;
}

int32_t bd_confirm(int32_t use, const uint8_t *prompt, uint64_t n) {
    (void)prompt;
    check(use == 3 && !n && !state && !granted, "wrong scope or concurrent prompt");
    check(++prompts <= 6, "unexpected prompt");
    // Refuse the first request and the request immediately after a success.
    granted = stopOutput || (prompts != 1 && prompts != 3);
    return granted;
}

int32_t bd_still_start(void) {
    check(granted && !state, "capture without fresh approval");
    granted = false;
    ++captures;
    started = tick;
    return state = Busy;
}
int32_t bd_still_state(void) {
    if (captures == Success && state == Busy && tick - started >= 3) state = Ready;
    return state;
}
int32_t bd_still_length(void) {
    check(state == Ready && captures == Success, "premature image access");
    return (int32_t)jpeg64.length;
}
int32_t bd_still_byte(int32_t i) {
    check(state == Ready && captures == Success && (NSUInteger)i == bytesRead &&
        bytesRead < jpeg64.length, "unexpected, duplicate or out-of-range read");
    return ((const uint8_t *)jpeg64.bytes)[bytesRead++];
}
void bd_still_cancel(void) {
    if (state == Busy) {
        check(captures >= ClientCancel && captures <= EndOfFile, "unexpected cancellation");
        ++cancelled;
    }
    state = 0;
}

int32_t bd_poll(int32_t delay) {
    (void)delay;
    check(!stopped, "continued polling after Stop during output");
    usleep(1000);
    ++tick;
    if (stopOutput && bytesRead == jpeg64.length) {
        // Wait for real backpressure and a blocked retry. The client keeps
        // stdin open and does not read stdout until this process exits.
        struct pollfd out = { .fd = STDOUT_FILENO, .events = POLLOUT };
        int ready = poll(&out, 1, 0);
        check(ready >= 0 && !(out.revents & (POLLERR | POLLHUP | POLLNVAL)), "lost stdout pipe");
        check(active, "Stop unavailable while the screenshot is queued");
        if (!ready && ++blocked == 2) {
            stopped = true;
            return BD_STOP;
        }
    }
    if (state == Busy && captures == DisplayChange && tick - started == 2) return BD_SCREEN;
    return BD_TICK;
}
double bd_now(void) { return 10000.0 + tick; }
double bd_width(void) { return Width; }
double bd_height(void) { return Height; }
double bd_safe_top(void) { return 32; }
double bd_safe_bottom(void) { return 620; }
double bd_x(void) { return 96; }
double bd_y(void) { return 120; }
int32_t bd_reduce(void) { return 1; }
uint32_t bd_display_id(void) { return 123; }
void bd_layout(double cx, double top, double w, double status, double x, double y, int32_t flags) {
    (void)cx; (void)top; (void)w; (void)status; (void)x; (void)y;
    active = (flags & 1) && (flags & 512);
}
void bd_present(void) {}
void bd_disconnect(void) { disconnected = true; }
void bd_shutdown(void) {
    check(disconnected && !state && !granted, "job still active at shutdown");
    if (stopOutput)
        check(stopped && prompts == 1 && captures == 1 && !cancelled, "expected one interrupted send");
    else
        check(prompts == 6 && captures == EndOfFile && cancelled == 3, "wrong approval/cancel counts");
    check(bytesRead == jpeg64.length, "expected exactly one image read");
    // The client checks the exact image bytes and that shutdown reached here.
    check([jpeg writeToFile:stopOutput ? @"stopped.jpg" : @"fixture.jpg" atomically:YES], "fixture write");
}

int32_t bd_has_draft(void) { return 0; }
int32_t bd_input_length(void) { return 0; }
int32_t bd_input_byte(int32_t i) { (void)i; abort(); }
void bd_input_accepted(void) { abort(); }
void bd_set_draft(const uint8_t *p, uint64_t n) { (void)p; (void)n; }
void bd_connections_show(void) { abort(); }
int32_t bd_path_length(void) { return 0; }
int32_t bd_path_byte(int32_t i) { (void)i; abort(); }
void bd_snippet(int32_t choice, const uint8_t *p, uint64_t n) {
    (void)choice; (void)p; (void)n; abort();
}
int32_t bd_provider(void) { return 0; }
int32_t bd_model_length(void) { return 0; }
int32_t bd_model_byte(int32_t i) { (void)i; abort(); }
int32_t bd_http_start(const uint8_t *body, uint64_t n) { (void)body; (void)n; abort(); }
int32_t bd_http_state(void) { abort(); }
int32_t bd_http_length(void) { abort(); }
int32_t bd_http_byte(int32_t i) { (void)i; abort(); }
void bd_http_cancel(void) {}
