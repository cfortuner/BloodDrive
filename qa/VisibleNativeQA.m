// Exercise the production launch state machine without starting an app.
#import <AppKit/AppKit.h>
#include <assert.h>
#ifdef NDEBUG
#error "Visible step QA needs assertions"
#endif

@interface FixtureApp : NSObject
@property pid_t processIdentifier;
@property NSURL *bundleURL;
@property BOOL terminated, hidden;
@end
@implementation FixtureApp
@end

#define NSRunningApplication FixtureApp
#import "Drive.h"
#import "Applications.h"
#import "VisibleInput.h"
#import "Marker.h"

static int scenarios;
static FixtureApp *browser, *editor, *front, *adopted, *dockItem;
static id activeWindow;
static NSString *literal;
static void (^delayedReceipt)(void);
static struct {
    double now, expires, arrivedAt;
    int target, revision, effects, launches, frames;
    uint32_t display;
    unsigned installationRevision;
    CGPoint marker;
    int32_t denied;
    BOOL reduce, takeover, holdReceipt, missingDock;
    BOOL arrived, coverMarker, presented, speech;
} sim;

static CGRect screenBounds(uint32_t display) {
    return display == sim.display ? CGRectMake(-800, -40, 800, 480) : CGRectZero;
}
static FixtureApp *frontApp(void) { return front; }
static CGPoint dockPoint(void) { return CGPointMake(240 - 800, 445 - 40); }
static BOOL dockHit(CGPoint p, NSURL *bundle) {
    if (sim.missingDock || !CGPointEqualToPoint(p, dockPoint()) || ![bundle isEqual:dockItem.bundleURL]) return NO;
    return YES;
}
static void onWorker(void (^work)(void)) { work(); }
static void onMain(void (^work)(void)) {
    if (!sim.holdReceipt) { work(); return; }
    assert(!delayedReceipt);
    delayedReceipt = [work copy];
}
#define BD_VISIBLE_TEST 1
#import "Visible.m"

#ifndef BD_VOICE_BRIDGE_QA
double bd_now(void) { return sim.now; }
int32_t bd_voice_input_blocked(int32_t dock) { assert(!dock); return sim.speech; }
#endif
int32_t bd_reduce(void) { return sim.reduce; }
int32_t bd_preference_flags(void) { return 0; }
uint32_t bd_display_id(void) { return sim.display; }
BOOL bd_intervention_pending(void) { return sim.takeover; }
uint64_t bd_intervention_epoch(void) { return sim.takeover ? 2 : 1; }
int32_t bd_visible_access(void) { return sim.denied ?: BD_VISIBLE_COMPLETE; }

NSInteger bd_visible_bundle_status(NSString *name, NSURL **choice) {
    *choice = [name isEqual:@"Editor"] ? editor.bundleURL : nil;
    return *choice ? BD_VISIBLE_COMPLETE : BD_VISIBLE_NO_APP;
}
FixtureApp *bd_app_target(void) { return adopted; }
id bd_app_window(void) { return adopted ? activeWindow : nil; }
void bd_app_adopt(FixtureApp *app) { assert(app == front); adopted = app; }
id bd_app_installation(NSURL *bundle) {
    return bundle ? @[bundle, @(sim.installationRevision)] : nil;
}
int32_t bd_app_launch(NSURL *bundle, id installation, int32_t (^preflight)(void),
                      void (^receipt)(FixtureApp *app)) {
    if (![installation isEqual:bd_app_installation(bundle)]) return BD_VISIBLE_CHANGED;
    int32_t status = preflight();
    if (status != BD_VISIBLE_COMPLETE) return status;
    assert(!sim.denied && !sim.takeover && sim.now < sim.expires);
    sim.effects++;
    sim.launches++;
    front = [bundle isEqual:editor.bundleURL] ? editor : nil;
    receipt(front);
    return BD_VISIBLE_COMPLETE;
}
int32_t bd_dock_locate(const uint8_t *bytes, uint64_t n) {
    NSString *name = [[NSString alloc] initWithBytes:bytes length:n encoding:NSUTF8StringEncoding];
    dockItem = [name isEqual:@"Editor"] ? editor : nil;
    return dockItem && !sim.missingDock ? 2 : -1;
}
double bd_dock_x(void) { return 240.0 / 800; }
double bd_dock_y(void) { return 445.0 / 480; }

// No system cursor source or sink. The marker has its own origin. The
// import check also rejects CGEvent, pointer reads and warps in this binary.
BOOL bd_marker_origin(CGPoint destination, CGPoint *origin) {
    assert(CGRectContainsPoint(screenBounds(sim.display), destination));
    *origin = CGPointMake(32 - 800, 215 - 40);
    return YES;
}
BOOL bd_marker_show(CGPoint p, BOOL arrived) {
    assert(CGRectContainsPoint(screenBounds(sim.display), p));
    sim.frames++;
    sim.marker = p;
    sim.arrived = arrived;
    sim.presented = NO;
    if (arrived) sim.arrivedAt = sim.now;
    return YES;
}
BOOL bd_marker_ready(CGPoint p) {
    sim.presented = !sim.coverMarker && sim.arrived && sim.now > sim.arrivedAt && CGPointEqualToPoint(p, sim.marker);
    return sim.presented;
}
void bd_marker_clear(void) { sim.arrived = sim.presented = NO; }

static int pollStep(int kind) {
    int before = sim.effects;
    sim.now += 30;
    int result = bd_visible(kind, sim.target, sim.revision, (const uint8_t *)literal.UTF8String,
                            [literal lengthOfBytesUsingEncoding:NSUTF8StringEncoding], sim.expires);
    assert(sim.effects - before <= 1);
    return result;
}
static int finishStep(int kind) {
    for (int i = 0; i < 1100; i++) {
        int status = pollStep(kind);
        if (status != BD_VISIBLE_PENDING) return status;
    }
    assert(!"step failed to terminate");
    return 0;
}
static void complete(int first, int last) {
    for (int kind = first; kind <= last; kind++) {
        int status = finishStep(kind);
        if (status != BD_VISIBLE_COMPLETE) {
            fprintf(stderr, "target %d revision %d step %d returned %d\n", sim.target, sim.revision, kind, status);
            abort();
        }
    }
}
static int blocked(int kind) {
    int before = sim.effects;
    int status = finishStep(kind);
    if (status >= 0 || sim.effects != before) {
        fprintf(stderr, "scenario %d step %d unexpectedly returned %d with %d effects\n",
                scenarios, kind, status, sim.effects - before);
        abort();
    }
    return status;
}
static void resetHost(void) {
    int before = sim.effects;
    bd_visible(BD_VISIBLE_RESET, 0, 0, NULL, 0, 0);
    assert(sim.effects == before && !sim.arrived);
}
static void request(int target, NSString *text) {
    sim.target = target;
    sim.revision++;
    literal = text;
}
static void start(void) {
    resetHost();
    assert(!delayedReceipt);
    scenarios++;
    sim = (typeof(sim)){.display = 7, .now = 1000, .expires = 31000};
    front = browser = [FixtureApp new];
    browser.bundleURL = [NSURL fileURLWithPath:@"/Fixtures/Browser.app" isDirectory:YES];
    browser.processIdentifier = getpid() + 1;
    editor = [FixtureApp new];
    editor.bundleURL = [NSURL fileURLWithPath:@"/Fixtures/Editor.app" isDirectory:YES];
    editor.processIdentifier = getpid() + 2;
    activeWindow = [NSObject new];
    adopted = dockItem = nil;
}

static void checkDock(void) {
    start();
    request(BD_VISIBLE_APP, @"Editor");
    complete(BD_VISIBLE_RESOLVE, BD_VISIBLE_FOCUS);
    assert(adopted == editor && sim.launches == 1);
    blocked(BD_VISIBLE_CLICK);
    start();
    request(BD_VISIBLE_APP, @"Missing");
    assert(blocked(BD_VISIBLE_RESOLVE) == BD_VISIBLE_NO_APP);
    request(BD_VISIBLE_APP, @"Editor");
    sim.missingDock = YES;
    complete(BD_VISIBLE_RESOLVE, BD_VISIBLE_FOCUS);
    assert(adopted == editor && sim.launches == 1 && !sim.frames);
    start();
    request(BD_VISIBLE_APP, @"Editor");
    complete(BD_VISIBLE_RESOLVE, BD_VISIBLE_TRAVEL);
    sim.missingDock = YES;
    complete(BD_VISIBLE_CLICK, BD_VISIBLE_FOCUS);
    assert(adopted == editor && sim.launches == 1);
    start();
    request(BD_VISIBLE_APP, @"Editor");
    complete(BD_VISIBLE_RESOLVE, BD_VISIBLE_TRAVEL);
    sim.installationRevision++;
    assert(blocked(BD_VISIBLE_CLICK) == BD_VISIBLE_CHANGED && !sim.launches);
    start();
    request(BD_VISIBLE_APP, @"Editor");
    complete(BD_VISIBLE_RESOLVE, BD_VISIBLE_CLICK);
    front = browser;
    blocked(BD_VISIBLE_FOCUS);
    assert(!adopted);
}

static void checkSpeech(void) {
    start();
    sim.reduce = sim.speech = YES;
    request(BD_VISIBLE_APP, @"Editor");
    complete(BD_VISIBLE_RESOLVE, BD_VISIBLE_RESOLVE);
    assert(pollStep(BD_VISIBLE_TRAVEL) == BD_VISIBLE_PENDING && !sim.arrived);
    sim.speech = NO;
    complete(BD_VISIBLE_TRAVEL, BD_VISIBLE_TRAVEL);
    sim.speech = YES;
    assert(pollStep(BD_VISIBLE_CLICK) == BD_VISIBLE_PENDING && !sim.launches);
    sim.speech = NO;
    complete(BD_VISIBLE_CLICK, BD_VISIBLE_FOCUS);
    assert(adopted == editor && sim.launches == 1);

    start();
    sim.reduce = sim.speech = YES;
    request(BD_VISIBLE_APP, @"Editor");
    complete(BD_VISIBLE_RESOLVE, BD_VISIBLE_RESOLVE);
    assert(pollStep(BD_VISIBLE_TRAVEL) == BD_VISIBLE_PENDING);
    sim.takeover = YES;
    assert(blocked(BD_VISIBLE_TRAVEL) == BD_VISIBLE_TAKEOVER && !sim.effects);
}

static void checkAuthority(void) {
    start();
    request(BD_VISIBLE_APP, @"Editor");
    complete(BD_VISIBLE_RESOLVE, BD_VISIBLE_TRAVEL);
    sim.display++;
    assert(blocked(BD_VISIBLE_CLICK) == BD_VISIBLE_CHANGED);
    const int32_t failures[] = {BD_VISIBLE_PERMISSION, BD_VISIBLE_POST_DENIED, BD_VISIBLE_SECURE_INPUT};
    for (size_t i = 0; i < sizeof failures / sizeof failures[0]; i++) {
        start();
        request(BD_VISIBLE_APP, @"Editor");
        sim.denied = failures[i];
        assert(blocked(BD_VISIBLE_RESOLVE) == failures[i]);
        assert(!sim.effects && !sim.frames);
    }
    start();
    request(BD_VISIBLE_APP, @"Editor");
    complete(BD_VISIBLE_RESOLVE, BD_VISIBLE_TRAVEL);
    sim.now = sim.expires;
    assert(blocked(BD_VISIBLE_CLICK) == BD_VISIBLE_EXPIRED);
    start();
    request(BD_VISIBLE_APP, @"Editor");
    complete(BD_VISIBLE_RESOLVE, BD_VISIBLE_TRAVEL);
    assert(pollStep(BD_VISIBLE_HOLD) == BD_VISIBLE_COMPLETE);
    blocked(BD_VISIBLE_CLICK);
    start();
    request(BD_VISIBLE_APP, @"Editor");
    complete(BD_VISIBLE_RESOLVE, BD_VISIBLE_CLICK);
    assert(pollStep(BD_VISIBLE_HOLD) == BD_VISIBLE_COMPLETE);
    complete(BD_VISIBLE_FOCUS, BD_VISIBLE_FOCUS);
    assert(adopted == editor && sim.launches == 1);
}

static void releaseReceipt(void) {
    int before = sim.effects;
    sim.holdReceipt = NO;
    assert(delayedReceipt);
    delayedReceipt();
    delayedReceipt = nil;
    assert(sim.effects == before);
}

static void checkReceipts(void) {
    start();
    request(BD_VISIBLE_APP, @"Editor");
    sim.holdReceipt = YES;
    assert(pollStep(BD_VISIBLE_RESOLVE) == BD_VISIBLE_PENDING && delayedReceipt);
    request(BD_VISIBLE_APP, @"Editor");
    sim.holdReceipt = NO;
    complete(BD_VISIBLE_RESOLVE, BD_VISIBLE_RESOLVE);
    releaseReceipt();
    complete(BD_VISIBLE_TRAVEL, BD_VISIBLE_FOCUS);
    assert(adopted == editor && sim.launches == 1);
}

#ifdef BD_VOICE_BRIDGE_QA
int visibleFixtureSuite(void) {
#else
int main(void) {
#endif
    @autoreleasepool {
        checkDock();
        checkSpeech();
        checkAuthority();
        checkReceipts();
        resetHost();
        printf("PASS  %d offline native scenarios\n", scenarios);
    }
    return 0;
}

#ifdef BD_VOICE_BRIDGE_QA
#import "VoiceBridgeDockQA.h"
#endif
