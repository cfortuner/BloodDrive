// Private host for control-loop.sh. No AppKit window, Accessibility, input
// injection, system capture, account, subprocess or network code is linked.
#import "Drive.h"
#include <unistd.h>
#define BD_QA_CROSS_APP
#include "NewPorts.h"

enum { Busy = 1, Ready = 2, Click = 1, Type = 3 };
static const char *prompt, *literal;
static const char model[] = "fixture-vision";
static const char *trial;
static int tick, captures, posts, reviews, applied, checks, lastCheck, reviewedAt;
static int still, http, imageDue, replyDue, settle, partialAt;
static double clockMs, approvedAt, capturedAt;
static bool input, triedBind, bound, asked, consent, interrupted, rejected, elapsed;
static bool active, indicator, finished, verified, pending, cancelled, editor;
static bool transientCheck, transientApply, disconnected, blocked, textAnswer, resumed;
static NSData *jpeg, *reply;
static NSString *lastURL;

// A cross-app task starts in TextEdit, switches to Notes, clicks, types
// after review, switches back and checks the final frame. Shorter routes
// must stop at the requested failure, without any additional observations.
typedef struct {
    const char *name;
    int frames, switches, pins, autoPins, reviews, inputs;
} CrossCase;
static const CrossCase crossCases[] = {
    {"cross-auto",          5, 2, 1, 1, 1, 2},
    {"cross-review",        5, 2, 1, 0, 2, 2},
    {"cross-navigate",      8, 2, 3, 3, 2, 5},
    {"cross-deny",          0, 0, 0, 0, 0, 0},
    {"cross-empty",         0, 0, 0, 0, 0, 0},
    {"cross-invalid-list",  0, 0, 0, 0, 0, 0},
    {"cross-unknown",       1, 0, 0, 0, 0, 0},
    {"cross-self",          1, 0, 0, 0, 0, 0},
    {"cross-name",          1, 0, 0, 0, 0, 0},
    {"cross-stop-switch",   1, 0, 0, 0, 0, 0},
    {"cross-switch-fail",   1, 0, 0, 0, 0, 0},
    {"cross-wrong-focus",   1, 1, 0, 0, 0, 0},
    {"cross-expired",       1, 1, 0, 0, 0, 0},
    {"cross-pin-fail",      2, 1, 1, 0, 0, 0},
    {"cross-stop",          2, 1, 1, 1, 0, 0},
    {"cross-decline",       2, 1, 1, 0, 1, 0},
    {"cross-limit",        24,23, 0, 0, 0, 0},
};
static const CrossCase *cross;
static const char allowedApps[] = "1. TextEdit\n2. Notes";
static int switches, switchCalls, switchAt, pinCalls, autoPins, appBytes;
static bool switching, refocused, requestedApps, switchPreviewed, jumped;

static bool is(const char *name) { return !strcmp(trial,name); }
static double duration(void) { return cross ? 300000.0 : 120000.0; }
static int frameLimit(void) { return cross ? 24 : 8; }
static int returnStep(void) { return is("cross-navigate") ? 7 : 4; }

// All navigation verbs may attempt a pin. Tab and double-click must go
// straight to review. Each proposal is checked against its native payload.
typedef struct { const char *verb; int kind; const char *reason; } NavStep;
static const NavStep navigation[] = {
    {"move",7,"Point at the list"}, {"scrollUp",5,"See earlier items"}, {"scrollDown",6,"See later items"},
    {"key",4,"Move focus"}, {"doubleClick",2,"Select a word"},
};
static const NavStep *navStep(void) {
    return is("cross-navigate") && posts >= 2 && posts < returnStep() ? &navigation[posts-2] : NULL;
}
static void check(bool ok, const char *reason) {
    if (ok) return;
    fprintf(stderr, "control [%s, tick %d, %d images / %d posts / %d reviews / %d applied]: %s\n",
        trial, tick, captures, posts, reviews, applied, reason);
    exit(1);
}

static int32_t byteAt(const void *bytes, NSUInteger length, int32_t i) {
    check(i >= 0 && (NSUInteger)i < length, "out-of-range byte read");
    return ((const uint8_t *)bytes)[i];
}
static bool equals(const uint8_t *p, uint64_t n, const char *expected) {
    return n == strlen(expected) && (!n || (p && !memcmp(p,expected,n)));
}
static bool plainText(void) { return is("default-text") || is("after-denial"); }
static bool interruptedType(void) { return is("partial-stop") || is("partial-stale"); }
static bool partial(void) { return is("partial") || interruptedType(); }
static bool completeTask(void) { return is("success") || is("partial"); }
static bool denied(void) {
    return is("no-provider") || is("no-access") || is("deny-capture") || is("after-denial") || is("cross-deny");
}
static bool invalid(void) { return is("invalid") || is("unsupplied"); }
static bool stale(void) { return is("stale-capture") || is("stale-review") || is("partial-stale"); }
static bool oneAction(void) { return is("unchanged") || is("transient") || interruptedType(); }

static void verifyCross(void) {
    check(requestedApps == consent, "approved app list was not read after consent");
    check(captures == cross->frames && posts == captures, "incorrect cross-app frame count");
    check(switches == cross->switches && switchCalls == switches + is("cross-switch-fail"), "unexpected app transition");
    check(pinCalls == cross->pins && autoPins == cross->autoPins, "incorrect automatic navigation decision");
    check(reviews == cross->reviews && applied == cross->inputs, "incorrect cross-app reviews or inputs");
    check(finished == (cross->switches == 2), "missing or false cross-app completion");
    check(rejected == (is("cross-wrong-focus") || is("cross-switch-fail") || is("cross-pin-fail")), "safety check skipped");
    check(interrupted == (is("cross-stop") || is("cross-stop-switch")) && refocused == is("cross-auto"), "missing Stop or refocus");
    check(jumped == (is("cross-expired") || is("cross-review")), "missing cross-app clock test");
}

static void verifySingle(void) {
    int sent = completeTask() ? 3 : is("limit") ? 8 : oneAction() ? 2 : 1;
    int count = denied() || is("restricted") ? 0 : sent;
    check(captures == count && posts == count - (int)is("stale-capture"), "incorrect screenshot / request count");
    int actions = completeTask() ? 2 : is("limit") ? 7 : oneAction() ? 1 : 0;
    int expectedReviews = actions;
    if (is("decline") || is("stale-review") || is("stop-review") || is("expired") ||
        is("stale-approval") || is("lost-provider") || interruptedType()) ++expectedReviews;
    check(reviews == expectedReviews && applied == actions, "incorrect approvals or actions");
    check(finished == (completeTask() || is("transient")), "missing or false completion");
    check(blocked == is("blocked"), "missing or false blocked response");
    check(rejected == (stale() || is("restricted")), "unsafe target not rejected");
    check(transientCheck == is("transient") && transientApply == is("transient"), "missing focus retries");
    check(interrupted == (is("stop-http") || is("stop-review") || is("partial-stop")), "Stop not exercised");
    check((partialAt != 0) == partial() && resumed == is("partial"), "incorrect handling of partial typing");
    if (is("stop-http")) check(cancelled, "Stop did not cancel the pending request");
    check(elapsed == (is("stale-plan") || is("expired") || is("stale-approval")), "deadline not exercised");
}

static void verify(void) {
    check(editor && input && triedBind == (!is("no-provider") && !is("default-text")), "incorrect focus, submission or target binding");
    check(asked == (triedBind && !is("no-access")) && consent == (!denied() && !plainText()), "incorrect sharing decision");
    check(disconnected == is("lost-provider"), "provider change not exercised");
    if (plainText()) {
        check(posts == 1 && textAnswer && !captures && !checks && !reviews && !applied, "expected only a text reply");
    } else if (cross) verifyCross(); else verifySingle();
    check(!captures || indicator, "missing active-session stop control");
    check(!active && !bound && !pending && !switching && !still && !http, "session or operation remained active");
    verified = true;
}

int32_t bd_open(void) {
    trial = getenv("CASE");
    check(trial != NULL, "missing test case");
    for (size_t i = 0; i < sizeof crossCases / sizeof *crossCases; ++i) {
        if (is(crossCases[i].name)) cross = &crossCases[i];
    }
    check(cross || strncmp(trial,"cross-",6), "unknown cross-app fixture");
    // Native typing splits text longer than 16 UTF-16 code units.
    literal = partial() ? "Hello, BloodDrive!" : "Hello";
    prompt = partial() ? "Open the menu and enter Hello, BloodDrive!" : "Open the menu and enter Hello.";
    if (cross) prompt = "Switch to the second app, open the menu, enter Hello, and return to the first app.";
    if (is("cross-navigate")) prompt = "In app two, point at the list, scroll up and down, press Tab, select a word and return.";
    alarm(15);
    return 1;
}
int32_t bd_poll(int32_t delay) {
    (void)delay;
    clockMs += 30.0;
    check(++tick < 4400, "control task failed to settle");
    if (tick == 1) return cross ? BD_CROSS_APP : is("default-text") ? BD_FOCUS : BD_CONTROL;
    if (tick == 2) return BD_RETURN;
    if (tick == 3 && is("after-denial")) {
        check(asked && !consent && !bound && !posts && !captures, "declined control task remained active");
        prompt = "What season is it?";
        return BD_FOCUS;
    }
    if (tick == 4 && is("after-denial")) return BD_RETURN;
    // Continue beyond the ordinary two-minute limit or expire before the
    // next observation. At 271 s, even a fresh frame has <30 s to act.
    if (switching && !jumped && (is("cross-expired") || is("cross-review"))) {
        clockMs += approvedAt + (is("cross-expired") ? duration() : 271000.0) - bd_now();
        jumped = true;
    }
    if (still == Busy && tick >= imageDue) still = Ready;
    if (http == Busy && tick >= replyDue) {
        if (is("stale-plan")) {
            clockMs += capturedAt + 30030.0 - bd_now();
            elapsed = true;
        }
        http = Ready;
    }
    if (!interrupted && ((is("stop-http") && http == Busy) ||
                         (is("cross-stop-switch") && switchPreviewed) ||
                         (is("cross-stop") && pending) ||
                         (is("partial-stop") && partialAt) ||
                         (is("stop-review") && pending))) {
        interrupted = true;
        return BD_STOP;
    }
    // A completed task must stay idle long enough to catch an accidental retry.
    if (tick > 2 && !bound && !still && !http && !active) {
        if (++settle == 100) { verify(); return BD_QUIT; }
    } else settle = 0;
    return BD_TICK;
}
void bd_shutdown(void) {
    check(verified, "event loop exited before verification");
    printf("PASS  Control %s\n",trial);
}

int32_t bd_control_bind(void) {
    check(input && !is("default-text") && !triedBind && !asked && !captures && !posts, "invalid binding order");
    triedBind = true;
    if (is("no-access")) return -2;
    bound = true;
    return 1;
}
int32_t bd_confirm(int32_t use, const uint8_t *p, uint64_t n) {
    check(input && !asked && !captures && !posts, "incorrect consent timing");
    check(equals(p,n,prompt), "goal in confirmation differs from the edited text");
    check(use == (cross ? 11 : 7) && bound, "missing separate approval for the bound Control target");
    asked = true;
    approvedAt = bd_now();
    consent = !denied();
    return consent;
}
static const char *appList(void) {
    check(cross && bound && consent && !rejected, "read app list outside authorized cross-app task");
    if (is("cross-empty")) return "";
    if (is("cross-invalid-list")) return "1. TextEdit\n1. Notes";
    return allowedApps;
}
int32_t bd_apps_length(void) {
    requestedApps = true;
    return (int32_t)strlen(appList());
}
int32_t bd_apps_byte(int32_t i) {
    const char *list = appList();
    ++appBytes;
    return byteAt(list,strlen(list),i);
}
int32_t bd_control_switch(const uint8_t *p, uint64_t n, double expires) {
    check(expires > bd_now(), "switch requires unexpired approval");
    check(cross && bound && consent && !pending && !interrupted && !rejected && !switching, "unauthorized app switch");
    check(posts == captures && posts == applied+switches+1 && posts < frameLimit(), "unexpected switch order");
    check(is("cross-limit") || posts == 1 || posts == returnStep(), "switch instead of a reviewed action");
    check(lastCheck == tick && tick > replyDue, "no foreground check or event yield before switch");
    check(bd_now() - approvedAt < duration() && bd_now() - capturedAt < 30000, "switch after deadline");
    check(equals(p,n,switches % 2 ? "1" : "2"), "app switch outside the approved list");
    ++switchCalls;
    if (is("cross-switch-fail")) { rejected = true; return -3; }
    ++switches;
    switching = true;
    switchAt = tick;
    return 1;
}
int32_t bd_control_check(void) {
    check(bound, "checking a discarded target");
    lastCheck = tick;
    ++checks;
    if (cross && posts == 1 && tick > replyDue && !http) switchPreviewed = true;
    if (switching) {
        check(tick > switchAt, "did not yield for app focus");
        if (is("cross-wrong-focus")) { rejected = true; return -3; }
        if (is("cross-auto") && !refocused) { refocused = true; return -6; }
        switching = false;
    }
    if (is("restricted")) { rejected = true; return -4; }
    if (is("transient") && !transientCheck) { transientCheck = true; return -6; }
    if (is("stale-capture") && captures) {
        rejected = true;
        return -3;
    }
    return 1;
}
void bd_control_clear(void) { bound = pending = switching = false; }

static double clickX(void) { return is("limit") ? 0.25 + (posts-1)*0.0625 : 0.5; }
static bool typing(void) { return cross ? posts == 3 : (completeTask() || interruptedType()) && posts == 2; }
static void validate(int32_t kind, double x, double y, const uint8_t *p, uint64_t n) {
    check(consent && bound && !switching && !interrupted && !rejected && !elapsed && !invalid() && !disconnected,
          "action after cancellation or invalid plan");
    check(bd_now() - approvedAt < duration() && bd_now() - capturedAt < 30000, "action outlived approval or image");
    check(captures == posts && posts == applied+switches+1 && posts < frameLimit(), "action without a fresh decision");
    if (cross) check(switches == 1 && posts >= 2 && posts < returnStep(), "input outside the switched app");
    const NavStep *step = navStep();
    if (step) {
        check(kind == step->kind, "incorrect navigation action");
        if (kind == 4) check(equals(p,n,"tab"), "wrong key press");
        else check(!n && x == 0.5 && y == 0.5, "wrong navigation point");
    } else if (typing()) check(kind == Type && equals(p,n,literal), "wrong literal keyboard action");
    else check(kind == Click && !n && x == clickX() && y == 0.5, "wrong click location");
}
int32_t bd_control_auto_pin(int32_t kind, double x, double y, const uint8_t *p, uint64_t n) {
    validate(kind,x,y,p,n);
    check(cross && !pending && pinCalls == posts-2 && lastCheck == tick, "repeated or stale automatic navigation");
    check(kind == Click || (kind >= 5 && kind <= 7), "unsafe automatic navigation");
    ++pinCalls;
    if (is("cross-pin-fail")) { rejected = true; return -4; }
    if (is("cross-review") || is("cross-decline")) return 0;
    ++autoPins;
    reviewedAt = tick;
    pending = true;
    return 1;
}
int32_t bd_review(int32_t kind, double x, double y, const uint8_t *p, uint64_t n,
                  const uint8_t *reason, uint64_t rn) {
    validate(kind,x,y,p,n);
    check(!pending && reviews + autoPins == applied && lastCheck == tick, "duplicate review or missing target check");
    if (cross) check(pinCalls == (navStep() ? 3 : 1), "manual review before navigation safety decision");
    const char *expected = navStep() ? navStep()->reason : typing() ? "Enter text" : "Open menu";
    check(equals(reason,rn,expected), "review explanation changed");
    ++reviews;
    reviewedAt = tick;
    if (is("decline") || is("cross-decline")) return 0;
    pending = true;
    if (is("expired") || is("stale-approval")) {
        double deadline = is("expired") ? approvedAt + 120000.0 : capturedAt + 30030.0;
        clockMs += deadline - bd_now();
        elapsed = true;
    }
    return 1;
}
int32_t bd_control_apply(int32_t kind, double x, double y, const uint8_t *p, uint64_t n, double expires) {
    check(expires == fmin(capturedAt + 30000.0, approvedAt + duration()), "incorrect native action expiry");
    validate(kind,x,y,p,n);
    check(pending && reviews + autoPins == applied+1 && tick > reviewedAt, "missing approval or Stop not drained");
    // Native dispatch rechecks the pinned target before each input or chunk.
    if (is("stale-review")) { rejected = true; return -3; }
    if (is("transient") && !transientApply) { transientApply = true; return -6; }
    if (partial() && kind == Type) {
        if (!partialAt) { partialAt = tick; return 2; }
        check(tick > partialAt && !resumed, "continued typing without polling for Stop");
        if (is("partial-stale")) { rejected = true; return -3; }
        resumed = true;
    }
    pending = false;
    ++applied;
    return 1;
}

int32_t bd_still_start(void) {
    check(bound && consent && !interrupted && !pending && !rejected, "capture without active permission");
    check(!still && !http && captures == applied+switches && captures < frameLimit(), "overlapping or redundant screenshot");
    if (cross) {
        check(captures < cross->frames && appBytes >= (int)strlen(allowedApps), "capture before authorized app list");
        check(!switching && lastCheck == tick, "capture before verified focus");
    }
    check(bd_now() - approvedAt < duration(), "capture after deadline");
    ++captures;
    capturedAt = bd_now();
    @autoreleasepool {
        // Simulate a visible change unless deliberately repeating an unchanged screen.
        NSBitmapImageRep *bitmap = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
            pixelsWide:32 pixelsHigh:20 bitsPerSample:8 samplesPerPixel:3 hasAlpha:NO
            isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:96 bitsPerPixel:24];
        check(bitmap.bitmapData != NULL, "fixture bitmap");
        memset(bitmap.bitmapData,is("unchanged") ? 25 : captures*25,96*20);
        NSData *bytes = [bitmap representationUsingType:NSBitmapImageFileTypeJPEG properties:@{}];
        jpeg = [bytes base64EncodedDataWithOptions:0];
        check(jpeg.length != 0, "fixture JPEG");
    }
    imageDue = tick + 2;
    return still = Busy;
}
int32_t bd_still_state(void) { return still; }
int32_t bd_still_length(void) { check(still == Ready,"premature frame"); return (int32_t)jpeg.length; }
int32_t bd_still_byte(int32_t i) { return byteAt(jpeg.bytes,bd_still_length(),i); }
int32_t bd_still_delta(void) { return is("unchanged") && captures == 2 ? 0 : 1000; }
void bd_still_accept(void) {}
void bd_still_forget(void) {}
void bd_still_cancel(void) { still = 0; }
void bd_still_preview(void) { abort(); }

static NSDictionary *proposal(void) {
    if (is("cross-limit"))
        return @{@"action":@"switchApp",@"text":(posts % 2 ? @"2" : @"1"),@"reason":@"Change view"};
    if ((cross && posts == 1) || is("single-switch")) {
        NSString *target = is("cross-unknown") ? @"3" : is("cross-name") ? @"Notes" : is("cross-self") ? @"1" : @"2";
        return @{@"action":@"switchApp",@"text":target,@"reason":@"View Notes"};
    }
    if (cross && posts == returnStep()) return @{@"action":@"switchApp",@"text":@"1",@"reason":@"Return to TextEdit"};
    const NavStep *step = navStep();
    if (step && step->kind == 4) return @{@"action":@(step->verb),@"text":@"tab",@"reason":@(step->reason)};
    if (step) return @{@"action":@(step->verb),@"x":@0.5,@"y":@0.5,@"reason":@(step->reason)};
    if (is("blocked")) return @{@"action":@"blocked",@"text":@"No menu here."};
    if (is("invalid")) return @{@"action":@"click",@"x":@1.5,@"y":@0.5,@"reason":@"Open menu"};
    if (is("unsupplied")) return @{@"action":@"type",@"text":@"Unrequested",@"reason":@"Enter text"};
    if (typing()) return @{@"action":@"type",@"text":@(literal),@"reason":@"Enter text"};
    if ((completeTask() && posts == 3) || (is("transient") && posts == 2) || (cross && posts == returnStep()+1))
        return @{@"action":@"done",@"text":@"Finished."};
    return @{@"action":@"click",@"x":@(clickX()),@"y":@0.5,@"reason":@"Open menu"};
}
int32_t bd_http_start(const uint8_t *p, uint64_t n) {
    if (plainText()) {
        check(tick == (is("after-denial") ? 4 : 2) && !bound && !posts && !captures, "unexpected text request");
        @autoreleasepool {
            NSData *body = [NSData dataWithBytes:p length:n];
            NSDictionary *request = [NSJSONSerialization JSONObjectWithData:body options:0 error:NULL];
            NSArray *expected = @[@{@"role":@"user",@"content":@[@{@"type":@"input_text",@"text":@(prompt)}]}];
            check([request[@"input"] isEqual:expected], "text request contained extra context or images");
            NSDictionary *block = @{@"type":@"output_text",@"text":@"Winter is here."};
            NSDictionary *message = @{@"type":@"message",@"role":@"assistant",@"content":@[block]};
            reply = [NSJSONSerialization dataWithJSONObject:@{@"output":@[message]} options:0 error:NULL];
        }
        ++posts;
        replyDue = tick + 3;
        return http = Busy;
    }
    check(consent && bound && checks && !interrupted && !rejected && !http, "unauthorized provider request");
    check(++posts == captures && posts <= frameLimit() && bd_now() - approvedAt < duration(), "request budget");
    @autoreleasepool {
        NSData *body = [NSData dataWithBytes:p length:n];
        NSDictionary *request = [NSJSONSerialization JSONObjectWithData:body options:0 error:NULL];
        check([request[@"model"] isEqual:@(model)] && [request[@"store"] isEqual:@NO], "model or storage settings");
        NSArray *messages = request[@"input"];
        NSArray *parts = [messages firstObject][@"content"];
        check(messages.count == 1 && parts.count == 2 && [parts[0][@"text"] containsString:@(prompt)],
              "control request must include the original goal and one frame");
        NSString *context = parts[0][@"text"];
        check([context containsString:@(allowedApps)] == (cross != NULL), "missing or unsolicited approved app list");
        if (cross) {
            NSString *foreground = switches % 2 ? @"Current app ID: 2" : @"Current app ID: 1";
            check([context containsString:foreground], "incorrect active app ID");
        }
        if (cross && posts > 1) check([context containsString:@"Switch app 2"], "missing first app switch");
        if (cross && posts == returnStep()+1) check([context containsString:@"Switch app 1"], "missing return switch");
        if (is("cross-navigate") && posts > 2 && posts <= returnStep())
            check([context containsString:@(navigation[posts-3].reason)], "missing navigation step");
        if (posts > (cross ? 2 : 1) && !is("cross-limit") && !is("cross-navigate"))
            check([context containsString:@"Open menu"], "missing previous click in verification");
        if ((completeTask() && posts == 3) || (cross && posts > 3 && !is("cross-limit") && !is("cross-navigate")))
            check([context containsString:@"Enter text"], "missing typed step in verification");
        if (posts == frameLimit()) check([context containsString:@"final observation"], "missing final frame instruction");
        NSString *image = [[NSString alloc] initWithData:jpeg encoding:NSASCIIStringEncoding];
        NSString *url = [@"data:image/jpeg;base64," stringByAppendingString:image];
        bool same = is("unchanged") && posts == 2;
        check([url isEqual:lastURL] == same && [url isEqual:parts[1][@"image_url"]], "wrong or stale verification JPEG");
        lastURL = url;

        NSData *json = [NSJSONSerialization dataWithJSONObject:proposal() options:0 error:NULL];
        NSString *answer = [[NSString alloc] initWithData:json encoding:NSUTF8StringEncoding];
        NSDictionary *block = @{@"type":@"output_text",@"text":answer};
        NSDictionary *message = @{@"type":@"message",@"role":@"assistant",@"content":@[block]};
        reply = [NSJSONSerialization dataWithJSONObject:@{@"output":@[message]} options:0 error:NULL];
    }
    replyDue = tick + 3;
    return http = Busy;
}
int32_t bd_http_state(void) { return http; }
int32_t bd_http_length(void) { return http == Ready ? (int32_t)reply.length : 0; }
int32_t bd_http_byte(int32_t i) { return byteAt(reply.bytes,bd_http_length(),i); }
void bd_http_cancel(void) { if (http == Busy) cancelled = true; http = 0; reply = nil; }
int32_t bd_stream_length(void) { return 0; }
int32_t bd_stream_byte(int32_t i) { (void)i; abort(); }

void paint_label(const uint8_t *,uint64_t,double,double,double,int32_t,uint64_t);
void bd_label(const uint8_t *p, uint64_t n, double x, double y, double size, int32_t weight, uint64_t color) {
    if (equals(p,n,"Finished.")) finished = true;
    if (equals(p,n,"No menu here.")) blocked = true;
    if (equals(p,n,"Winter is here.")) textAnswer = true;
    paint_label(p,n,x,y,size,weight,color);
}
double bd_now(void) { return 10000.0 + clockMs; }
double bd_width(void) { return 1024; }
double bd_height(void) { return 640; }
double bd_safe_top(void) { return 32; }
double bd_safe_bottom(void) { return 620; }
double bd_x(void) { return 95; }
double bd_y(void) { return 145; }
int32_t bd_reduce(void) { return 1; }
uint32_t bd_display_id(void) { return 123; }
void bd_layout(double a,double b,double c,double d,double e,double f,int32_t flags) {
    (void)a; (void)b; (void)c; (void)d; (void)e; (void)f;
    active = (flags & 512) != 0;
    if (active && (flags & 1)) indicator = true;
    if (tick == 1 && (flags & 2)) editor = true;
}
void bd_present(void) {}
int32_t bd_has_draft(void) { return 1; }
int32_t bd_input_length(void) { return (int32_t)strlen(prompt); }
int32_t bd_input_byte(int32_t i) { return byteAt(prompt,bd_input_length(),i); }
void bd_input_accepted(void) { if (tick == 2) input = true; }
int32_t bd_provider(void) {
    if (is("lost-provider") && pending) disconnected = true;
    return is("no-provider") || disconnected ? 0 : 1;
}
int32_t bd_model_length(void) { return sizeof model - 1; }
int32_t bd_model_byte(int32_t i) { return byteAt(model,bd_model_length(),i); }
int32_t bd_path_length(void) { return 0; }
int32_t bd_path_byte(int32_t i) { (void)i; abort(); }
void bd_snippet(int32_t c,const uint8_t *p,uint64_t n) { (void)c; (void)p; (void)n; abort(); }
void bd_set_draft(const uint8_t *p,uint64_t n) { (void)p; (void)n; abort(); }
void bd_connections_show(void) { abort(); }
void bd_disconnect(void) {}
int32_t bd_client_info_length(int32_t which) { (void)which; abort(); }
int32_t bd_client_info_byte(int32_t i) { (void)i; abort(); }
void bd_client_cleanup(void) {}
int32_t bd_speak(const uint8_t *p,uint64_t n) { (void)p; (void)n; abort(); }
void bd_silence(void) {}
int32_t bd_voice_start(void) { abort(); }
int32_t bd_voice_state(void) { return 0; }
int32_t bd_voice_length(void) { abort(); }
int32_t bd_voice_byte(int32_t i) { (void)i; abort(); }
void bd_voice_finish(void) { abort(); }
void bd_voice_cancel(void) {}
