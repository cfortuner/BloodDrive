// A deterministic replacement for the Mac host in qa/assistant.sh only.
// Blood owns the actual command parser, request builder, event loop and overlay.
// The input image and the optional PNG backgrounds are generated in memory.
#import "Drive.h"

enum Scenario { OfflineAsk, OfflineSee, TextAsk, DenySee, AllowSee, StaleSee, StopAsk,
    StopSee, TextGuide, DenyAsk, Unauthorized, CaptureDeadline, CaptureLate,
    SuspendSee, SuspendAsk, PlainAsk, Preview, DenyPreview, StreamAsk,
    DenyFollow, FollowStop, FollowDeadline, FollowComplete, FollowLimit, VoiceDraft, VoiceStop,
    VoiceUnsupported, MultiPlan, Done };
enum { Width = 1024, Height = 640, Ticks = 125, Busy = 1, Ready = 2, DisplayChanged = -4 };
static const char *names[] = {
    "offline /ask", "offline /see", "text /ask", "denied /see",
    "approved /see", "display changed during capture", "Stop during HTTP",
    "Stop during capture", "text-only response attempted a visual guide",
    "denied /ask", "HTTP 401 explains how to recover",
    "Ready at 10,000 ms rejected", "Ready at 10,500 ms rejected",
    "suspend during capture", "suspend during HTTP",
    "plain question with a connected provider", "offline /preview", "denied /preview",
    "streaming text", "denied /follow", "/follow changes and Stop",
    "/follow expires at 60 seconds", "/follow ends on Goal complete.", "/follow stops at five sends",
    "dictation produces a focused local draft", "Stop discards partial dictation",
    "on-device speech unavailable", "Next cycles a two-step guide locally"
};
_Static_assert(sizeof names / sizeof names[0] == Done, "Missing scenario name");
static enum Scenario scenario;
static int tick = -3;
static double clockMs = 10000.0, captureStart, approvedAt, postedAt;
static int still, http, stillDue, httpDue, selected, speech;
static bool disconnected;
static NSData *jpeg64, *lastPosted, *reply;
static size_t drained, snapshotStart;
static struct {
    int capture, post, accepted;
    bool input, consent, imageRead, cancelled, stale, preview;
    bool sample, control, guide, text, vision, provider, notice;
    bool suspended, hidden, partial, nextDelta, streamBusy, streamReady;
    bool stopped, jumped, forgot, deadline, active, watching, connectedHint;
    bool dictated, transcript, listening, finished, released, drafted, focused;
    bool stepLabel, stepIndex;
    int advanced;
    double completedAt;
} seen;

static void check(bool ok, const char *reason) {
    if (ok) return;
    fprintf(stderr, "assistant [%s, tick %d, samples %d, posts %d]: %s\n",
        scenario < Done ? names[scenario] : "shutdown", tick, seen.capture, seen.post, reason);
    exit(1);
}

static bool isText(void) {
    return scenario == TextAsk || scenario == StopAsk || scenario == TextGuide ||
        scenario == DenyAsk || scenario == Unauthorized || scenario == SuspendAsk ||
        scenario == PlainAsk || scenario == StreamAsk;
}
static bool preview(void) { return scenario == Preview || scenario == DenyPreview; }
static bool follow(void) { return scenario >= FollowStop && scenario <= FollowLimit; }
static bool voice(void) { return scenario >= VoiceDraft && scenario <= VoiceUnsupported; }
static bool visual(void) { return scenario == AllowSee || scenario == MultiPlan; }
static bool denied(void) {
    return scenario == DenyAsk || scenario == DenySee || scenario == DenyPreview || scenario == DenyFollow;
}
static bool expired(void) { return scenario == CaptureDeadline || scenario == CaptureLate; }
static int32_t interruption(void) {
    if (scenario == StopAsk || scenario == StopSee) return BD_STOP;
    if (scenario == SuspendAsk || scenario == SuspendSee) return BD_SUSPEND;
    return BD_TICK;
}
static int maxCaptures(void) {
    if (scenario == FollowStop) return 4;
    if (scenario == FollowDeadline) return 2;
    if (scenario == FollowComplete) return 1;
    if (scenario == FollowLimit) return 30; // 60 seconds at most, 2 seconds apart.
    return visual() || scenario == StaleSee || scenario == StopSee ||
        scenario == SuspendSee || scenario == Preview || expired();
}
static int posts(void) {
    if (scenario == FollowStop) return 2;
    if (scenario == FollowDeadline || scenario == FollowComplete) return 1;
    if (scenario == FollowLimit) return 5;
    return (isText() && !denied()) || visual();
}
static const char *command(void) {
    if (scenario == OfflineAsk) return "/ask Where is Export?";
    if (scenario == PlainAsk) return "What is 17 × 23?";
    if (scenario == MultiPlan) return "/see Check report and export";
    if (preview()) return "/preview";
    if (follow() || scenario == DenyFollow) return "/follow Find Export";
    return isText() ? "/ask Hello" : "/see Where?";
}
static const char *question(void) {
    if (scenario == PlainAsk) return command();
    if (preview()) return "";
    return command() + (follow() || scenario == DenyFollow ? 8 : 5);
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
    if (follow()) {
        // Distinguish later frames so replaying an old JPEG fails the request check.
        int progress = scenario == FollowStop && seen.capture == 2 ? 1 : seen.capture;
        [[NSColor colorWithWhite:0.48 alpha:1] setFill];
        NSRectFill(NSMakeRect(214,285,progress*18,13));
    }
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
        int target = scenario == MultiPlan && seen.advanced != 1 ? Width/4 : 3*Width/4;
        int red = 0;
        for (int y = 232; y <= 248; ++y) {
            for (int x = target-8; x <= target+8; ++x) {
                const uint8_t *p = bgra + 4*(y*Width+x);
                if (p[2] > 170 && p[1] < 90 && p[0] < 125) ++red;
            }
        }
        check(red > 4, "missing guide tip at mock target");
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
    if (scenario == StreamAsk && http == Busy && tick < 48 && n == 5 && !memcmp(p,"Hello",5))
        seen.partial = true;
    if (scenario == StreamAsk && http == Busy && tick >= 48 && n == 15 && !memcmp(p,"Hello from mock",15))
        seen.nextDelta = true;
    if (follow() && seen.input && n == strlen("Watching · Stop") && !memcmp(p,"Watching · Stop",n))
        seen.watching = true;
    if (scenario == FollowComplete && seen.post && !seen.completedAt &&
        n == strlen("Goal complete.") && !memcmp(p,"Goal complete.",n))
        seen.completedAt = bd_now();
    if ((voice() || scenario == MultiPlan) && tick >= 1 && (color & 255) > 128) {
        @autoreleasepool {
            NSString *s = [[NSString alloc] initWithBytes:p length:n encoding:NSUTF8StringEncoding];
            if (scenario == MultiPlan) {
                bool second = seen.advanced == 1;
                if ([s isEqual:second ? @"Choose Export" : @"Check report"]) seen.stepLabel = true;
                if ([s containsString:second ? @"2/2" : @"1/2"] && [s containsString:@"Next"])
                    seen.stepIndex = true;
            } else {
                if (speech == Busy && [s isEqual:@"Listening on device"]) seen.listening = true;
                if ([s isEqual:@"Where is"]) {
                    check(speech == Busy, "partial caption remained after recognition stopped");
                    seen.transcript = true;
                }
                if ([s hasPrefix:@"On-device speech"]) seen.notice = true;
            }
        }
    }
    if (seen.input && tick >= Ticks/2 && (color & 255) > 128) {
        @autoreleasepool {
            NSString *s = [[NSString alloc] initWithBytes:p length:n encoding:NSUTF8StringEncoding];
            if ([s isEqual:@"Offline sample"]) seen.sample = true;
            if ([s isEqual:@"Export"]) seen.control = true;
            if ([s isEqual:@"Export the report here."]) seen.guide = true;
            if ([s isEqual:@"Hello from mock"]) seen.text = true;
            if ([s isEqual:@"Export as PDF"]) seen.vision = true;
            if ([s isEqual:@"OpenAI"]) seen.provider = true;
            if ([s isEqual:@"Ask OpenAI"]) seen.connectedHint = true;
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
    check(seen.input == !voice(), "missing or unexpected command submission");
    check(seen.consent == (scenario >= TextAsk && !voice()), "missing or unexpected confirmation");
    check(scenario == FollowLimit ? seen.capture >= 5 : seen.capture == maxCaptures(), "wrong sample count");
    check(seen.post == posts(), "wrong HTTP count");
    bool text = scenario == TextAsk || scenario == PlainAsk || scenario == StreamAsk;
    check(seen.text == text, "wrong or missing text answer");
    check(seen.vision == (scenario == AllowSee), "wrong or missing guide from /see");
    if (!follow()) check(seen.provider == (text || scenario == AllowSee), "unexpected provider badge");
    if (text || visual()) check(seen.connectedHint, "missing connected command hint");
    if (scenario == OfflineSee || scenario == DenySee || scenario == StaleSee ||
        scenario == TextGuide || scenario == DenyAsk || scenario == Unauthorized)
        check(seen.notice, "missing explanation on screen");
    if (voice()) {
        check(seen.dictated && seen.released && !speech && !seen.active, "recognizer not released");
        if (scenario == VoiceUnsupported) check(seen.notice, "missing on-device recognition error");
        else check(seen.listening && seen.transcript, "missing listening status or partial caption");
        if (scenario == VoiceDraft) {
            check(seen.finished && seen.drafted && seen.focused, "dictation did not focus an editable draft");
        } else {
            check(!seen.finished && !seen.drafted, "failed or cancelled dictation created a draft");
        }
    } else if (scenario == MultiPlan) {
        check(seen.advanced == 2 && seen.stepLabel && seen.stepIndex, "guide failed to wrap to step one");
    } else if (scenario == OfflineAsk) {
        check(seen.sample, "missing offline status");
        check(seen.control, "missing sample Export button");
        check(seen.guide, "missing sample guide text");
        check([render(false,true) writeToFile:@"offline.png" atomically:YES], "writing offline preview");
    } else if (scenario == TextAsk) {
        check([render(false,true) writeToFile:@"text.png" atomically:YES], "writing text preview");
    } else if (scenario == AllowSee) {
        check([render(true,true) writeToFile:@"vision.png" atomically:YES], "writing vision preview");
    } else if (scenario == Preview) {
        check(seen.preview && !seen.imageRead && !still, "preview missing, retained or sent");
    } else if (scenario == StreamAsk) {
        check(seen.streamBusy && seen.streamReady, "stream did not drain incrementally through completion");
        check(seen.partial && seen.nextDelta, "both deltas must update the caption before HTTP completion");
    } else if (follow()) {
        check(seen.accepted == seen.post && !still && !http, "incorrect follow reference or pending request");
        check(seen.watching && !seen.active, "missing follow indicator or active flag retained");
        check(seen.forgot, "follow kept its reference image after ending");
        if (scenario == FollowStop) check(seen.stopped, "Stop was not exercised");
        if (scenario == FollowDeadline) check(seen.deadline, "deadline did not clear the pending sample");
        // Keep polling with maximum change for many sample periods after
        // the terminal caption. A second capture or POST fails immediately.
        if (scenario == FollowComplete)
            check(seen.completedAt && bd_now() - seen.completedAt >= 30000,
                "missing completion caption or insufficient observation after completion");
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
        jpeg64 = lastPosted = nil;
        if (++scenario == Done) return BD_QUIT;
        tick = -2;
    }
    clockMs += follow() ? 300.0 : scenario == MultiPlan ? 40.0 : 20.0;
    if (tick == -2) return selected == bd_provider() ? BD_TICK : BD_CONNECTIONS;
    if (tick == -1) return BD_NEW_CHAT; // no unrelated question history
    if (scenario == FollowDeadline && seen.post == 1 && !http && !still && !seen.jumped) {
        // One final sample starts just before expiry and arrives at 60 s.
        clockMs = approvedAt + 59700.0;
        seen.jumped = true;
    }
    if (still == Busy && tick == stillDue) {
        // Simulate a delayed event loop. The first poll after the pause sees
        // a valid JPEG already marked Ready, never Busy at the time limit.
        if (expired()) clockMs = captureStart + (scenario == CaptureDeadline ? 10000.0 : 10500.0);
        still = scenario == StaleSee ? DisplayChanged : Ready;
    }
    if (http == Busy && tick == httpDue) http = scenario == Unauthorized ? -401 : Ready;
    if (voice()) {
        if (tick == 1) return BD_DICTATE;
        if (tick == 35 && scenario != VoiceUnsupported) {
            check(speech == Busy && seen.active && seen.transcript && seen.listening,
                "partial transcript did not render while listening");
            if (scenario == VoiceStop) return BD_STOP;
            @autoreleasepool {
                check([render(false,true) writeToFile:@"dictation.png" atomically:YES], "writing speech preview");
            }
            return BD_DICTATE; // tap the wave again to finish
        }
        if (tick == 38 && seen.finished && speech == Busy) speech = Ready;
        return BD_TICK;
    }
    if (tick == 0) return BD_FOCUS;
    if (tick == 1) return BD_RETURN;
    if (scenario == MultiPlan && (tick == 45 || tick == 85)) {
        check(seen.stepLabel && seen.stepIndex, "active step is missing its label or Next status");
        @autoreleasepool {
            NSString *path = seen.advanced ? @"plan2.png" : @"plan1.png";
            check([render(true,true) writeToFile:path atomically:YES], "writing step preview");
        }
        ++seen.advanced;
        seen.stepLabel = seen.stepIndex = false;
        return BD_NEXT;
    }
    if (scenario == FollowStop && seen.post == 2 && !http && !seen.stopped) {
        seen.stopped = true;
        return BD_STOP;
    }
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
    seen.active = (flags & 512) != 0;
    if (seen.completedAt) check(!seen.active && seen.forgot, "follow remained active after completion");
    if (voice() && seen.drafted) {
        check((flags & 3) == 3 && !seen.active, "draft not visible and editable");
        if (flags & 16) seen.focused = true;
    }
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
    if (tick == -2 || tick == -1) return; // Clear drafts when changing provider or conversation.
    check(tick == 1 && !seen.input, "unexpected command acknowledgement");
    seen.input = true;
}
int32_t bd_path_length(void) { return 0; }
int32_t bd_path_byte(int32_t i) { (void)i; return -1; }
void bd_screen_draft(void) {}
void bd_set_draft(const uint8_t *p, uint64_t n) {
    static const char expected[] = "/ask Where is “Export”?";
    check(scenario == VoiceDraft && seen.finished && !seen.drafted, "unexpected editor draft");
    check(n == sizeof expected-1 && !memcmp(p,expected,n), "wrong or truncated dictation draft");
    seen.drafted = true;
}
int32_t bd_client_info_length(int32_t which) { (void)which; return 0; }
int32_t bd_client_info_byte(int32_t i) { (void)i; return -1; }
void bd_client_cleanup(void) {}
// A pending recognition starts empty. Finishing returns one last result
// asynchronously. These callbacks never open a microphone or speech service.
int32_t bd_voice_start(void) {
    check(voice() && tick == 1 && !seen.dictated, "unexpected recognition start");
    seen.dictated = true;
    return speech = scenario == VoiceUnsupported ? -4 : Busy;
}
int32_t bd_voice_state(void) { return speech; }
static const char *transcript(void) {
    if (speech == Ready) return "Where is “Export”?";
    return speech == Busy && tick >= 10 ? "Where is" : "";
}
int32_t bd_voice_length(void) { return (int32_t)strlen(transcript()); }
int32_t bd_voice_byte(int32_t i) { return byteAt(transcript(),bd_voice_length(),i); }
void bd_voice_finish(void) {
    check(scenario == VoiceDraft && tick == 35 && speech == Busy, "unexpected recognition finish");
    seen.finished = true;
}
void bd_voice_cancel(void) {
    if (speech) {
        if (scenario == VoiceStop) check(tick == 35, "Stop did not cancel immediately");
        if (scenario == VoiceDraft) check(speech == Ready, "cancelled before final transcript");
        seen.released = true;
    }
    speech = 0;
}
void bd_snippet(int32_t choice, const uint8_t *text, uint64_t n) {
    (void)choice; (void)text; (void)n; abort();
}
void bd_connections_show(void) {
    check(tick == -2 && selected != bd_provider(), "unexpected settings request");
    selected = bd_provider(); // exercise the real command hint update, without an AppKit window
}
void bd_disconnect(void) {
    selected = 0;
    if (interruption() == BD_SUSPEND && tick == 12 && !seen.suspended) {
        seen.suspended = true;
        return;
    }
    check(scenario == Done && !disconnected, "unexpected disconnect");
    disconnected = true;
}
// Each subsequent connected scenario starts with a fresh mock connection.
int32_t bd_provider(void) {
    return scenario < TextAsk || preview() || seen.suspended || disconnected ? 0 : 1;
}
static const char model[] = "mock-vision";
int32_t bd_model_length(void) { return bd_provider() ? sizeof model - 1 : 0; }
int32_t bd_model_byte(int32_t i) { return byteAt(model,bd_model_length(),i); }

int32_t bd_confirm(int32_t use, const uint8_t *prompt, uint64_t n) {
    check(!voice() && (bd_provider() || preview()) && !seen.consent, "unexpected consent request");
    int scope = preview() ? 5 : (follow() || scenario == DenyFollow) ? 4 : isText() ? 1 : 2;
    check(use == scope, "wrong consent scope");
    const char *expected = question();
    check(n == strlen(expected) && (!n || !memcmp(prompt,expected,n)), "confirmation prompt mismatch");
    seen.consent = true;
    approvedAt = bd_now();
    return !denied();
}

int32_t bd_still_start(void) {
    check(seen.consent && seen.capture < maxCaptures() && !still && !http, "unexpected or unapproved capture");
    if (follow()) {
        check(!seen.stopped && seen.post < 5 && bd_now() - approvedAt < 60000, "sampling after follow ended");
        if (!seen.capture) check(bd_now() - approvedAt <= 300, "follow did not sample immediately");
        else check(bd_now() - captureStart >= 2000, "sampling faster than every two seconds");
    }
    ++seen.capture;
    seen.imageRead = false;
    captureStart = bd_now();
    if (visual() || expired() || preview() || follow()) {
        @autoreleasepool { jpeg64 = [render(true,false) base64EncodedDataWithOptions:0]; }
    }
    stillDue = tick + (interruption() ? 30 : follow() ? 1 : 3);
    return still = Busy;
}
int32_t bd_still_state(void) {
    if (still == DisplayChanged) seen.stale = true;
    return still;
}
int32_t bd_still_length(void) { return still == Ready ? (int32_t)jpeg64.length : 0; }
int32_t bd_still_delta(void) {
    check(still == Ready && follow(), "unexpected thumbnail comparison");
    check(!seen.accepted || !seen.forgot, "reference discarded before comparison");
    // The second sample is unchanged, the third below threshold, the fourth exactly at it.
    static const int delta[] = { 0,1000,0,4,5 };
    return scenario == FollowStop ? delta[seen.capture] : 1000;
}
static bool shareable(void) {
    if (visual()) return true;
    if (!follow() || seen.stopped || bd_now() - approvedAt >= 60000) return false;
    if (seen.post && bd_now() - postedAt < 4000) return false;
    return scenario != FollowStop || seen.capture == 1 || seen.capture == 4;
}
void bd_still_accept(void) {
    check(follow() && still == Ready && shareable(), "accepted an ineligible follow sample");
    ++seen.accepted;
    seen.forgot = false;
}
void bd_still_forget(void) { seen.forgot = true; }
void bd_still_preview(void) {
    check(scenario == Preview && !seen.preview && still == Ready && jpeg64.length, "invalid local preview");
    seen.preview = true;
}
int32_t bd_still_byte(int32_t i) {
    check(still == Ready && shareable(), "unexpected image read");
    seen.imageRead = true;
    return byteAt(jpeg64.bytes,jpeg64.length,i);
}
void bd_still_cancel(void) {
    if (still == Busy && interruption() && !isText() && tick == 12) seen.cancelled = true;
    if (still == Ready && expired() && tick == stillDue) seen.cancelled = true;
    if (still == Ready && scenario == FollowDeadline && bd_now() - approvedAt == 60000)
        seen.deadline = true;
    still = 0;
}

// Deliver one event while busy, a second delta later, then a terminal event
// in the very same poll that marks the complete response available.
static const char first[] = "data: {\"type\":\"response.output_text.delta\",\"delta\":\"Hello\"}\n\n";
static const char second[] = "data: {\"type\":\"response.output_text.delta\",\"delta\":\" from mock\"}\n\n";
static const char finish[] = "data: {\"type\":\"response.completed\"}\n\n";
int32_t bd_stream_length(void) {
    if (scenario != StreamAsk || !http) return 0;
    snapshotStart = drained;
    if (http == Ready) drained = reply.length;
    else if (tick >= 48) drained = strlen(first) + strlen(second);
    else if (tick >= 10) drained = strlen(first);
    return (int32_t)(drained - snapshotStart);
}
int32_t bd_stream_byte(int32_t index) {
    if (http == Busy) seen.streamBusy = true;
    if (http == Ready) seen.streamReady = true;
    return byteAt((const uint8_t *)reply.bytes + snapshotStart,drained - snapshotStart,index);
}

int32_t bd_http_start(const uint8_t *body, uint64_t n) {
    check(seen.consent && seen.post < posts() && !http, "unexpected or unapproved HTTP");
    if (!isText()) check(shareable(), "stale, unchanged or premature POST");
    ++seen.post;
    postedAt = bd_now();
    @autoreleasepool {
        NSData *bytes = [NSData dataWithBytes:body length:n];
        NSDictionary *request = [NSJSONSerialization JSONObjectWithData:bytes options:0 error:nil];
        check([request[@"model"] isEqual:@(model)] && [request[@"store"] isEqual:@NO], "model or store mismatch");
        check([request[@"stream"] isEqual:@YES], "streaming not requested");
        NSArray *input = request[@"input"];
        check(input.count == 1 && [input[0][@"role"] isEqual:@"user"], "unexpected message history");
        NSArray *parts = input[0][@"content"];
        check(parts.count == (isText() ? 1 : 2), "unexpected content count");
        check([parts[0][@"type"] isEqual:@"input_text"], "missing text input");
        NSString *prompt = parts[0][@"text"];
        check(follow() ? [prompt containsString:@(question())] : [prompt isEqual:@(question())],
            "wrong text content");
        NSString *answer = follow() ? @"Select Export." : @"Hello from mock";
        if (scenario == FollowComplete)
            answer = @"{\"name\":\"overlay_caption\",\"arguments\":{\"text\":\"Goal complete.\"}}";
        if (!isText()) {
            NSString *image = [[NSString alloc] initWithData:jpeg64 encoding:NSASCIIStringEncoding];
            NSString *url = [@"data:image/jpeg;base64," stringByAppendingString:image];
            check(seen.imageRead && [parts[1][@"type"] isEqual:@"input_image"] &&
                [parts[1][@"image_url"] isEqual:url], "image missing, altered or stale");
            check(![jpeg64 isEqual:lastPosted], "resent identical JPEG");
            lastPosted = jpeg64;
        }
        if (scenario == AllowSee || scenario == TextGuide) {
            answer = @"{\"name\":\"draw_label\",\"arguments\":{\"x\":0.75,\"y\":0.375,\"text\":\"Export as PDF\"}}";
        }
        if (scenario == MultiPlan) {
            answer = @"{\"steps\":["
                "{\"name\":\"draw_label\",\"arguments\":{\"x\":0.25,\"y\":0.375,\"text\":\"Check report\"}},"
                "{\"name\":\"draw_label\",\"arguments\":{\"x\":0.75,\"y\":0.375,\"text\":\"Choose Export\"}}]}";
        }
        NSDictionary *part = @{@"type":@"output_text", @"text":answer};
        NSDictionary *message = @{@"type":@"message", @"content":@[part]};
        if (scenario == StreamAsk) {
            reply = [[NSString stringWithFormat:@"%s%s%s",first,second,finish] dataUsingEncoding:NSUTF8StringEncoding];
        } else {
            reply = [NSJSONSerialization dataWithJSONObject:@{@"output":@[message]} options:0 error:nil];
        }
    }
    httpDue = tick + (interruption() ? 30 : scenario == StreamAsk ? 62 : 3);
    return http = Busy;
}
int32_t bd_http_state(void) { return http; }
int32_t bd_http_length(void) { return http == Ready ? (int32_t)reply.length : 0; }
int32_t bd_http_byte(int32_t i) { return byteAt(reply.bytes,bd_http_length(),i); }
void bd_http_cancel(void) {
    if (http == Busy && interruption() && isText() && tick == 12) seen.cancelled = true;
    http = 0;
    drained = snapshotStart = 0;
    reply = nil;
}
