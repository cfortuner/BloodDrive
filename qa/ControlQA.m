// Synthetic accessibility tree and event sink. No desktop, trust checks, real
// input or AppKit process management may be linked into this test.
#import <AppKit/AppKit.h>
@class TestApp;
#define NSRunningApplication TestApp
#import "../mac/Drive.h"
#import "../mac/VisibleInput.h"
#import <ApplicationServices/ApplicationServices.h>
#import <Carbon/Carbon.h>
#include <assert.h>
#include <unistd.h>
#ifdef NDEBUG
#error "Control QA must run with assertions"
#endif

@interface TestApp : NSObject
@property pid_t processIdentifier;
@property BOOL terminated, hidden;
@property NSString *bundleIdentifier, *localizedName;
@property NSURL *bundleURL;
@property NSApplicationActivationPolicy activationPolicy;
@end
static TestApp *candidate, *studio, *other;
static NSArray<TestApp *> *runningApps;
@implementation TestApp
+ (TestApp *)runningApplicationWithProcessIdentifier:(pid_t)pid {
    for (TestApp *app in runningApps) if (app.processIdentifier == pid) return app;
    return nil;
}
@end
@interface TestWorkspace : NSObject
@property TestApp *frontmostApplication;
@property id keyWindow;
@property BOOL ignoresMouseEvents;
@property NSNotificationCenter *notificationCenter;
@end
static TestWorkspace *workspace;
@implementation TestWorkspace
+ (TestWorkspace *)sharedWorkspace { return workspace; }
- (NSArray<TestApp *> *)runningApplications { return runningApps; }
- (TestWorkspace *)windowWithWindowNumber:(NSInteger)number { return number == 42 ? self : nil; }
@end

static pid_t selectedPID;
static uint32_t displayID;
static CGRect frame;
static BOOL authorized, canPost, secureInput, heldButton, failUp, switchAfterPair;
static CGEventFlags heldModifiers;
static NSMutableDictionary *focus, *hit, *endHit;
static CGPoint hitPoint, markerPoint;
static NSMutableArray *events, *moves;
static double now;
static BOOL overlay, expireOnHit, replaceHit;
static pid_t behind;
static NSArray *visibleWindows;
static int windowSamples, axReads;
static BOOL takeover, takeoverOnHit, takeoverOnDown, stopOnDown, takeoverOnAllocation;
static BOOL stopOnDrag, failDrag, replaceTrackOnAllocation;
static BOOL reduced, markerVisible, arrived, presented, currentFrame, activeGrant;
static BOOL reduceSetting, voiceOnset, early, revokeOnAllocation, failSource;
static uint64_t epoch;
double bd_now(void) { return now; }
pid_t bd_target_pid(void) { return selectedPID; }
uint32_t bd_display_id(void) { return displayID; }
int32_t bd_reduce(void) { return reduced; }
int32_t bd_preference_flags(void) { return reduceSetting ? 64 : 0; }
int32_t bd_voice_gate(int32_t mode) { assert(mode == 2); return early; }
int32_t bd_voice_input_blocked(int32_t dock) { return voiceOnset && !(early && dock); }
BOOL bd_intervention_pending(void) { return !epoch || takeover; }
uint64_t bd_intervention_epoch(void) { return epoch; }
BOOL bd_capture_active(void) { return activeGrant; }
BOOL bd_capture_current(void) { return activeGrant && currentFrame; }
BOOL bd_marker_origin(CGPoint point, CGPoint *origin) {
    assert(CGRectContainsPoint(frame, point));
    *origin = CGPointMake(-990, 155);
    return YES;
}
BOOL bd_marker_show(CGPoint point, BOOL atEnd) {
    assert(CGRectContainsPoint(frame, point));
    markerPoint = point;
    arrived = atEnd;
    markerVisible = YES;
    return YES;
}
BOOL bd_marker_ready(CGPoint point) {
    return markerVisible && arrived && presented && CGPointEqualToPoint(point, markerPoint);
}
void bd_marker_clear(void) { markerVisible = arrived = NO; }

static AXUIElementRef testRoot(void) {
    return (AXUIElementRef)CFBridgingRetain(@{@"AXFocusedUIElement": focus});
}
static void proofValueRead(AXUIElementRef element);
static AXError testAttribute(AXUIElementRef e, CFStringRef key, CFTypeRef *out) {
    ++axReads;
    NSString *name = (__bridge NSString *)key;
    if ([name isEqual:@"AXValue"]) proofValueRead(e);
    assert(![name isEqual:@"AXSelectedText"]);
    id value = ((__bridge NSDictionary *)e)[name];
    if (!value) return kAXErrorAttributeUnsupported;
    *out = CFBridgingRetain(value);
    return kAXErrorSuccess;
}
static AXError settable(AXUIElementRef e, CFStringRef key, Boolean *out) {
    assert(CFEqual(key, kAXFocusedAttribute) || CFEqual(key, kAXValueAttribute));
    *out = [((__bridge NSDictionary *)e)[@"editable"] boolValue];
    return kAXErrorSuccess;
}
static AXError testPID(AXUIElementRef e, pid_t *pid) {
    *pid = [((__bridge NSDictionary *)e)[@"PID"] intValue];
    return kAXErrorSuccess;
}
static AXError testHit(AXUIElementRef root, CGPoint p, AXUIElementRef *out) {
    hitPoint = p;
    if (expireOnHit) now = 1000;
    if (takeoverOnHit) takeover = YES;
    if (!hit) return kAXErrorNoValue;
    BOOL own = overlay && !((__bridge NSDictionary *)root)[@"bound"];
    id element = endHit && p.x == -250 ? endHit : hit;
    *out = (AXUIElementRef)CFBridgingRetain(own ? @{@"PID":@(getpid())} : element);
    return kAXErrorSuccess;
}
static NSDictionary *windowInfo(pid_t pid, CGWindowID number, int layer, double alpha) {
    return @{(__bridge NSString *)kCGWindowBounds:CFBridgingRelease(CGRectCreateDictionaryRepresentation(frame)),
             (__bridge NSString *)kCGWindowOwnerPID:@(pid), (__bridge NSString *)kCGWindowNumber:@(number),
             (__bridge NSString *)kCGWindowLayer:@(layer), (__bridge NSString *)kCGWindowAlpha:@(alpha)};
}
static CFArrayRef testWindows(CGWindowListOption option, CGWindowID relative) {
    assert(relative == kCGNullWindowID);
    if (option == (kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements)) {
        ++windowSamples;
        return (CFArrayRef)CFBridgingRetain(visibleWindows);
    }
    assert(option == kCGWindowListOptionOnScreenOnly);
    id rect = CFBridgingRelease(CGRectCreateDictionaryRepresentation(frame));
    return (CFArrayRef)CFBridgingRetain(@[
        @{(__bridge NSString *)kCGWindowBounds:rect, (__bridge NSString *)kCGWindowNumber:@42,
          (__bridge NSString *)kCGWindowOwnerPID:@(getpid())},
        @{(__bridge NSString *)kCGWindowBounds:rect, (__bridge NSString *)kCGWindowOwnerPID:@(behind)}]);
}
static BOOL testValue(AXValueRef v, void *out) {
    NSData *data = (__bridge NSData *)v;
    assert(data.length == sizeof(CGPoint));
    memcpy(out, data.bytes, data.length);
    return YES;
}

static CGEventSourceRef privateSource(CGEventSourceStateID state) {
    assert(state == kCGEventSourceStatePrivate);
    return failSource ? NULL : (CGEventSourceRef)CFBridgingRetain([@"Private" mutableCopy]);
}
static CGEventRef mockEvent(CGEventSourceRef source, CGEventType type, int code, CGPoint point) {
    assert([(__bridge NSString *)source isEqual:@"Private"]);
    if (revokeOnAllocation) early = voiceOnset = NO;
    if (takeoverOnAllocation) takeover = YES;
    if (replaceTrackOnAllocation) {
        hit = [hit mutableCopy];
        hit[@"id"] = @88;
    }
    if (failUp && (type == kCGEventLeftMouseUp || type == kCGEventKeyUp)) return NULL;
    if (failDrag && type == kCGEventLeftMouseDragged) return NULL;
    return (CGEventRef)CFBridgingRetain([@{@"type":@(type), @"code":@(code), @"x":@(point.x),
                                         @"y":@(point.y), @"flags":@1, @"source":(__bridge id)source} mutableCopy]);
}
static void location(CGEventRef e, CGPoint p) {
    ((__bridge NSMutableDictionary *)e)[@"x"] = @(p.x);
    ((__bridge NSMutableDictionary *)e)[@"y"] = @(p.y);
}
static void record(pid_t pid, CGEventRef e) {
    NSDictionary *d = (__bridge NSDictionary *)e;
    assert(pid > 0 && pid == selectedPID && [d[@"tag"] longLongValue] == BD_INPUT_TAG);
    CGEventType type = [d[@"type"] unsignedIntValue];
    if (type == kCGEventKeyDown || type == kCGEventKeyUp) assert(pid == candidate.processIdentifier);
    CGEventFlags flags = [d[@"flags"] unsignedLongLongValue];
    assert(!flags || (flags == kCGEventFlagMaskCommand && [d[@"code"] intValue] == kVK_ANSI_A));
    if (type == kCGEventMouseMoved) {
        [moves addObject:d];
        return;
    }
    [events addObject:d];
    if (type == kCGEventLeftMouseDragged && stopOnDrag) bd_control_clear();
    if (type == kCGEventLeftMouseDown || type == kCGEventKeyDown) {
        if (takeoverOnDown) takeover = YES;
        if (stopOnDown) bd_control_clear();
    }
    if (switchAfterPair && events.count == 2) workspace.frontmostApplication = studio;
    if (replaceHit && events.count == 2) {
        hit = [hit mutableCopy];
        hit[@"id"] = @75;
    }
}

#define NSWorkspace TestWorkspace
#define NSWorkspaceDidActivateApplicationNotification @"TestDidActivate"
#define NSWorkspaceApplicationKey @"TestApplication"
#define NSApp workspace
#define AXIsProcessTrusted() authorized
#define CGPreflightPostEventAccess() canPost
#define IsSecureEventInputEnabled() secureInput
#define CGEventSourceFlagsState(source) heldModifiers
#define CGEventSourceButtonState(source,button) heldButton
#define CGDisplayIsActive(d) ((d) == 7)
#define CGDisplayBounds(d) frame
#define AXUIElementCreateSystemWide() testRoot()
#define AXUIElementCreateApplication(pid) ((AXUIElementRef)CFBridgingRetain(@{@"bound":@(pid)}))
#define CGWindowListCopyWindowInfo(option,win) testWindows(option,win)
#define AXUIElementGetTypeID CFDictionaryGetTypeID
static AXError timeout(AXUIElementRef element, float seconds) {
    assert(element && seconds >= 0 && seconds <= 0.0151);
    return kAXErrorSuccess;
}
#define AXUIElementSetMessagingTimeout timeout
#define AXUIElementCopyAttributeValue testAttribute
#define AXUIElementIsAttributeSettable settable
#define AXUIElementGetPid testPID
#define AXUIElementCopyElementAtPosition(root,x,y,out) testHit(root,CGPointMake(x,y),out)
#define AXValueGetTypeID CFDataGetTypeID
#define AXValueGetValue(v,type,out) testValue(v,out)
#define CGEventSourceCreate privateSource
#define CGEventCreateKeyboardEvent(source,key,down) mockEvent(source,(down) ? kCGEventKeyDown : kCGEventKeyUp,key,CGPointZero)
#define CGEventCreateMouseEvent(source,type,p,button) mockEvent(source,type,0,p)
#define CGEventCreateScrollWheelEvent2(source,units,count,n,y,z) mockEvent(source,kCGEventScrollWheel,n,CGPointZero)
#define CGEventSetLocation location
#define CGEventSetTimestamp(e,t) (((__bridge NSMutableDictionary *)(e))[@"time"] = @(t))
#define CGEventSetFlags(e,f) (((__bridge NSMutableDictionary *)(e))[@"flags"] = @(f))
#define CGEventSetIntegerValueField(e,key,n) (((__bridge NSMutableDictionary *)(e))[(key) == kCGEventSourceUserData ? @"tag" : @"clicks"] = @(n))
#define CGEventKeyboardSetUnicodeString(e,n,s) (((__bridge NSMutableDictionary *)(e))[@"text"] = [NSString stringWithCharacters:s length:n])
#define CGEventPostToPid record
// The agent marker is independent. Fail compilation even for an unreachable
// fallback that can warp the human pointer or post session-wide input.
#pragma GCC poison CGEventPost CGWarpMouseCursorPosition CGDisplayMoveCursorToPoint CGAssociateMouseAndMouseCursorPosition
#import "../mac/Control.m"

static NSData *pointData(double x, double y) {
    CGPoint p = CGPointMake(x, y);
    return [NSData dataWithBytes:&p length:sizeof(p)];
}

static void setup(void) {
    bd_control_clear();
    workspace = [TestWorkspace new];
    workspace.notificationCenter = [NSNotificationCenter new];
    studio = [TestApp new];
    studio.processIdentifier = getpid();
    other = [TestApp new];
    selectedPID = getpid() + 1;
    candidate = [TestApp new];
    candidate.processIdentifier = selectedPID;
    candidate.bundleIdentifier = @"com.apple.TextEdit";
    candidate.localizedName = @"TextEdit";
    runningApps = @[candidate, studio];
    takeover = takeoverOnHit = takeoverOnAllocation = takeoverOnDown = stopOnDown = NO;
    stopOnDrag = failDrag = replaceTrackOnAllocation = NO;
    endHit = nil;
    epoch = 1;
    reduceSetting = voiceOnset = early = revokeOnAllocation = failSource = NO;
    reduced = presented = currentFrame = activeGrant = YES;
    markerVisible = arrived = NO;
    workspace.frontmostApplication = candidate;
    displayID = 7;
    frame = CGRectMake(-1000, 150, 1000, 500);
    id window = @{@"PID":@(selectedPID), @"AXRole":@"AXWindow", @"id":@1};
    focus = [@{@"PID":@(selectedPID), @"AXRole":@"AXTextArea", @"AXWindow":window, @"AXPosition":pointData(-800, 250),
               @"AXSize":pointData(500, 100)} mutableCopy];
    hit = [@{@"PID":@(selectedPID), @"AXRole":@"AXButton", @"AXWindow":window} mutableCopy];
    events = [NSMutableArray array];
    moves = [NSMutableArray array];
    authorized = canPost = YES;
    secureInput = heldButton = failUp = switchAfterPair = NO;
    heldModifiers = 0;
    overlay = expireOnHit = replaceHit = NO;
    now = 0;
    behind = selectedPID;
    visibleWindows = @[windowInfo(selectedPID, 11, 0, 1)];
    windowSamples = axReads = 0;
}

static int32_t dispatchPinned(int32_t kind, NSString *text) {
    NSData *data = [text dataUsingEncoding:NSUTF8StringEncoding];
    return bd_control_apply(kind, 0.25, 0.5, data.bytes, data.length, 1000);
}
static int32_t finishPinned(int32_t kind, NSString *text) {
    for (unsigned i = 0; i < 32; ++i) {
        int32_t result = dispatchPinned(kind, text);
        if (result != 2) return result;
        now += 1;
    }
    assert(0 && "Unbounded dispatch");
    return 0;
}
static int32_t apply(int32_t kind, NSString *text) {
    int32_t result = bd_control_pin(kind, 0.25, 0.5);
    if (result != 1) return result;
    return finishPinned(kind, text);
}

static void checkGuards(void) {
    setup();
    assert(apply(1,nil) == -3);
    authorized = NO;
    assert(bd_control_bind() == -2);
    authorized = YES;
    canPost = NO;
    assert(bd_control_bind() == -2);
    canPost = YES;
    for (NSString *bundle in @[@"com.apple.Terminal", @"com.apple.systempreferences", @"com.apple.Passwords",
                               @"com.agilebits.onepassword7", @"com.bitwarden.desktop", @"app.blooddrive.studio"]) {
        candidate.bundleIdentifier = bundle;
        assert(bd_control_bind() == -4);
    }
    candidate.bundleIdentifier = @"com.apple.Notes";
    workspace.frontmostApplication = other;
    assert(bd_control_bind() == -3);
    workspace.frontmostApplication = studio;
    assert(bd_control_bind() == 1 && bd_control_check() == -6 && apply(1,nil) == -6);
    workspace.frontmostApplication = candidate;
    workspace.keyWindow = @YES;
    assert(bd_control_check() == -6);
    workspace.keyWindow = nil;
    assert(bd_control_check() == 1);
    other.processIdentifier = selectedPID; // Reused PID must not authorize a new app.
    workspace.frontmostApplication = other;
    assert(apply(1,nil) == -3);
    workspace.frontmostApplication = candidate;
    candidate.terminated = YES;
    assert(apply(1,nil) == -3);
    candidate.terminated = NO;
    displayID = 8;
    assert(bd_control_check() == -3);
    displayID = 7;
    frame.size.width++;
    assert(apply(1,nil) == -3);
    frame.size.width--;
    authorized = NO;
    assert(bd_control_check() == -2 && apply(1,nil) == -2);
    authorized = YES;
    secureInput = YES;
    assert(apply(3,@"blocked") == -4);
    secureInput = NO;
    heldModifiers = kCGEventFlagMaskCommand;
    assert(apply(4,@"return") == -4);
    heldModifiers = 0;
    heldButton = YES;
    assert(apply(1,nil) == -4);
    heldButton = NO;
    focus[@"AXSubrole"] = @"AXSecureTextField";
    assert(bd_control_check() == -4 && apply(3,@"blocked") == -4);
    [focus removeObjectForKey:@"AXSubrole"];
    focus[@"AXProtectedContent"] = @YES;
    assert(bd_control_check() == -4 && apply(3,@"blocked") == -4);
    [focus removeObjectForKey:@"AXProtectedContent"];
    hit[@"AXSubrole"] = @"AXSecureTextField";
    assert(apply(1,nil) == -4);
    [hit removeObjectForKey:@"AXSubrole"];
    hit[@"PID"] = @(selectedPID + 2);
    assert(apply(1,nil) == -3 && apply(7,nil) == -3);
    focus[@"AXPosition"] = pointData(100, 200);
    assert(bd_control_check() == -3 && apply(4,@"space") == -3);
    focus[@"AXRole"] = @"AXButton";
    assert(apply(3,@"blocked") == -4);
    bd_control_clear();
    assert(apply(1,nil) == -3 && !events.count);
}

static void checkActions(void) {
    setup();
    assert(bd_control_bind() == 1);
    assert(bd_control_pin(1, 1, 1) == 1 && bd_control_apply(1, 1, 1, NULL, 0, 1000) == 2);
    assert(!events.count && moves.count == 1 && markerVisible && arrived);
    assert(bd_control_apply(1, 1, 1, NULL, 0, 1000) == 1 && !markerVisible);
    assert(events.count == 2 && hitPoint.x == -1 && hitPoint.y == 649);
    assert([events[0][@"type"] intValue] == kCGEventLeftMouseDown);
    assert([events[1][@"type"] intValue] == kCGEventLeftMouseUp);
    [events removeAllObjects];
    assert(apply(2,nil) == 1 && events.count == 4);
    assert(hitPoint.x == -750 && hitPoint.y == 400);
    assert([events[0][@"clicks"] intValue] == 1 && [events[3][@"clicks"] intValue] == 2);
    [events removeAllObjects];
    assert(apply(5,nil) == 1 && apply(6,nil) == 1 && apply(7,nil) == 1);
    assert(events.count == 2 && moves.count == 5 && [events[0][@"code"] intValue] == 3 && [events[1][@"code"] intValue] == -3);
    assert([events[0][@"x"] doubleValue] == -750 && [events[1][@"y"] doubleValue] == 400);
    assert(CGPointEqualToPoint(markerPoint, hitPoint));
    [events removeAllObjects];
    for (NSString *key in @[@"return",@"tab",@"escape",@"space",@"left",@"right",@"up",@"down",@"backspace"])
        assert(apply(4,key) == 1);
    assert(events.count == 18 && [events[0][@"code"] intValue] == kVK_Return);
    [events removeAllObjects];
    NSString *input = @"Unicode test ‒ 👩🏽‍💻 Résumé こんにちは";
    assert(apply(3,input) == 1);
    NSMutableString *joined = [NSMutableString string];
    for (NSDictionary *entry in events) {
        if ([entry[@"type"] intValue] == kCGEventKeyDown) [joined appendString:entry[@"text"]];
    }
    assert([joined isEqual:input]);
    [events removeAllObjects];
    switchAfterPair = YES;
    assert(apply(3,input) == -3 && events.count == 2);
}

static void checkInvalid(void) {
    setup();
    assert(bd_control_bind() == 1);
    assert(apply(0,nil) == -5 && apply(8,nil) == -5 && apply(1,@"unexpected") == -5);
    assert(bd_control_apply(1,NAN,0,NULL,0,1000) == -5 && bd_control_apply(2,0,1.1,NULL,0,1000) == -5);
    assert(apply(4,@"Return") == -5 && apply(4,@"cmd+v") == -5 && apply(4,@"delete") == -5);
    assert(apply(3,@"") == -5 && apply(3,@"A\nB") == -5 && apply(3,@"A\tB") == -5);
    assert(apply(3,@"A\u202eB") == -5 && apply(3,@"\uf708") == -5);
    assert(apply(3,[@"a" stringByPaddingToLength:301 withString:@"b" startingAtIndex:0]) == -5);
    const uint8_t invalid[] = {0xff, 0x80};
    assert(bd_control_pin(3,0,0) == 1 && bd_control_apply(3,0,0,invalid,sizeof(invalid),1000) == -5);
    failUp = YES;
    assert(apply(1,nil) == -5 && apply(4,@"return") == -5);
    assert(!events.count);
}

static void checkPins(void) {
    setup();
    assert(bd_control_bind() == 1);
    assert(dispatchPinned(1,nil) == -3); // No review.
    assert(bd_control_pin(1,0.25,0.5) == 1);
    hit = [hit mutableCopy];
    hit[@"id"] = @2;
    assert(dispatchPinned(1,nil) == -3);
    assert(bd_control_pin(1,0.25,0.5) == 1);
    hit[@"AXWindow"] = @{@"PID":@(selectedPID), @"id":@42};
    assert(dispatchPinned(1,nil) == -3);
    assert(bd_control_pin(3,0.25,0.5) == 1);
    focus = [focus mutableCopy];
    focus[@"id"] = @3;
    assert(dispatchPinned(3,@"a") == -3);
    assert(bd_control_pin(3,0.25,0.5) == 1);
    focus[@"AXRole"] = @"AXTextField";
    assert(dispatchPinned(3,@"a") == -3);
    assert(bd_control_pin(4,0.25,0.5) == 1);
    focus[@"AXWindow"] = @{@"PID":@(selectedPID), @"id":@42};
    assert(dispatchPinned(4,@"tab") == -3 && !events.count);
    assert(bd_control_pin(1,0.25,0.5) == 1);
    assert(bd_control_apply(1,0.1,0.5,NULL,0,1000) == -3 && dispatchPinned(1,nil) == -3);
    overlay = YES;
    assert(bd_control_pin(1,0.25,0.5) == -3); // Interactive bar.
    workspace.ignoresMouseEvents = YES;
    behind = selectedPID + 1;
    assert(bd_control_pin(1,0.25,0.5) == -3); // Other app below the ink.
    behind = selectedPID;
    assert(bd_control_pin(1,0.25,0.5) == 1);
    expireOnHit = YES;
    assert(dispatchPinned(1,nil) == -5 && !events.count);
    expireOnHit = NO;
    now = 1;
    assert(bd_control_pin(1,0.25,0.5) == 1);
    workspace.frontmostApplication = studio;
    assert(dispatchPinned(1,nil) == -6 && !events.count);
    workspace.frontmostApplication = candidate;
    assert(finishPinned(1,nil) == 1 && events.count == 2);
    assert(dispatchPinned(1,nil) == -3 && events.count == 2);

    NSString *longText = @"more than sixteen characters";
    assert(bd_control_pin(3,0.25,0.5) == 1);
    assert(dispatchPinned(3,longText) == 2 && events.count == 4);
    assert(dispatchPinned(3,@"different") == -3 && events.count == 4);
    assert(bd_control_pin(3,0.25,0.5) == 1);
    assert(dispatchPinned(3,longText) == 2 && events.count == 6);
    focus = [focus mutableCopy];
    focus[@"id"] = @4;
    assert(dispatchPinned(3,longText) == -3 && events.count == 6);
    assert(bd_control_pin(3,0.25,0.5) == 1);
    assert(dispatchPinned(3,longText) == 2 && events.count == 8);
    bd_control_clear();
    assert(dispatchPinned(3,longText) == -3 && events.count == 8);
}

static void checkBrowserAndRetries(void) {
    setup();
    candidate.bundleIdentifier = @"com.apple.Safari";
    assert(bd_control_bind() == 1);
    NSDictionary *window = @{@"PID":@(selectedPID), @"AXPosition":pointData(-900, 200),
                             @"AXSize":pointData(800, 400), @"AXRole":@"AXWindow"};
    [focus removeObjectForKey:@"AXPosition"];
    [focus removeObjectForKey:@"AXWindow"];
    focus[@"AXTopLevelUIElement"] = window;
    assert(bd_control_check() == 1 && bd_control_pin(3,0.25,0.5) == 1);
    NSString *text = @"this needs more than one event pair";
    assert(dispatchPinned(3,text) == 2 && events.count == 2);
    workspace.frontmostApplication = studio;
    assert(bd_control_check() == -3 && dispatchPinned(3,text) == -3);
    workspace.frontmostApplication = candidate;
    assert(dispatchPinned(3,text) == -3 && events.count == 2);
    [events removeAllObjects];
    assert(bd_control_pin(3,0.25,0.5) == 1 && dispatchPinned(3,text) == 2);
    NSData *data = [text dataUsingEncoding:NSUTF8StringEncoding];
    assert(bd_control_apply(3,0.25,0.5,data.bytes,data.length,1100) == -3);
    assert(events.count == 2 && dispatchPinned(3,text) == -3);
    [events removeAllObjects];
    NSString *full = [@"a" stringByPaddingToLength:300 withString:@"b" startingAtIndex:0];
    assert(apply(3,full) == 1 && events.count == 38);
    [events removeAllObjects];
    replaceHit = YES;
    assert(apply(2,nil) == -3 && events.count == 2);
    assert(dispatchPinned(2,nil) == -3);
}

static TestApp *newApp(NSString *name, int offset) {
    TestApp *app = [TestApp new];
    app.localizedName = name;
    app.processIdentifier = getpid() + offset;
    app.bundleIdentifier = [NSString stringWithFormat:@"test.app.%d", offset];
    return app;
}

static void didActivate(TestApp *app) {
    workspace.frontmostApplication = app;
    selectedPID = app.processIdentifier;
    [workspace.notificationCenter postNotificationName:NSWorkspaceDidActivateApplicationNotification
        object:nil userInfo:@{NSWorkspaceApplicationKey:app}];
}

static void checkWindowFocus(void) {
    setup();
    assert(bd_control_focus() == 0 && !windowSamples && !axReads);
    assert(bd_control_bind() == 1 && !windowSamples);
    visibleWindows = @[];
    assert(bd_control_focus() == 0 && !axReads);
    NSDictionary *first = windowInfo(selectedPID, 11, 0, 1), *second = windowInfo(selectedPID, 12, 0, 1);
    visibleWindows = @[windowInfo(getpid(), 42, 0, 1), windowInfo(selectedPID, 43, 3, 1),
                       windowInfo(selectedPID, 44, 0, 0), first, second];
    assert(bd_control_check() == 1);
    int samples = windowSamples, reads = axReads;
    for (now = 0; now < 150; ++now) assert(bd_control_focus() == 1);
    assert(windowSamples == samples && axReads == reads);
    visibleWindows = @[first, second];
    assert(bd_control_focus() == 1 && windowSamples == samples + 1);
    workspace.frontmostApplication = studio;
    assert(bd_control_focus() == 0);
    workspace.frontmostApplication = candidate;
    workspace.keyWindow = @YES;
    assert(bd_control_focus() == 0);
    workspace.keyWindow = nil;
    assert(bd_control_focus() == 1);
    visibleWindows = nil; // WindowServer unavailable, not evidence of a closure.
    now += 150;
    assert(bd_control_focus() == 0);
    visibleWindows = @[second, first]; // Same app, same frame, different document.
    now += 150;
    assert(bd_control_focus() == -1 && axReads == reads);
    visibleWindows = @[first];
    assert(bd_control_focus() == -1 && bd_control_check() == -3);
    bd_control_clear();
    assert(bd_control_focus() == 0);

    setup();
    assert(bd_control_bind() == 1 && bd_control_check() == 1);
    visibleWindows = @[];
    now += 150;
    assert(bd_control_focus() == -1 && bd_control_check() == -3);
    setup();
    assert(bd_control_bind() == 1 && bd_control_check() == 1);
    visibleWindows = @[second];
    assert(bd_control_check() == -3); // A capture check bypasses the polling cache.
    setup();
    assert(bd_control_bind() == 1 && bd_control_check() == 1);
    assert(bd_control_pin(1,0.25,0.5) == 1);
    visibleWindows = @[second];
    assert(dispatchPinned(1,nil) == -3 && !events.count); // Changed during review.

    setup();
    assert(bd_control_bind() == 1 && bd_control_check() == 1);
    workspace.frontmostApplication = nil;
    assert(bd_control_focus() == 0);
    workspace.frontmostApplication = newApp(@"Replacement", 1); // Reused PID.
    assert(bd_control_focus() == -1);
    setup();
    assert(bd_control_bind() == 1 && bd_control_check() == 1);
    didActivate(newApp(@"Manual", 3));
    didActivate(candidate);
    assert(bd_control_focus() == -1 && bd_control_check() == -3);
    setup();
    assert(bd_control_bind() == 1 && bd_control_check() == 1);
    candidate.terminated = YES;
    assert(bd_control_focus() == -1 && !events.count);
}

static NSString *appNames(void) {
    int32_t n = bd_apps_length();
    assert(n >= 0 && n < 1000 && bd_apps_byte(-1) == -1 && bd_apps_byte(n) == -1);
    NSMutableData *bytes = [NSMutableData dataWithLength:n];
    for (int i = 0; i < n; ++i) ((uint8_t *)bytes.mutableBytes)[i] = bd_apps_byte(i);
    return [[NSString alloc] initWithData:bytes encoding:NSUTF8StringEncoding];
}

static TestApp *approveNotes(void) {
    setup();
    TestApp *notes = newApp(@"Notes", 2);
    runningApps = @[candidate, notes];
    assert(bd_control_bind() == 1 && bd_control_candidates().count == 1);
    assert(bd_control_authorize(@[notes]) == 1);
    assert([appNames() isEqual:@"1. TextEdit\n2. Notes"]);
    return notes;
}

static void checkScope(void) {
    setup();
    TestApp *zulu = newApp(@"Zulu", 2), *abc = newApp(@"ABC", 3);
    TestApp *shell = newApp(@"Terminal", 4), *hidden = newApp(@"Hidden", 5);
    hidden.hidden = YES;
    runningApps = @[studio, candidate, zulu, shell, abc, hidden, newApp(@"App\n3. Spoof", 6),
                    newApp(@"\u202eSpoof", 7)];
    assert(bd_control_bind() == 1 && !bd_apps_length());
    NSArray *choices = bd_control_candidates();
    assert(choices.count == 2 && choices[0] == abc && choices[1] == zulu);
    assert(bd_control_auto_pin(7, 0.25, 0.5, NULL, 0) < 0);
    assert(bd_control_authorize(@[shell]) < 0 && bd_control_authorize(@[candidate]) < 0);
    assert(bd_control_authorize(@[abc, abc]) < 0 && bd_control_authorize(@[newApp(@"ABC", 3)]) < 0);
    assert(bd_control_authorize(@[abc, zulu, abc, zulu, abc]) < 0);
    assert(!bd_apps_length() && bd_control_authorize(@[]) == 1);
    assert([appNames() isEqual:@"1. TextEdit"] && bd_control_authorize(@[abc]) < 0);
    bd_control_clear();
    assert(!bd_apps_length() && !bd_control_candidates().count);
    TestApp *notes = newApp(@"Notes", 8), *book = newApp(@"Résumé", 9);
    runningApps = @[candidate, zulu, abc, notes, book];
    assert(bd_control_bind() == 1 && bd_control_candidates().count == 4);
    assert(bd_control_authorize(@[abc, notes, book, zulu]) == 1);
    assert([appNames() isEqual:@"1. TextEdit\n2. ABC\n3. Notes\n4. Résumé\n5. Zulu"]);
    // A manual switch to an approved app is still a takeover, even if
    // the user returns to the original window before the next poll.
    didActivate(zulu);
    didActivate(candidate);
    assert(bd_control_focus() == -1 && bd_control_check() == -3);
    assert(!events.count && !moves.count);
}

static int32_t crossPin(int kind) {
    return bd_control_auto_pin(kind, 0.25, 0.5, NULL, 0);
}

static int32_t singlePin(int kind) {
    return bd_control_navigate(kind, 0.25, 0.5);
}

static void checkAutomatic(int32_t (*automaticPin)(int)) {
    assert(automaticPin(1) == 0 && dispatchPinned(1, nil) == -3); // Ordinary button.
    assert(automaticPin(2) == 0);
    assert(!events.count && !moves.count);
    hit[@"AXRole"] = @"AXSlider";
    assert(automaticPin(5) == 0);
    hit[@"AXRole"] = @"AXScrollArea";
    assert(automaticPin(5) == 1 && finishPinned(5, nil) == 1);
    assert(automaticPin(6) == 1 && finishPinned(6, nil) == 1);
    assert(automaticPin(7) == 1 && finishPinned(7, nil) == 1 && events.count == 2 && moves.count == 3);
    hit[@"AXRole"] = @"AXTextField";
    hit[@"AXEnabled"] = @YES;
    hit[@"AXPosition"] = pointData(-850, 385);
    hit[@"AXSize"] = pointData(200, 30);
    assert(automaticPin(1) == 0); // No evidence it is editable.
    hit[@"editable"] = @YES;
    hit[@"AXPosition"] = pointData(-752, 385);
    assert(automaticPin(1) == 0); // Could be a button on the edge.
    hit[@"AXPosition"] = pointData(-850, 385);
    assert(automaticPin(1) == 1 && finishPinned(1, nil) == 1 && events.count == 4);
    assert(automaticPin(1) == 1);
    hit[@"editable"] = @NO;
    assert(dispatchPinned(1, nil) == -3 && events.count == 4);
    hit[@"AXSubrole"] = @"AXSecureTextField";
    assert(automaticPin(1) == -4);
    [hit removeObjectForKey:@"AXSubrole"];
    hit[@"AXRole"] = @"AXRadioButton";
    assert(automaticPin(1) == 0);
    NSMutableDictionary *group = [@{@"PID":@(selectedPID), @"AXRole":@"AXTabGroup"} mutableCopy];
    hit[@"AXParent"] = group;
    assert(automaticPin(1) == 0);
    group[@"AXTabs"] = @[hit];
    assert(automaticPin(1) == 1 && finishPinned(1, nil) == 1 && moves.count == 5);
    assert(events.count == 6);
    for (NSUInteger i = 2; i < 6; i += 2) {
        assert([events[i][@"type"] intValue] == kCGEventLeftMouseDown);
        assert([events[i + 1][@"type"] intValue] == kCGEventLeftMouseUp);
    }
    [group removeObjectForKey:@"AXTabs"];
    assert(automaticPin(7) == 1);
    bd_control_clear();
    assert(dispatchPinned(7, nil) == -3 && !bd_apps_length());
}

static void checkNavigationGrants(void) {
    approveNotes();
    assert(!bd_control_enable_navigation() && singlePin(7) == -3);
    assert(bd_control_auto_pin(3, 0.25, 0.5, (const uint8_t *)"text", 4) == 0);
    assert(bd_control_auto_pin(4, 0.25, 0.5, (const uint8_t *)"return", 6) == 0);
    checkAutomatic(crossPin);

    setup();
    assert(!bd_control_enable_navigation() && singlePin(7) == -3);
    assert(bd_control_bind() == 1 && singlePin(7) == -3); // Binding grants no navigation.
    workspace.frontmostApplication = other;
    assert(!bd_control_enable_navigation());
    workspace.frontmostApplication = studio;
    authorized = NO;
    assert(!bd_control_enable_navigation());
    authorized = YES;
    displayID = 8;
    assert(!bd_control_enable_navigation());
    displayID = 7;
    assert(bd_control_enable_navigation() == 1 && singlePin(7) == -6);
    workspace.frontmostApplication = candidate;
    assert(!bd_control_enable_navigation() && !bd_apps_length());
    assert(!bd_control_candidates().count && bd_control_authorize(@[]) < 0);
    assert(crossPin(7) == -3);
    assert(bd_control_navigate(7, NAN, 0.5) == -5 && singlePin(8) == -5);
    assert(singlePin(7) == 1 && singlePin(3) == 0 && dispatchPinned(7,nil) == -3);
    assert(singlePin(4) == 0 && dispatchPinned(4,@"return") == -3);
    checkAutomatic(singlePin);
    assert(singlePin(7) == -3 && bd_control_bind() == 1 && singlePin(7) == -3);
    assert(bd_control_enable_navigation() == 1 && singlePin(7) == 1);
    assert(bd_control_bind() == 1 && dispatchPinned(7,nil) == -3 && singlePin(7) == -3);
    setup();
    assert(bd_control_bind() == 1 && bd_control_enable_navigation() == 1 && singlePin(7) == 1);
    didActivate(newApp(@"Manual", 3));
    didActivate(candidate);
    assert(dispatchPinned(7,nil) == -3 && singlePin(7) == -3 && !events.count);
}

static BOOL guardTarget(void) { return bd_visible_guard(selectedPID, 1000); }

static void checkVisibleInput(void) {
    setup();
    CGPoint point = CGPointMake(-730, 320);
    assert(!bd_visible_move(point) && !bd_visible_return());
    assert(!bd_visible_guard(0, 1000) && !bd_visible_guard(-1, 1000));
    assert(!bd_visible_guard(getpid(), 1000) && !bd_visible_guard(selectedPID, INFINITY));
    assert(!bd_visible_guard(selectedPID, now));
    authorized = NO;
    assert(bd_visible_access() == BD_VISIBLE_PERMISSION && !guardTarget());
    authorized = YES;
    canPost = NO;
    assert(bd_visible_access() == BD_VISIBLE_POST_DENIED && !guardTarget());
    canPost = YES;
    secureInput = YES;
    assert(bd_visible_access() == BD_VISIBLE_SECURE_INPUT && !guardTarget());
    secureInput = NO;
    assert(bd_visible_access() == BD_VISIBLE_COMPLETE);
    epoch = 0;
    assert(!guardTarget());
    ++epoch;
    assert(guardTarget());
    ++epoch;
    assert(!bd_visible_type(@"old approval"));
    assert(guardTarget());
    bd_control_clear();
    assert(!bd_visible_return());
    assert(guardTarget());
    displayID = 0; // Urgent event wins after external AX reads.
    assert(!bd_visible_move(point));
    displayID = 7;
    assert(guardTarget());
    now = 1000;
    assert(!bd_visible_type(@"expired"));
    now = 0;
    assert(guardTarget() && !bd_visible_move(CGPointMake(NAN, 0)));
    assert(guardTarget() && !bd_visible_move(CGPointZero));
    assert(guardTarget());
    voiceOnset = YES;
    assert(!bd_visible_return());
    voiceOnset = NO;
    assert(guardTarget() && !bd_visible_click(point));
    assert(!events.count && !moves.count);
    assert(guardTarget() && bd_visible_move(point) && !bd_visible_move(point));
    assert(moves.count == 1 && [moves[0][@"x"] doubleValue] == point.x && [moves[0][@"y"] doubleValue] == point.y);
    assert(bd_marker_show(point, YES));
    assert(guardTarget() && !bd_visible_click(CGPointMake(-731, 320)));
    assert(guardTarget() && bd_visible_click(point) && !bd_visible_click(point));
    assert(events.count == 2 && [events[0][@"type"] intValue] == kCGEventLeftMouseDown &&
           [events[1][@"type"] intValue] == kCGEventLeftMouseUp);
    [events removeAllObjects];
    assert(guardTarget() && bd_visible_select_all());
    assert([events[0][@"flags"] unsignedLongLongValue] == kCGEventFlagMaskCommand);
    assert([events[1][@"type"] intValue] == kCGEventKeyUp);
    NSString *literal = @"123456789012345👩🏽‍💻 cafe\u0301";
    NSArray *chunks = bd_visible_chunks(literal);
    assert(chunks.count == 2 && [chunks[0] isEqual:@"123456789012345"]);
    assert([[chunks componentsJoinedByString:@""] isEqual:literal]);
    NSString *oversized = [@"x" stringByPaddingToLength:18 withString:@"\u0301" startingAtIndex:0];
    for (NSString *bad in @[@"", @"\n", @"a\u202eb", @"\uf700", oversized]) {
        assert(!bd_visible_chunks(bad));
        assert(guardTarget() && !bd_visible_type(bad) && !bd_visible_return());
    }
    assert(guardTarget() && !bd_visible_type(literal));
    assert(guardTarget() && bd_visible_type(chunks[0]));
    assert([events[2][@"text"] isEqual:chunks[0]] && [events[3][@"text"] isEqual:chunks[0]]);
    assert(guardTarget());
    workspace.frontmostApplication = studio;
    assert(!bd_visible_type(chunks[1]) && !guardTarget());
    workspace.frontmostApplication = candidate;
    assert(guardTarget());
    runningApps = @[newApp(@"Replacement", 1)];
    assert(!bd_visible_return() && events.count == 4);

    setup();
    TestApp *dock = newApp(@"Dock", 2);
    dock.bundleIdentifier = @"com.apple.dock";
    dock.bundleURL = [NSURL fileURLWithPath:@"/System/Library/CoreServices/Dock.app"];
    dock.activationPolicy = NSApplicationActivationPolicyAccessory;
    runningApps = @[candidate, dock];
    selectedPID = dock.processIdentifier;
    assert(guardTarget() && !bd_visible_select_all());
    assert(guardTarget() && !bd_visible_type(@"No"));
    assert(guardTarget() && !bd_visible_return());
    assert(bd_marker_show(point, YES));
    assert(guardTarget() && bd_visible_move(point));
    assert(guardTarget() && bd_visible_click(point));
    assert(moves.count == 1 && events.count == 2);
}

static void checkEarlyFence(void) {
    setup();
    CGPoint point = CGPointMake(-730, 320);
    assert(guardTarget());
    voiceOnset = early = YES;
    // A pending key, a non-Dock window and approved general control never
    // inherit permission intended for the visible launch.
    assert(!bd_visible_return() && !guardTarget() && !events.count);
    assert(bd_control_bind() == 1 && bd_control_pin(1, 0.25, 0.5) == 1);
    assert(dispatchPinned(1, nil) < 0 && !moves.count && !markerVisible);
    bd_control_clear();
    TestApp *dock = newApp(@"Dock", 2);
    dock.bundleIdentifier = @"com.apple.dock";
    dock.bundleURL = [NSURL fileURLWithPath:@"/Fixtures/Dock.app"];
    runningApps = @[candidate, dock];
    selectedPID = dock.processIdentifier;
    assert(!guardTarget());
    dock.bundleURL = [NSURL fileURLWithPath:@"/System/Library/CoreServices/Dock.app"];
    early = NO;
    assert(!guardTarget());
    early = YES;
    assert(guardTarget() && !bd_visible_type(@"No"));
    assert(guardTarget() && !bd_visible_return());
    assert(guardTarget() && !bd_visible_select_all());
    failSource = YES;
    assert(guardTarget() && !bd_visible_move(point) && !moves.count);
    failSource = NO;
    assert(guardTarget() && bd_visible_move(point) && bd_marker_show(point, YES));
    assert(guardTarget());
    dock.bundleIdentifier = @"fixture.Replacement";
    workspace.frontmostApplication = dock;
    assert(!bd_visible_click(point) && !events.count);
    dock.bundleIdentifier = @"com.apple.dock";
    workspace.frontmostApplication = candidate;
    assert(guardTarget());
    early = NO;
    assert(!bd_visible_click(point) && !events.count); // A changed partial.
    early = YES;
    assert(guardTarget());
    revokeOnAllocation = YES; // A Stop also drops the speech signal.
    assert(!bd_visible_click(point) && !events.count);
    revokeOnAllocation = NO;
    early = voiceOnset = YES;
    assert(guardTarget());
    takeoverOnAllocation = YES;
    assert(!bd_visible_click(point) && !events.count);
    takeoverOnAllocation = takeover = NO;
    ++epoch;
    assert(guardTarget() && bd_visible_click(point));
    assert(!bd_visible_click(point) && moves.count == 1 && events.count == 2);
    puts("PASS  Early Dock-only hover and click, private event sources, retraction, Stop and takeover");
}

static void checkDeliveryFence(void) {
    setup();
    assert(bd_control_bind() == 1 && bd_control_check() == 1);
    assert(bd_control_pin(1, 0.25, 0.5) == 1);
    reduced = presented = NO;
    assert(dispatchPinned(1, nil) == 2 && !markerVisible && !moves.count);
    now = 90;
    assert(dispatchPinned(1, nil) == 2 && markerVisible && !arrived && !moves.count);
    assert(markerPoint.x > -990 && markerPoint.x < -750 && markerPoint.y > 155 && markerPoint.y < 400);
    now = 180;
    assert(dispatchPinned(1, nil) == 2 && arrived && moves.count == 1 && !events.count);
    now = 500;
    assert(dispatchPinned(1, nil) == 2 && !events.count); // A timer cannot establish presentation.
    presented = YES;
    takeoverOnHit = YES;
    assert(dispatchPinned(1, nil) < 0 && !events.count && moves.count == 1 && !markerVisible);
    takeoverOnHit = takeover = NO;
    assert(dispatchPinned(1, nil) < 0); // A fresh pin is mandatory.
    assert(bd_control_pin(1, 0.25, 0.5) == 1 && dispatchPinned(1, nil) == 2);
    now += 70;
    assert(dispatchPinned(1, nil) == 2 && markerVisible && !arrived);
    bd_control_clear();
    assert(dispatchPinned(1, nil) < 0 && !events.count && moves.count == 1 && !markerVisible);

    setup();
    assert(bd_control_bind() == 1 && bd_control_check() == 1);
    focus = [focus mutableCopy];
    focus[@"id"] = @99; // Same PID and window, different element during inference.
    assert(bd_control_pin(3, 0.25, 0.5) < 0 && !events.count);
    setup();
    assert(bd_control_bind() == 1 && bd_control_pin(1, 0.25, 0.5) == 1);
    assert(dispatchPinned(1, nil) == 2 && markerVisible && arrived);
    currentFrame = NO;
    assert(dispatchPinned(1, nil) < 0 && !events.count && !markerVisible);
    assert(bd_control_pin(1, 0.25, 0.5) < 0);
    currentFrame = YES;
    assert(bd_control_pin(1, 0.25, 0.5) == 1 && dispatchPinned(1, nil) == 2);
    hit = [hit mutableCopy];
    hit[@"id"] = @2; // Hover replaced the original element.
    assert(dispatchPinned(1, nil) < 0 && !events.count && !markerVisible);
    assert(bd_control_pin(1, 0.25, 0.5) == 1 && dispatchPinned(1, nil) == 2);
    takeoverOnAllocation = YES;
    assert(dispatchPinned(1, nil) < 0 && !events.count && !markerVisible);

    setup();
    assert(bd_control_bind() == 1 && bd_control_pin(2, 0.25, 0.5) == 1);
    reduced = NO;
    reduceSetting = YES;
    assert(dispatchPinned(2, nil) == 2 && arrived && moves.count == 1 && !events.count);
    takeoverOnDown = YES;
    assert(finishPinned(2, nil) < 0 && events.count == 2 && !markerVisible);
    assert([events[1][@"type"] intValue] == kCGEventLeftMouseUp);
    setup();
    assert(bd_control_bind() == 1 && bd_control_pin(3, 0.25, 0.5) == 1);
    NSString *longText = @"An action with more than sixteen units";
    assert(dispatchPinned(3, longText) == 2);
    activeGrant = NO;
    assert(dispatchPinned(3, longText) < 0 && events.count == 2);
    setup();
    assert(bd_control_bind() == 1 && bd_control_pin(3, 0.25, 0.5) == 1);
    assert(dispatchPinned(3, longText) == 2);
    takeover = YES;
    assert(dispatchPinned(3, longText) < 0 && events.count == 2);
    setup();
    assert(guardTarget());
    stopOnDown = YES;
    assert(bd_visible_return() && events.count == 2);
    assert([events[1][@"type"] intValue] == kCGEventKeyUp && [events[1][@"code"] intValue] == kVK_Return);
    assert(!bd_visible_return() && events.count == 2);
}

#import "ControlProofQA.h"
#import "DragInputQA.h"

int main(void) {
    @autoreleasepool {
        checkGuards();
        checkActions();
        checkInvalid();
        checkPins();
        checkBrowserAndRetries();
        checkWindowFocus();
        checkScope();
        checkNavigationGrants();
        checkVisibleInput();
        checkEarlyFence();
        checkDeliveryFence();
        checkProof();
        checkDrags();
        puts("PASS  Cached foreground polling, window replacement and closure, activation and review without AX polling");
        puts("PASS  Separate single-app and cross-app grants, manual takeover and automatic navigation with synthetic targets");
        puts("PASS  Offline AX pinning, overlay hits, focus, restrictions, deadlines, pointer events, keys and typing ticks");
        puts("PASS  Independent marker glide, presentation, fresh hit and PID-only tagged hover, click and literal keys");
        puts("PASS  Takeover and Stop during movement, AX, allocation, press and typing with matching releases");
    }
}
