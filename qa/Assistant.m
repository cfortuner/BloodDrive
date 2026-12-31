// A deterministic replacement for the Mac host in qa/assistant.sh only.
// Blood owns the actual command parser, request builder, event loop and overlay.
// The input image and the optional PNG backgrounds are generated in memory.
#import "Drive.h"

enum Scenario { OfflineAsk, OfflineSee, TextAsk, DenySee, AllowSee, StaleSee, StopAsk,
    StopSee, TextGuide, DenyAsk, Unauthorized, CaptureDeadline, CaptureLate,
    SuspendSee, SuspendAsk, Done };
enum { Width = 1024, Height = 640, Ticks = 125, Busy = 1, Ready = 2, DisplayChanged = -4 };
static const char *names[] = {
    "offline /ask", "offline /see", "text /ask", "denied /see",
    "approved /see", "display changed during capture", "Stop during HTTP",
    "Stop during capture", "text-only response attempted a visual guide",
    "denied /ask", "HTTP 401 explains how to recover",
    "Ready at 10,000 ms rejected", "Ready at 10,500 ms rejected",
    "suspend during capture", "suspend during HTTP"
};
static enum Scenario scenario;
static int tick = -1;
static double clockMs = 10000.0, captureStart;
static int still, http, stillDue, httpDue;
static bool disconnected;
static NSData *jpeg64, *reply;
static struct {
    bool input, consent, capture, imageRead, post, cancelled, stale;
    bool sample, control, guide, text, vision, provider, notice;
    bool suspended, hidden;
} seen;

static void check(bool ok, const char *reason) {
    if (ok) return;
    fprintf(stderr, "assistant [%s, tick %d]: %s\n",
        scenario < Done ? names[scenario] : "shutdown", tick, reason);
    exit(1);
}

static bool isText(void) {
    return scenario == TextAsk || scenario == StopAsk || scenario == TextGuide ||
        scenario == DenyAsk || scenario == Unauthorized || scenario == SuspendAsk;
}
static bool expired(void) { return scenario == CaptureDeadline || scenario == CaptureLate; }
static int32_t interruption(void) {
    if (scenario == StopAsk || scenario == StopSee) return BD_STOP;
    if (scenario == SuspendAsk || scenario == SuspendSee) return BD_SUSPEND;
    return BD_TICK;
}
static bool shouldCapture(void) {
    return scenario == AllowSee || scenario == StaleSee || scenario == StopSee ||
        scenario == SuspendSee || expired();
}
static bool shouldPost(void) { return (isText() && scenario != DenyAsk) || scenario == AllowSee; }
static const char *command(void) {
    if (scenario == OfflineAsk) return "/ask Where is Export?";
    return isText() ? "/ask Hello" : "/see Where?";
}

static int32_t byteAt(const void *bytes, size_t n, int32_t i) {
    check(i >= 0 && (size_t)i < n, "invalid byte offset");
    return ((const uint8_t *)bytes)[i];
}

static void fixture(void) {
    // The simulated Export button is centered at (.75, .375) of this display.
    [NSColor.whiteColor setFill];
    [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(190,198,644,232)
        xRadius:14 yRadius:14] fill];
    [@"Quarterly report" drawAtPoint:NSMakePoint(214,228) withAttributes:@{
        NSForegroundColorAttributeName:NSColor.blackColor,
        NSFontAttributeName:[NSFont systemFontOfSize:18 weight:NSFontWeightSemibold]}];
    [[NSColor colorWithWhite:0.14 alpha:1] setFill];
    [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(726,224,84,32)
        xRadius:9 yRadius:9] fill];
    [@"Export" drawAtPoint:NSMakePoint(747,231) withAttributes:@{
        NSForegroundColorAttributeName:NSColor.whiteColor,
        NSFontAttributeName:[NSFont systemFontOfSize:14 weight:NSFontWeightMedium]}];
    [[NSColor colorWithWhite:0.92 alpha:1] setFill];
    for (int i = 0; i < 4; ++i)
        NSRectFill(NSMakeRect(214,285+i*32, i == 3 ? 344 : 596, 13));
}

static NSData *render(bool image, bool overlay) {
    CGColorSpaceRef rgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef ctx = CGBitmapContextCreate(NULL, Width, Height, 8, Width*4, rgb,
        kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
    CGColorSpaceRelease(rgb);
    check(ctx != NULL, "bitmap allocation failed");
    [NSGraphicsContext saveGraphicsState];
    [NSGraphicsContext setCurrentContext:[NSGraphicsContext graphicsContextWithCGContext:ctx flipped:YES]];
    CGContextTranslateCTM(ctx,0,Height);
    CGContextScaleCTM(ctx,1,-1);
    CGContextSetRGBFillColor(ctx,0.12,0.13,0.15,1);
    CGContextFillRect(ctx,CGRectMake(0,0,Width,Height));
    if (image) fixture();
    if (overlay) bd_paint_replay(1);
    [NSGraphicsContext restoreGraphicsState];
    if (image && overlay) {
        // Catch swapped axes, a bottom-left origin, or a plain caption instead of a mark.
        const uint8_t *bgra = CGBitmapContextGetData(ctx);
        int red = 0;
        for (int y = 232; y <= 248; ++y) {
            for (int x = 760; x <= 776; ++x) {
                const uint8_t *p = bgra + 4*(y*Width+x);
                if (p[2] > 170 && p[1] < 90 && p[0] < 125) ++red;
            }
        }
        check(red > 4, "missing guide tip at the mock Export button");
    }
    CGImageRef frame = CGBitmapContextCreateImage(ctx);
    NSBitmapImageRep *bitmap = [[NSBitmapImageRep alloc] initWithCGImage:frame];
    CGImageRelease(frame);
    CGContextRelease(ctx);
    NSData *bytes = [bitmap representationUsingType:overlay ? NSBitmapImageFileTypePNG : NSBitmapImageFileTypeJPEG
        properties:overlay ? @{} : @{NSImageCompressionFactor:@0.8}];
    check(bytes.length > 0, "could not encode bitmap");
    return bytes;
}

void paint_label(const uint8_t *,uint64_t,double,double,double,int32_t,uint64_t);
void bd_label(const uint8_t *p, uint64_t n, double x, double y, double size, int32_t weight, uint64_t color) {
    if (tick == Ticks-1 && n > 1 && getenv("TRACE_LABELS"))
        fprintf(stderr,"[%s] %.*s (%llx)\n",names[scenario],(int)n,p,color);
    if (seen.input && tick >= Ticks/2 && (color & 255) > 128) {
        @autoreleasepool {
            NSString *s = [[NSString alloc] initWithBytes:p length:n encoding:NSUTF8StringEncoding];
            if ([s isEqual:@"Offline sample"]) seen.sample = true;
            if ([s isEqual:@"Export"]) seen.control = true;
            if ([s isEqual:@"Export the report here."]) seen.guide = true;
            if ([s isEqual:@"Hello from mock"]) seen.text = true;
            if ([s isEqual:@"Export as PDF"]) seen.vision = true;
            if ([s isEqual:@"OpenAI"]) seen.provider = true;
            if (scenario == OfflineSee && [s hasPrefix:@"Choose Connections"]) seen.notice = true;
            if ((scenario == DenySee || scenario == DenyAsk) && [s hasPrefix:@"Cancelled."]) seen.notice = true;
            if (scenario == StaleSee && [s hasPrefix:@"The display changed."]) seen.notice = true;
            if (scenario == TextGuide && [s hasPrefix:@"The reply wasn’t"]) seen.notice = true;
            if (scenario == Unauthorized && [s hasPrefix:@"Access denied. Check"]) seen.notice = true;
        }
    }
    paint_label(p,n,x,y,size,weight,color);
}

static void verify(void) {
    check(seen.input, "command was not consumed");
    check(seen.consent == (scenario >= TextAsk), "missing or unexpected confirmation");
    check(seen.capture == shouldCapture(), "unexpected capture count");
    check(seen.post == shouldPost(), "unexpected HTTP count");
    check(seen.text == (scenario == TextAsk), "wrong or missing answer to /ask");
    check(seen.vision == (scenario == AllowSee), "wrong or missing guide from /see");
    check(seen.provider == (scenario == TextAsk || scenario == AllowSee), "unexpected provider badge");
    if (scenario == OfflineSee || scenario == DenySee || scenario == StaleSee ||
        scenario == TextGuide || scenario == DenyAsk || scenario == Unauthorized)
        check(seen.notice, "missing explanation on screen");
    if (scenario == OfflineAsk) {
        check(seen.sample, "missing offline status");
        check(seen.control, "missing sample Export button");
        check(seen.guide, "missing sample guide text");
        check([render(false,true) writeToFile:@"offline.png" atomically:YES], "writing offline preview");
    } else if (scenario == TextAsk) {
        check([render(false,true) writeToFile:@"text.png" atomically:YES], "writing text preview");
    } else if (scenario == AllowSee) {
        check([render(true,true) writeToFile:@"vision.png" atomically:YES], "writing vision preview");
    } else if (scenario == StaleSee) {
        check(seen.stale && !seen.imageRead, "stale capture was not rejected");
    } else if (expired()) {
        check(seen.cancelled && !seen.imageRead && !still, "late Ready image was not discarded");
    } else if (interruption()) {
        check(seen.cancelled && !http && !still, "interruption did not cancel the active operation");
        check(!seen.imageRead, "cancelled operation read an image");
        if (interruption() == BD_SUSPEND) {
            check(seen.suspended, "suspend retained the provider");
            check(seen.hidden && CGRectIsEmpty(bd_paint_bounds()), "suspend retained the overlay");
        }
    }
    printf("PASS  %s\n", names[scenario]);
}

int32_t bd_open(void) { return 1; }
int32_t bd_poll(int32_t delay_ms) {
    (void)delay_ms;
    if (++tick == Ticks) {
        @autoreleasepool { verify(); }
        memset(&seen,0,sizeof seen);
        if (++scenario == Done) return BD_QUIT;
        tick = 0;
    }
    clockMs += 20.0;
    if (still == Busy && tick == stillDue) {
        // Simulate a delayed event loop. The first poll after the pause sees
        // a valid JPEG already marked Ready, never Busy at the time limit.
        if (expired()) clockMs = captureStart + (scenario == CaptureDeadline ? 10000.0 : 10500.0);
        still = scenario == StaleSee ? DisplayChanged : Ready;
    }
    if (http == Busy && tick == httpDue) http = scenario == Unauthorized ? -401 : Ready;
    if (tick == 0) return BD_FOCUS;
    if (tick == 1) return BD_RETURN;
    if (interruption() && tick == 12) {
        check((isText() ? http : still) == Busy, "request not running when interrupted");
        return interruption();
    }
    return BD_TICK;
}

double bd_now(void) { return clockMs; }
double bd_width(void) { return Width; }
double bd_height(void) { return Height; }
double bd_safe_top(void) { return 32; }
double bd_safe_bottom(void) { return 620; }
double bd_x(void) { return 95; }
double bd_y(void) { return 145; }
int32_t bd_reduce(void) { return 0; }
uint32_t bd_display_id(void) { return 123; }
void bd_layout(double cx, double top, double w, double status, double x, double y, int32_t flags) {
    (void)cx; (void)top; (void)w; (void)status; (void)x; (void)y;
    if (interruption() == BD_SUSPEND && tick >= 12) {
        check(!(flags & (1|2|4|8|16|128)), "overlay visible or interactive after suspend");
        seen.hidden = true;
    }
}
void bd_present(void) {}
void bd_shutdown(void) { check(scenario == Done && disconnected, "event loop exited early or without disconnect"); }
int32_t bd_input_length(void) { return (int32_t)strlen(command()); }
int32_t bd_input_byte(int32_t i) { return byteAt(command(),bd_input_length(),i); }
void bd_input_accepted(void) {
    check(tick == 1 && !seen.input, "unexpected command acknowledgement");
    seen.input = true;
}
int32_t bd_path_length(void) { return 0; }
int32_t bd_path_byte(int32_t i) { (void)i; return -1; }
void bd_snippet(int32_t choice, const uint8_t *text, uint64_t n) {
    (void)choice; (void)text; (void)n; abort();
}
void bd_connections_show(void) { check(false, "unexpected settings request"); }
void bd_disconnect(void) {
    if (interruption() == BD_SUSPEND && tick == 12 && !seen.suspended) {
        seen.suspended = true;
        return;
    }
    check(scenario == Done && !disconnected, "unexpected disconnect");
    disconnected = true;
}
// Each subsequent connected scenario starts with a fresh mock connection.
int32_t bd_provider(void) { return scenario < TextAsk || seen.suspended || disconnected ? 0 : 1; }
static const char model[] = "mock-vision";
int32_t bd_model_length(void) { return bd_provider() ? sizeof model - 1 : 0; }
int32_t bd_model_byte(int32_t i) { return byteAt(model,bd_model_length(),i); }

int32_t bd_confirm(int32_t use, const uint8_t *prompt, uint64_t n) {
    check(bd_provider() && !seen.consent, "offline or duplicate consent request");
    check(use == (isText() ? 1 : 2), "wrong consent scope");
    const char *expected = command() + 5;
    check(n == strlen(expected) && !memcmp(prompt,expected,n), "confirmation prompt mismatch");
    seen.consent = true;
    return scenario != DenySee && scenario != DenyAsk;
}

int32_t bd_still_start(void) {
    check(seen.consent && !seen.capture && shouldCapture(), "unexpected or unapproved capture");
    seen.capture = true;
    captureStart = bd_now();
    if (scenario == AllowSee || expired()) {
        @autoreleasepool { jpeg64 = [render(true,false) base64EncodedDataWithOptions:0]; }
    }
    stillDue = tick + (interruption() ? 30 : 3);
    return still = Busy;
}
int32_t bd_still_state(void) {
    if (still == DisplayChanged) seen.stale = true;
    return still;
}
int32_t bd_still_length(void) { return still == Ready ? (int32_t)jpeg64.length : 0; }
int32_t bd_still_byte(int32_t i) {
    check(still == Ready && scenario == AllowSee, "unexpected image read");
    seen.imageRead = true;
    return byteAt(jpeg64.bytes,jpeg64.length,i);
}
void bd_still_cancel(void) {
    if (still == Busy && interruption() && !isText() && tick == 12) seen.cancelled = true;
    if (still == Ready && expired() && tick == stillDue) seen.cancelled = true;
    still = 0;
}

int32_t bd_http_start(const uint8_t *body, uint64_t n) {
    check(seen.consent && !seen.post && shouldPost(), "unexpected or unapproved HTTP");
    seen.post = true;
    @autoreleasepool {
        NSData *bytes = [NSData dataWithBytes:body length:n];
        NSDictionary *request = [NSJSONSerialization JSONObjectWithData:bytes options:0 error:nil];
        check([request[@"model"] isEqual:@(model)] && [request[@"store"] isEqual:@NO], "model or store mismatch");
        NSArray *input = request[@"input"];
        check(input.count == 1 && [input[0][@"role"] isEqual:@"user"], "unexpected message history");
        NSArray *parts = input[0][@"content"];
        check(parts.count == (isText() ? 1 : 2), "unexpected content count");
        check([parts[0] isEqual:@{@"type":@"input_text", @"text":@(command()+5)}], "wrong text content");
        NSString *answer = @"Hello from mock";
        if (scenario == AllowSee) {
            NSString *image = [[NSString alloc] initWithData:jpeg64 encoding:NSASCIIStringEncoding];
            NSString *url = [@"data:image/jpeg;base64," stringByAppendingString:image];
            check(seen.imageRead && [parts[1][@"type"] isEqual:@"input_image"] &&
                [parts[1][@"image_url"] isEqual:url], "image missing, altered or stale");
        }
        if (scenario == AllowSee || scenario == TextGuide) {
            answer = @"{\"name\":\"draw_label\",\"arguments\":{\"x\":0.75,\"y\":0.375,\"text\":\"Export as PDF\"}}";
        }
        NSDictionary *part = @{@"type":@"output_text", @"text":answer};
        NSDictionary *message = @{@"type":@"message", @"content":@[part]};
        reply = [NSJSONSerialization dataWithJSONObject:@{@"output":@[message]} options:0 error:nil];
    }
    httpDue = tick + (interruption() ? 30 : 3);
    return http = Busy;
}
int32_t bd_http_state(void) { return http; }
int32_t bd_http_length(void) { return http == Ready ? (int32_t)reply.length : 0; }
int32_t bd_http_byte(int32_t i) { return byteAt(reply.bytes,bd_http_length(),i); }
void bd_http_cancel(void) {
    if (http == Busy && interruption() && isText() && tick == 12) seen.cancelled = true;
    http = 0;
    reply = nil;
}
