// A task stays on one display and monitors the bound running app for focus
// changes. All entry points run on the main thread. No launches or clipboard.
#import "Drive.h"
#import "DragReview.h"
#import "Marker.h"
#import "VisibleInput.h"
#import "ControlKeys.h"
#import "Applications.h"
#import "WebAX.h"
#import <ApplicationServices/ApplicationServices.h>
#import <Carbon/Carbon.h>
#include <math.h>
#include <unistd.h>

enum { Allowed = 1, ContinueAction = 2, NoAccess = -2, Changed = -3, Restricted = -4, Invalid = -5, Refocus = -6 };
enum { LostWindow = -11, MissingGeometry = -12, LostFocus = -13, OffDisplay = -14,
       FocusTimeout = -15, InputInterrupted = -16 };
enum { Click = 1, DoubleClick, Type, Key, ScrollUp, ScrollDown, Move, Drag = 14, SwitchApp = 15 };
// Still.m owns the display, scope and thumbnail revision of the accepted image.
extern BOOL bd_capture_current(void);
extern BOOL bd_capture_active(void);

typedef struct {
    pid_t pid;
    CGDirectDisplayID display;
    CGRect screen;
    double expires;
    uint64_t epoch, generation;
    NSRunningApplication *app;
} InputFence;
static uint64_t generation, pinEpoch;
static double axUntil;
static struct {
    CGPoint start;
    double began;
    BOOL active, arrived, clicked;
} travel;
// A typing marker belongs to the same pin as the reviewed literal. It
// follows the focused field, without moving the user's caret or sending
// any mouse events. Never retain field contents here.
static struct {
    CGRect field;
    CGPoint origin;
    double began, next;
    BOOL paced, visible;
} typing;
static id observedFocus, observedWindow;
static NSString *observedRole;
static NSRunningApplication *boundApp;
static pid_t boundPID;
static CGDirectDisplayID boundDisplay;
static CGRect bounds;
static id pinnedElement, pinnedWindow;
static NSString *pinnedRole;
static int32_t pinnedKind;
static CGPoint pinnedXY;
static NSMutableData *payload;
static NSUInteger nextChunk;
static double deadline;
static BOOL automatic, singleNavigation;
// Each automatic browser action is tied to one payload and observation.
// A completed edit still requires a fresh image and exact proof for Return.
static NSMutableData *browserPin;
static BOOL browserTyped;
static double browserPosted;
static NSDictionary<NSNumber *, NSRunningApplication *> *offered;
static NSArray<NSRunningApplication *> *approved;
static NSData *appList;
static NSRunningApplication *switchTarget;
static uint8_t switchNumber;
static double switchUntil, switchReadyAt;
static BOOL switching, switchSeen;
static BOOL changedByUser;
static id activationObserver;
static CGWindowID boundWindow;
static double nextWindowSample;
static int32_t windowStatus;
static void cancelDrag(void);
static void clearProof(void);
static BOOL checkPendingSearch(NSString *key);

static void clearWindow(void) {
    observedFocus = observedWindow = observedRole = nil;
    boundWindow = kCGNullWindowID;
    nextWindowSample = 0;
    windowStatus = 0;
}

static void clearPin(void) {
    cancelDrag();
    switchTarget = nil;
    switchNumber = 0;
    switchUntil = switchReadyAt = 0;
    switching = switchSeen = NO;
    if (travel.active || typing.visible) bd_marker_clear();
    memset(&typing, 0, sizeof(typing));
    memset(&travel, 0, sizeof(travel));
    pinEpoch = 0;
    pinnedElement = pinnedWindow = pinnedRole = nil;
    pinnedKind = 0;
    automatic = NO;
    [browserPin resetBytesInRange:NSMakeRange(0,browserPin.length)];
    browserPin = nil;
    [payload resetBytesInRange:NSMakeRange(0, payload.length)];
    payload = nil;
    deadline = 0;
    nextChunk = 0;
}

void bd_control_clear(void) {
    ++generation;
    clearProof();
    clearPin();
    clearWindow();
    if (activationObserver)
        [NSWorkspace.sharedWorkspace.notificationCenter removeObserver:activationObserver];
    activationObserver = nil;
    singleNavigation = NO;
    browserTyped = NO;
    browserPosted = 0;
    offered = nil;
    approved = nil;
    appList = nil;
    changedByUser = NO;
    boundApp = nil;
    boundPID = 0;
    boundDisplay = kCGNullDirectDisplay;
    bounds = CGRectZero;
}

static BOOL restrictedApp(NSRunningApplication *app) {
    NSString *bundle = app.bundleIdentifier.lowercaseString;
    if (!bundle.length || app.activationPolicy != NSApplicationActivationPolicyRegular) return YES;
    // Include common shells, credential stores and macOS authorization surfaces.
    NSString *name = app.localizedName.lowercaseString;
    for (NSString *word in @[@"blooddrive", @"password", @"1passwd", @"agilebits", @"bitwarden",
            @"keepass", @"dashlane", @"lastpass", @"protonpass", @"proton.pass", @"enpass",
            @"keepersecurity", @"keychain", @"authenticator", @"securityagent", @"coreauth",
            @"loginwindow", @"authorizationhost", @"systempreferences", @"systemsettings",
            @"system settings", @"system preferences", @"terminal", @"iterm", @"wezterm",
            @"ghostty", @"alacritty", @"dev.warp", @"kitty", @"hyperterm", @"scripteditor",
            @"automator", @"screencapture", @"screensharing", @"remotedesktop"]) {
        if ([bundle containsString:word] || [name containsString:word]) return YES;
    }
    return NO;
}

static int32_t inputAccess(void) {
    if (!AXIsProcessTrusted()) return BD_VISIBLE_PERMISSION;
    if (!CGPreflightPostEventAccess()) return BD_VISIBLE_POST_DENIED;
    return BD_VISIBLE_COMPLETE;
}
static BOOL trusted(void) { return inputAccess() == BD_VISIBLE_COMPLETE; }

int32_t bd_visible_access(void) {
    int32_t access = inputAccess();
    if (access != BD_VISIBLE_COMPLETE) return access;
    return IsSecureEventInputEnabled() ? BD_VISIBLE_SECURE_INPUT : BD_VISIBLE_COMPLETE;
}

static BOOL inputHeld(void) {
    CGEventFlags flags = kCGEventFlagMaskShift | kCGEventFlagMaskControl | kCGEventFlagMaskAlternate |
                        kCGEventFlagMaskCommand | kCGEventFlagMaskSecondaryFn;
    return (CGEventSourceFlagsState(kCGEventSourceStateCombinedSessionState) & flags) ||
        CGEventSourceButtonState(kCGEventSourceStateCombinedSessionState, kCGMouseButtonLeft) ||
        CGEventSourceButtonState(kCGEventSourceStateCombinedSessionState, kCGMouseButtonRight) ||
        CGEventSourceButtonState(kCGEventSourceStateCombinedSessionState, kCGMouseButtonCenter);
}

// Resolve by process identity as well as PID. Never pass a name, bundle path
// or identifier from the model to Launch Services.
static BOOL running(NSRunningApplication *app, pid_t pid) {
    return pid > 0 && pid != getpid() && app.processIdentifier == pid && !app.terminated &&
        !app.hidden && [app isEqual:[NSRunningApplication runningApplicationWithProcessIdentifier:pid]];
}

// Names are data in a newline-delimited list. Never send a PID, path, bundle
// identifier, or the names of apps outside the explicit selection.
static NSString *appLabel(NSRunningApplication *app) {
    NSString *label = [app.localizedName stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    if (!label.length || [label lengthOfBytesUsingEncoding:NSUTF8StringEncoding] > 160 ||
        [label rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].length ||
        [label rangeOfCharacterFromSet:NSCharacterSet.newlineCharacterSet].length) return nil;
    return label;
}

NSArray<NSRunningApplication *> *bd_control_candidates(void) {
    if (!boundApp || approved || singleNavigation || !trusted()) return @[];
    NSMutableDictionary *options = [NSMutableDictionary dictionary];
    for (NSRunningApplication *app in NSWorkspace.sharedWorkspace.runningApplications) {
        pid_t pid = app.processIdentifier;
        if (pid == boundPID || !running(app, pid) || restrictedApp(app) || !appLabel(app)) continue;
        options[@(pid)] = app;
    }
    offered = [options copy];
    return [offered.allValues sortedArrayUsingComparator:^NSComparisonResult(NSRunningApplication *a,
                                                                            NSRunningApplication *b) {
        NSComparisonResult order = [a.localizedName localizedCaseInsensitiveCompare:b.localizedName];
        return order ?: [@(a.processIdentifier) compare:@(b.processIdentifier)];
    }];
}

// Catch a trip away and back between polls, including in single-app control.
// Ignore a queued notification from a previous task, even for the same app.
static void observeActivation(void) {
    if (activationObserver) return;
    __block __weak id observer;
    activationObserver = [NSWorkspace.sharedWorkspace.notificationCenter
        addObserverForName:NSWorkspaceDidActivateApplicationNotification object:nil
        queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
            if (!activationObserver || activationObserver != observer) return;
            NSRunningApplication *app = note.userInfo[NSWorkspaceApplicationKey];
            // Only the one approved activation can cross the binding.
            // A detour to another app, even momentarily, cancels it.
            if (switching && [app isEqual:switchTarget]) {
                switchSeen = YES;
            } else if ((switching && switchSeen) ||
                       (![app isEqual:boundApp] && app.processIdentifier != getpid())) {
                changedByUser = YES;
            }
        }];
    observer = activationObserver;
}

// Consent may still be returning focus to the target. Actual navigation
// requires the target to own the foreground at both pin and dispatch.
static BOOL consentTarget(void) {
    NSRunningApplication *front = NSWorkspace.sharedWorkspace.frontmostApplication;
    return running(boundApp, boundPID) && bd_target_pid() == boundPID &&
        ([front isEqual:boundApp] || front.processIdentifier == getpid()) &&
        bd_display_id() == boundDisplay && CGDisplayIsActive(boundDisplay) &&
        CGRectEqualToRect(CGDisplayBounds(boundDisplay), bounds);
}

int32_t bd_control_enable_navigation(void) {
    @autoreleasepool {
        if (singleNavigation || approved || offered || pinnedKind || changedByUser ||
            !trusted() || !consentTarget() || restrictedApp(boundApp) || IsSecureEventInputEnabled()) return 0;
        singleNavigation = YES;
        observeActivation();
        return Allowed;
    }
}

int32_t bd_control_authorize(NSArray<NSRunningApplication *> *selected) {
    @autoreleasepool {
        if (!selected || selected.count > 4 || approved || singleNavigation) return Invalid;
        if (!trusted()) return NoAccess;
        if (!consentTarget()) return Changed;
        NSArray *scope = [@[boundApp] arrayByAddingObjectsFromArray:selected];
        NSMutableArray *ids = [NSMutableArray array], *lines = [NSMutableArray array];
        for (NSRunningApplication *app in scope) {
            NSNumber *pid = @(app.processIdentifier);
            if ([ids containsObject:pid] || (ids.count && ![offered[pid] isEqual:app]) ||
                !running(app, pid.intValue)) return Changed;
            NSString *label = appLabel(app);
            if (!label || restrictedApp(app)) return Restricted;
            [ids addObject:pid];
            [lines addObject:[NSString stringWithFormat:@"%lu. %@", (unsigned long)ids.count, label]];
        }
        approved = scope;
        offered = nil;
        appList = [[lines componentsJoinedByString:@"\n"] dataUsingEncoding:NSUTF8StringEncoding];
        observeActivation();
        return Allowed;
    }
}

int32_t bd_apps_length(void) { return changedByUser ? 0 : (int32_t)appList.length; }
int32_t bd_apps_byte(int32_t i) {
    return i >= 0 && i < bd_apps_length() ? ((const uint8_t *)appList.bytes)[i] : -1;
}

int32_t bd_control_bind(void) {
    @autoreleasepool {
        bd_control_clear();
        if (!trusted()) return NoAccess;
        pid_t pid = bd_target_pid();
        if (pid <= 0 || pid == getpid()) return Changed;
        NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
        NSRunningApplication *front = NSWorkspace.sharedWorkspace.frontmostApplication;
        if (!app || app.terminated || app.hidden || app.processIdentifier != pid ||
            (front.processIdentifier != getpid() && ![app isEqual:front])) return Changed;
        if (restrictedApp(app) || IsSecureEventInputEnabled()) return Restricted;
        CGWindowID window = bd_select_target_screen(pid);
        if (!window || app.terminated || app.hidden || bd_target_pid() != pid) return Changed;
        CGDirectDisplayID display = bd_display_id();
        if (!display || !CGDisplayIsActive(display)) return Changed;
        CGRect rect = CGDisplayBounds(display);
        if (CGRectIsEmpty(rect) || CGRectIsInfinite(rect)) return Changed;
        boundApp = app;
        boundPID = pid;
        boundWindow = window;
        boundDisplay = display;
        bounds = rect;
        return Allowed;
    }
}

static BOOL bindingIntact(void) {
    return !changedByUser && boundApp && !boundApp.terminated && !boundApp.hidden &&
        boundApp.processIdentifier == boundPID && bd_display_id() == boundDisplay &&
        CGDisplayIsActive(boundDisplay) && CGRectEqualToRect(CGDisplayBounds(boundDisplay), bounds);
}

// WindowServer orders these front to back. Ignore Studio, floating panels and
// invisible surfaces. Keep only the normal window number, never titles or pixels.
static int32_t sampleWindow(void) {
    NSArray *windows = CFBridgingRelease(CGWindowListCopyWindowInfo(
        kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements, kCGNullWindowID));
    if (!windows) return 0;
    for (NSDictionary *info in windows) {
        if ([info[(__bridge NSString *)kCGWindowOwnerPID] intValue] != boundPID ||
            [info[(__bridge NSString *)kCGWindowLayer] intValue] != 0 ||
            [info[(__bridge NSString *)kCGWindowAlpha] doubleValue] <= 0) continue;
        CGRect rect;
        NSDictionary *box = info[(__bridge NSString *)kCGWindowBounds];
        CGWindowID number = [info[(__bridge NSString *)kCGWindowNumber] unsignedIntValue];
        if (!number || !box || !CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)box, &rect))
            return 0;
        if (CGRectIsEmpty(rect)) continue;
        if (!CGRectIntersectsRect(rect, bounds)) return boundWindow ? -1 : 0;
        if (boundWindow && number != boundWindow) return -1;
        boundWindow = number;
        return 1;
    }
    // A successful enumeration can prove a previously seen window disappeared.
    return boundWindow ? -1 : 0;
}

static int32_t windowFocus(BOOL fresh) {
    double now = bd_now();
    if (fresh || now >= nextWindowSample) {
        nextWindowSample = now + 150;
        windowStatus = sampleWindow();
        if (windowStatus < 0) changedByUser = YES;
    }
    return windowStatus;
}

// A fast cancellation signal only. Never use this to authorize capture or input.
int32_t bd_control_focus(void) {
    @autoreleasepool {
        if (!boundApp) return 0;
        if (!bindingIntact()) return -1;
        NSRunningApplication *front = NSWorkspace.sharedWorkspace.frontmostApplication;
        if (switching) {
            if (bd_now() >= switchUntil || !running(switchTarget,switchTarget.processIdentifier)) return -1;
            if ([front isEqual:switchTarget]) switchSeen = YES;
            if (![front isEqual:switchTarget] && (switchSeen || ![front isEqual:boundApp])) {
                changedByUser = YES;
                return -1;
            }
            return 0;
        }
        if (!front || front.processIdentifier == getpid()) return 0;
        if (![front isEqual:boundApp]) {
            changedByUser = YES;
            return -1;
        }
        if (NSApp.keyWindow) return 0;
        int32_t status = windowFocus(NO);
        return status < 0 ? LostWindow : status;
    }
}

static int32_t checkTarget(void) {
    if (!bindingIntact()) return Changed;
    if (!trusted()) return NoAccess;
    NSRunningApplication *front = NSWorkspace.sharedWorkspace.frontmostApplication;
    if (front.processIdentifier == getpid()) return Refocus;
    if (![front isEqual:boundApp] || bd_target_pid() != boundPID) {
        if (approved) changedByUser = YES;
        return Changed;
    }
    if (NSApp.keyWindow) return Refocus;
    if (IsSecureEventInputEnabled() || inputHeld()) return Restricted;
    return Allowed;
}

// Pinning and dispatch query metadata only. ControlProof.h checks a
// reviewed value against a fresh observation.
// The sum of IPC waits must also fit the inspection budget. A timeout never
// counts as evidence that an optional protection attribute was absent.
static BOOL axReady(AXUIElementRef element) {
    double remaining = axUntil - bd_now();
    return element && remaining > 1 && AXUIElementSetMessagingTimeout(element,
        (float)(fmin(remaining, 40) / 1000)) == kAXErrorSuccess;
}

static id attribute(AXUIElementRef element, CFStringRef name, AXError *error) {
    CFTypeRef value = NULL;
    AXError result = axReady(element) ? AXUIElementCopyAttributeValue(element, name, &value) : kAXErrorCannotComplete;
    if (error) *error = result;
    return CFBridgingRelease(value);
}

static BOOL safeElement(AXUIElementRef element, BOOL typing, NSString **identity) {
    NSString *role = attribute(element, kAXRoleAttribute, NULL);
    AXError error;
    NSString *subrole = attribute(element, kAXSubroleAttribute, &error);
    if (![role isKindOfClass:NSString.class] || !role.length ||
        (error != kAXErrorSuccess && error != kAXErrorAttributeUnsupported && error != kAXErrorNoValue) ||
        (subrole && ![subrole isKindOfClass:NSString.class])) return NO;
    for (NSString *label in @[role, subrole ?: @""]) {
        if ([label.lowercaseString containsString:@"secure"] || [label.lowercaseString containsString:@"password"])
            return NO;
    }
    // An app can expose protected content without using AXSecureTextField.
    id protected = attribute(element, CFSTR("AXProtectedContent"), &error);
    if (error == kAXErrorSuccess && ![protected isEqual:@NO]) return NO;
    if (error != kAXErrorSuccess && error != kAXErrorNoValue && error != kAXErrorAttributeUnsupported)
        return NO;
    if (identity) *identity = [NSString stringWithFormat:@"%@/%@", role, subrole ?: @""];
    if (!typing) return YES;
    return [role isEqual:@"AXTextArea"] || [role isEqual:@"AXTextField"] || [role isEqual:@"AXSearchField"] ||
           [role isEqual:@"AXComboBox"] || [attribute(element, kAXIsEditableAttribute, NULL) isEqual:@YES];
}

static BOOL elementFrame(AXUIElementRef element, CGRect *frame) {
    id p = attribute(element, kAXPositionAttribute, NULL);
    id s = attribute(element, kAXSizeAttribute, NULL);
    return p && s && CFGetTypeID((__bridge CFTypeRef)p) == AXValueGetTypeID() &&
        CFGetTypeID((__bridge CFTypeRef)s) == AXValueGetTypeID() &&
        AXValueGetValue((__bridge AXValueRef)p, kAXValueCGPointType, &frame->origin) &&
        AXValueGetValue((__bridge AXValueRef)s, kAXValueCGSizeType, &frame->size) &&
        !CGRectIsEmpty(*frame);
}

// The full-screen ink panel is click-through. If AX reports Studio instead
// of the underlying element, verify the window order before querying the
// intended app directly. Never look through the bar or another app.
static BOOL underOverlay(CGPoint point) {
    NSArray *windows = CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly,
                                                                   kCGNullWindowID));
    BOOL ink = NO;
    for (NSDictionary *info in windows) {
        CGRect rect;
        NSDictionary *box = info[(__bridge NSString *)kCGWindowBounds];
        if (!box || !CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)box, &rect) ||
            !CGRectContainsPoint(rect, point)) continue;
        pid_t pid = [info[(__bridge NSString *)kCGWindowOwnerPID] intValue];
        if (pid != getpid()) return ink && pid == boundPID;
        NSInteger number = [info[(__bridge NSString *)kCGWindowNumber] integerValue];
        if (![NSApp windowWithWindowNumber:number].ignoresMouseEvents) return NO;
        ink = YES;
    }
    return NO;
}

static id elementAt(AXUIElementRef root, CGPoint point) {
    if (!axReady(root)) return nil;
    AXUIElementRef hit = NULL;
    AXError err = AXUIElementCopyElementAtPosition(root, point.x, point.y, &hit);
    id element = CFBridgingRelease(hit);
    return err == kAXErrorSuccess ? element : nil;
}

static id hitAt(AXUIElementRef system, CGPoint point) {
    id hit = elementAt(system, point);
    pid_t pid = 0;
    if (hit && AXUIElementGetPid((__bridge AXUIElementRef)hit, &pid) == kAXErrorSuccess &&
        pid == getpid() && underOverlay(point)) {
        AXUIElementRef app = AXUIElementCreateApplication(boundPID);
        if (app) {
            hit = elementAt(app, point);
            CFRelease(app);
        }
    }
    return hit;
}

static BOOL belongsToTarget(id value) {
    pid_t pid = 0;
    return value && CFGetTypeID((__bridge CFTypeRef)value) == AXUIElementGetTypeID() &&
        AXUIElementGetPid((__bridge AXUIElementRef)value, &pid) == kAXErrorSuccess && pid == boundPID;
}

static id containingWindow(id element, NSString *role) {
    AXUIElementRef ax = (__bridge AXUIElementRef)element;
    id window = [role hasPrefix:@"AXWindow/"] ? element : attribute(ax, kAXWindowAttribute, NULL);
    if (!window) window = attribute(ax, kAXTopLevelUIElementAttribute, NULL);
    // Chromium may expose web content without AXWindow or AXTopLevelUIElement.
    // Only accept the app's focused window for the very same focused object.
    // Never attribute a pointer hit on a different object to this window.
    if (!window && belongsToTarget(element)) {
        AXUIElementRef app = AXUIElementCreateApplication(boundPID);
        if (app) {
            if ([attribute(app, kAXFocusedUIElementAttribute, NULL) isEqual:element])
                window = attribute(app, kAXFocusedWindowAttribute, NULL);
            CFRelease(app);
        }
    }
    return belongsToTarget(window) ? window : nil;
}

static int32_t verifyPin(id element, id window, NSString *role, BOOL pin) {
    if (!window) return Changed;
    if (pin) {
        pinnedElement = element;
        pinnedWindow = window;
        pinnedRole = [role copy];
        return Allowed;
    }
    return pinnedElement && pinnedWindow && [pinnedRole isEqual:role] &&
        CFEqual((__bridge CFTypeRef)pinnedElement, (__bridge CFTypeRef)element) &&
        CFEqual((__bridge CFTypeRef)pinnedWindow, (__bridge CFTypeRef)window) ? Allowed : Changed;
}

static int32_t inspect(int32_t kind, CGPoint point, BOOL pin) {
    int32_t result = checkTarget();
    if (result != Allowed) return result;
    AXUIElementRef system = AXUIElementCreateSystemWide();
    if (!system) return Restricted;
    axUntil = bd_now() + (!kind && !observedFocus ? 180 : 120);
    BOOL keyboard = kind == Key || kind == Type;
    NSString *role = nil;
    id candidateWindow = nil;
    AXError error;
    id focus = attribute(system, kAXFocusedUIElementAttribute, &error);
    if (focus && CFGetTypeID((__bridge CFTypeRef)focus) == AXUIElementGetTypeID()) {
        AXUIElementRef element = (__bridge AXUIElementRef)focus;
        pid_t pid = 0;
        if (AXUIElementGetPid(element, &pid) != kAXErrorSuccess || pid != boundPID)
            result = pid == getpid() ? Refocus : LostFocus;
        else if (!safeElement(element, kind == Type, &role)) result = Restricted;
        else if (!kind || keyboard || kind == Drag || (observedFocus && !travel.clicked)) {
            CGRect rect;
            BOOL located = elementFrame(element, &rect);
            // Never point at a guessed position if only the window has
            // geometry. The focus and window checks below still apply.
            if (kind == Type)
                typing.field = located && !CGRectIsInfinite(rect) ? CGRectIntersection(rect, bounds) : CGRectZero;
            // Browser fields sometimes expose geometry only on their window.
            // Never replace a known off-display frame with its parent's frame.
            id window = containingWindow(focus, role);
            if (!located && window) located = elementFrame((__bridge AXUIElementRef)window, &rect);
            if (located && !CGRectIntersectsRect(rect, bounds)) result = OffDisplay;
            else if (!located || !window) result = observedFocus ? LostFocus : MissingGeometry;
            // A drag may focus its own slider on mouse-down. No other
            // change of focus is allowed while the button is held.
            else if (kind == Drag && travel.clicked && verifyPin(focus,window,role,NO) == Allowed) {
                if (!observedWindow || !CFEqual((__bridge CFTypeRef)observedWindow,
                                               (__bridge CFTypeRef)window)) result = Changed;
            } else if (observedFocus && (!CFEqual((__bridge CFTypeRef)observedFocus, (__bridge CFTypeRef)focus) ||
                     !CFEqual((__bridge CFTypeRef)observedWindow, (__bridge CFTypeRef)window) ||
                     ![observedRole isEqual:role])) result = LostFocus;
            else if (!kind) candidateWindow = window;
            else if (keyboard) result = verifyPin(focus, window, role, pin);
        }
    } else if (!kind && !observedFocus && error == kAXErrorCannotComplete) result = FocusTimeout;
    else if (!kind || keyboard || observedFocus || error != kAXErrorNoValue) result = Restricted;
    if (result == Allowed && kind && !keyboard) {
        // A point over another app, the Dock, the menu bar or our panel is not
        // part of the approved target, even if the right app is still active.
        id hit = hitAt(system, point);
        if (!belongsToTarget(hit)) result = Changed;
        else if (!safeElement((__bridge AXUIElementRef)hit, NO, &role)) result = Restricted;
        else result = verifyPin(hit, containingWindow(hit, role), role, pin);
    }
    AXUIElementSetMessagingTimeout(system, 0);
    CFRelease(system);
    // AX calls are synchronous and can take time. Check again just before use.
    if (result == Allowed && windowFocus(YES) != 1) result = LostWindow;
    if (result == Allowed && bd_intervention_pending()) result = InputInterrupted;
    if (result == Allowed) result = checkTarget();
    if (result == Allowed && bd_now() >= axUntil) result = FocusTimeout;
    // A failed initial check must not leave a partial binding on a retry.
    if (result == Allowed && !kind) {
        if (!candidateWindow) return MissingGeometry;
        observedFocus = focus;
        observedWindow = candidateWindow;
        observedRole = role;
    }
    return result;
}

int32_t bd_control_check(void) {
    @autoreleasepool {
        if (switching) return Changed;
        int32_t result = inspect(0, CGPointZero, NO);
        if (result == Allowed) observeActivation();
        return result == Refocus && nextChunk ? Changed : result;
    }
}

static CGPoint displayPoint(double x, double y) {
    return CGPointMake(bounds.origin.x + MIN(x * bounds.size.width, bounds.size.width - 1),
                       bounds.origin.y + MIN(y * bounds.size.height, bounds.size.height - 1));
}

int32_t bd_control_pin(int32_t kind, double x, double y) {
    @autoreleasepool {
        if (kind != Key) clearProof();
        clearPin();
        if (kind < Click || kind > Move || !isfinite(x) || !isfinite(y) ||
            x < 0 || y < 0 || x > 1 || y > 1) return Invalid;
        pinEpoch = bd_intervention_epoch();
        int32_t result = inspect(kind, displayPoint(x, y), YES);
        if (result == Allowed && kind == Key && !checkPendingSearch(nil)) result = Changed;
        if (result == Allowed && !bd_capture_current()) result = Changed;
        if (result != Allowed) { clearPin(); clearProof(); return result; }
        pinnedKind = kind;
        pinnedXY = CGPointMake(x, y);
        return Allowed;
    }
}

// No model-provided label, reason or screenshot can establish that a click is
// safe. Restrict automatic choices to native, inspectable navigation semantics.
static BOOL simpleNavigation(void) {
    AXUIElementRef element = (__bridge AXUIElementRef)pinnedElement;
    NSString *windowRole = nil;
    if ((!approved && !singleNavigation) || !element || !pinnedWindow ||
        !safeElement((__bridge AXUIElementRef)pinnedWindow, NO, &windowRole) ||
        (![windowRole isEqual:@"AXWindow/"] && ![windowRole isEqual:@"AXWindow/AXStandardWindow"])) return NO;
    if (pinnedKind == Move) return YES;
    if (pinnedKind == ScrollUp || pinnedKind == ScrollDown) {
        // A scroll over a stepper, slider or popup can change its value.
        NSString *role = [pinnedRole componentsSeparatedByString:@"/"].firstObject;
        return [@[@"AXScrollArea", @"AXWebArea", @"AXTextArea", @"AXStaticText", @"AXList",
                  @"AXRow", @"AXTable", @"AXOutline", @"AXGroup", @"AXImage"] containsObject:role];
    }
    if (pinnedKind != Click || ![attribute(element, kAXEnabledAttribute, NULL) isEqual:@YES]) return NO;
    // A broad field or tab AX hit may include its edge buttons. Leave
    // ambiguous clicks for explicit review, and never silently recenter.
    CGRect rect;
    if (!elementFrame(element, &rect) || rect.size.width < 48 || rect.size.height < 12 ||
        !CGRectContainsPoint(CGRectInset(rect, MIN(24, rect.size.width / 3), 3),
                             displayPoint(pinnedXY.x, pinnedXY.y))) return NO;
    if ([@[@"AXTextField/", @"AXTextField/AXSearchField", @"AXTextArea/"] containsObject:pinnedRole]) {
        Boolean focusable = false, editable = false;
        return axReady(element) && AXUIElementIsAttributeSettable(element, kAXFocusedAttribute, &focusable) == kAXErrorSuccess &&
            focusable && axReady(element) && AXUIElementIsAttributeSettable(element, kAXValueAttribute, &editable) == kAXErrorSuccess &&
            editable;
    }
    if (![pinnedRole isEqual:@"AXRadioButton/AXTabButton"] && ![pinnedRole isEqual:@"AXRadioButton/"])
        return NO;
    id parent = attribute(element, kAXParentAttribute, NULL);
    if (!belongsToTarget(parent)) return NO;
    AXUIElementRef group = (__bridge AXUIElementRef)parent;
    if (![attribute(group, kAXRoleAttribute, NULL) isEqual:@"AXTabGroup"]) return NO;
    NSArray *tabs = attribute(group, kAXTabsAttribute, NULL);
    return [tabs isKindOfClass:NSArray.class] && [tabs containsObject:pinnedElement];
}

static int32_t pinNavigation(int32_t kind, double x, double y) {
    int32_t result = bd_control_pin(kind, x, y);
    if (result != Allowed) return result;
    if (!simpleNavigation()) { clearPin(); return 0; }
    automatic = YES;
    return Allowed;
}

int32_t bd_control_navigate(int32_t kind, double x, double y) {
    @autoreleasepool {
        clearProof();
        clearPin();
        if (!singleNavigation || approved) return Changed;
        if (kind == Type || kind == Key || kind == DoubleClick) return 0;
        return pinNavigation(kind, x, y);
    }
}

int32_t bd_control_auto_pin(int32_t kind, double x, double y, const uint8_t *text, uint64_t n) {
    @autoreleasepool {
        clearProof();
        clearPin();
        if (!approved) return Changed;
        BOOL keyboard = kind == Type || kind == Key;
        if (keyboard ? (!text || !n || n > 300) : n != 0) return Invalid;
        return pinNavigation(kind, x, y);
    }
}

// The system may truncate a long keyboard string. Send small composed-character
// chunks and reject oversized clusters before posting any part of the action.
static NSArray<NSString *> *literalChunks(NSString *text, BOOL paced) {
    if (!text.length || text.length > 4096 || ![text canBeConvertedToEncoding:NSUTF8StringEncoding]) return nil;
    NSMutableCharacterSet *blocked = [NSCharacterSet.controlCharacterSet mutableCopy];
    [blocked removeCharactersInString:@"\u200c\u200d"]; // Joining scripts and emoji.
    [blocked formUnionWithCharacterSet:NSCharacterSet.newlineCharacterSet];
    [blocked addCharactersInRange:NSMakeRange(0xf700, 0x200)]; // AppKit function keys.
    if ([text rangeOfCharacterFromSet:blocked].length) return nil;
    NSMutableArray *chunks = [NSMutableArray array];
    // Short entries appear one grapheme at a time. Bound the number of
    // event-loop turns for longer text without splitting joined characters.
    NSUInteger units = paced ? MIN(16, (text.length + 19) / 20) : 16;
    NSUInteger start = 0;
    for (NSUInteger i = 0; i < text.length;) {
        NSRange next = [text rangeOfComposedCharacterSequenceAtIndex:i];
        if (next.length > 16) return nil;
        if (i > start && NSMaxRange(next) - start > units) {
            [chunks addObject:[text substringWithRange:NSMakeRange(start, i - start)]];
            start = i;
        }
        i = NSMaxRange(next);
    }
    [chunks addObject:[text substringFromIndex:start]];
    return chunks;
}

NSArray<NSString *> *bd_visible_chunks(NSString *text) {
    return literalChunks(text, NO);
}

// All synthetic input shares this last-moment fence. Ordinary clicks and
// keys are paired in one poll. Only a reviewed drag can span polls.
static BOOL ready(InputFence fence) {
    if (!fence.epoch || fence.epoch != bd_intervention_epoch() ||
        !isfinite(fence.expires) || fence.pid <= 0 || !fence.display ||
        [fence.app.bundleIdentifier isEqual:@"com.apple.dock"] ||
        !running(fence.app, fence.pid) ||
        !CGDisplayIsActive(fence.display) ||
        !CGRectEqualToRect(CGDisplayBounds(fence.display), fence.screen)) return NO;
    if (!pinnedKind || boundPID != fence.pid || checkTarget() != Allowed) return NO;
    // A press or text chunk may itself change the thumbnail. The
    // underlying grant and pinned target must still match on every tick.
    if (nextChunk || travel.clicked) {
        if (!bd_capture_active()) return NO;
    } else if (!bd_capture_current()) return NO;
    // bd_display_id returns zero while urgent Stop/lock/quit is pending.
    return !bd_voice_input_blocked(0) &&
        !NSApp.keyWindow && !inputHeld() && bd_display_id() == fence.display &&
        !bd_intervention_pending() && generation == fence.generation && bd_now() < fence.expires;
}

static void prepare(CGEventRef event, CGEventFlags flags) {
    CGEventSetFlags(event, flags);
    CGEventSetIntegerValueField(event, kCGEventSourceUserData, BD_INPUT_TAG);
}

static BOOL post(InputFence fence, CGEventSourceRef source, CGEventRef down, CGEventRef up,
                 BOOL pair, CGEventFlags flags) {
    BOOL ok = down && (!pair || up);
    if (ok) {
        prepare(down, flags);
        if (up) prepare(up, flags);
        ok = ready(fence);
        if (ok) {
            CGEventPostToPid(fence.pid, down);
            // Finish the matching release even after Stop or a focus change.
            // Never start another press without another tick and fresh checks.
            if (up) CGEventPostToPid(fence.pid, up);
        }
    }
    if (down) CFRelease(down);
    if (up) CFRelease(up);
    CFRelease(source);
    return ok;
}

static BOOL sendKey(InputFence fence, CGKeyCode code, NSString *chunk, CGEventFlags flags) {
    if (fence.pid <= 0 || !fence.epoch ||
        (chunk && (!chunk.length || chunk.length > 16))) return NO;
    // Keep synthetic key/button state out of the hardware source watched
    // for takeover. Never compensate by subtracting events from HID counts.
    CGEventSourceRef source = CGEventSourceCreate(kCGEventSourceStatePrivate);
    if (!source) return NO;
    CGEventRef down = CGEventCreateKeyboardEvent(source, code, true);
    CGEventRef up = CGEventCreateKeyboardEvent(source, code, false);
    if (chunk && down && up) {
        UniChar chars[16];
        [chunk getCharacters:chars range:NSMakeRange(0, chunk.length)];
        CGEventKeyboardSetUnicodeString(down, chunk.length, chars);
        CGEventKeyboardSetUnicodeString(up, chunk.length, chars);
    }
    return post(fence, source, down, up, YES, flags);
}

static BOOL sendPointer(InputFence fence, int32_t kind, CGPoint point, int clickCount) {
    if (!fence.epoch || !isfinite(point.x) || !isfinite(point.y) ||
        !CGRectContainsPoint(fence.screen, point)) return NO;
    if (kind != Move && !bd_marker_ready(point)) return NO;
    CGEventSourceRef source = CGEventSourceCreate(kCGEventSourceStatePrivate);
    if (!source) return NO;
    if (kind == Move) {
        // Only the pinned app receives a hover. The user's pointer remains
        // independent of the separate, click-through BloodDrive cursor.
        CGEventRef event = CGEventCreateMouseEvent(source, kCGEventMouseMoved, point, kCGMouseButtonLeft);
        return post(fence, source, event, NULL, NO, 0);
    }
    if (kind == ScrollUp || kind == ScrollDown) {
        CGEventRef event = CGEventCreateScrollWheelEvent2(source, kCGScrollEventUnitLine, 1,
                                                          kind == ScrollUp ? 3 : -3, 0, 0);
        if (event) CGEventSetLocation(event, point);
        return post(fence, source, event, NULL, NO, 0);
    }
    CGEventRef down = CGEventCreateMouseEvent(source, kCGEventLeftMouseDown, point, kCGMouseButtonLeft);
    CGEventRef up = CGEventCreateMouseEvent(source, kCGEventLeftMouseUp, point, kCGMouseButtonLeft);
    if (down && up) {
        CGEventSetIntegerValueField(down, kCGMouseEventClickState, clickCount);
        CGEventSetIntegerValueField(up, kCGMouseEventClickState, clickCount);
    }
    return post(fence, source, down, up, YES, 0);
}

static int32_t moveStep(InputFence fence, CGPoint destination) {
    if (!ready(fence)) return Changed;
    if (!travel.active) {
        if (!bd_marker_origin(destination, &travel.start)) return Changed;
        travel.began = bd_now();
        travel.active = YES;
    }
    double t = bd_reduce() || (bd_preference_flags() & 64) || CGPointEqualToPoint(travel.start, destination)
        ? 1 : fmin(1, (bd_now() - travel.began) / 180);
    if (t < 0) return Invalid;
    if (t == 0) return ContinueAction;
    double eased = bd_marker_glide(t);
    CGPoint point = t == 1 ? destination :
        CGPointMake(travel.start.x + eased * (destination.x - travel.start.x),
                    travel.start.y + eased * (destination.y - travel.start.y));
    travel.arrived = t == 1;
    if (!bd_marker_show(point, travel.arrived)) return Changed;
    if (travel.arrived && !sendPointer(fence, Move, point, 0)) return Invalid;
    return ContinueAction;
}

#import "ControlProof.h"
#import "DragInput.h"

// A model refers only to a slot in the immutable list that the user
// authorized. Never resolve display names, raw PIDs or aliases here.
static BOOL switchEligible(void) {
    return switchNumber >= '1' && switchNumber <= '5' && switchNumber - '1' < (NSInteger)approved.count &&
        [approved[switchNumber - '1'] isEqual:switchTarget] && ![switchTarget isEqual:boundApp] &&
        running(switchTarget,switchTarget.processIdentifier) && !restrictedApp(switchTarget);
}

NSRunningApplication *bd_control_pin_switch(NSString *index) {
    if (!NSThread.isMainThread || switching) return nil;
    clearProof();
    clearPin();
    if (index.length != 1 || [index characterAtIndex:0] < '1' ||
        [index characterAtIndex:0] > '5' || !approved.count || singleNavigation) return nil;
    NSUInteger slot = [index characterAtIndex:0] - '1';
    if (slot >= approved.count) return nil;
    switchNumber = (uint8_t)('1' + slot);
    switchTarget = approved[slot];
    pinEpoch = bd_intervention_epoch();
    if (!pinEpoch || !switchEligible() || inspect(0,CGPointZero,NO) != Allowed ||
        !bd_capture_current() || pinEpoch != bd_intervention_epoch()) {
        clearPin();
        return nil;
    }
    pinnedKind = SwitchApp;
    pinnedXY = CGPointZero;
    return switchTarget;
}

static int32_t applySwitch(double x, double y, const uint8_t *text, uint64_t n, double expires) {
    if (pinnedKind != SwitchApp || !text || n != 1 || *text != switchNumber || x != 0 || y != 0 ||
        !isfinite(expires) || bd_now() >= expires || (deadline && deadline != expires)) return Invalid;
    if (!switchEligible() || !bindingIntact() || !trusted() || IsSecureEventInputEnabled() ||
        !pinEpoch || pinEpoch != bd_intervention_epoch() || bd_intervention_pending() ||
        inputHeld() || bd_voice_input_blocked(0)) return Changed;
    if (!switching) {
        int32_t result = inspect(0,CGPointZero,NO);
        if (result != Allowed) return result;
        if (!bd_capture_current() || !switchEligible() || !bindingIntact() || bd_intervention_pending() ||
            pinEpoch != bd_intervention_epoch() || bd_voice_input_blocked(0) ||
            checkTarget() != Allowed || bd_now() >= expires) return Changed;
        deadline = expires;
        switchUntil = fmin(expires,bd_now() + 1800.0);
        switching = YES;
        if (![switchTarget activateWithOptions:0] || !switching) return Changed;
        return ContinueAction;
    }
    // Never reactivate on a later poll. The old frame cannot authorize any
    // input in the new app. The controller must capture a new one.
    if (bd_now() >= switchUntil || !bd_capture_active() || bd_control_focus() < 0) return Changed;
    if (!switchSeen) return ContinueAction;
    if (![NSWorkspace.sharedWorkspace.frontmostApplication isEqual:switchTarget] ||
        bd_target_pid() != switchTarget.processIdentifier || NSApp.keyWindow) return Changed;
    // The foreground app can change before its active window has moved to
    // the top. Observe a stable interval, then independently check AX below.
    if (!switchReadyAt) switchReadyAt = bd_now() + 125.0;
    if (bd_now() < switchReadyAt) return ContinueAction;
    ++generation;
    boundApp = switchTarget;
    boundPID = boundApp.processIdentifier;
    clearWindow();
    switching = NO;
    int32_t result = inspect(0,CGPointZero,NO);
    return result == Allowed && bd_now() < switchUntil && bd_capture_active() &&
        pinEpoch == bd_intervention_epoch() && !bd_intervention_pending() ? Allowed : Changed;
}

static BOOL keyTarget(const BDControlKey *key) {
    if (!key || !checkPendingSearch(key->name)) return NO;
    if (key->code == kVK_ANSI_L || key->code == kVK_ANSI_T) {
        // Browser commands operate on the verified window itself. A page,
        // image or tab may own keyboard focus before the omnibox opens.
        NSString *role = nil;
        return bd_visible_is_browser(boundApp.bundleURL) &&
            safeElement((__bridge AXUIElementRef)pinnedWindow,NO,&role) &&
            ([role isEqual:@"AXWindow/"] || [role isEqual:@"AXWindow/AXStandardWindow"]);
    }
    // A selection command in a file browser can move or trash files if
    // combined with a later edit. Keep edit-only chords in text fields.
    if (key->code == kVK_Delete || key->code == kVK_ANSI_A ||
        (key->flags && key->code >= kVK_LeftArrow && key->code <= kVK_UpArrow))
        return safeElement((__bridge AXUIElementRef)pinnedElement,YES,NULL);
    return YES;
}

// Blood owns the search terms and sensitive-data policy. An address bar
// can also navigate. Alongside the normal input limits, reject address,
// scheme and script syntax, including compatibility-width punctuation.
// Inspect a normalized copy only. Post and compare the original bytes.
static BOOL safeOmniboxText(NSString *input) {
    if (!bd_visible_chunks(input).count) return NO;
    NSString *text = input.precomposedStringWithCompatibilityMapping;
    if (!text.length || [text hasPrefix:@" "] || [text hasSuffix:@" "] ||
        [text rangeOfCharacterFromSet:NSCharacterSet.letterCharacterSet].location == NSNotFound) return NO;
    NSString *invalid = @"[^\\p{L}\\p{M}\\p{Nd}\\p{Sc}\\p{Pd} '’‘\"”“!?¿¡+&(),、.·]"
                         "|&&|\\$\\(|\\p{Nd}(?:[ \\p{Pd}]*\\p{Nd}){5}";
    if ([text rangeOfString:invalid options:NSRegularExpressionSearch].location != NSNotFound) return NO;
    // Permit decimal prices and sizes within a search, never a dotted host.
    if ([text containsString:@"."]) {
        if (![text containsString:@" "]) return NO;
        for (NSString *part in [text componentsSeparatedByString:@" "]) {
            if ([part containsString:@"."] &&
                [part rangeOfString:@"^\\p{Sc}?\\p{Nd}+\\.\\p{Nd}+$"
                            options:NSRegularExpressionSearch].length != part.length) return NO;
        }
    }
    return YES;
}

// Use the actual front window, not the name or appearance of a browser.
// A generic website field is never sufficient for automatic entry.
static BOOL browserWindow(void) {
    if (!singleNavigation || approved || !pinnedWindow || !boundWindow ||
        restrictedApp(boundApp) || !bd_visible_is_browser(boundApp.bundleURL)) return NO;
    NSString *role = nil;
    if (!safeElement((__bridge AXUIElementRef)pinnedWindow,NO,&role) ||
        (![role isEqual:@"AXWindow/"] && ![role isEqual:@"AXWindow/AXStandardWindow"])) return NO;
    AXError error;
    id modal = attribute((__bridge AXUIElementRef)pinnedWindow,CFSTR("AXModal"),&error);
    if (error == kAXErrorSuccess ? ![modal isEqual:@NO] :
        (error != kAXErrorNoValue && error != kAXErrorAttributeUnsupported)) return NO;
    AXUIElementRef app = AXUIElementCreateApplication(boundPID);
    if (!app) return NO;
    BOOL focused = [attribute(app,kAXFocusedWindowAttribute,NULL) isEqual:pinnedWindow];
    CFRelease(app);
    return focused;
}

int32_t bd_control_browser_pin(int32_t kind, const uint8_t *text, uint64_t n) {
    @autoreleasepool {
        if (!NSThread.isMainThread || !text || !n || n > 300) return Invalid;
        if (switching || pinnedKind || browserPin) return Changed;
        if (!singleNavigation || approved || (kind != Key && kind != Type)) return 0;
        NSString *input = [[NSString alloc] initWithBytes:text length:n encoding:NSUTF8StringEncoding];
        if (!input.length || !literalMatches(input,text,n)) return Invalid;
        BOOL submit = kind == Key && [input isEqual:@"return"];
        BOOL replace = browserTyped && kind == Key && [input isEqual:@"cmd+l"];
        BDControlProof previous = pendingSearch.omnibox ? pendingSearch : lastProof;
        if (submit) {
            if (!pendingSearch.omnibox || !pendingLiteral.length || !browserTyped) return 0;
        } else if (replace) {
            // A correction can reselect only the still-focused field we
            // typed into. Revoke the old Return before trying to refocus.
            clearProof();
            if (!previous.omnibox || previous.generation != generation ||
                previous.epoch != bd_intervention_epoch() ||
                ![previous.window isEqual:observedWindow] ||
                ![previous.element isEqual:observedFocus]) return Changed;
        } else {
            if (pendingLiteral || browserTyped) return 0;
            if (kind == Type ? !safeOmniboxText(input) : ![input isEqual:@"cmd+l"] && ![input isEqual:@"cmd+t"])
                return 0;
        }
        if (!observedFocus || !observedWindow || !bd_capture_current() ||
            bd_frame(BD_FRAME_DISPLAY) != boundDisplay ||
            !(bd_frame(BD_FRAME_ACQUIRED_MS) > browserPosted)) return Changed;
        if (!bd_visible_is_browser(boundApp.bundleURL)) return 0;
        // A pending Return proof is checked here, then again at dispatch.
        int32_t result = bd_control_pin(kind,0,0);
        if (result != Allowed) return result;
        BOOL eligible = browserWindow() && (!(kind == Type || replace) ||
            bd_web_omnibox_field(pinnedElement,pinnedWindow,boundPID,kind == Type));
        if (!eligible || bd_now() >= axUntil || !bd_capture_current() || checkTarget() != Allowed ||
            !pinEpoch || pinEpoch != bd_intervention_epoch() || bd_intervention_pending()) {
            clearPin();
            if (eligible || submit || replace) { clearProof(); return Changed; }
            return 0;
        }
        browserPin = [NSMutableData dataWithBytes:text length:n];
        return Allowed;
    }
}

// Advance only from the normal, interruptible input poll. The marker has
// no press animation here. It identifies the field without claiming a click.
static int32_t fieldStep(InputFence fence) {
    if (!typing.paced) return Allowed;
    // The first marker poll may outrun the local thumbnail measurement.
    // Give it the same brief window as the controller before the first key.
    // A stale image cannot authorize a post. Every poll repeats inspect().
    if (!nextChunk && typing.visible && !bd_capture_current()) {
        if (bd_now() - typing.began < 500 && bd_capture_active()) return ContinueAction;
        return Changed;
    }
    if (!ready(fence)) return Changed;
    double now = bd_now();
    CGRect field = typing.field;
    if (!CGRectIsEmpty(field)) {
        CGPoint tip = CGPointMake(CGRectGetMinX(field) + MIN(12, field.size.width * 0.25),
                                  CGRectGetMinY(field) + MIN(24, field.size.height * 0.85));
        if (!typing.visible) {
            if (!bd_marker_origin(tip, &typing.origin)) return Changed;
            typing.began = now;
            typing.visible = YES;
        }
        double t = MIN(1, MAX(0, (now - typing.began) / 180.0));
        if (t < 1) {
            double eased = bd_marker_glide(t);
            tip.x = typing.origin.x + eased * (tip.x - typing.origin.x);
            tip.y = typing.origin.y + eased * (tip.y - typing.origin.y);
        }
        if (!bd_marker_show(tip, NO)) return Changed;
        if (t < 1) return ContinueAction;
    } else if (typing.visible) {
        bd_marker_clear();
        typing.visible = NO;
    }
    if (now < typing.next) return ContinueAction;
    typing.next = now + 36.0;
    return bd_now() < axUntil ? Allowed : Changed;
}

static int32_t dispatchAction(int32_t kind, double x, double y, const uint8_t *text, uint64_t n, double expires) {
    if (kind == SwitchApp) return applySwitch(x,y,text,n,expires);
    BOOL keyboard = kind == Type || kind == Key;
    if (kind < Click || kind > Move || !isfinite(x) || !isfinite(y) ||
        x < 0 || y < 0 || x > 1 || y > 1 || (keyboard ? (!text || !n || n > 300) : n != 0))
        return Invalid;
    if (!isfinite(expires) || bd_now() >= expires) return Invalid;
    if (kind != pinnedKind || !CGPointEqualToPoint(pinnedXY, CGPointMake(x, y))) return Changed;
    if (browserPin && (!keyboard || browserPin.length != n || memcmp(browserPin.bytes,text,n))) return Changed;
    if (payload) {
        if (deadline != expires || payload.length != n || (n && memcmp(payload.bytes, text, n))) return Changed;
    } else {
        deadline = expires;
        payload = [NSMutableData dataWithBytes:text length:n];
        // Fix segmentation for the whole delivery, even if preferences change.
        typing.paced = kind == Type && !bd_reduce() && !(bd_preference_flags() & 64);
    }
    NSString *input = keyboard ? [[NSString alloc] initWithData:payload encoding:NSUTF8StringEncoding] : nil;
    if (keyboard && !input.length) return Invalid;
    const BDControlKey *key = kind == Key ? bd_control_key(input) : NULL;
    NSArray<NSString *> *chunks = kind == Type ? literalChunks(input, typing.paced) : nil;
    if ((kind == Key && !key) || (kind == Type && !chunks.count)) return Invalid;
    CGPoint point = displayPoint(x, y);
    InputFence fence = {boundPID, boundDisplay, bounds, deadline, pinEpoch, generation, boundApp};
    if (bd_intervention_pending() || pinEpoch != bd_intervention_epoch() || bd_voice_input_blocked(0)) return Changed;
    // Never count an elapsed timer as a presentation. The marker must have
    // been drawn and refreshed before the final inspection on a later tick.
    if (travel.arrived && !bd_marker_ready(point)) return ContinueAction;
    int32_t result = inspect(kind, point, NO);
    if (bd_now() >= deadline) return Invalid;
    if (result != Allowed) return (travel.active || nextChunk) && result == Refocus ? Changed : result;
    if (automatic && (!simpleNavigation() || checkTarget() != Allowed)) return Changed;
    if (bd_now() >= deadline || bd_now() >= axUntil) return Invalid;
    if (kind == Type) {
        int32_t step = fieldStep(fence);
        if (step != Allowed) return step;
    }
    if (keyboard) {
        if (browserPin) {
            // The first post must replace the full field. Later chunks can
            // only continue the same immutable delivery to the same control.
            if (!browserWindow() ||
                (kind == Type && ((browserTyped && !nextChunk) ||
                    !bd_web_omnibox_field(pinnedElement,pinnedWindow,boundPID,!nextChunk))) ||
                (kind == Key && browserTyped && [input isEqual:@"cmd+l"] &&
                    !bd_web_omnibox_field(pinnedElement,pinnedWindow,boundPID,NO)) ||
                (kind == Key && [input isEqual:@"return"] &&
                    (!pendingSearch.omnibox || !pendingLiteral.length || !browserTyped)) ||
                bd_now() >= axUntil) return Changed;
        }
        if (key && (!keyTarget(key) || bd_now() >= axUntil)) return Restricted;
        if (!sendKey(fence, key ? key->code : 0, kind == Type ? chunks[nextChunk] : nil,
                     key ? key->flags : 0)) return Invalid;
        if (generation != fence.generation) return Changed;
        if (browserPin) {
            browserPosted = bd_now();
            browserTyped = kind == Type;
        }
        return kind == Type && ++nextChunk < chunks.count ? ContinueAction : Allowed;
    }
    if (!travel.arrived) return moveStep(fence, point);
    if (!bd_marker_ready(point)) return Changed;
    if (kind == Move) return ready(fence) ? Allowed : Changed;
    if (!sendPointer(fence, kind, point, travel.clicked ? 2 : 1)) return Invalid;
    if (generation != fence.generation) return Changed;
    if (kind == DoubleClick && !travel.clicked) {
        travel.clicked = YES;
        return ContinueAction;
    }
    return Allowed;
}

int32_t bd_control_apply(int32_t kind, double x, double y, const uint8_t *text, uint64_t n, double expires) {
    @autoreleasepool {
        int32_t result = dispatchAction(kind, x, y, text, n, expires);
        if (result == Allowed) recordProof(kind);
        else if (result != ContinueAction && result != Refocus) clearProof();
        if (result == Allowed) observedFocus = observedWindow = observedRole = nil;
        if (result != ContinueAction && result != Refocus) clearPin();
        return result;
    }
}
