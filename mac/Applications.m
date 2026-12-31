// The visible route resolves an installed bundle without opening it. The input
// owner verifies the Dock target and adopts the observed foreground instance.
#import "Applications.h"
#import "Drive.h"
#import <ApplicationServices/ApplicationServices.h>
#import <Carbon/Carbon.h>
#include <unistd.h>

enum { NoAccess = -2, Changed = -3, Unsafe = -4,
       Unverified = -7, Declined = -8, Pending = 1, Verified = 2 };
enum { Idle, Reviewing, Approved, CheckingClose };
static int phase;
static NSRunningApplication *target;
static id pinnedWindow;
static uint32_t display;
static double deadline, nextCheck;

static NSString *appName(const uint8_t *bytes, uint64_t count) {
    if (!bytes || !count || count > 160) return nil;
    NSString *name = [[NSString alloc] initWithBytes:bytes length:count encoding:NSUTF8StringEncoding];
    name = [name stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    if ([name.lowercaseString hasSuffix:@".app"]) name = name.stringByDeletingPathExtension;
    if (!name.length || [name hasPrefix:@"."] ||
        [name rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].length ||
        [name rangeOfCharacterFromSet:NSCharacterSet.newlineCharacterSet].length ||
        [name rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"/\\:~"]].length ||
        ![name rangeOfCharacterFromSet:NSCharacterSet.alphanumericCharacterSet].length) return nil;
    return name.lowercaseString;
}

// Resolve from a small set of installation roots. Never treat user input as a
// path, bundle identifier, URL, shell argument, or a query for arbitrary files.
static NSArray<NSURL *> *bundlesIn(NSString *name, NSArray<NSString *> *roots) {
    NSFileManager *files = NSFileManager.defaultManager;
    NSMutableArray *matches = [NSMutableArray array];
    for (NSString *root in roots) {
        for (NSString *entry in [files contentsOfDirectoryAtPath:root error:nil]) {
            if (![entry.pathExtension.lowercaseString isEqual:@"app"] || [entry hasPrefix:@"."]) continue;
            if (!bd_app_match(name,entry.stringByDeletingPathExtension)) continue;
            NSString *path = [root stringByAppendingPathComponent:entry];
            if (![path.stringByResolvingSymlinksInPath isEqual:path]) continue;
            NSBundle *bundle = [NSBundle bundleWithPath:path];
            NSDictionary *info = bundle.infoDictionary;
            if (![info[@"CFBundlePackageType"] isEqual:@"APPL"] || !bundle.bundleIdentifier.length ||
                [bundle.bundleIdentifier isEqual:NSBundle.mainBundle.bundleIdentifier] ||
                [info[@"LSUIElement"] boolValue] || [info[@"LSBackgroundOnly"] boolValue] ||
                !bundle.executablePath.length || ![files isExecutableFileAtPath:bundle.executablePath]) continue;
            [matches addObject:bundle.bundleURL];
        }
    }
    return matches;
}

#ifndef BD_APP_TEST
static NSArray<NSURL *> *installed(NSString *name) {
    NSArray *roots = @[@"/Applications", @"/Applications/Utilities", @"/System/Applications",
        @"/System/Applications/Utilities", [NSHomeDirectory() stringByAppendingPathComponent:@"Applications"]];
    NSMutableArray *matches = [bundlesIn(name,roots) mutableCopy];
    // Some system apps live outside Applications. Only consider an already
    // running foreground-capable instance in this protected system directory.
    for (NSRunningApplication *app in NSWorkspace.sharedWorkspace.runningApplications) {
        if (app.activationPolicy == NSApplicationActivationPolicyRegular && !app.terminated &&
            [app.bundleURL.path.stringByDeletingLastPathComponent isEqual:@"/System/Library/CoreServices"] &&
            [app.localizedName.lowercaseString isEqual:name]) [matches addObject:app.bundleURL];
    }
    return matches;
}
#endif

NSInteger bd_visible_bundle_status(NSString *name, NSURL **choice) {
    if (!choice) return BD_VISIBLE_MANUAL;
    *choice = nil;
    NSString *request = appName((const uint8_t *)name.UTF8String,
                                [name lengthOfBytesUsingEncoding:NSUTF8StringEncoding]);
    if (!request) return BD_VISIBLE_MANUAL;
    NSMutableSet *exact = [NSMutableSet set], *suffix = [NSMutableSet set];
    for (NSURL *url in installed(request)) {
        int rank = bd_app_match(request, url.lastPathComponent.stringByDeletingPathExtension);
        if (rank == 2) [exact addObject:url];
        if (rank == 1) [suffix addObject:url];
    }
    NSSet<NSURL *> *available = exact.count ? exact : suffix;
    if (!available.count) return BD_VISIBLE_NO_APP;
    if (available.count > 1 || !available.anyObject.isFileURL) return BD_VISIBLE_MANUAL;
    *choice = available.anyObject;
    return BD_VISIBLE_COMPLETE;
}

// Resolve generic HTTPS support locally. A real destination could expose the
// request to a site-specific handler. Neither lookup opens a URL.
static NSURL *browserProbe(void) {
    return [NSURL URLWithString:@"https://example.invalid/"];
}

BOOL bd_visible_is_browser(NSURL *bundle) {
    if (!bundle.isFileURL || ![bundle.pathExtension.lowercaseString isEqual:@"app"]) return NO;
    for (NSURL *candidate in [NSWorkspace.sharedWorkspace URLsForApplicationsToOpenURL:browserProbe()]) {
        if (candidate.isFileURL && [candidate.path isEqual:bundle.path]) return YES;
    }
    return NO;
}

NSURL *bd_visible_bundle(NSString *name, BOOL useDefaultBrowser) {
    NSURL *handler = nil;
    if (useDefaultBrowser) {
        handler = [NSWorkspace.sharedWorkspace URLForApplicationToOpenURL:browserProbe()];
        if (!bd_visible_is_browser(handler)) return nil;
        name = handler.lastPathComponent;
    }
    NSURL *choice = nil;
    if (bd_visible_bundle_status(name, &choice) != BD_VISIBLE_COMPLETE) return nil;
    if (useDefaultBrowser && ![choice.path isEqual:handler.path]) return nil;
    return choice;
}

static BOOL inFront(NSRunningApplication *app) {
    return app.processIdentifier > 0 && app.processIdentifier != getpid() && !app.terminated && !app.hidden &&
        app.activationPolicy == NSApplicationActivationPolicyRegular &&
        [app isEqual:NSWorkspace.sharedWorkspace.frontmostApplication];
}

static id attribute(id element, CFStringRef key) {
    if (!element) return nil;
    AXUIElementRef ref = (__bridge AXUIElementRef)element;
    if (AXUIElementSetMessagingTimeout(ref, 0.015f) != kAXErrorSuccess) return nil;
    CFTypeRef value = NULL;
    AXError err = AXUIElementCopyAttributeValue(ref, key, &value);
    id result = CFBridgingRelease(value);
    return err == kAXErrorSuccess ? result : nil;
}

static BOOL owned(id element, NSRunningApplication *app) {
    pid_t pid = 0;
    return element && CFGetTypeID((__bridge CFTypeRef)element) == AXUIElementGetTypeID() &&
        AXUIElementGetPid((__bridge AXUIElementRef)element, &pid) == kAXErrorSuccess &&
        pid == app.processIdentifier;
}

static id focusedWindow(NSRunningApplication *app) {
    if (!AXIsProcessTrusted() || !inFront(app)) return nil;
    id root = CFBridgingRelease(AXUIElementCreateApplication(app.processIdentifier));
    id window = attribute(root, kAXFocusedWindowAttribute);
    return owned(window,app) && [attribute(window, kAXSubroleAttribute) isEqual:@"AXStandardWindow"] ? window : nil;
}

// A nonactivating review panel leaves Stop, speech and the main loop live.
// Buttons only record a decision. No input can fire from a panel callback.
#ifndef BD_APP_TEST
@interface BDCloseReview : NSPanel
@property NSInteger decision;
@end
@implementation BDCloseReview
- (void)choose:(NSButton *)button {
    self.decision = button.tag;
    [self orderOut:nil];
}
@end
static BDCloseReview *review;
static void dismissReview(void) {
    [review orderOut:nil];
    review = nil;
}
static NSInteger reviewDecision(void) { return review.decision; }
static void showReview(void) {
    review = [[BDCloseReview alloc] initWithContentRect:NSMakeRect(0,0,390,118)
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskNonactivatingPanel
        backing:NSBackingStoreBuffered defer:NO];
    review.title = @"BloodDrive";
    review.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    review.hidesOnDeactivate = NO;
    review.level = NSStatusWindowLevel + 4;
    review.collectionBehavior = NSWindowCollectionBehaviorMoveToActiveSpace |
                                NSWindowCollectionBehaviorFullScreenAuxiliary;
    NSString *message = [NSString stringWithFormat:@"Close the front window of %@? This includes all tabs in that window.",
                          target.localizedName];
    NSTextField *label = [NSTextField wrappingLabelWithString:message];
    label.frame = NSMakeRect(18,55,354,49);
    [review.contentView addSubview:label];
    NSButton *cancel = [NSButton buttonWithTitle:@"Cancel" target:review action:@selector(choose:)];
    cancel.frame = NSMakeRect(278,12,96,32);
    cancel.tag = -1;
    cancel.keyEquivalent = @"\033";
    [review.contentView addSubview:cancel];
    review.defaultButtonCell = cancel.cell;
    NSButton *allow = [NSButton buttonWithTitle:@"Close Window" target:review action:@selector(choose:)];
    allow.frame = NSMakeRect(144,12,130,32);
    allow.tag = 1;
    allow.keyEquivalent = @"";
    [review.contentView addSubview:allow];
    [review center];
    [review orderFrontRegardless];
}
#endif

void bd_app_reset(void) {
    dismissReview();
    phase = Idle;
    target = nil;
    pinnedWindow = nil;
    display = 0;
    deadline = nextCheck = 0;
}

NSRunningApplication *bd_app_target(void) { return target; }
id bd_app_window(void) { return pinnedWindow; }

void bd_app_adopt(NSRunningApplication *app) {
    id window = focusedWindow(app);
    bd_app_reset();
    if (!inFront(app)) return;
    target = app;
    display = bd_display_id();
    pinnedWindow = window;
}

static int32_t checkTarget(void) {
    if (!target || !display || bd_display_id() != display || !inFront(target)) return Changed;
    if (!AXIsProcessTrusted()) return NoAccess;
    const CGEventFlags modifiers = kCGEventFlagMaskAlternate | kCGEventFlagMaskControl |
                                   kCGEventFlagMaskCommand | kCGEventFlagMaskShift | kCGEventFlagMaskSecondaryFn;
    if (IsSecureEventInputEnabled() ||
        (CGEventSourceFlagsState(kCGEventSourceStateCombinedSessionState) & modifiers)) return Unsafe;
    return pinnedWindow && [focusedWindow(target) isEqual:pinnedWindow] && inFront(target) ? Verified : Changed;
}

int32_t bd_app_close(void) {
    @autoreleasepool {
        if (phase != Idle) return Unsafe;
        int32_t status = checkTarget();
        if (status != Verified) return status;
        phase = Reviewing;
        deadline = bd_now() + 30000.0;
        showReview();
        return Pending;
    }
}

static int32_t pressClose(void) {
    int32_t status = checkTarget();
    if (status != Verified) return status;
    id button = attribute(pinnedWindow, kAXCloseButtonAttribute);
    if (!owned(button,target) || ![attribute(button, kAXSubroleAttribute) isEqual:@"AXCloseButton"] ||
        ![attribute(button, kAXWindowAttribute) isEqual:pinnedWindow] ||
        ![attribute(button, kAXEnabledAttribute) isEqual:@YES]) return Unsafe;
    status = checkTarget();
    if (status != Verified) return status;
    if (bd_now() >= deadline) return Unverified;
    if (AXUIElementPerformAction((__bridge AXUIElementRef)button, kAXPressAction) != kAXErrorSuccess)
        return Unverified;
    phase = CheckingClose;
    nextCheck = bd_now() + 100.0;
    deadline = bd_now() + 2500.0;
    return Pending;
}

static int32_t pollApp(void) {
    double now = bd_now();
    if (phase == Idle || now >= deadline) return Unverified;
    if (phase == Reviewing) {
        if (!inFront(target) || bd_display_id() != display) return Changed;
        NSInteger decision = reviewDecision();
        if (!decision) return Pending;
        if (decision != 1) return Declined;
        dismissReview();
        phase = Approved;
        nextCheck = now + 150.0;
        return Pending;
    }
    if (now < nextCheck) return Pending;
    if (phase == Approved) return pressClose();
    // A successful press can still lead to a save prompt. Observe removal of
    // the exact window. Do not dismiss, accept, or retry any secondary prompt.
    if (target.terminated) return Verified;
    if (!AXIsProcessTrusted()) return NoAccess;
    id app = CFBridgingRelease(AXUIElementCreateApplication(target.processIdentifier));
    id windows = attribute(app, kAXWindowsAttribute);
    if ([windows isKindOfClass:NSArray.class] && ![windows containsObject:pinnedWindow]) return Verified;
    nextCheck = now + 150.0;
    return Pending;
}

int32_t bd_app_state(void) {
    @autoreleasepool {
        int32_t result = pollApp();
        if (result != Pending && phase != Idle) bd_app_reset();
        return result;
    }
}
