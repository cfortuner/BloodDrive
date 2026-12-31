// A task stays on one display. Only a user-selected running app instance can
// be activated. All entry points run on the main thread. No launches or clipboard.
#import "Drive.h"
#import <ApplicationServices/ApplicationServices.h>
#import <Carbon/Carbon.h>
#include <math.h>
#include <unistd.h>

enum { Allowed = 1, ContinueTyping = 2, NoAccess = -2, Changed = -3, Restricted = -4, Invalid = -5, Refocus = -6 };
enum { Click = 1, DoubleClick, Type, Key, ScrollUp, ScrollDown, Move };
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
static NSDictionary<NSNumber *, NSRunningApplication *> *offered;
static NSArray<NSRunningApplication *> *approved;
static NSArray<NSNumber *> *approvedPIDs;
static NSData *appList;
static NSRunningApplication *switchFrom;
static double switchUntil;
static BOOL changedByUser, sawDestination;
static id activationObserver;
static CGWindowID boundWindow;
static double nextWindowSample;
static int32_t windowStatus;

static void clearWindow(void) {
    boundWindow = kCGNullWindowID;
    nextWindowSample = 0;
    windowStatus = 0;
}

static void clearPin(void) {
    pinnedElement = pinnedWindow = pinnedRole = nil;
    pinnedKind = 0;
    automatic = NO;
    [payload resetBytesInRange:NSMakeRange(0, payload.length)];
    payload = nil;
    deadline = 0;
    nextChunk = 0;
}

void bd_control_clear(void) {
    clearPin();
    clearWindow();
    if (activationObserver)
        [NSWorkspace.sharedWorkspace.notificationCenter removeObserver:activationObserver];
    activationObserver = nil;
    singleNavigation = NO;
    offered = nil;
    approved = nil;
    approvedPIDs = nil;
    appList = nil;
    switchFrom = nil;
    changedByUser = sawDestination = NO;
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

static BOOL trusted(void) { return AXIsProcessTrusted() && CGPreflightPostEventAccess(); }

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
            if ([app isEqual:boundApp]) {
                if (switchFrom) sawDestination = YES;
            } else if (app.processIdentifier != getpid() || switchFrom) {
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
        approvedPIDs = [ids copy];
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
        CGDirectDisplayID display = bd_display_id();
        if (!display || !CGDisplayIsActive(display)) return Changed;
        CGRect rect = CGDisplayBounds(display);
        if (CGRectIsEmpty(rect) || CGRectIsInfinite(rect)) return Changed;
        boundApp = app;
        boundPID = pid;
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
        if (!front || front.processIdentifier == getpid()) return 0;
        if (switchFrom) {
            if (switchFrom.terminated || bd_now() >= switchUntil) return -1;
            // Only the full check can finish activation after AX catches up.
            if ([front isEqual:switchFrom] || [front isEqual:boundApp]) return 0;
        }
        if (![front isEqual:boundApp]) {
            changedByUser = YES;
            return -1;
        }
        if (NSApp.keyWindow) return 0;
        return windowFocus(NO);
    }
}

static int32_t checkTarget(void) {
    if (!bindingIntact()) return Changed;
    if (!trusted()) return NoAccess;
    NSRunningApplication *front = NSWorkspace.sharedWorkspace.frontmostApplication;
    if (switchFrom) {
        if (bd_now() >= switchUntil || switchFrom.terminated) { changedByUser = YES; return Changed; }
        if (!sawDestination && [front isEqual:switchFrom]) return Refocus;
        if (![front isEqual:boundApp]) { changedByUser = YES; return Changed; }
        sawDestination = YES;
    }
    if (front.processIdentifier == getpid()) return Refocus;
    if (![front isEqual:boundApp] || bd_target_pid() != boundPID) {
        if (approved) changedByUser = YES;
        return Changed;
    }
    if (NSApp.keyWindow) return Refocus;
    CGEventFlags modifiers = kCGEventFlagMaskShift | kCGEventFlagMaskControl | kCGEventFlagMaskAlternate |
                             kCGEventFlagMaskCommand | kCGEventFlagMaskSecondaryFn;
    if (IsSecureEventInputEnabled() || (CGEventSourceFlagsState(kCGEventSourceStateCombinedSessionState) & modifiers) ||
        CGEventSourceButtonState(kCGEventSourceStateCombinedSessionState, kCGMouseButtonLeft) ||
        CGEventSourceButtonState(kCGEventSourceStateCombinedSessionState, kCGMouseButtonRight)) return Restricted;
    return Allowed;
}

// Query accessibility metadata only. Never read field contents or selected text.
static id attribute(AXUIElementRef element, CFStringRef name, AXError *error) {
    CFTypeRef value = NULL;
    AXError result = AXUIElementCopyAttributeValue(element, name, &value);
    if (error) *error = result;
    return CFBridgingRelease(value);
}

static BOOL safeElement(AXUIElementRef element, BOOL typing, NSString **identity) {
    AXUIElementSetMessagingTimeout(element, 0.15f);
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
    return [role isEqual:@"AXTextArea"] || [role isEqual:@"AXTextField"] ||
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
    AXUIElementRef hit = NULL;
    AXError err = AXUIElementCopyElementAtPosition(root, point.x, point.y, &hit);
    id element = CFBridgingRelease(hit);
    return err == kAXErrorSuccess ? element : nil;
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
    AXUIElementSetMessagingTimeout(system, 0.15f);
    BOOL keyboard = kind == Key || kind == Type;
    NSString *role = nil;
    AXError error;
    id focus = attribute(system, kAXFocusedUIElementAttribute, &error);
    if (focus && CFGetTypeID((__bridge CFTypeRef)focus) == AXUIElementGetTypeID()) {
        AXUIElementRef element = (__bridge AXUIElementRef)focus;
        pid_t pid = 0;
        if (AXUIElementGetPid(element, &pid) != kAXErrorSuccess || pid != boundPID)
            result = pid == getpid() || (switchFrom && pid == switchFrom.processIdentifier) ? Refocus : Changed;
        else if (!safeElement(element, kind == Type, &role)) result = Restricted;
        else if (!kind || keyboard) {
            CGRect rect;
            BOOL located = elementFrame(element, &rect);
            // Browser fields sometimes expose geometry only on their window.
            // Never replace a known off-display frame with its parent's frame.
            id window = keyboard || !located ? containingWindow(focus, role) : nil;
            if (!located && window) located = elementFrame((__bridge AXUIElementRef)window, &rect);
            if (!located || !CGRectIntersectsRect(rect, bounds)) result = Changed;
            else if (keyboard) result = verifyPin(focus, window, role, pin);
        }
    } else if (!kind || keyboard || error != kAXErrorNoValue) result = Restricted;
    if (result == Allowed && kind && !keyboard) {
        // A point over another app, the Dock, the menu bar or our panel is not
        // part of the approved target, even if the right app is still active.
        id hit = elementAt(system, point);
        pid_t pid = 0;
        if (hit && AXUIElementGetPid((__bridge AXUIElementRef)hit, &pid) == kAXErrorSuccess &&
            pid == getpid() && underOverlay(point)) {
            AXUIElementRef app = AXUIElementCreateApplication(boundPID);
            if (app) {
                AXUIElementSetMessagingTimeout(app, 0.15f);
                hit = elementAt(app, point);
                CFRelease(app);
            }
        }
        if (!belongsToTarget(hit)) result = Changed;
        else if (!safeElement((__bridge AXUIElementRef)hit, NO, &role)) result = Restricted;
        else result = verifyPin(hit, containingWindow(hit, role), role, pin);
    }
    CFRelease(system);
    // AX calls are synchronous and can take time. Check again just before use.
    if (result == Allowed && windowFocus(!nextChunk) < 0) result = Changed;
    if (result == Allowed) result = checkTarget();
    if (result == Allowed && switchFrom) switchFrom = nil;
    return result;
}

int32_t bd_control_check(void) {
    @autoreleasepool {
        int32_t result = inspect(0, CGPointZero, NO);
        if (result == Allowed) observeActivation();
        return result == Refocus && nextChunk ? Changed : result;
    }
}

int32_t bd_control_switch(const uint8_t *text, uint64_t n, double expires) {
    @autoreleasepool {
        if (!isfinite(expires) || !(bd_now() < expires) ||
            !text || n != 1 || text[0] < '1' || text[0] > '5') return Invalid;
        NSUInteger index = text[0] - '1';
        if (index >= approved.count || switchFrom || pinnedKind || changedByUser) return Changed;
        NSRunningApplication *next = approved[index];
        pid_t pid = approvedPIDs[index].intValue;
        if ([next isEqual:boundApp]) return Invalid;
        int32_t result = bd_control_check();
        if (result != Allowed) return result == Refocus ? Changed : result;
        if (!running(approved.firstObject, approvedPIDs.firstObject.intValue) ||
            !running(boundApp, boundPID) || !running(next, pid)) return Changed;
        if (restrictedApp(next)) return Restricted;
        result = checkTarget();
        if (result != Allowed) return result == Refocus ? Changed : result;
        // Synchronous AX checks may have exhausted the observation deadline.
        double activationTime = bd_now();
        if (!(activationTime < expires)) return Invalid;
        // Cooperatively request activation once. No forced activation, retries
        // or further input until both the foreground app and AX focus agree.
        switchFrom = boundApp;
        clearWindow();
        boundApp = next;
        boundPID = pid;
        sawDestination = NO;
        switchUntil = activationTime + 2000;
        if (![next activateWithOptions:0] || !boundApp || changedByUser) {
            bd_control_clear();
            return Changed;
        }
        return Allowed;
    }
}

static CGPoint displayPoint(double x, double y) {
    return CGPointMake(bounds.origin.x + MIN(x * bounds.size.width, bounds.size.width - 1),
                       bounds.origin.y + MIN(y * bounds.size.height, bounds.size.height - 1));
}

int32_t bd_control_pin(int32_t kind, double x, double y) {
    @autoreleasepool {
        clearPin();
        if (kind < Click || kind > Move || !isfinite(x) || !isfinite(y) ||
            x < 0 || y < 0 || x > 1 || y > 1) return Invalid;
        int32_t result = inspect(kind, displayPoint(x, y), YES);
        if (result != Allowed) { clearPin(); return result; }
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
    if ([@[@"AXTextField/", @"AXTextField/AXSearchField", @"AXTextArea/"] containsObject:pinnedRole]) {
        Boolean focusable = false, editable = false;
        return AXUIElementIsAttributeSettable(element, kAXFocusedAttribute, &focusable) == kAXErrorSuccess &&
            focusable && AXUIElementIsAttributeSettable(element, kAXValueAttribute, &editable) == kAXErrorSuccess &&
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
        clearPin();
        if (!singleNavigation || approved) return Changed;
        if (kind == Type || kind == Key || kind == DoubleClick) return 0;
        return pinNavigation(kind, x, y);
    }
}

int32_t bd_control_auto_pin(int32_t kind, double x, double y, const uint8_t *text, uint64_t n) {
    @autoreleasepool {
        clearPin();
        if (!approved) return Changed;
        BOOL keyboard = kind == Type || kind == Key;
        if (keyboard ? (!text || !n || n > 300) : n != 0) return Invalid;
        return pinNavigation(kind, x, y);
    }
}

static int32_t keyCode(NSString *name) {
    NSDictionary *keys = @{@"return": @(kVK_Return), @"tab": @(kVK_Tab), @"escape": @(kVK_Escape),
        @"space": @(kVK_Space), @"left": @(kVK_LeftArrow), @"right": @(kVK_RightArrow),
        @"up": @(kVK_UpArrow), @"down": @(kVK_DownArrow), @"backspace": @(kVK_Delete)};
    NSNumber *code = keys[name];
    return code ? code.intValue : -1;
}

// The system may truncate a long keyboard string. Send small composed-character
// chunks and reject oversized clusters before posting any part of the action.
static NSArray<NSString *> *textChunks(NSString *text) {
    NSMutableCharacterSet *blocked = [NSCharacterSet.controlCharacterSet mutableCopy];
    [blocked removeCharactersInString:@"\u200c\u200d"]; // Joining scripts and emoji.
    [blocked formUnionWithCharacterSet:NSCharacterSet.newlineCharacterSet];
    [blocked addCharactersInRange:NSMakeRange(0xf700, 0x200)]; // AppKit function keys.
    if ([text rangeOfCharacterFromSet:blocked].length) return nil;
    NSMutableArray *chunks = [NSMutableArray array];
    NSUInteger start = 0;
    for (NSUInteger i = 0; i < text.length;) {
        NSRange next = [text rangeOfComposedCharacterSequenceAtIndex:i];
        if (next.length > 16) return nil;
        if (NSMaxRange(next) - start > 16) {
            [chunks addObject:[text substringWithRange:NSMakeRange(start, i - start)]];
            start = i;
        }
        i = NSMaxRange(next);
    }
    [chunks addObject:[text substringFromIndex:start]];
    return chunks;
}

// Post to the approved process, never to whichever app happens to be active
// when the event is delivered. Allocate both halves before posting a down.
static BOOL post(CGEventRef down, CGEventRef up, BOOL pair) {
    BOOL ok = down && (!pair || up) && bd_now() < deadline;
    if (ok) {
        CGEventSetFlags(down, 0);
        CGEventPostToPid(boundPID, down);
        if (up) {
            CGEventSetFlags(up, 0);
            CGEventPostToPid(boundPID, up);
        }
    }
    if (down) CFRelease(down);
    if (up) CFRelease(up);
    return ok;
}

static BOOL sendKey(CGKeyCode code, NSString *chunk) {
    CGEventRef down = CGEventCreateKeyboardEvent(NULL, code, true);
    CGEventRef up = CGEventCreateKeyboardEvent(NULL, code, false);
    if (chunk && down && up) {
        UniChar chars[16];
        [chunk getCharacters:chars range:NSMakeRange(0, chunk.length)];
        CGEventKeyboardSetUnicodeString(down, chunk.length, chars);
        CGEventKeyboardSetUnicodeString(up, chunk.length, chars);
    }
    return post(down, up, YES);
}

static BOOL sendPointer(int32_t kind, CGPoint point, int clickCount) {
    if (kind == Move) {
        CGEventRef event = CGEventCreateMouseEvent(NULL, kCGEventMouseMoved, point, kCGMouseButtonLeft);
        if (!event) return NO;
        if (bd_now() >= deadline || CGWarpMouseCursorPosition(point) != kCGErrorSuccess) {
            CFRelease(event);
            return NO;
        }
        return post(event, NULL, NO);
    }
    if (kind == ScrollUp || kind == ScrollDown) {
        CGEventRef event = CGEventCreateScrollWheelEvent2(NULL, kCGScrollEventUnitLine, 1,
                                                          kind == ScrollUp ? 3 : -3, 0, 0);
        if (event) CGEventSetLocation(event, point);
        return post(event, NULL, NO);
    }
    CGEventRef down = CGEventCreateMouseEvent(NULL, kCGEventLeftMouseDown, point, kCGMouseButtonLeft);
    CGEventRef up = CGEventCreateMouseEvent(NULL, kCGEventLeftMouseUp, point, kCGMouseButtonLeft);
    if (down && up) {
        CGEventSetIntegerValueField(down, kCGMouseEventClickState, clickCount);
        CGEventSetIntegerValueField(up, kCGMouseEventClickState, clickCount);
    }
    return post(down, up, YES);
}

static int32_t dispatchAction(int32_t kind, double x, double y, const uint8_t *text, uint64_t n, double expires) {
    BOOL keyboard = kind == Type || kind == Key;
    if (kind < Click || kind > Move || !isfinite(x) || !isfinite(y) ||
        x < 0 || y < 0 || x > 1 || y > 1 || (keyboard ? (!text || !n || n > 300) : n != 0))
        return Invalid;
    if (!isfinite(expires) || bd_now() >= expires) return Invalid;
    if (kind != pinnedKind || !CGPointEqualToPoint(pinnedXY, CGPointMake(x, y))) return Changed;
    if (payload) {
        if (deadline != expires || payload.length != n || (n && memcmp(payload.bytes, text, n))) return Changed;
    } else {
        deadline = expires;
        payload = [NSMutableData dataWithBytes:text length:n];
    }
    NSString *input = keyboard ? [[NSString alloc] initWithData:payload encoding:NSUTF8StringEncoding] : nil;
    if (keyboard && !input.length) return Invalid;
    int32_t code = kind == Key ? keyCode(input) : 0;
    NSArray<NSString *> *chunks = kind == Type ? textChunks(input) : nil;
    if (code < 0 || (kind == Type && !chunks.count)) return Invalid;
    CGPoint point = displayPoint(x, y);
    NSUInteger count = kind == DoubleClick ? 2 : 1;
    for (NSUInteger i = 0; i < count; ++i) {
        int32_t result = inspect(kind, point, NO);
        // Never invite a retry after partially delivered text or clicks.
        if (result != Allowed) return (i || nextChunk) && result == Refocus ? Changed : result;
        if (automatic && (!simpleNavigation() || checkTarget() != Allowed)) return Changed;
        if (bd_now() >= deadline) return Invalid;
        if (automatic && kind == Click) {
            // Focus a field or select a verified tab directly. Do not click a
            // nearby clear button, submit glyph or tab-close affordance.
            AXUIElementRef element = (__bridge AXUIElementRef)pinnedElement;
            AXError error = [pinnedRole hasPrefix:@"AXRadioButton/"]
                ? AXUIElementPerformAction(element, kAXPressAction)
                : AXUIElementSetAttributeValue(element, kAXFocusedAttribute, kCFBooleanTrue);
            return error == kAXErrorSuccess ? Allowed : Invalid;
        }
        BOOL ok = keyboard ? sendKey(code, kind == Type ? chunks[nextChunk] : nil)
                           : sendPointer(kind, point, (int)i + 1);
        if (!ok) return Invalid;
    }
    // Yield to AppKit between chunks so Stop can revoke the remaining text.
    if (kind == Type && ++nextChunk < chunks.count) return ContinueTyping;
    return Allowed;
}

int32_t bd_control_apply(int32_t kind, double x, double y, const uint8_t *text, uint64_t n, double expires) {
    @autoreleasepool {
        int32_t result = dispatchAction(kind, x, y, text, n, expires);
        if (result != ContinueTyping && result != Refocus) clearPin();
        return result;
    }
}
