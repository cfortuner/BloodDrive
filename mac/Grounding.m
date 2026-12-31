// Read only the system Dock's accessibility tree. No focus, input, prompts,
// screen capture, or app names cross the bridge on the way back to Blood.
#import "Drive.h"
#import "Applications.h"
#import <ApplicationServices/ApplicationServices.h>
#include <math.h>

static CGPoint anchor = {-1, -1};
double bd_dock_x(void) { return anchor.x; }
double bd_dock_y(void) { return anchor.y; }

// Bound the whole lookup as well as each individual IPC on the event thread.
// An incomplete scan can't establish uniqueness.
static BOOL dockReady(id node, double until) {
    if (!node || CFGetTypeID((__bridge CFTypeRef)node) != AXUIElementGetTypeID()) return NO;
    double remaining = until - bd_now();
    return remaining > 1 && AXUIElementSetMessagingTimeout((__bridge AXUIElementRef)node,
        (float)(fmin(remaining, 12) / 1000)) == kAXErrorSuccess;
}

static id readDock(id node, CFStringRef key, double until) {
    if (!dockReady(node, until)) return nil;
    CFTypeRef value = NULL;
    AXError err = AXUIElementCopyAttributeValue((__bridge AXUIElementRef)node, key, &value);
    id result = CFBridgingRelease(value);
    return err == kAXErrorSuccess ? result : nil;
}

static int32_t findIcon(id dock, NSString *name, double until, id *match, NSString **label) {
    NSArray *children = readDock(dock, kAXChildrenAttribute, until);
    if (![children isKindOfClass:NSArray.class] || children.count > 16) return -1;
    id list = nil;
    for (id child in children) {
        id role = readDock(child, kAXRoleAttribute, until);
        if (![role isKindOfClass:NSString.class]) return -7;
        if (![role isEqual:(__bridge id)kAXListRole]) continue;
        if (list) return -6;
        list = child;
    }
    NSArray *items = readDock(list, kAXChildrenAttribute, until);
    if (![items isKindOfClass:NSArray.class] || items.count > 256) return -1;
    NSUInteger best = 0, count = 0;
    for (id item in items) {
        // Never request the titles of folders, documents or minimized windows.
        id kind = readDock(item, kAXSubroleAttribute, until);
        if (![kind isKindOfClass:NSString.class]) return -7;
        if (![kind isEqual:(__bridge id)kAXApplicationDockItemSubrole]) continue;
        NSString *title = readDock(item, kAXTitleAttribute, until);
        if (![title isKindOfClass:NSString.class] || !title.length) return -7;
        NSUInteger rank = bd_app_match(name, title);
        if (!rank || rank < best) continue;
        if (rank > best) { best = rank; count = 0; }
        ++count;
        *match = item;
        *label = [title copy];
    }
    return count > 1 ? -6 : count == 1 ? 2 : -1;
}

static BOOL iconRect(id item, CGRect screen, double until, CGRect *out) {
    id p = readDock(item, kAXPositionAttribute, until);
    id s = readDock(item, kAXSizeAttribute, until);
    CGRect rect;
    if (!p || !s || CFGetTypeID((__bridge CFTypeRef)p) != AXValueGetTypeID() ||
        CFGetTypeID((__bridge CFTypeRef)s) != AXValueGetTypeID() ||
        !AXValueGetValue((__bridge AXValueRef)p, kAXValueCGPointType, &rect.origin) ||
        !AXValueGetValue((__bridge AXValueRef)s, kAXValueCGSizeType, &rect.size) ||
        !isfinite(rect.origin.x) || !isfinite(rect.origin.y) ||
        !isfinite(rect.size.width) || !isfinite(rect.size.height) ||
        rect.size.width <= 0 || rect.size.height <= 0 || !CGRectContainsRect(screen, rect)) return NO;
    *out = rect;
    return YES;
}

static BOOL iconCenter(id dock, id item, NSString *label, CGRect screen, double until, CGPoint *point) {
    CGRect rect, fresh;
    if (!iconRect(item, screen, until, &rect)) return NO;
    // AX and CGDisplayBounds share global top-left points, even on Retina
    // and displays left of or above the primary screen. No scale or y flip.
    CGPoint center = CGPointMake(CGRectGetMidX(rect), CGRectGetMidY(rect));
    if (!dockReady(dock, until)) return NO;
    AXUIElementRef hit = NULL;
    AXError err = AXUIElementCopyElementAtPosition((__bridge AXUIElementRef)dock, center.x, center.y, &hit);
    id actual = CFBridgingRelease(hit);
    // Magnification and Dock reordering can move or reuse the item while
    // the hit test is in flight. Never transfer a hint to its replacement.
    if (err != kAXErrorSuccess || ![actual isEqual:item] ||
        ![readDock(item, kAXSubroleAttribute, until) isEqual:(__bridge id)kAXApplicationDockItemSubrole] ||
        ![label isEqual:readDock(item, kAXTitleAttribute, until)] ||
        !iconRect(item, screen, until, &fresh) || !CGRectEqualToRect(rect, fresh)) return NO;
    *point = CGPointMake((center.x - screen.origin.x) / screen.size.width,
                         (center.y - screen.origin.y) / screen.size.height);
    return YES;
}

static CGSize displayPixels(CGDirectDisplayID display) {
    CGDisplayModeRef mode = CGDisplayCopyDisplayMode(display);
    if (!mode) return CGSizeZero;
    CGSize pixels = CGSizeMake(CGDisplayModeGetPixelWidth(mode), CGDisplayModeGetPixelHeight(mode));
    CGDisplayModeRelease(mode);
    return pixels;
}

int32_t bd_dock_locate(const uint8_t *bytes, uint64_t n) {
    @autoreleasepool {
        anchor = CGPointMake(-1, -1);
        double until = bd_now() + 65;
        if (!bytes || !n || n > 160) return -4;
        NSString *name = [[NSString alloc] initWithBytes:bytes length:n encoding:NSUTF8StringEncoding];
        if (!name.length || [name rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].length) return -4;
        if (!AXIsProcessTrusted()) return -2;
        CGDirectDisplayID display = bd_display_id();
        if (!display || !CGDisplayIsActive(display)) return -3;
        CGRect screen = CGDisplayBounds(display);
        CGSize pixels = displayPixels(display);
        if (CGRectIsEmpty(screen) || CGRectIsInfinite(screen) || !pixels.width || !pixels.height) return -3;
        NSArray *apps = [NSRunningApplication runningApplicationsWithBundleIdentifier:@"com.apple.dock"];
        NSRunningApplication *app = apps.firstObject;
        if (apps.count != 1 || app.terminated || app.processIdentifier <= 0 ||
            ![app.bundleURL.path isEqual:@"/System/Library/CoreServices/Dock.app"]) return -1;
        id dock = CFBridgingRelease(AXUIElementCreateApplication(app.processIdentifier));
        id item = nil;
        NSString *label = nil;
        int32_t state = findIcon(dock, name, until, &item, &label);
        if (state != 2) return state;
        CGPoint point;
        if (!iconCenter(dock, item, label, screen, until, &point)) return -7;
        if (bd_display_id() != display || !CGDisplayIsActive(display) ||
            !CGRectEqualToRect(screen, CGDisplayBounds(display)) ||
            !CGSizeEqualToSize(pixels, displayPixels(display)) || app.terminated || bd_now() >= until) return -3;
        anchor = point;
        return 2;
    }
}
