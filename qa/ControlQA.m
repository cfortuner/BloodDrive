// Synthetic accessibility tree and event sink. No desktop, trust checks, real
// input or AppKit process management may be linked into this test.
#import "../mac/Drive.h"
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
@property NSApplicationActivationPolicy activationPolicy;
@end
static TestApp *candidate, *studio, *other;
@implementation TestApp
+ (TestApp *)runningApplicationWithProcessIdentifier:(pid_t)pid {
    return candidate.processIdentifier == pid ? candidate : nil;
}
@end
@interface TestWorkspace : NSObject
@property TestApp *frontmostApplication;
@property id keyWindow;
@property BOOL ignoresMouseEvents;
@end
static TestWorkspace *workspace;
@implementation TestWorkspace
+ (TestWorkspace *)sharedWorkspace { return workspace; }
- (TestWorkspace *)windowWithWindowNumber:(NSInteger)number { return number == 42 ? self : nil; }
@end

static pid_t selectedPID;
static uint32_t displayID;
static CGRect frame;
static BOOL authorized, canPost, secureInput, heldButton, failUp, switchAfterPair;
static CGEventFlags heldModifiers;
static NSMutableDictionary *focus, *hit;
static CGPoint hitPoint, moved;
static NSMutableArray *events;
static double now;
static BOOL overlay, expireOnHit, replaceHit;
static pid_t behind;
double bd_now(void) { return now; }
pid_t bd_target_pid(void) { return selectedPID; }
uint32_t bd_display_id(void) { return displayID; }

static AXUIElementRef testRoot(void) {
    return (AXUIElementRef)CFBridgingRetain(@{@"AXFocusedUIElement": focus});
}
static AXError testAttribute(AXUIElementRef e, CFStringRef key, CFTypeRef *out) {
    NSString *name = (__bridge NSString *)key;
    assert(![name isEqual:@"AXValue"] && ![name isEqual:@"AXSelectedText"]);
    id value = ((__bridge NSDictionary *)e)[name];
    if (!value) return kAXErrorAttributeUnsupported;
    *out = CFBridgingRetain(value);
    return kAXErrorSuccess;
}
static AXError testPID(AXUIElementRef e, pid_t *pid) {
    *pid = [((__bridge NSDictionary *)e)[@"PID"] intValue];
    return kAXErrorSuccess;
}
static AXError testHit(AXUIElementRef root, CGPoint p, AXUIElementRef *out) {
    hitPoint = p;
    if (expireOnHit) now = 1000;
    if (!hit) return kAXErrorNoValue;
    BOOL own = overlay && !((__bridge NSDictionary *)root)[@"bound"];
    *out = (AXUIElementRef)CFBridgingRetain(own ? @{@"PID":@(getpid())} : hit);
    return kAXErrorSuccess;
}
static CFArrayRef testWindows(void) {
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

static CGEventRef mockEvent(CGEventType type, int code, CGPoint point) {
    if (failUp && (type == kCGEventLeftMouseUp || type == kCGEventKeyUp)) return NULL;
    return (CGEventRef)CFBridgingRetain([@{@"type":@(type), @"code":@(code), @"x":@(point.x),
                                         @"y":@(point.y), @"flags":@1} mutableCopy]);
}
static void location(CGEventRef e, CGPoint p) {
    ((__bridge NSMutableDictionary *)e)[@"x"] = @(p.x);
    ((__bridge NSMutableDictionary *)e)[@"y"] = @(p.y);
}
static void record(pid_t pid, CGEventRef e) {
    NSDictionary *d = (__bridge NSDictionary *)e;
    assert(pid == candidate.processIdentifier && [d[@"flags"] isEqual:@0]);
    [events addObject:d];
    if (switchAfterPair && events.count == 2) workspace.frontmostApplication = studio;
    if (replaceHit && events.count == 2) {
        hit = [hit mutableCopy];
        hit[@"id"] = @75;
    }
}

#define NSRunningApplication TestApp
#define NSWorkspace TestWorkspace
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
#define CGWindowListCopyWindowInfo(option,win) testWindows()
#define AXUIElementGetTypeID CFDictionaryGetTypeID
#define AXUIElementSetMessagingTimeout(e,t) ((void)0)
#define AXUIElementCopyAttributeValue testAttribute
#define AXUIElementGetPid testPID
#define AXUIElementCopyElementAtPosition(root,x,y,out) testHit(root,CGPointMake(x,y),out)
#define AXValueGetTypeID CFDataGetTypeID
#define AXValueGetValue(v,type,out) testValue(v,out)
#define CGEventCreateKeyboardEvent(source,key,down) mockEvent((down) ? kCGEventKeyDown : kCGEventKeyUp,key,CGPointZero)
#define CGEventCreateMouseEvent(source,type,p,button) mockEvent(type,0,p)
#define CGEventCreateScrollWheelEvent2(source,units,count,n,y,z) mockEvent(kCGEventScrollWheel,n,CGPointZero)
#define CGEventSetLocation location
#define CGEventSetFlags(e,f) (((__bridge NSMutableDictionary *)(e))[@"flags"] = @(f))
#define CGEventSetIntegerValueField(e,key,n) (((__bridge NSMutableDictionary *)(e))[@"clicks"] = @(n))
#define CGEventKeyboardSetUnicodeString(e,n,s) (((__bridge NSMutableDictionary *)(e))[@"text"] = [NSString stringWithCharacters:s length:n])
#define CGEventPostToPid record
#define CGWarpMouseCursorPosition(p) ((moved = p), kCGErrorSuccess)
#import "../mac/Control.m"

static NSData *pointData(double x, double y) {
    CGPoint p = CGPointMake(x, y);
    return [NSData dataWithBytes:&p length:sizeof(p)];
}

static void setup(void) {
    workspace = [TestWorkspace new];
    studio = [TestApp new];
    studio.processIdentifier = getpid();
    other = [TestApp new];
    selectedPID = getpid() + 1;
    candidate = [TestApp new];
    candidate.processIdentifier = selectedPID;
    candidate.bundleIdentifier = @"com.apple.TextEdit";
    workspace.frontmostApplication = candidate;
    displayID = 7;
    frame = CGRectMake(-1000, 150, 1000, 500);
    id window = @{@"PID":@(selectedPID), @"AXRole":@"AXWindow", @"id":@1};
    focus = [@{@"PID":@(selectedPID), @"AXRole":@"AXTextArea", @"AXWindow":window, @"AXPosition":pointData(-800, 250),
               @"AXSize":pointData(500, 100)} mutableCopy];
    hit = [@{@"PID":@(selectedPID), @"AXRole":@"AXButton", @"AXWindow":window} mutableCopy];
    events = [NSMutableArray array];
    authorized = canPost = YES;
    secureInput = heldButton = failUp = switchAfterPair = NO;
    heldModifiers = 0;
    overlay = expireOnHit = replaceHit = NO;
    now = 0;
    behind = selectedPID;
    bd_control_clear();
}

static int32_t dispatchPinned(int32_t kind, NSString *text) {
    NSData *data = [text dataUsingEncoding:NSUTF8StringEncoding];
    return bd_control_apply(kind, 0.25, 0.5, data.bytes, data.length, 1000);
}
static int32_t apply(int32_t kind, NSString *text) {
    int32_t result = bd_control_pin(kind, 0.25, 0.5);
    if (result != 1) return result;
    do { result = dispatchPinned(kind, text); } while (result == 2);
    return result;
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
    assert(bd_control_pin(1, 1, 1) == 1 && bd_control_apply(1, 1, 1, NULL, 0, 1000) == 1);
    assert(events.count == 2 && hitPoint.x == -1 && hitPoint.y == 649);
    assert([events[0][@"type"] intValue] == kCGEventLeftMouseDown);
    assert([events[1][@"type"] intValue] == kCGEventLeftMouseUp);
    [events removeAllObjects];
    assert(apply(2,nil) == 1 && events.count == 4);
    assert(hitPoint.x == -750 && hitPoint.y == 400);
    assert([events[0][@"clicks"] intValue] == 1 && [events[3][@"clicks"] intValue] == 2);
    [events removeAllObjects];
    assert(apply(5,nil) == 1 && apply(6,nil) == 1 && apply(7,nil) == 1);
    assert(events.count == 3 && [events[0][@"code"] intValue] == 3 && [events[1][@"code"] intValue] == -3);
    assert([events[0][@"x"] doubleValue] == -750 && [events[1][@"y"] doubleValue] == 400);
    assert(CGPointEqualToPoint(moved, hitPoint));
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
    assert(dispatchPinned(1,nil) == 1 && events.count == 2);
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

int main(void) {
    @autoreleasepool {
        checkGuards();
        checkActions();
        checkInvalid();
        checkPins();
        checkBrowserAndRetries();
        puts("PASS  Offline AX pinning, overlay hits, focus, restrictions, deadlines, pointer events, keys and typing ticks");
    }
}
