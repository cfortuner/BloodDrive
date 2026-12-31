// Host for qa/clients.sh. The real Blood loop and painter run with a fake
// display, scripted approvals and two private client executables.
#import "Drive.h"
#define BD_CLIENTS_MOCK
#define BD_QA_FRAME
#define BD_QA_CLICK
#include "NewPorts.h"
#include <errno.h>
#include <sys/wait.h>
#include <unistd.h>

static int tick, client, capture, settle, accepted;
static int watches;
static int32_t watched;
static bool asked, image, deny, retry, wrong, stopping, stopped, finished;
static bool authStop, preSend, authorized, switching, switched, steering, focused, revised;
static bool control, bound, applied, expire, elapsed;
static bool partial, drift, duplicate;
static bool retrying;
static int reviewedAt, frames;
static double acquiredAt;
static NSData *info, *jpeg;
static NSString *work;

static void check(bool ok, const char *reason) {
    if (ok) return;
    fprintf(stderr, "clients (%s, tick %d): %s\n", getenv("CASE"), tick, reason);
    exit(1);
}

static int32_t byteAt(const void *p, NSUInteger n, int32_t i) {
    check(i >= 0 && (NSUInteger)i < n, "invalid byte index");
    return ((const uint8_t *)p)[i];
}

static void mark(const char *name) {
    FILE *fp = fopen(name, "w");
    check(fp && !fclose(fp), "fixture marker");
}

// Wait only in the fixture. This puts a late completion in the old client's
// real pipe just before the UI loop receives the replacement Return.
static void awaitMarker(const char *name) {
    for (int i = 0; i < 1500; i++) {
        if (!access(name,F_OK)) return;
        usleep(1000);
    }
    check(false, "old client did not queue its response");
}

int32_t bd_open(void) {
    @autoreleasepool {
        alarm(12);
        work = NSFileManager.defaultManager.currentDirectoryPath;
        check([work isEqual:@(getenv("HOME"))], "expected disposable HOME");
        NSString *mode = @(getenv("CASE"));
        client = [mode hasPrefix:@"codex-"] ? 4 : 5;
        control = [mode hasPrefix:@"codex-warm"];
        switching = [mode hasSuffix:@"switch"];
        partial = [mode hasSuffix:@"-partial"];
        duplicate = [mode hasSuffix:@"-duplicate"];
        drift = [mode hasSuffix:@"warmdrift"];
        image = [mode hasSuffix:@"-image"] || switching || control || partial;
        wrong = [mode hasSuffix:@"wrong"] || [mode hasSuffix:@"warmswap"] || [mode hasSuffix:@"warmnotice"];
        authStop = [mode hasSuffix:@"-authstop"];
        preSend = [mode hasSuffix:@"presend"];
        expire = [mode hasSuffix:@"warmexpire"];
        steering = [mode hasSuffix:@"-steer"];
        stopping = authStop || preSend || partial || [mode hasSuffix:@"-stop"];
        deny = [mode hasSuffix:@"-deny"];
        retry = [mode hasSuffix:@"-retry"];
    }
    return 1;
}

int32_t bd_poll(int32_t delay) {
    (void)delay;
    usleep(1500); // allow the real child to read, write and exit
    check(++tick < 3500, "response or cancellation timed out");
    // Every case starts on the ordinary bar. The question determines whether
    // a screenshot may be offered, including after a denied request.
    if (tick == 1) return BD_FOCUS;
    if (tick == 2) return BD_RETURN;
    if (retry && !retrying && asked) {
        check(!capture && !jpeg && !watches, "declined screen request touched the client or screen");
        if (!focused) { focused = true; return BD_FOCUS; }
        retrying = true;
        return BD_RETURN;
    }
    if (steering && !revised && !access("waiting",F_OK)) {
        if (!focused) {
            focused = true;
            return BD_FOCUS;
        }
        check(watched > 1, "focusing the bar cancelled the current client");
        mark("finish-old");
        awaitMarker("queued");
        revised = true;
        return BD_RETURN;
    }
    if (switching && !switched && !access("waiting",F_OK)) {
        check(asked && jpeg && watched > 1, "expected a pending approved image before changing provider");
        switched = true;
        return BD_TICK;
    }
    if ((preSend || expire) && client == 4 && !authorized && !access("waiting",F_OK)) {
        // Let the real protocol parser authorize the turn. The parent must
        // return to this event queue before writing the question to stdin.
        mark("allow");
        awaitMarker("ready");
        authorized = true;
        return BD_TICK;
    }
    if (expire && authorized && !elapsed) {
        check(watched > 1 && bound && frames == 2, "missing pending second image at expiry");
        elapsed = true;
        return BD_TICK;
    }
    bool ready = preSend ? (client == 4 ? authorized : watches == 2) : !access("waiting",F_OK);
    if (stopping && !stopped && ready) {
        check(watched > 1 && getpgid(watched) == watched, "active client group missing at Stop");
        if (partial) check(asked && jpeg && !access("prefix",F_OK), "no partial image write before Stop");
        stopped = true;
        return BD_STOP;
    }
    if (stopped || switched || elapsed) check(!watched && !bound, "client survived the cancellation tick");
    if (capture == 1) capture = 2;
    if ((finished || stopped || (deny && asked) || elapsed || (switched && !watched)) && ++settle > 40) return BD_QUIT;
    return BD_TICK;
}

void bd_shutdown(void) {
    check(accepted == (retry || steering ? 2 : 1) && asked == (image || deny || retry) && !capture, "wrong confirmation or submission count");
    check((jpeg != nil) == image, "unexpected capture count");
    check(finished == (!stopping && !deny && !switching && !expire) && stopped == stopping &&
          switched == switching && elapsed == expire, "unexpected final answer");
    check((access("started",F_OK) == 0) == !deny, "unexpected client launch");
    check((access("received",F_OK) == 0) == (control || (!deny && !wrong && !authStop && !preSend && !partial && !switching)), "unexpected prompt delivery");
    if (control) {
        check(!bound && applied && frames == 2 && !access("rechecked",F_OK), "incomplete control run");
        check((access("second",F_OK) == 0) == (!wrong && !drift && !stopped && !switched && !elapsed), "unexpected second image delivery");
    }
    check(revised == steering && (!steering || !access("updated",F_OK)), "missing revised request");
    check(access("failed",F_OK) != 0, "child request validation failed");
    int launches = client == 5 && !wrong && !authStop && !switching ? 2 : 1;
    check(!watched && watches == (deny ? 0 : launches * (steering ? 2 : 1)),
          "wrong number of watched clients or stale watch");
    check(waitpid(-1,NULL,WNOHANG) < 0 && errno == ECHILD, "orphaned or unreaped child");
    alarm(0);
    printf("PASS  %s\n",getenv("CASE"));
}

void paint_label(const uint8_t *,uint64_t,double,double,double,int32_t,uint64_t);
void bd_label(const uint8_t *p, uint64_t n, double x, double y, double size, int32_t weight, uint64_t color) {
    @autoreleasepool {
        NSString *s = [[NSString alloc] initWithBytes:p length:n encoding:NSUTF8StringEncoding];
        if ([s isEqual:@"Winter"] && !access("stream",F_OK)) mark("painted");
        check(![s containsString:@"Obsolete"], "stale client result reached the overlay");
        if ([s isEqual:@"Ottawa."]) {
            check(revised, "revised answer before steering");
            finished = true;
        }
        if ([s isEqual:@"Winter is here."] || [s isEqual:@"Select Export"]) {
            check(!deny && !stopping && !wrong && !switching && !steering && !duplicate && image == [s isEqual:@"Select Export"], "unexpected overlay answer");
            finished = true;
        }
        if (wrong && [s hasPrefix:@"Sign in"]) finished = true;
        if (drift && [s hasPrefix:@"Codex changed models"]) finished = true;
        if (duplicate && [s hasPrefix:@"Unexpected Codex response"]) finished = true;
        check(![s isEqual:@"Menu is open."], "model claim presented as verified");
        if ([s hasPrefix:@"Check the result"]) {
            check(control && applied && !bound && !watched && !wrong && !drift, "premature control result");
            finished = true;
        }
        check(![s containsString:@"fixture-secret"], "private status field shown on screen");
    }
    paint_label(p,n,x,y,size,weight,color);
}

static const char *question(void) {
    if (control) return "Click the menu.";
    if (revised) return "What is the capital of Canada?";
    return image || deny || (retry && !retrying) ? "Where is Export?" : "What season is it?";
}
int32_t bd_has_draft(void) { return 1; }
int32_t bd_input_length(void) { return (int32_t)strlen(question()); }
int32_t bd_input_byte(int32_t i) { return byteAt(question(),bd_input_length(),i); }
void bd_input_accepted(void) { ++accepted; }
int32_t bd_provider(void) { return switched ? (client == 4 ? 5 : 4) : client; }
int32_t bd_confirm(int32_t use, const uint8_t *p, uint64_t n) {
    const char *expected = question();
    check(accepted == 1 && !asked && (image || deny || retry) && use == (control ? 7 : 2), "unexpected picker or approval scope");
    check(strlen(expected) == n && !memcmp(p,expected,n), "wrong approval text");
    asked = true;
    return image;
}

int32_t bd_client_info_length(int32_t which) {
    @autoreleasepool {
        check(!deny && (!retry || accepted == 2), "client access before text retry");
        check(which == 0 || which == 1 || which == client, "wrong client path");
        NSString *path = which == client ? [work stringByAppendingPathComponent:
            client == 4 ? @"codex" : @"claude"] : work;
        info = [path dataUsingEncoding:NSUTF8StringEncoding];
    }
    return (int32_t)info.length;
}
int32_t bd_client_info_byte(int32_t i) { return byteAt(info.bytes,info.length,i); }
void bd_client_watch(int32_t pid) {
    check(pid == 0 || (pid > 1 && !watched && getpgid(pid) == pid),
          "client watch must name a dedicated process group");
    if (pid) ++watches;
    watched = pid;
}
void bd_client_cleanup(void) { info = nil; watched = 0; }

// Synthetic target. Only a single explicitly reviewed test click can occur.
int32_t bd_control_bind(void) {
    check(control && !bound && !asked, "unexpected control binding");
    return bound = true;
}
int32_t bd_control_check(void) {
    check(bound && asked, "target check outside control");
    return 1;
}
void bd_control_clear(void) { bound = false; }
int32_t bd_control_enable_navigation(void) { return 0; }
int32_t bd_control_navigate(int32_t kind, double x, double y) {
    (void)kind; (void)x; (void)y; abort();
}
int32_t bd_review(int32_t kind, double x, double y, const uint8_t *p, uint64_t n,
                  const uint8_t *reason, uint64_t rn) {
    (void)kind; (void)x; (void)y; (void)p; (void)n; (void)reason; (void)rn; abort();
}
int32_t bd_click_review(int32_t kind, double x, double y) {
    if (!kind) return 0;
    check(bound && asked && watched > 1 && !reviewedAt && frames == 1, "missing client during review");
    check(kind == 1 && x == 0.5 && y == 0.5, "unexpected action");
    reviewedAt = tick;
    return 1;
}
int32_t bd_control_apply(int32_t kind, double x, double y, const uint8_t *p, uint64_t n, double expires) {
    (void)p;
    check(bound && !applied && reviewedAt && reviewedAt < tick && expires > bd_now(), "invalid test click");
    check(kind == 1 && x == 0.5 && y == 0.5 && !n, "changed action");
    applied = true;
    return 1;
}
int32_t bd_speak(const uint8_t *p, uint64_t n) { (void)p; (void)n; abort(); }
void bd_silence(void) {}

int32_t bd_still_start(void) {
    check(asked && image && !deny && frames == (int)applied, "unapproved or duplicate capture");
    ++frames;
    @autoreleasepool {
        // A synthetic JPEG larger than a typical pipe buffer exercises split writes.
        NSBitmapImageRep *bitmap = [[NSBitmapImageRep alloc]
            initWithBitmapDataPlanes:NULL pixelsWide:512 pixelsHigh:320
            bitsPerSample:8 samplesPerPixel:3 hasAlpha:NO isPlanar:NO
            colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:1536 bitsPerPixel:24];
        for (NSUInteger i = 0; i < 512*320*3; ++i)
            bitmap.bitmapData[i] = (uint8_t)((i * 71 + (i / 41) * 17 + frames * 32) % 256);
        NSData *data = [bitmap representationUsingType:NSBitmapImageFileTypeJPEG
            properties:@{NSImageCompressionFactor:partial ? @1.0 : @0.82}];
        jpeg = [data base64EncodedDataWithOptions:0];
        check(jpeg.length > 65536 && [jpeg writeToFile:@"expected" atomically:YES], "synthetic JPEG fixture");
    }
    return capture = 1;
}
int32_t bd_still_state(void) { return capture; }
int32_t bd_still_length(void) { check(capture == 2,"image not ready"); return (int32_t)jpeg.length; }
int32_t bd_still_byte(int32_t i) { return byteAt(jpeg.bytes,bd_still_length(),i); }
void bd_still_cancel(void) { capture = 0; }
int32_t bd_capture_window(double after, double expires) {
    check(bound && asked && after <= bd_now() && bd_now() < expires, "capture outside approval");
    return 1;
}
void bd_still_accept(void) {
    check(asked && capture == 2 && jpeg, "invalid synthetic frame");
    acquiredAt = bd_now();
}
double bd_frame(int32_t field) {
    const double metadata[] = {frames, acquiredAt, bd_display_id(), 512, 320, 0, 0, 512, 320,
                               0, 0, bd_width(), bd_height(), 2};
    check(bound && acquiredAt && field >= 0 && (size_t)field < sizeof metadata / sizeof *metadata,
          "invalid synthetic frame metadata");
    return metadata[field];
}
int32_t bd_still_delta(void) { return 1000; }
void bd_still_forget(void) {}
void bd_still_preview(void) { abort(); }

double bd_now(void) { return 10000.0 + tick * 16.0 + (elapsed ? 10000.0 : 0.0); }
double bd_width(void) { return 1024; }
double bd_height(void) { return 640; }
double bd_safe_top(void) { return 32; }
double bd_safe_bottom(void) { return 620; }
double bd_x(void) { return 95; }
double bd_y(void) { return 145; }
int32_t bd_reduce(void) { return 1; }
uint32_t bd_display_id(void) { return 123; }
void bd_layout(double a,double b,double c,double d,double e,double f,int32_t flags) {
    (void)a; (void)b; (void)c; (void)d; (void)e; (void)f; (void)flags;
}
void bd_present(void) {}
int32_t bd_path_length(void) { return 0; }
int32_t bd_path_byte(int32_t i) { (void)i; abort(); }
void bd_snippet(int32_t c,const uint8_t *p,uint64_t n) { (void)c; (void)p; (void)n; abort(); }
void bd_connections_show(void) { abort(); }
void bd_disconnect(void) {}
int32_t bd_model_length(void) { return 0; }
int32_t bd_model_byte(int32_t i) { (void)i; abort(); }
int32_t bd_http_start(const uint8_t *p,uint64_t n) { (void)p; (void)n; abort(); }
int32_t bd_http_state(void) { abort(); }
int32_t bd_http_length(void) { abort(); }
int32_t bd_http_byte(int32_t i) { (void)i; abort(); }
int32_t bd_stream_length(void) { abort(); }
int32_t bd_stream_byte(int32_t i) { (void)i; abort(); }
void bd_http_cancel(void) {}
int32_t bd_voice_start(void) { abort(); }
int32_t bd_voice_state(void) { return 0; }
int32_t bd_voice_length(void) { abort(); }
int32_t bd_voice_byte(int32_t i) { (void)i; abort(); }
void bd_voice_finish(void) { abort(); }
void bd_voice_cancel(void) {}
