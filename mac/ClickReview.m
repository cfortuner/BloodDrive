// Approval only. Control.m rechecks the AX pin at dispatch.
// This panel never posts input or activates BloodDrive.
#import "Drive.h"
#import "DragReview.h"
#import "DragPath.h"
#import <Carbon/Carbon.h>
#include <math.h>
#include <unistd.h>

enum { Pending = 2, Changed = -3, Invalid = -5, Unavailable = -10 };
enum { DragReview = 14, TypeReview = 16, KeyReview = 17 };
typedef struct {
    int32_t kind, decision;
    double x, y, began, expires, tabDown;
    BOOL holdingTab;
    uint32_t display;
    pid_t pid;
    NSRect screen, area;
    BDDragRequest drag;
    uint64_t dragTicket;
    NSPoint start, end;
    NSRect path;
} Review;
static Review review;
static NSString *shownLiteral;
static NSString *keyboardTitle, *keyboardDetails, *keyboardInput;
static NSTimer *watchdog;

static NSRect placePanel(NSPoint point, NSRect usable, CGFloat width, CGFloat height) {
    const CGFloat gap = 32;
    NSRect room = NSInsetRect(usable, 8, 8);
    if (NSWidth(room) < width || NSHeight(room) < height) return NSZeroRect;
    CGFloat x = MIN(MAX(round(point.x - width / 2), NSMinX(room)), NSMaxX(room) - width);
    CGFloat y = MIN(floor(point.y - gap - height), NSMaxY(room) - height);
    if (y < NSMinY(room)) y = MAX(ceil(point.y + gap), NSMinY(room));
    NSRect rect = NSMakeRect(x, y, width, height);
    return NSContainsRect(room, rect) && !NSPointInRect(point, rect) ? rect : NSZeroRect;
}

static NSRect panelFrame(int32_t kind, NSPoint point, NSRect usable) {
    return placePanel(point,usable,kind == 2 ? 232 : 188,38);
}

static NSPoint screenPoint(NSPoint fraction, NSRect screen) {
    CGFloat w = NSWidth(screen), h = NSHeight(screen);
    return NSMakePoint(NSMinX(screen) + MIN(fraction.x*w, w-1),
                       NSMaxY(screen) - MIN(fraction.y*h, h-1));
}

// Do not obscure either target or any part of the reviewed path. Vertical
// scroll bars may leave no room above or below, so try both sides too.
static NSRect dragFrame(void) {
    review.start = screenPoint(review.drag.start, review.screen);
    review.end = screenPoint(review.drag.end, review.screen);
    if (!BDDragSeparated(review.start, review.end)) return NSZeroRect;
    NSRect line = NSMakeRect(MIN(review.start.x,review.end.x), MIN(review.start.y,review.end.y),
        fabs(review.start.x-review.end.x), fabs(review.start.y-review.end.y));
    NSRect path = review.path = NSIntegralRect(NSInsetRect(line, -14, -14));
    if (!NSContainsRect(review.area, path)) return NSZeroRect;
    NSRect room = NSInsetRect(review.area,8,8);
    const CGFloat w = 230, h = 38, gap = 16;
    CGFloat x = MIN(MAX(round(NSMidX(path)-w/2),NSMinX(room)),NSMaxX(room)-w);
    CGFloat y = MIN(MAX(round(NSMidY(path)-h/2),NSMinY(room)),NSMaxY(room)-h);
    NSRect options[] = {NSMakeRect(x, NSMinY(path)-gap-h,w,h), NSMakeRect(x,NSMaxY(path)+gap,w,h),
                        NSMakeRect(NSMinX(path)-gap-w,y,w,h), NSMakeRect(NSMaxX(path)+gap,y,w,h)};
    for (int i = 0; i < 4; ++i) if (NSContainsRect(room,options[i])) return options[i];
    return NSZeroRect;
}

static CGFloat literalWidth(NSRect area) {
    return MIN(430, floor(NSWidth(area)) - 16);
}

static NSRect literalFrame(NSPoint point, NSSize textSize) {
    CGFloat width = literalWidth(review.area);
    if (width < 320 || !NSPointInRect(point,review.screen) ||
        !isfinite(textSize.width) || textSize.width <= 0 || textSize.width > width - 40 ||
        !isfinite(textSize.height) || textSize.height <= 0) return NSZeroRect;
    return placePanel(point,review.area,width,ceil(textSize.height) + 94);
}

static NSString *reviewTitle(void) {
    if (keyboardTitle) return keyboardTitle;
    if (review.kind == DragReview) return @"Drag from the circle to the arrow tip";
    return @"Review click";
}

static NSString *approvalLabel(void) {
    if (keyboardTitle) return @"Tab to allow once";
    if (review.kind == DragReview) return @"Tab to drag once";
    return review.kind == 2 ? @"Tab to double-click" : @"Tab to click";
}

static BOOL localKey(void);
static BOOL contextFor(uint32_t display, pid_t *pid, NSRect *screen, NSRect *area);
static BOOL openPanel(NSRect rect);
static BOOL openDragPanel(NSRect rect);
static BOOL openLiteralPanel(void);
static void closePanel(void);

static BOOL sameTarget(void) {
    pid_t pid;
    NSRect screen, area;
    return bd_display_id() == review.display && bd_control_focus() >= 0 &&
        contextFor(review.display, &pid, &screen, &area) && pid == review.pid &&
        NSEqualRects(screen,review.screen) && NSEqualRects(area,review.area);
}

static BOOL fresh(void) {
    if (!review.kind || !localKey() || !sameTarget()) return NO;
    double now = bd_now();
    return now >= review.began && now - review.began < 30000 && now < review.expires;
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
    if (code == kVK_Tab) {
        review.holdingTab = YES;
        review.tabDown = timestamp;
        decide(YES);
    } else if (code == kVK_Escape) decide(NO);
}

// Keep the panel key through release. Otherwise a held Tab could repeat into
// the target app after an intervening poll consumed the approval.
static void releaseTab(double timestamp) {
    if (isfinite(timestamp) && timestamp >= review.tabDown) review.holdingTab = NO;
}

static BOOL presented(void) {
    review.began = bd_now();
    if (!fresh()) return NO;
    double seconds = fmin(30000, review.expires - review.began) / 1000.0;
    watchdog = [NSTimer timerWithTimeInterval:seconds repeats:NO block:^(NSTimer *timer) {
        if (timer != watchdog) return;
        // A nested run loop may delay the next poll. Revoke, but retain the
        // terminal decision until the owner collects it or dismisses the step.
        decide(NO);
        closePanel();
    }];
    [NSRunLoop.mainRunLoop addTimer:watchdog forMode:NSRunLoopCommonModes];
    return YES;
}

#ifndef BD_CLICK_REVIEW_FIXTURE
@interface BDDragPath : NSView
@property BOOL drawn;
@end
@implementation BDDragPath
- (void)drawRect:(NSRect)dirty {
    CGContextRef context = NSGraphicsContext.currentContext.CGContext;
    if (!context || review.kind != DragReview) return;
    CGContextClearRect(context,dirty);
    CGPoint origin = review.path.origin;
    BDDrawDragPath(context, CGPointMake(review.start.x-origin.x, review.start.y-origin.y),
                            CGPointMake(review.end.x-origin.x, review.end.y-origin.y));
    if (NSContainsRect(dirty,self.bounds)) self.drawn = YES;
}
@end
static NSPanel *dragPath;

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
- (void)scopeChanged:(NSNotification *)note {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self scopeChanged:note]; });
        return;
    }
    if (self == panel) [self cancelOperation:nil];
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
    if (event.type == NSEventTypeKeyDown && (event.keyCode == kVK_Tab || event.keyCode == kVK_Escape ||
        event.keyCode == kVK_Return || event.keyCode == kVK_ANSI_KeypadEnter || event.keyCode == kVK_Space)) {
        [self keyDown:event];
        return;
    }
    if (event.type == NSEventTypeKeyUp && event.keyCode == kVK_Tab) {
        if (self == panel && event.window == self) releaseTab(event.timestamp * 1000.0);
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
    if (NSHeight(self.bounds) > 38) {
        [[NSColor colorWithWhite:1 alpha:0.08] setFill];
        [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(10,38,NSWidth(self.bounds)-20,NSHeight(self.bounds)-74)
                                          xRadius:7 yRadius:7] fill];
    }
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
    if (review.kind == DragReview && (!dragPath.visible || !NSEqualRects(dragPath.frame,review.path) ||
        !(dragPath.occlusionState & NSWindowOcclusionStateVisible) ||
        !((BDDragPath *)dragPath.contentView).drawn)) return NO;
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
    if (review.kind == DragReview)
        button.accessibilityIdentifier = approve ? @"BloodDrive.DragApprove" : @"BloodDrive.DragCancel";
    else if (keyboardTitle)
        button.accessibilityIdentifier = approve ? @"BloodDrive.KeyApprove" : @"BloodDrive.KeyCancel";
    else button.accessibilityIdentifier = approve ? @"BloodDrive.ClickApprove" : @"BloodDrive.ClickCancel";
    button.attributedTitle = [[NSAttributedString alloc] initWithString:title attributes:@{
        NSFontAttributeName:[NSFont systemFontOfSize:approve ? 13 : 12
                                             weight:approve ? NSFontWeightSemibold : NSFontWeightMedium],
        NSForegroundColorAttributeName:approve ? NSColor.whiteColor : [NSColor colorWithWhite:0.82 alpha:1]
    }];
    [panel.contentView addSubview:button];
}

static void createPanel(NSRect rect) {
    panel = [[BDReviewPanel alloc] initWithContentRect:rect
        styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
        backing:NSBackingStoreBuffered defer:NO];
    panel.identifier = @"BloodDrive.ClickReview";
    panel.title = reviewTitle();
    panel.accessibilityLabel = panel.title;
    panel.accessibilityIdentifier = panel.identifier;
    panel.accessibilityElement = YES;
    panel.defaultButtonCell = nil;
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
}

static BOOL showPanel(NSRect rect) {
    CGFloat divider = NSWidth(rect) - 84;
    addButton(approvalLabel(), YES, NSMakeRect(3,3,divider-3,32));
    addButton(@"Esc cancel", NO, NSMakeRect(divider+1,3,80,32));
    // A switch away and back between polls still invalidates this window.
    for (NSString *name in @[NSWorkspaceDidActivateApplicationNotification,
                             NSWorkspaceActiveSpaceDidChangeNotification,
                             NSWorkspaceSessionDidResignActiveNotification,
                             NSWorkspaceScreensDidSleepNotification, NSWorkspaceWillSleepNotification]) {
        [NSWorkspace.sharedWorkspace.notificationCenter addObserver:panel selector:@selector(scopeChanged:)
                                                              name:name object:nil];
    }
    [panel makeKeyAndOrderFront:nil];
    [panel displayIfNeeded];
    return localKey() && NSEqualRects(panel.frame,rect);
}

static BOOL openPanel(NSRect rect) {
    createPanel(rect);
    return showPanel(rect);
}

static BOOL openDragPanel(NSRect rect) {
    if (!NSEqualSizes(review.screen.size,CGDisplayBounds(review.display).size)) return NO;
    createPanel(rect);
    dragPath = [[NSPanel alloc] initWithContentRect:review.path
        styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
        backing:NSBackingStoreBuffered defer:NO];
    dragPath.opaque = NO;
    dragPath.backgroundColor = NSColor.clearColor;
    dragPath.releasedWhenClosed = NO;
    dragPath.hidesOnDeactivate = NO;
    dragPath.ignoresMouseEvents = YES;
    dragPath.hasShadow = NO;
    dragPath.animationBehavior = NSWindowAnimationBehaviorNone;
    dragPath.level = panel.level - 1;
    dragPath.collectionBehavior = panel.collectionBehavior;
    dragPath.contentView = [[BDDragPath alloc] initWithFrame:(NSRect){NSZeroPoint,review.path.size}];
    dragPath.accessibilityElement = NO;
    dragPath.contentView.accessibilityElement = NO;
    [dragPath orderFrontRegardless];
    [dragPath displayIfNeeded];
    return showPanel(rect);
}

static BOOL openLiteralPanel(void) {
    // Never truncate the payload. Fail closed if the complete review cannot
    // fit beside the focused field on this display.
    CGFloat width = literalWidth(review.area);
    if (width < 320) return NO;
    NSTextField *literal = [NSTextField wrappingLabelWithString:shownLiteral];
    literal.font = [NSFont monospacedSystemFontOfSize:13 weight:NSFontWeightMedium];
    literal.textColor = NSColor.whiteColor;
    literal.editable = literal.selectable = NO;
    literal.lineBreakMode = NSLineBreakByCharWrapping;
    literal.maximumNumberOfLines = 0;
    literal.accessibilityIdentifier = @"BloodDrive.ReviewLiteral";
    literal.preferredMaxLayoutWidth = width - 40;
    NSSize size = [literal sizeThatFits:NSMakeSize(width - 40,CGFLOAT_MAX)];
    NSTextField *details = nil;
    CGFloat extra = 0;
    if (keyboardDetails) {
        details = [NSTextField wrappingLabelWithString:keyboardDetails];
        details.font = [NSFont systemFontOfSize:12];
        details.textColor = NSColor.whiteColor;
        details.lineBreakMode = NSLineBreakByCharWrapping;
        details.maximumNumberOfLines = 0;
        details.preferredMaxLayoutWidth = width - 40;
        NSSize measured = [details sizeThatFits:NSMakeSize(width - 40,CGFLOAT_MAX)];
        if (measured.width > width-40 || measured.height <= 0) return NO;
        extra = ceil(measured.height) + 8;
        size.height += extra;
    }
    NSPoint point = NSEvent.mouseLocation;
    if (!NSPointInRect(point,review.screen))
        point = NSMakePoint(NSMidX(review.area),NSMaxY(review.area)-1);
    NSRect rect = literalFrame(point,size);
    if (NSIsEmptyRect(rect)) return NO;
    literal.frame = NSMakeRect(20,46,width - 40,NSHeight(rect) - 90 - extra);
    createPanel(rect);
    NSTextField *heading = [NSTextField labelWithString:panel.title];
    heading.font = [NSFont systemFontOfSize:13 weight:NSFontWeightSemibold];
    heading.textColor = NSColor.whiteColor;
    heading.frame = NSMakeRect(18,NSHeight(rect) - 30,width - 36,20);
    [panel.contentView addSubview:heading];
    if (details) {
        details.frame = NSMakeRect(20,NSMaxY(literal.frame)+4,width-40,extra-8);
        [panel.contentView addSubview:details];
    }
    [panel.contentView addSubview:literal];
    return showPanel(rect);
}

static void closePanel(void) {
    [dragPath orderOut:nil];
    [dragPath close];
    dragPath = nil;
    BDReviewPanel *previous = panel;
    panel = nil;
    if (previous) [NSWorkspace.sharedWorkspace.notificationCenter removeObserver:previous];
    [previous orderOut:nil];
    [previous close];
}
#endif

static int32_t finish(int32_t result) {
    [watchdog invalidate];
    watchdog = nil;
    if (review.dragTicket && !BDDecideDrag(review.dragTicket, result == 1) && result == 1)
        result = Changed;
    shownLiteral = keyboardInput = keyboardDetails = keyboardTitle = nil;
    review = (Review){0};
    closePanel();
    return result;
}

// The first poll pins the foreground field *before* the panel takes local
// Tab/Escape. Never pin a second time on a later poll. Control.m verifies
// this same element again after the panel has yielded the keyboard.
int32_t BDReviewKeyboard(int32_t kind, double x, double y, NSString *input,
                         NSString *title, NSString *details, NSString *literal,
                         pid_t pid, uint32_t display) {
    if (!NSThread.isMainThread) return Invalid;
    int32_t mode = kind == 3 ? TypeReview : KeyReview;
    if ((kind != 3 && kind != 4) || !display || pid <= 0 || !input.length ||
        !title.length || !details.length || (kind == 3 && ![literal isEqual:input])) return finish(Invalid);
    if (review.kind) {
        if (review.kind != mode || x != review.x || y != review.y || pid != review.pid ||
            display != review.display || ![keyboardTitle isEqual:title] || ![keyboardDetails isEqual:details] ||
            [keyboardInput compare:input options:NSLiteralSearch] != NSOrderedSame) return finish(Changed);
        if (!review.decision) return finish(0);
        if (!fresh()) return finish(Changed);
        return review.decision == Pending || review.holdingTab ? Pending : finish(review.decision);
    }
    review = (Review){.kind=mode,.x=x,.y=y,.display=display,.decision=Pending,.began=INFINITY,.expires=INFINITY};
    if (!contextFor(display,&review.pid,&review.screen,&review.area) || pid != review.pid) return finish(Changed);
    int32_t pinned = bd_control_pin(kind,x,y);
    if (pinned != 1) return finish(pinned < 0 ? pinned : Changed);
    if (!sameTarget()) return finish(Changed);
    keyboardTitle = [title copy];
    keyboardDetails = [details copy];
    keyboardInput = [input copy];
    shownLiteral = [literal copy] ?: [input copy];
    if (!openLiteralPanel()) return finish(Unavailable);
    return presented() ? Pending : finish(Changed);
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
            return review.decision == Pending || review.holdingTab ? Pending : finish(review.decision);
        }
        uint32_t display = bd_display_id();
        if (!display) return Changed;
        review = (Review){.kind=kind, .x=x, .y=y, .display=display, .decision=Pending,
                          .began=INFINITY, .expires=INFINITY};
        if (!contextFor(display,&review.pid,&review.screen,&review.area)) return finish(Changed);
        NSPoint point = screenPoint(NSMakePoint(x,y), review.screen);
        NSRect rect = panelFrame(kind,point,review.area);
        if (NSIsEmptyRect(rect)) return finish(Unavailable);
        int32_t pinned = bd_control_pin(kind,x,y);
        if (pinned != 1) return finish(pinned < 0 ? pinned : Changed);
        if (!sameTarget()) return finish(Changed);
        if (!openPanel(rect)) return finish(Unavailable);
        return presented() ? Pending : finish(Changed);
    }
}

int32_t bd_drag_review(double x, double y, double endX, double endY, double expires) {
    @autoreleasepool {
        if (!NSThread.isMainThread) return Invalid;
        BDDragRequest request = {{x,y}, {endX,endY}, expires};
        if (!BDDragValid(request,bd_now())) return finish(Invalid);
        if (review.kind) {
            if (review.kind != DragReview || !BDDragMatches(request,review.drag)) return finish(Changed);
            if (!review.decision) return finish(0);
            if (!fresh()) return finish(Changed);
            return review.decision == Pending || review.holdingTab ? Pending : finish(review.decision);
        }
        uint32_t display = bd_display_id();
        if (!display) return Changed;
        review = (Review){.kind=DragReview, .display=display, .decision=Pending,
                          .began=INFINITY, .expires=expires, .drag=request};
        if (!contextFor(display,&review.pid,&review.screen,&review.area)) return finish(Changed);
        NSRect rect = dragFrame();
        if (NSIsEmptyRect(rect)) return finish(Unavailable);
        int32_t pinned = BDPinDrag(request, &review.dragTicket);
        if (pinned != 1 || !review.dragTicket || !sameTarget()) return finish(pinned < 0 ? pinned : Changed);
        if (!openDragPanel(rect)) return finish(Unavailable);
        return presented() ? Pending : finish(Changed);
    }
}
