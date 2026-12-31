// Synthetic target, clock, panel and keys only. No NSApplication, Accessibility
// access, global monitor, real key posting or mouse delivery in this test.
#define BD_CLICK_REVIEW_FIXTURE 1
#import "../mac/ClickReview.m"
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

static BOOL contextFor(uint32_t current, pid_t *pid, NSRect *screen, NSRect *area) {
    if (!targetAvailable || current != display) return NO;
    *pid = target;
    *screen = bounds;
    *area = usable;
    return YES;
}
static BOOL localKey(void) { return key && showing; }
static BOOL openPanel(NSRect rect) {
    assert(!showing && pins && pinResult == 1);
    if (!available) return NO;
    panelRect = rect;
    ++opens;
    showing = key = YES;
    focus = 0; // Studio temporarily owns the local key window.
    return YES;
}
static void closePanel(void) {
    if (showing) ++closes;
    showing = key = NO;
    focus = 1;
}

static int32_t pollClick(void) { return bd_click_review(1,0.25,0.75); }
static void beginClick(void) {
    int priorPins = pins;
    assert(pollClick() == Pending && localKey());
    assert(pollClick() == Pending && pins == priorPins + 1);
}
static void tab(void) { reviewKey(kVK_Tab,0,NO,now); }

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
    tab();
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

int main(void) {
    @autoreleasepool {
        checkFrames();
        checkKeys();
        checkInvalidation();
        assert(opens == closes && !showing && !review.kind);
        puts("PASS  Inline click approval, key restrictions, cancellation, pin identity and display geometry (synthetic)");
    }
}
