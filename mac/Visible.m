// Resolve a named installation, optionally animate to its Dock icon, launch
// once and verify its foreground window. Only the main thread can dispatch.
#import "Drive.h"
#import "Applications.h"
#import "VisibleInput.h"
#import "Marker.h"
#import <ApplicationServices/ApplicationServices.h>
#include <math.h>

#ifndef BD_VISIBLE_TEST
static CGRect screenBounds(uint32_t display) {
    return display && CGDisplayIsActive(display) ? CGDisplayBounds(display) : CGRectZero;
}
static NSRunningApplication *frontApp(void) { return NSWorkspace.sharedWorkspace.frontmostApplication; }
static void onWorker(void (^work)(void)) {
    // Installation lookups must never queue behind the user-input event loop.
    static dispatch_queue_t reads;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        reads = dispatch_queue_create("app.blooddrive.visible.observation", DISPATCH_QUEUE_SERIAL);
    });
    dispatch_async(reads, ^{ @autoreleasepool { work(); } });
}
static void onMain(void (^work)(void)) { dispatch_async(dispatch_get_main_queue(), work); }

// Only draw the optional marker on an icon for the exact resolved bundle.
static BOOL dockHit(CGPoint p, NSURL *bundle) {
    AXUIElementRef root = AXUIElementCreateSystemWide();
    if (!root) return NO;
    AXUIElementRef item = NULL;
    BOOL found = AXUIElementSetMessagingTimeout(root, 0.020f) == kAXErrorSuccess &&
        AXUIElementCopyElementAtPosition(root, p.x, p.y, &item) == kAXErrorSuccess;
    AXUIElementSetMessagingTimeout(root, 0);
    CFRelease(root);
    if (!found || !item) { if (item) CFRelease(item); return NO; }
    pid_t pid = 0;
    CFTypeRef role = NULL, url = NULL;
    BOOL ok = AXUIElementGetPid(item, &pid) == kAXErrorSuccess && pid > 0 &&
        [[NSRunningApplication runningApplicationWithProcessIdentifier:pid].bundleURL.path
            isEqual:@"/System/Library/CoreServices/Dock.app"] &&
        AXUIElementSetMessagingTimeout(item, 0.015f) == kAXErrorSuccess &&
        AXUIElementCopyAttributeValue(item, kAXSubroleAttribute, &role) == kAXErrorSuccess &&
        role && CFEqual(role, kAXApplicationDockItemSubrole) &&
        AXUIElementCopyAttributeValue(item, kAXURLAttribute, &url) == kAXErrorSuccess;
    id path = CFBridgingRelease(url);
    if (role) CFRelease(role);
    CFRelease(item);
    return ok && [path isKindOfClass:NSURL.class] && [path isFileURL] &&
        [[path URLByResolvingSymlinksInPath].path isEqual:bundle.URLByResolvingSymlinksInPath.path];
}
#endif

@interface BDVisibleOperation : NSObject
@property int32_t revision, expected, lookupStatus;
@property uint32_t display;
@property CGRect screen;
@property CGPoint start, point;
@property double expires, motion, dispatched;
@property BOOL pending, resolved, arrived, showIcon, posted;
@property(copy) NSString *text;
@property(strong) NSRunningApplication *app;
@property(strong) NSURL *bundle;
@property(strong) id installation;
@end
@implementation BDVisibleOperation
@end

// All mutable objects below belong to the main thread. A weak operation
// identity also invalidates any outstanding async reads, even for a retry
// with the same instruction number.
static BDVisibleOperation *active;
static void abandon(void) {
    active = nil;
    bd_marker_clear();
}
static BOOL foreground(NSRunningApplication *app) {
    return app && !app.terminated && !app.hidden && app.processIdentifier > 0 &&
        app.processIdentifier != getpid() && [frontApp() isEqual:app];
}
static BOOL sameApp(NSRunningApplication *app, NSURL *bundle) {
    return bundle.isFileURL && [app.bundleURL.path isEqual:bundle.path];
}
static BOOL onScreen(BDVisibleOperation *op, CGPoint p) {
    return isfinite(p.x) && isfinite(p.y) && CGRectContainsPoint(op.screen, p);
}
static BOOL validText(NSString *text) {
    return text.length && ![text rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].length &&
        ![text rangeOfCharacterFromSet:NSCharacterSet.newlineCharacterSet].length;
}

static int32_t fence(BDVisibleOperation *op) {
    if (!op || op != active) return BD_VISIBLE_CANCELLED;
    double now = bd_now();
    if (now >= op.expires) return BD_VISIBLE_EXPIRED;
    if (!op.display || op.display != bd_display_id() ||
        !CGRectEqualToRect(op.screen, screenBounds(op.display))) return BD_VISIBLE_CHANGED;
    int32_t access = bd_visible_access();
    if (access != BD_VISIBLE_COMPLETE) return access < 0 ? access : BD_VISIBLE_UNVERIFIED;
    if (bd_intervention_pending()) return BD_VISIBLE_TAKEOVER;
    return op == active ? BD_VISIBLE_COMPLETE : BD_VISIBLE_CANCELLED;
}

static void lookupBundle(BDVisibleOperation *op) {
    __weak BDVisibleOperation *weak = op;
    NSString *name = op.text;
    op.pending = YES;
    onWorker(^{
        if (!weak) return;
        NSURL *bundle = nil;
        NSInteger status = bd_visible_bundle_status(name, &bundle);
        id installation = bundle ? bd_app_installation(bundle) : nil;
        onMain(^{
            BDVisibleOperation *current = weak;
            if (!current || current != active) return;
            current.bundle = bundle;
            current.installation = installation;
            current.lookupStatus = (int32_t)status;
            current.pending = NO;
            current.resolved = YES;
        });
    });
}

static int32_t appTarget(BDVisibleOperation *op) {
    if (!op.resolved) {
        if (!op.pending) lookupBundle(op);
        return BD_VISIBLE_PENDING;
    }
    if (op.lookupStatus != BD_VISIBLE_COMPLETE || !op.bundle.isFileURL) {
        return op.lookupStatus == BD_VISIBLE_NO_APP ? BD_VISIBLE_NO_APP : BD_VISIBLE_MANUAL;
    }
    if (!op.installation) return BD_VISIBLE_CHANGED;
    NSString *label = op.bundle.lastPathComponent.stringByDeletingPathExtension;
    NSData *data = [label dataUsingEncoding:NSUTF8StringEncoding];
    if (bd_dock_locate(data.bytes, data.length) == 2) {
        op.point = CGPointMake(CGRectGetMinX(op.screen) + bd_dock_x() * CGRectGetWidth(op.screen),
                               CGRectGetMinY(op.screen) + bd_dock_y() * CGRectGetHeight(op.screen));
        op.showIcon = onScreen(op, op.point) && dockHit(op.point, op.bundle);
    }
    return BD_VISIBLE_COMPLETE;
}

static int32_t travel(BDVisibleOperation *op) {
    if (bd_voice_input_blocked(0)) return BD_VISIBLE_PENDING;
    if (!op.showIcon) return BD_VISIBLE_COMPLETE;
    double now = bd_now();
    if (!op.arrived) {
        if (!op.motion) {
            CGPoint origin;
            if (!bd_marker_origin(op.point, &origin)) return BD_VISIBLE_COMPLETE;
            op.start = origin;
            op.motion = now;
        }
        if (!isfinite(op.start.x) || !isfinite(op.start.y)) return BD_VISIBLE_COMPLETE;
        BOOL reduced = bd_reduce() || (bd_preference_flags() & 64);
        double t = reduced ? 1.0 : MIN(1.0, MAX(0.0, (now - op.motion) / 185.0));
        double eased = bd_marker_glide(t);
        CGPoint next = CGPointMake(op.start.x + eased * (op.point.x - op.start.x),
                                   op.start.y + eased * (op.point.y - op.start.y));
        if (!onScreen(op, next)) return BD_VISIBLE_COMPLETE;
        BOOL arrived = t >= 1.0;
        // An app launch never sends pointer events to the Dock. A moving
        // icon can invalidate the animation without changing the requested app.
        if (arrived) {
            next = op.point;
            if (!dockHit(next, op.bundle)) return BD_VISIBLE_COMPLETE;
        }
        op.arrived = arrived;
        if (!bd_marker_show(next, op.arrived)) return BD_VISIBLE_COMPLETE;
        return BD_VISIBLE_PENDING;
    }
    // A covered Dock cannot block opening a verified installation.
    if (now - op.motion > 550.0) return BD_VISIBLE_COMPLETE;
    return bd_marker_ready(op.point) ? BD_VISIBLE_COMPLETE : BD_VISIBLE_PENDING;
}

static int32_t launchTarget(BDVisibleOperation *op) {
    bd_marker_clear();
    __weak BDVisibleOperation *weak = op;
    return bd_app_launch(op.bundle, op.installation, ^int32_t{
        int32_t status = fence(op);
        if (status != BD_VISIBLE_COMPLETE) return status;
        if (bd_voice_input_blocked(0)) return BD_VISIBLE_PENDING;
        op.pending = YES;
        op.posted = YES;
        op.dispatched = bd_now();
        return BD_VISIBLE_COMPLETE;
    }, ^(NSRunningApplication *app) {
        onMain(^{
            BDVisibleOperation *current = weak;
            if (!current || current != active) return;
            current.pending = NO;
            if (sameApp(app, current.bundle) &&
                [current.installation isEqual:bd_app_installation(app.bundleURL)]) current.app = app;
        });
    });
}

static int32_t checkFocus(BDVisibleOperation *op) {
    if (bd_now() - op.dispatched >= 9000.0) return BD_VISIBLE_UNVERIFIED;
    if (op.pending) return BD_VISIBLE_PENDING;
    if (!op.app || op.app.terminated) return BD_VISIBLE_UNVERIFIED;
    NSRunningApplication *app = frontApp();
    if ([op.app isEqual:app] && foreground(app) && sameApp(app, op.bundle)) {
        bd_app_adopt(app);
        if ([app isEqual:bd_app_target()] && bd_app_window()) return BD_VISIBLE_COMPLETE;
    }
    return BD_VISIBLE_PENDING;
}

static int32_t runStep(BDVisibleOperation *op, int32_t step) {
    switch (step) {
        case BD_VISIBLE_RESOLVE: return appTarget(op);
        case BD_VISIBLE_TRAVEL: return travel(op);
        case BD_VISIBLE_CLICK: return launchTarget(op);
        case BD_VISIBLE_FOCUS: return checkFocus(op);
        default: return BD_VISIBLE_CHANGED;
    }
}

int32_t bd_visible(int32_t kind, int32_t target, int32_t revision,
                   const uint8_t *bytes, uint64_t n, double expires) {
    @autoreleasepool {
        if (![NSThread isMainThread]) return BD_VISIBLE_CANCELLED;
        if (kind == BD_VISIBLE_RESET) {
            abandon();
            return BD_VISIBLE_COMPLETE;
        }
        if (kind == BD_VISIBLE_HOLD) {
            // Only a read-only receipt can survive an interruption.
            if (active.expected != BD_VISIBLE_FOCUS) abandon();
            return BD_VISIBLE_COMPLETE;
        }
        if (target != BD_VISIBLE_APP || !bytes || !n || n > 160) {
            abandon();
            return BD_VISIBLE_MANUAL;
        }
        if (revision <= 0 || !isfinite(expires) || expires <= bd_now()) {
            abandon();
            return BD_VISIBLE_EXPIRED;
        }
        NSString *text = [[NSString alloc] initWithBytes:bytes length:n encoding:NSUTF8StringEncoding];
        if (!validText(text)) { abandon(); return BD_VISIBLE_MANUAL; }
        BOOL same = active && active.revision == revision &&
            active.expires == expires && [text isEqual:active.text];
        if (!same && kind == BD_VISIBLE_RESOLVE) {
            abandon();
            active = [BDVisibleOperation new];
            active.text = text;
            active.revision = revision;
            active.expected = BD_VISIBLE_RESOLVE;
            active.expires = expires;
            active.display = bd_display_id();
            active.screen = screenBounds(active.display);
        } else if (!same || active.expected != kind) {
            abandon();
            return BD_VISIBLE_CHANGED;
        }
        BDVisibleOperation *op = active;
        BOOL before = op.posted;
        int32_t status = fence(op);
        if (status > 0) status = runStep(op, kind);
        if (op != active) return op.posted != before ? BD_VISIBLE_UNCERTAIN : BD_VISIBLE_CANCELLED;
        if (status > 0) {
            int32_t after = fence(op);
            // A takeover after dispatch cannot undo a launch. Never retry it.
            if (after < 0) status = op.posted != before ? BD_VISIBLE_UNCERTAIN : after;
        }
        if (status == BD_VISIBLE_COMPLETE) {
            ++op.expected;
            if (kind == BD_VISIBLE_FOCUS) abandon();
        } else if (status != BD_VISIBLE_PENDING) abandon();
        return status;
    }
}
