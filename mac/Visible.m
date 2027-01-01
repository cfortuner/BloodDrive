// Native half of VisibleRoute. Blood decides which step to run. This object
// binds that step to one observed window and one literal. Callbacks only
// return observations; nothing on a worker can move or type.
#import "Drive.h"
#import "Applications.h"
#import "WebAX.h"
#import "VisibleInput.h"
#import "VisibleReview.h"
#import "Marker.h"
#import <ApplicationServices/ApplicationServices.h>
#include <math.h>

#ifndef BD_VISIBLE_TEST
static CGRect screenBounds(uint32_t display) {
    return display && CGDisplayIsActive(display) ? CGDisplayBounds(display) : CGRectZero;
}
static pid_t dockProcess(void) {
    NSArray *apps = [NSRunningApplication runningApplicationsWithBundleIdentifier:@"com.apple.dock"];
    NSRunningApplication *app = apps.firstObject;
    return apps.count == 1 && !app.terminated &&
        [app.bundleURL.path isEqual:@"/System/Library/CoreServices/Dock.app"] ? app.processIdentifier : -1;
}
static NSRunningApplication *frontApp(void) { return NSWorkspace.sharedWorkspace.frontmostApplication; }
static void onWorker(void (^work)(void)) {
    // Slow AX tree walks must never queue behind the user-input event loop.
    static dispatch_queue_t reads;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        reads = dispatch_queue_create("app.blooddrive.visible.observation", DISPATCH_QUEUE_SERIAL);
    });
    dispatch_async(reads, ^{ @autoreleasepool { work(); } });
}
static void onMain(void (^work)(void)) { dispatch_async(dispatch_get_main_queue(), work); }

// A title alone cannot authorize a click. Recheck the system's topmost
// element and the Dock item's installed file URL, including after hover.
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
@property int32_t target, revision, expected, lookupStatus;
@property pid_t dockPID;
@property uint32_t display;
@property CGRect screen;
@property CGPoint start, point;
@property double expires, began, nextRead, motion, dispatched, approvalUntil;
@property BOOL pending, resolved, arrived, selected, matched, verified;
@property NSUInteger chunk;
@property NSUInteger posted;
@property(copy) NSString *text, *before, *sent;
@property(copy) NSArray<NSString *> *chunks;
@property(strong) NSRunningApplication *app;
@property(strong) NSURL *bundle;
@property(strong) BDVisibleField *field;
@end
@implementation BDVisibleOperation
@end

// All mutable objects below belong to the main thread. A weak operation
// identity also invalidates any outstanding async reads, even for a retry
// with the same instruction number.
static BDVisibleOperation *active;
static NSURL *verifiedOrigin;
static NSRunningApplication *verifiedBrowser;
static id verifiedPage;
static NSString *ownedDraft;
static BDVisibleField *ownedField;

static void clearDraft(void) { ownedField = nil; ownedDraft = nil; }
static void forgetSite(void) {
    verifiedBrowser = nil;
    verifiedPage = nil;
    verifiedOrigin = nil;
    clearDraft();
}
static void abandon(void) {
    active = nil;
    bd_visible_dismiss();
    bd_marker_clear();
}
static BOOL launching(BDVisibleOperation *op) {
    return op.target == BD_VISIBLE_APP || op.target == BD_VISIBLE_BROWSER;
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
static BOOL validText(int32_t target, NSString *text, uint64_t length) {
    if (!text.length || [text rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].length ||
        [text rangeOfCharacterFromSet:NSCharacterSet.newlineCharacterSet].length) return NO;
    if (target == BD_VISIBLE_APP) return length <= 160;
    if (target == BD_VISIBLE_SEARCH) return length <= 300;
    if (target != BD_VISIBLE_HOME && target != BD_VISIBLE_BROWSER) return NO;
    return [text rangeOfString:@"^https://[A-Za-z0-9.-]+\\.[A-Za-z]{2,63}/?\\z"
                       options:NSRegularExpressionSearch].location != NSNotFound;
}

static int32_t fence(BDVisibleOperation *op) {
    if (!op || op != active) return BD_VISIBLE_CANCELLED;
    double now = bd_now();
    if (now >= op.expires || (op.approvalUntil && now >= op.approvalUntil)) return BD_VISIBLE_EXPIRED;
    if (!op.display || op.display != bd_display_id() ||
        !CGRectEqualToRect(op.screen, screenBounds(op.display))) return BD_VISIBLE_CHANGED;
    int32_t access = bd_visible_access();
    if (access != BD_VISIBLE_COMPLETE) return access < 0 ? access : BD_VISIBLE_UNVERIFIED;
    if (bd_intervention_pending()) return BD_VISIBLE_TAKEOVER;
    return op == active ? BD_VISIBLE_COMPLETE : BD_VISIBLE_CANCELLED;
}

static int32_t failedInput(BDVisibleOperation *op) {
    int32_t status = fence(op);
    // A partial, onset or rotation may land during a blocking target read.
    // Nothing was posted. Let Blood consume that interruption on its next
    // poll instead of reporting a physical takeover or an uncertain post.
    if (status > 0 && bd_voice_input_blocked(op.target == BD_VISIBLE_APP)) return BD_VISIBLE_PENDING;
    return status < 0 ? status : BD_VISIBLE_UNVERIFIED;
}
static BOOL guard(BDVisibleOperation *op) {
    if (fence(op) < 0) return NO;
    if (launching(op) ? op.dockPID <= 0 || op.dockPID != dockProcess() : !foreground(op.app)) return NO;
    // An explicit app is the only early target. A default-browser launch
    // for a website also hits the Dock, but must wait for a final request.
    if (bd_voice_input_blocked(op.target == BD_VISIBLE_APP)) return NO;
    return bd_visible_guard(launching(op) ? op.dockPID : op.app.processIdentifier,
        op.approvalUntil ? MIN(op.approvalUntil, op.expires) : op.expires);
}

static void lookupBundle(BDVisibleOperation *op) {
    __weak BDVisibleOperation *weak = op;
    NSString *name = op.text;
    BOOL useDefault = op.target == BD_VISIBLE_BROWSER;
    op.pending = YES;
    onWorker(^{
        if (!weak) return;
        NSURL *bundle = nil;
        NSInteger status = BD_VISIBLE_MANUAL;
        if (useDefault) {
            bundle = bd_visible_bundle(nil, YES);
            if (bundle) status = BD_VISIBLE_COMPLETE;
        } else status = bd_visible_bundle_status(name, &bundle);
        onMain(^{
            BDVisibleOperation *current = weak;
            if (!current || current != active) return;
            current.bundle = bundle;
            current.lookupStatus = (int32_t)status;
            current.pending = NO;
            current.resolved = YES;
        });
    });
}

static int32_t dockTarget(BDVisibleOperation *op) {
    if (!op.resolved) {
        if (!op.pending) lookupBundle(op);
        return BD_VISIBLE_PENDING;
    }
    if (op.lookupStatus != BD_VISIBLE_COMPLETE || !op.bundle.isFileURL) {
        return op.target == BD_VISIBLE_APP && op.lookupStatus == BD_VISIBLE_NO_APP ?
            BD_VISIBLE_NO_APP : BD_VISIBLE_MANUAL;
    }
    NSString *label = op.bundle.lastPathComponent.stringByDeletingPathExtension;
    NSData *data = [label dataUsingEncoding:NSUTF8StringEncoding];
    op.dockPID = dockProcess();
    if (op.dockPID <= 0) return BD_VISIBLE_MANUAL;
    if (bd_dock_locate(data.bytes, data.length) != 2) return BD_VISIBLE_MANUAL;
    op.point = CGPointMake(CGRectGetMinX(op.screen) + bd_dock_x() * CGRectGetWidth(op.screen),
                           CGRectGetMinY(op.screen) + bd_dock_y() * CGRectGetHeight(op.screen));
    return onScreen(op, op.point) && dockHit(op.point, op.bundle) ? BD_VISIBLE_COMPLETE : BD_VISIBLE_MANUAL;
}

static void observeField(BDVisibleOperation *op) {
    __weak BDVisibleOperation *weak = op;
    BOOL address = op.target == BD_VISIBLE_HOME;
    pid_t pid = op.app.processIdentifier;
    NSURL *origin = address ? nil : verifiedOrigin;
    op.pending = YES;
    onWorker(^{
        if (!weak) return;
        BDVisibleField *field = [BDVisibleField locate:pid address:address origin:origin];
        onMain(^{
            BDVisibleOperation *current = weak;
            if (!current || current != active) return;
            current.pending = NO;
            current.field = field;
            current.nextRead = bd_now() + 140.0;
        });
    });
}

static int32_t fieldTarget(BDVisibleOperation *op) {
    BOOL search = op.target == BD_VISIBLE_SEARCH;
    if (!op.app) {
        NSRunningApplication *app = search ? verifiedBrowser : bd_app_target();
        if (!app && !search) app = frontApp();
        if (search && (!verifiedOrigin || !verifiedPage || !app)) return BD_VISIBLE_MANUAL;
        if (!foreground(app) || !bd_visible_is_browser(app.bundleURL)) {
            return search || bd_app_target() ? BD_VISIBLE_CHANGED : BD_VISIBLE_NEEDS_BROWSER;
        }
        op.app = app;
    }
    if (!foreground(op.app)) return BD_VISIBLE_CHANGED;
    if (!op.field) {
        if (bd_now() - op.began > 7000.0) return BD_VISIBLE_MANUAL;
        if (!op.pending && bd_now() >= op.nextRead) observeField(op);
        return BD_VISIBLE_PENDING;
    }
    id expected = search ? verifiedPage : bd_app_window();
    id actual = search ? op.field.pageIdentity : op.field.window;
    if (!actual || (expected && ![expected isEqual:actual])) return BD_VISIBLE_CHANGED;
    op.point = op.field.point;
    if (!onScreen(op, op.point) || ![op.field matches:YES]) return BD_VISIBLE_CHANGED;
    return BD_VISIBLE_COMPLETE;
}


static int32_t travel(BDVisibleOperation *op) {
    double now = bd_now();
    if (!op.arrived) {
        if (!op.motion) {
            CGPoint origin;
            if (!bd_marker_origin(op.point, &origin)) return BD_VISIBLE_CHANGED;
            op.start = origin;
            op.motion = now;
        }
        if (!isfinite(op.start.x) || !isfinite(op.start.y)) return BD_VISIBLE_CHANGED;
        BOOL reduced = bd_reduce() || (bd_preference_flags() & 64);
        double t = reduced ? 1.0 : MIN(1.0, MAX(0.0, (now - op.motion) / 185.0));
        double eased = t * t * (3.0 - 2.0 * t);
        CGPoint next = CGPointMake(op.start.x + eased * (op.point.x - op.start.x),
                                   op.start.y + eased * (op.point.y - op.start.y));
        if (!onScreen(op, next)) return BD_VISIBLE_MANUAL;
        BOOL arrived = t >= 1.0;
        // Intermediate motion is entirely ours. The OS pointer stays with
        // the user. The verified process receives one hover at the tip.
        if (arrived) {
            next = op.point;
            if (launching(op) ? !dockHit(next, op.bundle) : ![op.field matches:YES]) return BD_VISIBLE_CHANGED;
            if (!guard(op) || !bd_visible_move(next)) return failedInput(op);
        }
        op.arrived = arrived;
        if (!bd_marker_show(next, op.arrived)) return BD_VISIBLE_MANUAL;
        return BD_VISIBLE_PENDING;
    }
    if (now - op.motion > 2000.0) return BD_VISIBLE_UNVERIFIED;
    return bd_marker_ready(op.point) ? BD_VISIBLE_COMPLETE : BD_VISIBLE_PENDING;
}

static int32_t clickTarget(BDVisibleOperation *op) {
    if (!op.arrived || !bd_marker_ready(op.point) || !onScreen(op, op.point)) return BD_VISIBLE_CHANGED;
    BOOL valid = launching(op) ? dockHit(op.point, op.bundle) : [op.field matches:YES];
    if (!valid) return BD_VISIBLE_CHANGED;
    if (!guard(op) || !bd_visible_click(op.point)) return failedInput(op);
    op.posted++;
    op.dispatched = bd_now();
    bd_marker_clear();
    return BD_VISIBLE_COMPLETE;
}

static int32_t checkFocus(BDVisibleOperation *op) {
    if (launching(op)) {
        NSRunningApplication *app = frontApp();
        if (foreground(app) && sameApp(app, op.bundle)) {
            bd_app_adopt(app);
            if ([app isEqual:bd_app_target()] && bd_app_window()) {
                forgetSite();
                return BD_VISIBLE_COMPLETE;
            }
        }
        return bd_now() - op.dispatched < 9000.0 ? BD_VISIBLE_PENDING : BD_VISIBLE_UNVERIFIED;
    }
    if (!foreground(op.app)) return BD_VISIBLE_CHANGED;
    if (!op.field.focused) {
        return bd_now() - op.dispatched < 1400.0 ? BD_VISIBLE_PENDING : BD_VISIBLE_UNVERIFIED;
    }
    if (![op.field matches:NO]) return BD_VISIBLE_CHANGED;
    NSString *value = op.field.value;
    if (!value) return BD_VISIBLE_UNVERIFIED;
    // Never select or erase a preexisting search draft. A correction may
    // replace an exact prefix we typed or the verified result field's echo.
    if (op.target == BD_VISIBLE_SEARCH && value.length &&
        (![ownedDraft isEqual:value] || ![op.field sameTarget:ownedField])) return BD_VISIBLE_MANUAL;
    op.before = value;
    op.sent = @"";
    op.chunks = bd_visible_chunks(op.text);
    if (!op.chunks.count || ![[op.chunks componentsJoinedByString:@""] isEqual:op.text])
        return BD_VISIBLE_MANUAL;
    return BD_VISIBLE_COMPLETE;
}

static BOOL canEdit(BDVisibleOperation *op) {
    return foreground(op.app) && [op.field matches:NO] && op.field.focused;
}

static int32_t reviewEdit(BDVisibleOperation *op) {
    if (!canEdit(op) || ![op.before isEqual:op.field.value]) return BD_VISIBLE_CHANGED;
    int32_t result = bd_visible_review(op.text, op.target == BD_VISIBLE_HOME, op.expires);
    if (result == BD_VISIBLE_COMPLETE) {
        op.approvalUntil = MIN(op.expires, bd_now() + 12000.0);
        bd_visible_dismiss();
    }
    return result;
}

static int32_t typeChunk(BDVisibleOperation *op) {
    if (!op.approvalUntil || !canEdit(op)) return BD_VISIBLE_CHANGED;
    NSString *expected = op.chunk ? op.sent : op.before;
    NSString *actual = op.field.value;
    if (!actual || ![actual isEqual:expected]) {
        // Give asynchronous key delivery a chance to settle, never resend.
        if (op.chunk && bd_now() - op.dispatched < 450.0) return BD_VISIBLE_PENDING;
        return BD_VISIBLE_CHANGED;
    }
    if (!op.chunk && actual.length) {
        if (!op.selected) {
            if (!guard(op) || !bd_visible_select_all()) return failedInput(op);
            op.posted++;
            op.selected = YES;
            op.dispatched = bd_now();
            return BD_VISIBLE_PENDING;
        }
        if (!op.field.allSelected)
            return bd_now() - op.dispatched < 450.0 ? BD_VISIBLE_PENDING : BD_VISIBLE_CHANGED;
    }
    if (op.chunk >= op.chunks.count) return BD_VISIBLE_CHANGED;
    NSString *chunk = op.chunks[op.chunk];
    if (!guard(op) || !bd_visible_type(chunk)) return failedInput(op);
    op.posted++;
    op.dispatched = bd_now();
    op.sent = [op.sent stringByAppendingString:chunk];
    ++op.chunk;
    if (op.target == BD_VISIBLE_SEARCH) {
        ownedField = op.field;
        ownedDraft = op.sent;
    }
    return op.chunk == op.chunks.count ? BD_VISIBLE_COMPLETE : BD_VISIBLE_PENDING;
}

static int32_t checkLiteral(BDVisibleOperation *op) {
    if (!op.approvalUntil || !canEdit(op)) return BD_VISIBLE_CHANGED;
    if (![op.text isEqual:op.field.value])
        return bd_now() - op.dispatched < 600.0 ? BD_VISIBLE_PENDING : BD_VISIBLE_UNVERIFIED;
    op.matched = YES;
    return BD_VISIBLE_COMPLETE;
}

static int32_t submitField(BDVisibleOperation *op) {
    if (!op.approvalUntil || !op.matched || !canEdit(op) || ![op.text isEqual:op.field.value])
        return BD_VISIBLE_CHANGED;
    if (!guard(op) || !bd_visible_return()) return failedInput(op);
    op.posted++;
    op.dispatched = bd_now();
    op.approvalUntil = 0;
    op.nextRead = op.dispatched + 100.0;
    return BD_VISIBLE_COMPLETE;
}

static int32_t verifyResult(BDVisibleOperation *op) {
    if (!foreground(op.app)) return BD_VISIBLE_CHANGED;
    if (bd_now() - op.dispatched > 16000.0) return BD_VISIBLE_UNVERIFIED;
    if (op.verified) {
        if (![op.field resultCurrent]) return BD_VISIBLE_CHANGED;
        id page = op.field.resultIdentity;
        if (!page) return BD_VISIBLE_CHANGED;
        bd_app_adopt(op.app);
        if (![bd_app_target() isEqual:op.app] || ![bd_app_window() isEqual:op.field.window])
            return BD_VISIBLE_CHANGED;
        if (op.target == BD_VISIBLE_HOME) {
            forgetSite();
            verifiedOrigin = [NSURL URLWithString:op.text];
            verifiedBrowser = op.app;
        } else {
            // A new document must not inherit a stale pre-Return field.
            // A correction still needs a new lookup, value check and review.
            ownedField = op.field.resultDraft;
            ownedDraft = ownedField ? op.text : nil;
        }
        verifiedPage = page;
        return BD_VISIBLE_COMPLETE;
    }
    if (!op.pending && bd_now() >= op.nextRead) {
        op.pending = YES;
        __weak BDVisibleOperation *weak = op;
        NSString *literal = op.text;
        BDVisibleField *field = op.field;
        onWorker(^{
            if (!weak) return;
            BOOL verified = [field verified:literal];
            onMain(^{
                BDVisibleOperation *current = weak;
                if (!current || current != active) return;
                current.pending = NO;
                current.verified = verified;
                current.nextRead = bd_now() + 180.0;
            });
        });
    }
    return BD_VISIBLE_PENDING;
}

static int32_t runStep(BDVisibleOperation *op, int32_t step) {
    switch (step) {
        case BD_VISIBLE_RESOLVE: return launching(op) ? dockTarget(op) : fieldTarget(op);
        case BD_VISIBLE_TRAVEL: return travel(op);
        case BD_VISIBLE_CLICK: return clickTarget(op);
        case BD_VISIBLE_FOCUS: return checkFocus(op);
        case BD_VISIBLE_REVIEW: return reviewEdit(op);
        case BD_VISIBLE_TYPE: return typeChunk(op);
        case BD_VISIBLE_FIELD: return checkLiteral(op);
        case BD_VISIBLE_RETURN: return submitField(op);
        case BD_VISIBLE_RESULT: return verifyResult(op);
        default: return BD_VISIBLE_CHANGED;
    }
}

int32_t bd_visible(int32_t kind, int32_t target, int32_t revision,
                   const uint8_t *bytes, uint64_t n, double expires) {
    @autoreleasepool {
        if (![NSThread isMainThread]) return BD_VISIBLE_CANCELLED;
        if (kind == BD_VISIBLE_RESET) {
            abandon();
            forgetSite();
            return BD_VISIBLE_COMPLETE;
        }
        if (kind == BD_VISIBLE_HOLD) {
            // A dispatched launch or Return may still produce a receipt.
            // No other authority, including an approval, survives a hold.
            if (active.expected != BD_VISIBLE_RESULT &&
                !(active.expected == BD_VISIBLE_FOCUS && launching(active))) abandon();
            return BD_VISIBLE_COMPLETE;
        }
        if (!bytes || !n || n > 2048 || revision <= 0 || !isfinite(expires) || expires <= bd_now()) {
            abandon();
            return BD_VISIBLE_EXPIRED;
        }
        NSString *text = [[NSString alloc] initWithBytes:bytes length:n encoding:NSUTF8StringEncoding];
        if (!validText(target, text, n)) { abandon(); return BD_VISIBLE_MANUAL; }
        BOOL same = active && active.target == target && active.revision == revision &&
            active.expires == expires && [text isEqual:active.text];
        if (!same && kind == BD_VISIBLE_RESOLVE) {
            abandon();
            active = [BDVisibleOperation new];
            active.text = text;
            active.target = target;
            active.revision = revision;
            active.expected = BD_VISIBLE_RESOLVE;
            active.expires = expires;
            active.began = bd_now();
            active.display = bd_display_id();
            active.screen = screenBounds(active.display);
        } else if (!same || active.expected != kind) {
            abandon();
            return BD_VISIBLE_CHANGED;
        }
        BDVisibleOperation *op = active;
        NSUInteger before = op.posted;
        int32_t status = fence(op);
        if (status > 0) status = runStep(op, kind);
        if (op != active) return op.posted != before ? BD_VISIBLE_UNCERTAIN : BD_VISIBLE_CANCELLED;
        if (status > 0) {
            int32_t after = fence(op);
            // Taking over just after a click or key pair does not retract
            // that pair. A resumable status here could submit it twice.
            if (after < 0) status = op.posted != before ? BD_VISIBLE_UNCERTAIN : after;
        }
        if (status == BD_VISIBLE_COMPLETE) {
            ++op.expected;
            if (kind == BD_VISIBLE_RESULT || (kind == BD_VISIBLE_FOCUS && launching(op))) abandon();
        } else if (status != BD_VISIBLE_PENDING) abandon();
        return status;
    }
}
