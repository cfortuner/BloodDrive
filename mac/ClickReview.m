// Approval only. Control.m owns the original AX pin and verifies it again at
// dispatch. This panel never posts input or makes Studio the foreground app.
#import "Drive.h"
#import <Carbon/Carbon.h>
#include <math.h>
#include <unistd.h>

enum { Pending = 2, Changed = -3, Invalid = -5, Unavailable = -10 };
typedef struct {
    int32_t kind, decision;
    double x, y, began;
    uint32_t display;
    pid_t pid;
    NSRect screen, area;
} ClickReview;
static ClickReview review;

static NSRect panelFrame(int32_t kind, NSPoint point, NSRect usable) {
    const CGFloat width = kind == 2 ? 232 : 188, height = 38, gap = 32;
    NSRect room = NSInsetRect(usable, 8, 8);
    if (NSWidth(room) < width || NSHeight(room) < height) return NSZeroRect;
    CGFloat x = MIN(MAX(round(point.x - width / 2), NSMinX(room)), NSMaxX(room) - width);
    CGFloat y = MIN(floor(point.y - gap - height), NSMaxY(room) - height);
    if (y < NSMinY(room)) y = MAX(ceil(point.y + gap), NSMinY(room));
    NSRect rect = NSMakeRect(x, y, width, height);
    return NSContainsRect(room, rect) && !NSPointInRect(point, rect) ? rect : NSZeroRect;
}

static BOOL localKey(void);
static BOOL contextFor(uint32_t display, pid_t *pid, NSRect *screen, NSRect *area);
static BOOL openPanel(NSRect rect);
static void closePanel(void);

static BOOL sameTarget(void) {
    pid_t pid;
    NSRect screen, area;
    return bd_display_id() == review.display && bd_control_focus() >= 0 &&
        contextFor(review.display, &pid, &screen, &area) && pid == review.pid &&
        NSEqualRects(screen,review.screen) && NSEqualRects(area,review.area);
}

static BOOL fresh(void) {
    double elapsed = bd_now() - review.began;
    return review.kind && elapsed >= 0 && elapsed < 30000 && localKey() && sameTarget();
}

static void decide(BOOL accept) {
    // Escape or a key resignation can still revoke a pending acceptance
    // before Blood polls. Focus returning later never restores a decision.
    if (!accept) review.decision = 0;
    else if (review.decision == Pending) review.decision = fresh() ? 1 : Changed;
}

static void reviewKey(unsigned short code, NSEventModifierFlags flags, BOOL repeat, double timestamp) {
    if (repeat || (flags & NSEventModifierFlagDeviceIndependentFlagsMask) ||
        !isfinite(timestamp) || timestamp < review.began || !localKey()) return;
    if (code == kVK_Tab) decide(YES);
    else if (code == kVK_Escape) decide(NO);
}

#ifndef BD_CLICK_REVIEW_FIXTURE
@interface BDReviewPanel : NSPanel
@end
static BDReviewPanel *panel;

@implementation BDReviewPanel
- (BOOL)canBecomeKeyWindow { return YES; }
- (BOOL)canBecomeMainWindow { return NO; }
- (void)resignKeyWindow {
    if (self == panel) decide(NO);
    [super resignKeyWindow];
}
- (void)cancelOperation:(id)sender {
    (void)sender;
    if (self == panel) {
        decide(NO);
        [self orderOut:nil];
    }
}
- (void)sendEvent:(NSEvent *)event {
    // Handle Tab before AppKit can use it to traverse a key-view loop.
    if (event.type == NSEventTypeKeyDown && (event.keyCode == kVK_Tab || event.keyCode == kVK_Escape)) {
        [self keyDown:event];
        return;
    }
    [super sendEvent:event];
}
- (void)keyDown:(NSEvent *)event {
    if (self == panel && event.window == self && event.type == NSEventTypeKeyDown)
        reviewKey(event.keyCode, event.modifierFlags, event.isARepeat, event.timestamp * 1000.0);
}
- (void)choose:(NSButton *)sender {
    if (self == panel && sender.window == self && localKey()) decide(sender.tag == 1);
}
@end

// Keep keyboard approval in the panel. Neither Return nor Space may activate
// a button through AppKit's default key-view handling.
@interface BDReviewButton : NSButton
@end
@implementation BDReviewButton
- (BOOL)acceptsFirstResponder { return NO; }
- (BOOL)acceptsFirstMouse:(NSEvent *)event { (void)event; return YES; }
@end

@interface BDReviewSurface : NSView
@end
@implementation BDReviewSurface
- (void)drawRect:(NSRect)dirty {
    (void)dirty;
    NSBezierPath *edge = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(self.bounds,0.5,0.5)
                                                       xRadius:18.5 yRadius:18.5];
    [[NSColor colorWithSRGBRed:0.16 green:0.055 blue:0.08 alpha:1] setFill];
    [edge fill];
    [[NSColor colorWithSRGBRed:0.87 green:0.22 blue:0.33 alpha:1] setStroke];
    [edge stroke];
    [[NSColor colorWithWhite:1 alpha:0.22] setFill];
    NSRectFill(NSMakeRect(NSWidth(self.bounds)-84,10,1,18));
}
@end

static BOOL contextFor(uint32_t display, pid_t *pid, NSRect *screen, NSRect *area) {
    if (!NSApp || NSApp.hidden || NSApp.modalWindow) return NO;
    NSRunningApplication *front = NSWorkspace.sharedWorkspace.frontmostApplication;
    if (front.terminated || front.hidden || front.processIdentifier <= 0 || front.processIdentifier == getpid())
        return NO;
    for (NSScreen *s in NSScreen.screens) {
        if ([s.deviceDescription[@"NSScreenNumber"] unsignedIntValue] != display) continue;
        *screen = s.frame;
        *area = s.visibleFrame;
        *pid = front.processIdentifier;
        return !NSIsEmptyRect(*screen) && !NSIsEmptyRect(*area);
    }
    return NO;
}

static BOOL localKey(void) {
    return panel.visible && panel.keyWindow && NSApp.keyWindow == panel;
}

static void addButton(NSString *title, BOOL approve, NSRect frame) {
    BDReviewButton *button = [[BDReviewButton alloc] initWithFrame:frame];
    button.target = panel;
    button.action = @selector(choose:);
    button.tag = approve;
    button.bordered = NO;
    button.keyEquivalent = @"";
    button.accessibilityLabel = title;
    button.accessibilityIdentifier = approve ? @"BloodDrive.ClickApprove" : @"BloodDrive.ClickCancel";
    button.attributedTitle = [[NSAttributedString alloc] initWithString:title attributes:@{
        NSFontAttributeName:[NSFont systemFontOfSize:approve ? 13 : 12
                                             weight:approve ? NSFontWeightSemibold : NSFontWeightMedium],
        NSForegroundColorAttributeName:approve ? NSColor.whiteColor : [NSColor colorWithWhite:0.82 alpha:1]
    }];
    [panel.contentView addSubview:button];
}

static BOOL openPanel(NSRect rect) {
    panel = [[BDReviewPanel alloc] initWithContentRect:rect
        styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
        backing:NSBackingStoreBuffered defer:NO];
    panel.identifier = @"BloodDrive.ClickReview";
    panel.title = @"Review click";
    panel.accessibilityIdentifier = panel.identifier;
    panel.accessibilityElement = YES;
    panel.opaque = NO;
    panel.backgroundColor = NSColor.clearColor;
    panel.releasedWhenClosed = NO;
    panel.hidesOnDeactivate = NO;
    panel.movable = NO;
    panel.hasShadow = YES;
    panel.animationBehavior = NSWindowAnimationBehaviorNone;
    panel.level = NSStatusWindowLevel + 4;
    panel.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces |
        NSWindowCollectionBehaviorFullScreenAuxiliary | NSWindowCollectionBehaviorStationary |
        NSWindowCollectionBehaviorIgnoresCycle;
    panel.contentView = [[BDReviewSurface alloc] initWithFrame:NSMakeRect(0,0,NSWidth(rect),NSHeight(rect))];
    CGFloat divider = NSWidth(rect) - 84;
    addButton(review.kind == 2 ? @"Tab to double-click" : @"Tab to click", YES,
              NSMakeRect(3,3,divider-3,32));
    addButton(@"Esc cancel", NO, NSMakeRect(divider+1,3,80,32));
    [panel makeKeyAndOrderFront:nil];
    return localKey() && NSEqualRects(panel.frame,rect);
}

static void closePanel(void) {
    BDReviewPanel *previous = panel;
    panel = nil;
    [previous orderOut:nil];
    [previous close];
}
#endif

static int32_t finish(int32_t result) {
    review = (ClickReview){0};
    closePanel();
    return result;
}

int32_t bd_click_review(int32_t kind, double x, double y) {
    @autoreleasepool {
        if (!NSThread.isMainThread) return Invalid;
        if (!kind) return finish(0);
        if ((kind != 1 && kind != 2) || !isfinite(x) || !isfinite(y) ||
            x < 0 || x > 1 || y < 0 || y > 1) return finish(Invalid);
        if (review.kind) {
            if (kind != review.kind || x != review.x || y != review.y) return finish(Changed);
            if (!review.decision) return finish(0);
            if (!fresh()) return finish(Changed);
            return review.decision == Pending ? Pending : finish(review.decision);
        }
        uint32_t display = bd_display_id();
        if (!display) return Changed;
        review = (ClickReview){.kind=kind, .x=x, .y=y, .display=display, .decision=Pending};
        if (!contextFor(display,&review.pid,&review.screen,&review.area)) return finish(Changed);
        CGFloat w = NSWidth(review.screen), h = NSHeight(review.screen);
        NSPoint point = NSMakePoint(NSMinX(review.screen) + MIN(x*w,w-1),
                                    NSMaxY(review.screen) - MIN(y*h,h-1));
        NSRect rect = panelFrame(kind,point,review.area);
        if (NSIsEmptyRect(rect)) return finish(Unavailable);
        int32_t pinned = bd_control_pin(kind,x,y);
        if (pinned != 1) return finish(pinned < 0 ? pinned : Changed);
        if (!sameTarget()) return finish(Changed);
        if (!openPanel(rect)) return finish(Unavailable);
        review.began = bd_now();
        return fresh() ? Pending : finish(Changed);
    }
}
