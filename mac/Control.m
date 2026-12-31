// A binding belongs to one approved external app instance and one display.
// All entry points run on the main thread. No prompts, activation or clipboard.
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

static void clearPin(void) {
    pinnedElement = pinnedWindow = pinnedRole = nil;
    pinnedKind = 0;
    [payload resetBytesInRange:NSMakeRange(0, payload.length)];
    payload = nil;
    deadline = 0;
    nextChunk = 0;
}

void bd_control_clear(void) {
    clearPin();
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

static int32_t checkTarget(void) {
    if (!boundApp || boundApp.terminated || boundApp.hidden || boundApp.processIdentifier != boundPID ||
        bd_display_id() != boundDisplay || !CGDisplayIsActive(boundDisplay) ||
        !CGRectEqualToRect(CGDisplayBounds(boundDisplay), bounds)) return Changed;
    if (!trusted()) return NoAccess;
    NSRunningApplication *front = NSWorkspace.sharedWorkspace.frontmostApplication;
    if (front.processIdentifier == getpid()) return Refocus;
    if (![front isEqual:boundApp] || bd_target_pid() != boundPID) return Changed;
    if (NSApp.keyWindow) return Refocus;
    CGEventFlags modifiers = kCGEventFlagMaskShift | kCGEventFlagMaskControl | kCGEventFlagMaskAlternate |
                             kCGEventFlagMaskCommand | kCGEventFlagMaskSecondaryFn;
    if (IsSecureEventInputEnabled() || (CGEventSourceFlagsState(kCGEventSourceStateCombinedSessionState) & modifiers) ||
        CGEventSourceButtonState(kCGEventSourceStateCombinedSessionState, kCGMouseButtonLeft) ||
        CGEventSourceButtonState(kCGEventSourceStateCombinedSessionState, kCGMouseButtonRight)) return Restricted;
    return Allowed;
}

// Query roles and geometry only. Never read field contents or selected text.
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
            result = pid == getpid() ? Refocus : Changed;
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
    return result == Allowed ? checkTarget() : result;
}

int32_t bd_control_check(void) {
    @autoreleasepool {
        int32_t result = inspect(0, CGPointZero, NO);
        return result == Refocus && nextChunk ? Changed : result;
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
        if (bd_now() >= deadline) return Invalid;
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
