// Host for qa/clients.sh. The real Blood loop and painter run with a fake
// display, scripted approvals and two private client executables.
#import "Drive.h"
#include <errno.h>
#include <sys/wait.h>
#include <unistd.h>

static int tick, client, capture, settle, accepted;
static int watches;
static int32_t watched;
static bool plain, asked, image, deny, retry, wrong, stopping, stopped, finished;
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

int32_t bd_open(void) {
    @autoreleasepool {
        alarm(12);
        work = NSFileManager.defaultManager.currentDirectoryPath;
        check([work isEqual:@(getenv("HOME"))], "expected disposable HOME");
        NSString *mode = @(getenv("CASE"));
        client = [mode hasPrefix:@"codex-"] ? 4 : 5;
        plain = [mode hasSuffix:@"-default"];
        image = [mode hasSuffix:@"-image"];
        wrong = [mode hasSuffix:@"-wrong"];
        stopping = [mode hasSuffix:@"-stop"];
        deny = [mode hasSuffix:@"-deny"];
        retry = [mode hasSuffix:@"-retry"];
    }
    return 1;
}

int32_t bd_poll(int32_t delay) {
    (void)delay;
    usleep(1500); // allow the real child to read, write and exit
    check(++tick < 3500, "response or cancellation timed out");
    if (tick == 1) return image || deny || retry ? BD_SEE : plain ? BD_FOCUS : BD_ASK;
    if (tick == 2) return BD_RETURN;
    if (tick == 3 && retry) {
        check(asked && !capture && !jpeg && !watches, "declined screen request touched the client or screen");
        return BD_FOCUS;
    }
    if (tick == 4 && retry) return BD_RETURN;
    if (stopping && !stopped && !access("waiting",F_OK)) {
        check(watched > 1 && getpgid(watched) == watched, "active client group missing at Stop");
        stopped = true;
        return BD_STOP;
    }
    if (capture == 1) capture = 2;
    if ((finished || stopped || deny) && ++settle > 40) return BD_QUIT;
    return BD_TICK;
}

void bd_shutdown(void) {
    check(accepted == (retry ? 2 : 1) && asked == (image || deny || retry) && !capture, "wrong confirmation or submission count");
    check((jpeg != nil) == image, "unexpected capture count");
    check(finished == (!stopping && !deny) && stopped == stopping, "unexpected final answer");
    check((access("started",F_OK) == 0) == !deny, "unexpected client launch");
    check((access("received",F_OK) == 0) == (!deny && !wrong), "unexpected prompt delivery");
    check(access("failed",F_OK) != 0, "child request validation failed");
    check(!watched && watches == (deny ? 0 : (client == 5 && !wrong ? 2 : 1)),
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
        if ([s isEqual:@"Winter is here."] || [s isEqual:@"Select Export"]) {
            check(!deny && !stopping && !wrong && image == [s isEqual:@"Select Export"], "unexpected overlay answer");
            finished = true;
        }
        if (wrong && [s hasPrefix:@"Sign in"]) finished = true;
        check(![s containsString:@"fixture-secret"], "private status field shown on screen");
    }
    paint_label(p,n,x,y,size,weight,color);
}

static const char *question(void) {
    return image || deny || (retry && tick <= 2) ? "Where is Export?" : "What season is it?";
}
int32_t bd_has_draft(void) { return 1; }
int32_t bd_input_length(void) { return (int32_t)strlen(question()); }
int32_t bd_input_byte(int32_t i) { return byteAt(question(),bd_input_length(),i); }
void bd_input_accepted(void) { ++accepted; }
int32_t bd_provider(void) { return client; }
int32_t bd_confirm(int32_t use, const uint8_t *p, uint64_t n) {
    const char *expected = question();
    check(accepted == 1 && !asked && (image || deny || retry) && use == 2, "unexpected picker or approval scope");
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

int32_t bd_still_start(void) {
    check(asked && image && !jpeg && !deny, "unapproved or duplicate capture");
    @autoreleasepool {
        // A synthetic JPEG larger than a typical pipe buffer exercises split writes.
        NSBitmapImageRep *bitmap = [[NSBitmapImageRep alloc]
            initWithBitmapDataPlanes:NULL pixelsWide:512 pixelsHigh:320
            bitsPerSample:8 samplesPerPixel:3 hasAlpha:NO isPlanar:NO
            colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:1536 bitsPerPixel:24];
        for (NSUInteger i = 0; i < 512*320*3; ++i)
            bitmap.bitmapData[i] = (uint8_t)((i * 71 + (i / 41) * 17) % 256);
        NSData *data = [bitmap representationUsingType:NSBitmapImageFileTypeJPEG
            properties:@{NSImageCompressionFactor:@0.82}];
        jpeg = [data base64EncodedDataWithOptions:0];
        check(jpeg.length > 65536 && [jpeg writeToFile:@"expected" atomically:YES], "synthetic JPEG fixture");
    }
    return capture = 1;
}
int32_t bd_still_state(void) { return capture; }
int32_t bd_still_length(void) { check(capture == 2,"image not ready"); return (int32_t)jpeg.length; }
int32_t bd_still_byte(int32_t i) { return byteAt(jpeg.bytes,bd_still_length(),i); }
void bd_still_cancel(void) { capture = 0; }
void bd_still_accept(void) {}
int32_t bd_still_delta(void) { return 1000; }
void bd_still_forget(void) {}
void bd_still_preview(void) { abort(); }

double bd_now(void) { return 10000.0 + tick * 16.0; }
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
void bd_set_draft(const uint8_t *p,uint64_t n) { (void)p; (void)n; abort(); }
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
