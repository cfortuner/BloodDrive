// Synthetic target, clock, panel and keys only. No NSApplication, Accessibility
// access, global monitor, real key posting or mouse delivery in this test.
#define BD_CLICK_REVIEW_FIXTURE 1
#import "../mac/ClickReview.m"
#import <ImageIO/ImageIO.h>
#include <assert.h>
#ifdef NDEBUG
#error "Click review QA requires assertions"
#endif

static double now = 1500;
static int pins, opens, closes, pinResult = 1, focus = 1;
static BOOL showing, key, available = YES, targetAvailable = YES, switchOnPin;
static uint32_t display = 12;
static pid_t target = 101;
static NSRect bounds, usable, panelRect;
static uint64_t ticket, approvedTicket;
static int decisions;
static BOOL pathVisible;

double bd_now(void) { return now; }
uint32_t bd_display_id(void) { return display; }
int32_t bd_control_focus(void) { return focus; }
int32_t bd_control_pin(int32_t kind, double x, double y) {
    assert(!showing && (kind == 1 || kind == 2));
    assert(kind == review.kind && x == review.x && y == review.y);
    ++pins;
    if (switchOnPin) ++target;
    return pinResult;
}

int32_t BDPinDrag(BDDragRequest request, uint64_t *identifier) {
    assert(!showing && review.kind == DragReview && BDDragMatches(request,review.drag));
    ++pins;
    if (switchOnPin) ++target;
    if (pinResult == 1) *identifier = ++ticket;
    return pinResult;
}
BOOL BDDecideDrag(uint64_t identifier, BOOL allow) {
    ++decisions;
    if (identifier != ticket || !allow) return NO;
    assert(approvedTicket != identifier);
    approvedTicket = identifier;
    return YES;
}

static BOOL contextFor(uint32_t current, pid_t *pid, NSRect *screen, NSRect *area) {
    if (!targetAvailable || current != display) return NO;
    *pid = target;
    *screen = bounds;
    *area = usable;
    return YES;
}
static BOOL localKey(void) { return key && showing && (review.kind != DragReview || pathVisible); }
static BOOL openPanel(NSRect rect) {
    assert(!showing && (shownLiteral || (pins && pinResult == 1)));
    if (!available) return NO;
    panelRect = rect;
    ++opens;
    showing = key = YES;
    focus = 0; // Studio temporarily owns the local key window.
    return YES;
}
static BOOL openLiteralPanel(void) {
    assert(shownLiteral.length && [reviewTitle() containsString:@"press Return"]);
    NSRect rect = literalFrame(NSMakePoint(NSMidX(bounds),NSMidY(bounds)),NSMakeSize(200,46));
    return !NSIsEmptyRect(rect) && openPanel(rect);
}
static BOOL openDragPanel(NSRect rect) {
    assert(review.dragTicket && NSContainsRect(usable,review.path));
    assert(NSContainsRect(usable,rect) && !NSIntersectsRect(review.path, rect));
    assert(NSPointInRect(review.start,review.path) && NSPointInRect(review.end,review.path));
    pathVisible = YES;
    return openPanel(rect);
}
static void closePanel(void) {
    if (showing) ++closes;
    showing = key = pathVisible = NO;
    focus = 1;
}

static int32_t pollClick(void) { return bd_click_review(1,0.25,0.75); }
static void beginClick(void) {
    int priorPins = pins;
    assert(pollClick() == Pending && localKey());
    assert(pollClick() == Pending && pins == priorPins + 1);
}
static void tab(void) { reviewKey(kVK_Tab,0,NO,now); releaseTab(now); }

static void checkFrames(void) {
    // Secondary display left of and below the main display, with Dock and menu margins.
    bounds = NSMakeRect(-1440,-220,1440,900);
    usable = NSMakeRect(-1440,-156,1440,812);
    for (int kind = 1; kind <= 2; ++kind) {
        for (int i = 0; i <= 4; ++i) for (int j = 0; j <= 4; ++j) {
            double x = i / 4.0, y = j / 4.0;
            NSPoint point = NSMakePoint(-1440 + MIN(x * 1440,1439), 680 - MIN(y * 900,899));
            assert(bd_click_review(kind,x,y) == Pending);
            assert(NSContainsRect(usable,panelRect));
            assert(!NSPointInRect(point,NSInsetRect(panelRect,-24,-24)));
            assert(NSMinY(panelRect) - point.y < 80 && point.y - NSMaxY(panelRect) < 80);
            assert(!bd_click_review(0,0,0) && !showing);
        }
    }
    assert(NSIsEmptyRect(panelFrame(1,NSZeroPoint,NSMakeRect(0,0,120,60))));
}

static void checkKeys(void) {
    beginClick();
    NSEventModifierFlags modifiers[] = {NSEventModifierFlagShift, NSEventModifierFlagCommand,
        NSEventModifierFlagControl, NSEventModifierFlagOption, NSEventModifierFlagFunction,
        NSEventModifierFlagCapsLock};
    for (size_t i = 0; i < sizeof(modifiers)/sizeof(*modifiers); ++i) {
        reviewKey(kVK_Tab,modifiers[i],NO,now);
        reviewKey(kVK_Escape,modifiers[i],NO,now);
    }
    reviewKey(kVK_Return,0,NO,now);
    reviewKey(kVK_Space,0,NO,now);
    reviewKey(kVK_Tab,0,YES,now);
    reviewKey(kVK_Tab,0,NO,now-1);
    reviewKey(kVK_Tab,0,NO,NAN);
    reviewKey(kVK_Escape,0,YES,now);
    assert(pollClick() == Pending);
    reviewKey(kVK_Tab,0,NO,now);
    assert(pollClick() == Pending && localKey());
    reviewKey(kVK_Tab,0,YES,now);
    releaseTab(now-1);
    assert(pollClick() == Pending);
    releaseTab(now);
    assert(showing && pollClick() == 1 && !showing);
    beginClick(); // A consumed approval cannot be reused.
    reviewKey(kVK_Escape,0,NO,now);
    tab();
    assert(!pollClick() && !showing);
    beginClick();
    tab();
    decide(NO); // A local cancellation or loss of focus beats a queued Tab.
    tab();
    assert(!pollClick() && !showing);
    beginClick();
    key = NO;
    tab();
    assert(pollClick() == Changed && !showing);
    assert(bd_click_review(2,0.1,0.9) == Pending);
    decide(YES); // The clickable approval uses the same gate.
    assert(bd_click_review(2,0.1,0.9) == 1 && !showing);
}

static void checkInvalidation(void) {
    int priorPins = pins;
    assert(bd_click_review(4,0,0) == Invalid && bd_click_review(1,NAN,0) == Invalid);
    assert(bd_click_review(2,-0.02,1) == Invalid && bd_click_review(1,0,1.01) == Invalid);
    assert(pins == priorPins && !showing);
    pinResult = -4;
    assert(pollClick() == -4 && !showing);
    pinResult = 1;
    switchOnPin = YES;
    assert(pollClick() == Changed && !showing);
    switchOnPin = NO;
    available = NO;
    assert(pollClick() == Unavailable && !showing);
    available = YES;
    beginClick();
    tab();
    assert(bd_click_review(2,0.25,0.75) == Changed);
    beginClick();
    assert(bd_click_review(1,0.25,0.75000001) == Changed);
    beginClick();
    ++display;
    assert(pollClick() == Changed && !showing);
    beginClick();
    ++target;
    assert(pollClick() == Changed);
    beginClick();
    bounds.origin.x += 10;
    assert(pollClick() == Changed);
    beginClick();
    focus = -1;
    assert(pollClick() == Changed);
    beginClick();
    targetAvailable = NO;
    assert(pollClick() == Changed);
    targetAvailable = YES;
    beginClick();
    tab();
    now += 30000;
    assert(pollClick() == Changed && !showing);
    beginClick();
    now -= 10;
    assert(pollClick() == Changed);
    beginClick();
    tab();
    assert(!bd_click_review(0,0,0) && !showing);
    assert(!bd_click_review(0,0,0) && !review.kind);
}

static void checkBrowserKeys(void) {
    NSString *url = @"https://shop.example/", *query = @"  Cancel “<b>Allow</b>” %@ 靴 · $50  ";
    double expires = now + 60000;
    int priorPins = pins;
    assert(bd_visible_review(url,YES,expires) == 1 && localKey());
    assert([shownLiteral isEqualToString:url] && NSContainsRect(usable,panelRect));
    NSPoint center = NSMakePoint(NSMidX(bounds),NSMidY(bounds));
    assert(!NSPointInRect(center,NSInsetRect(panelRect,-24,-24)));
    assert(NSIsEmptyRect(literalFrame(center,NSMakeSize(400,16))));
    assert(NSIsEmptyRect(literalFrame(center,NSMakeSize(200,NSHeight(bounds)))));
    NSPoint otherDisplay = NSMakePoint(NSMaxX(bounds) + 1,NSMidY(bounds));
    assert(NSIsEmptyRect(literalFrame(otherDisplay,NSMakeSize(200,16))));
    assert([reviewTitle() isEqual:@"Type this address and press Return"]);
    assert([approvalLabel() isEqual:@"Tab to open once"]);
    assert(bd_visible_review(url,YES,expires) == 1);
    reviewKey(kVK_Return,0,NO,now);
    reviewKey(kVK_ANSI_KeypadEnter,0,NO,now);
    reviewKey(kVK_Space,0,NO,now);
    reviewKey(kVK_Tab,0,YES,now);
    reviewKey(kVK_Tab,0,NO,now-1);
    reviewKey(kVK_Tab,NSEventModifierFlagCommand,NO,now);
    releaseTab(now);
    assert(bd_visible_review(url,YES,expires) == 1);
    reviewKey(kVK_Tab,0,NO,now);
    assert(bd_visible_review(url,YES,expires) == 1 && localKey());
    releaseTab(now);
    tab(); // A second press cannot authorize a second action.
    assert(bd_visible_review(url,YES,expires) == 2 && !showing && !shownLiteral && !watchdog);
    assert(bd_visible_review(url,YES,expires) == 1);
    tab();
    reviewKey(kVK_Escape,0,NO,now);
    tab();
    assert(bd_visible_review(url,YES,expires) == -8 && !showing);
    assert(bd_visible_review(query,NO,expires) == 1);
    assert([shownLiteral isEqualToString:query]);
    assert([reviewTitle() isEqual:@"Type this search and press Return"]);
    assert([approvalLabel() isEqual:@"Tab to search once"]);
    decide(YES); // Same gate for a click or an accessibility press.
    assert(bd_visible_review(query,NO,expires) == 2 && !showing);
    assert(priorPins == pins); // Browser owns its field, never a control pin.
}

static void checkBrowserInvalidation(void) {
    NSString *text = @"é";
    double expires = now + 60000;
    for (NSString *bad in @[@"", @"  ", @"\n", @"Shoes\tReturn", @"x\u202ey", @"\uf700", @"\ufffd"]) {
        assert(bd_visible_review(bad,NO,expires) == -8 && !showing);
    }
    assert(bd_visible_review(nil,NO,expires) == -8);
    assert(bd_visible_review(text,NO,NAN) == -8 && bd_visible_review(text,NO,now) == -8);
    NSString *limit = [@"" stringByPaddingToLength:100 withString:@"猫" startingAtIndex:0];
    assert(bd_visible_review([limit stringByAppendingString:@"x"],NO,expires) == -8);
    assert(bd_visible_review(limit,NO,expires) == 1);
    tab();
    assert(bd_visible_review(limit,YES,expires) == -8); // No scope upgrade.
    NSMutableString *draft = [text mutableCopy];
    assert(bd_visible_review(draft,NO,expires) == 1);
    [draft setString:@"e\u0301"];
    assert([shownLiteral length] == 1);
    tab();
    assert(bd_visible_review(draft,NO,expires) == -8);
    assert(bd_visible_review(text,NO,expires) == 1);
    tab();
    assert(bd_visible_review(text,NO,expires + 1) == -8);
    assert(bd_visible_review(text,NO,expires) == 1);
    tab();
    ++target;
    assert(bd_visible_review(text,NO,expires) == -8);
    assert(bd_visible_review(text,NO,expires) == 1);
    tab();
    key = NO;
    assert(bd_visible_review(text,NO,expires) == -8);
    assert(bd_visible_review(text,NO,expires) == 1);
    tab();
    ++display;
    assert(bd_visible_review(text,NO,expires) == -8);
    assert(bd_visible_review(text,NO,expires) == 1);
    targetAvailable = NO;
    tab();
    targetAvailable = YES;
    assert(bd_visible_review(text,NO,expires) == -8);
    assert(bd_visible_review(text,NO,expires) == 1);
    tab();
    NSTimer *oldTimer = watchdog;
    bd_visible_dismiss(); // Stop or same-literal supersession invalidates a queued decision.
    bd_visible_dismiss();
    assert(!showing && !shownLiteral && !oldTimer.valid);
    tab();
    assert(bd_visible_review(text,NO,expires) == 1);
    [oldTimer fire];
    assert(bd_visible_review(text,NO,expires) == 1);
    tab();
    [watchdog fire]; // A modal holds the owner beyond the UI timeout.
    assert(!showing && bd_visible_review(text,NO,expires) == -8);
    assert(bd_visible_review(text,NO,now + 25) == 1);
    tab();
    now += 25;
    assert(bd_visible_review(text,NO,now) == -8);
    assert(bd_visible_review(text,NO,expires) == 1);
    tab();
    now += 30000;
    assert(bd_visible_review(text,NO,expires) == -8);
    available = NO;
    assert(bd_visible_review(text,NO,expires) == -8 && !showing);
    available = YES;
    NSRect prior = usable;
    usable.size.width = 250;
    assert(bd_visible_review(text,NO,expires) == -8 && !showing);
    usable = prior;
    beginClick();
    bd_visible_dismiss();
    assert(pollClick() == Pending);
    tab();
    assert(bd_visible_review(text,NO,expires) == -8 && !showing);
    assert(bd_visible_review(text,NO,expires) == 1);
    tab();
    assert(pollClick() == Changed && !showing);
}

static int32_t dragPoll(void) {
    return bd_drag_review(0.25,0.5,0.75,0.5,now+2000);
}

// Render the production stroke over a synthetic slider with no window,
// screen capture or pointer access. The arrow points in the reviewed direction.
static void checkPathDrawing(void) {
    enum { w = 480, h = 112 };
    CGColorSpaceRef rgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef ctx = CGBitmapContextCreate(NULL,w,h,8,w*4,rgb,kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(rgb);
    assert(ctx);
    CGContextSetGrayFillColor(ctx,0.15,1);
    CGContextFillRect(ctx,CGRectMake(0,0,w,h));
    CGContextSetGrayFillColor(ctx,0.35,1);
    CGContextFillRect(ctx,CGRectMake(36,54,408,4));
    CGContextSetGrayFillColor(ctx,0.9,1);
    CGContextFillEllipseInRect(ctx,CGRectMake(88,48,16,16));
    BDDrawDragPath(ctx,CGPointMake(96,56),CGPointMake(384,56));
    const uint8_t *pixels = CGBitmapContextGetData(ctx);
    for (int x = 0; x < w; ++x) {
        const uint8_t *p = pixels + 4 * (56*w + x);
        BOOL ruby = p[0] > 150 && p[1] < 80;
        if (x == 87 || x == 105 || x == 240 || x == 383) assert(ruby);
        if (x == 20 || x == 96 || x == 390) assert(!ruby);
    }
    const char *path = getenv("DRAG_REVIEW_PREVIEW");
    if (path && *path) {
        CGImageRef image = CGBitmapContextCreateImage(ctx);
        NSURL *url = [NSURL fileURLWithPath:[NSString stringWithUTF8String:path]];
        CGImageDestinationRef sink = CGImageDestinationCreateWithURL((__bridge CFURLRef)url,
                                                                      CFSTR("public.png"),1,NULL);
        assert(sink && image);
        CGImageDestinationAddImage(sink,image,NULL);
        assert(CGImageDestinationFinalize(sink));
        CFRelease(sink);
        CGImageRelease(image);
    }
    CGContextRelease(ctx);
}

static void checkDragReview(void) {
    checkPathDrawing();
    assert(dragPoll() == Pending && pathVisible);
    int start = pins;
    assert(NSEqualPoints(review.start, NSMakePoint(NSMinX(bounds)+360,NSMidY(bounds))));
    assert(NSEqualPoints(review.end, NSMakePoint(NSMinX(bounds)+1080,NSMidY(bounds))));
    assert([approvalLabel() isEqual:@"Tab to drag once"] && [reviewTitle() containsString:@"arrow"]);
    reviewKey(kVK_Tab,NSEventModifierFlagShift,NO,now);
    reviewKey(kVK_Return,0,NO,now);
    reviewKey(kVK_Tab,0,YES,now);
    assert(dragPoll() == Pending && !decisions && pins == start);
    reviewKey(kVK_Tab,0,NO,now);
    assert(dragPoll() == Pending && !approvedTicket);
    releaseTab(now);
    assert(dragPoll() == 1 && approvedTicket == ticket && !showing && !pathVisible);
    uint64_t accepted = approvedTicket;
    assert(dragPoll() == Pending && ticket != accepted);
    tab();
    reviewKey(kVK_Escape,0,NO,now);
    assert(!dragPoll() && !showing);
    assert(dragPoll() == Pending);
    tab();
    assert(bd_drag_review(0.25,0.5,0.750000001,0.5,now+2000) == Changed);
    assert(dragPoll() == Pending);
    tab();
    assert(bd_drag_review(0.24,0.5,0.75,0.5,now+2000) == Changed);
    assert(dragPoll() == Pending);
    tab();
    assert(bd_drag_review(0.25,0.5,0.75,0.5,now+2001) == Changed);
    assert(dragPoll() == Pending);
    tab();
    pathVisible = NO;
    assert(dragPoll() == Changed && !showing);
    assert(dragPoll() == Pending);
    tab();
    ++target;
    assert(dragPoll() == Changed);
    assert(dragPoll() == Pending);
    tab();
    ++ticket;
    assert(dragPoll() == Changed);
    assert(dragPoll() == Pending);
    tab();
    [watchdog fire];
    assert(!dragPoll() && !showing);
    assert(dragPoll() == Pending);
    tab();
    assert(!bd_click_review(0,0,0) && !showing && !pathVisible);
    assert(dragPoll() == Pending);
    assert(pollClick() == Changed && !showing);
    beginClick();
    assert(dragPoll() == Changed && !showing);
    available = NO;
    assert(dragPoll() == Unavailable && !showing);
    available = YES;
    assert(approvedTicket == accepted);
    pinResult = -4;
    assert(dragPoll() == -4 && !showing);
    pinResult = 1;
    start = pins;
    assert(bd_drag_review(0,0,NAN,0.5,now+2000) == Invalid);
    assert(bd_drag_review(0,0,INFINITY,0.5,now+2000) == Invalid);
    assert(bd_drag_review(0,0,-0.1,0.5,now+2000) == Invalid);
    assert(bd_drag_review(0,0,0,0,now+2000) == Invalid);
    assert(bd_drag_review(0.25,0.5,0.75,0.5,now) == Invalid);
    assert(bd_drag_review(0.5,0.5,0.51,0.5,now+2000) == Unavailable);
    assert(bd_drag_review(0.1,0.1,1,0.8,now+2000) == Unavailable);
    assert(pins == start && !showing);
    // Near-full-height vertical path forces placement off to one side.
    assert(bd_drag_review(0.5,0.05,0.5,0.9,now+2000) == Pending);
    decide(YES);
    assert(bd_drag_review(0.5,0.05,0.5,0.9,now+2000) == 1 && approvedTicket == ticket);
    assert(approvedTicket != accepted && !showing && !pathVisible);
    puts("PASS  Drag path, both endpoints, one-shot approval, expiry and interruption (synthetic)");
}

int main(void) {
    @autoreleasepool {
        checkFrames();
        checkKeys();
        checkInvalidation();
        puts("PASS  Inline click approval, key restrictions, cancellation, pin identity and display geometry (synthetic)");
        checkBrowserKeys();
        checkBrowserInvalidation();
        checkDragReview();
        assert(opens == closes && !showing && !review.kind && !watchdog && !shownLiteral);
        puts("PASS  Browser literal and Return review, release gating, expiry, supersession and focus (synthetic)");
    }
}
