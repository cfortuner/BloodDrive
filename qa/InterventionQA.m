// No AppKit process or real input. Only counter values and local event types.
#import "../mac/Drive.h"
#import "../mac/VisibleInput.h"
#include <assert.h>
#include <unistd.h>
#ifdef NDEBUG
#error "Intervention QA must run with assertions"
#endif

static uint32_t counts[64], reads;
static CGEventFlags flags;
static CGEventFlags readFlags(CGEventSourceStateID source) {
    assert(source == kCGEventSourceStateHIDSystemState);
    ++reads;
    return flags;
}
static uint32_t readCounter(CGEventSourceStateID source, CGEventType type) {
    assert(source == kCGEventSourceStateHIDSystemState && type < 64);
    ++reads;
    return counts[type];
}

@interface TestWindow : NSObject
@property BOOL visible, ignoresMouseEvents, keyWindow;
@property NSString *identifier;
@property NSRect frame;
@end
@implementation TestWindow
@end
@interface TestApp : NSObject
@property NSArray<TestWindow *> *windows;
@property TestWindow *keyWindow, *modalWindow;
@end
@implementation TestApp
@end
static TestApp *app;

@interface TestEvent : NSObject
@property NSEventType type;
@property TestWindow *window;
@property CGEventRef CGEvent;
@end
static NSPoint pointer;
static TestEvent *(^handler)(TestEvent *);
static NSEventMask mask;
static BOOL unavailable;
static BOOL tagged, early;
int32_t bd_voice_gate(int32_t mode) {
    assert(mode == 0);
    return early = NO;
}
@implementation TestEvent
+ (NSPoint)mouseLocation { return pointer; }
+ (id)addLocalMonitorForEventsMatchingMask:(NSEventMask)m handler:(TestEvent *(^)(TestEvent *))block {
    assert(!handler);
    if (unavailable) return nil;
    mask = m;
    handler = block;
    return self;
}
+ (void)removeMonitor:(id)token {
    assert(token == self && handler);
    handler = nil;
}
@end

static void deliver(NSEventType type) {
    assert(handler && (mask & NSEventMaskFromType(type)));
    TestEvent *event = [TestEvent new];
    event.type = type;
    event.window = app.keyWindow;
    if (tagged) event.CGEvent = (CGEventRef)&tagged;
    assert(handler(event) == event);
}

#define CGEventGetIntegerValueField(event,key) ((key) == kCGEventSourceUserData ? BD_INPUT_TAG : getpid())
#define CGEventSourceCounterForEventType readCounter
#define CGEventSourceFlagsState readFlags
#define NSApp app
#define NSWindow TestWindow
#define NSEvent TestEvent
#import "../mac/Intervention.m"

static void checkReview(void) {
    TestWindow *review = [TestWindow new];
    review.identifier = @"BloodDrive.ClickReview";
    review.frame = NSMakeRect(800, 200, 200, 100);
    review.visible = review.keyWindow = YES;
    app.windows = [app.windows arrayByAddingObject:review];
    app.keyWindow = review;
    pointer = NSMakePoint(80, 20);
    assert(!bd_intervention(1));
    // An active review does not turn the bar into an exemption for outside
    // motion, even if the user ended closer to the review than they began.
    pointer = NSMakePoint(410, 510);
    counts[kCGEventMouseMoved] += 8;
    assert(bd_intervention(1) == 1);
    pointer = NSMakePoint(80, 20);
    assert(!bd_intervention(1));
    // Rapid travel to an inline review followed by a click or Tab.
    pointer = NSMakePoint(600, 145);
    counts[kCGEventMouseMoved] += 18;
    assert(!bd_intervention(1));
    pointer = NSMakePoint(835, 215);
    counts[kCGEventMouseMoved] += 10;
    ++counts[kCGEventLeftMouseDown];
    deliver(NSEventTypeLeftMouseDown);
    assert(!bd_intervention(1));
    ++counts[kCGEventKeyDown];
    deliver(NSEventTypeKeyDown);
    assert(!bd_intervention(1));
    // Even a delayed local repeat cannot mask the next external key.
    deliver(NSEventTypeKeyDown);
    ++counts[kCGEventKeyDown];
    assert(bd_intervention(1) == 1);
    assert(!bd_intervention(1));
    flags = kCGEventFlagMaskCommand;
    assert(bd_intervention(1) == 1);
    assert(!bd_intervention(1));
    flags = 0;
    assert(!bd_intervention(1));
    flags = kCGEventFlagMaskCommand;
    deliver(NSEventTypeFlagsChanged);
    assert(!bd_intervention(1));
    flags = 0;
    assert(!bd_intervention(1));
    // Motion away from the buttons is still an intervention.
    pointer = NSMakePoint(100, 100);
    ++counts[kCGEventMouseMoved];
    assert(bd_intervention(1) == 1);
    CGEventType actions[] = { kCGEventLeftMouseDown, kCGEventRightMouseDragged, kCGEventScrollWheel };
    for (size_t i = 0; i < sizeof(actions) / sizeof(*actions); ++i) {
        assert(!bd_intervention(1));
        pointer.x += 100;
        ++counts[kCGEventMouseMoved];
        ++counts[actions[i]];
        assert(bd_intervention(1) == 1);
    }
    // Lost keyboard focus invalidates a stale window reference.
    review.keyWindow = NO;
    assert(!bd_intervention(1));
    ++counts[kCGEventKeyDown];
    assert(bd_intervention(1) == 1);
    review.visible = NO;
    app.keyWindow = nil;
}

static void checkTakeover(TestWindow *bar) {
    // A physical event ending over Studio is never forgiven on the basis
    // of pointer location or a subsequent locally delivered event.
    CGEventType outside[] = { kCGEventMouseMoved, kCGEventScrollWheel, kCGEventLeftMouseDown,
        kCGEventRightMouseDragged, kCGEventKeyDown };
    for (size_t i = 0; i < sizeof(outside) / sizeof(*outside); ++i) {
        pointer = NSMakePoint(90, 90);
        assert(!bd_intervention(1));
        uint64_t armed = bd_intervention_epoch();
        assert(armed && !bd_intervention_pending());
        ++counts[outside[i]];
        pointer = NSMakePoint(330, 520);
        if (outside[i] == kCGEventMouseMoved) {
            app.keyWindow = bar;
            deliver(NSEventTypeMouseMoved);
            app.keyWindow = nil;
        }
        ++counts[kCGEventLeftMouseDown];
        deliver(NSEventTypeLeftMouseDown);
        assert(bd_intervention_pending());
        pointer = NSMakePoint(350, 522);
        assert(bd_intervention_pending()); // Dispatch cannot consume the latch.
        assert(bd_intervention(1) == 1 && bd_intervention_pending());
        assert(!bd_intervention_epoch());
        assert(!bd_intervention(1) && bd_intervention_epoch() != armed);
        assert(!bd_intervention(0));
    }
    assert(!bd_intervention(1));
    // Own events neither trigger takeover nor subtract a concurrent HID event.
    tagged = early = YES;
    deliver(NSEventTypeKeyDown);
    deliver(NSEventTypeMouseMoved);
    deliver(NSEventTypeLeftMouseDown);
    assert(!bd_intervention_pending() && early);
    ++counts[kCGEventKeyDown];
    deliver(NSEventTypeKeyDown);
    tagged = NO;
    assert(bd_intervention_pending() && !early);
    assert(bd_intervention(1) == 1);
    // A local click can dismiss a modal before polling.
    TestWindow *modal = [TestWindow new];
    modal.frame = NSMakeRect(30, 30, 400, 400);
    app.modalWindow = app.keyWindow = modal;
    pointer = NSMakePoint(100, 100);
    assert(!bd_intervention(1));
    counts[kCGEventMouseMoved] += 20;
    ++counts[kCGEventLeftMouseDown];
    deliver(NSEventTypeLeftMouseDown);
    app.keyWindow = app.modalWindow = nil;
    assert(!bd_intervention(1));
    ++counts[kCGEventLeftMouseDragged];
    deliver(NSEventTypeLeftMouseDragged);
    assert(!bd_intervention(1));
    app.keyWindow = bar;
    bar.keyWindow = YES;
    ++counts[kCGEventKeyDown];
    deliver(NSEventTypeKeyDown);
    assert(!bd_intervention(1));
    ++counts[kCGEventKeyDown];
    assert(bd_intervention(1) == 1); // Key never delivered to Studio.
    bar.keyWindow = NO;
    app.keyWindow = nil;
}

int main(void) {
    @autoreleasepool {
        app = [TestApp new];
        TestWindow *ink = [TestWindow new], *bar = [TestWindow new];
        ink.visible = ink.ignoresMouseEvents = bar.visible = YES;
        ink.frame = NSMakeRect(0, 0, 1200, 800);
        bar.frame = NSMakeRect(300, 500, 280, 44);
        app.windows = @[ink, bar];
        pointer = NSMakePoint(80, 80);

        ++counts[kCGEventKeyDown];
        assert(!bd_intervention(0) && !reads && !handler);
        assert(!bd_intervention(1) && handler);
        // A warp changes the cursor position without advancing HID counts.
        pointer = NSMakePoint(80, 440);
        ++counts[kCGEventKeyUp];
        ++counts[kCGEventLeftMouseUp];
        assert(!bd_intervention(1));

        CGEventType external[] = { kCGEventKeyDown, kCGEventMouseMoved, kCGEventLeftMouseDown,
            kCGEventRightMouseDown, kCGEventOtherMouseDown, kCGEventLeftMouseDragged,
            kCGEventRightMouseDragged, kCGEventOtherMouseDragged, kCGEventScrollWheel };
        for (size_t i = 0; i < sizeof(external) / sizeof(*external); ++i) {
            ++counts[external[i]];
            assert(bd_intervention(1) == 1 && !handler);
            ++counts[external[i]];
            assert(!bd_intervention(1) && handler);
            assert(!bd_intervention(1));
        }

        // Only events actually delivered to the app count as local.
        ++counts[kCGEventLeftMouseDown];
        deliver(NSEventTypeLeftMouseDown);
        assert(!bd_intervention(1));
        ++counts[kCGEventLeftMouseDragged];
        deliver(NSEventTypeLeftMouseDragged);
        assert(!bd_intervention(1));
        ++counts[kCGEventKeyDown];
        deliver(NSEventTypeKeyDown);
        assert(!bd_intervention(1));
        ++counts[kCGEventScrollWheel];
        deliver(NSEventTypeScrollWheel);
        assert(!bd_intervention(1));

        // Count local inputs individually. They cannot mask a second press.
        ++counts[kCGEventRightMouseDown];
        deliver(NSEventTypeRightMouseDown);
        ++counts[kCGEventLeftMouseDown];
        assert(bd_intervention(1) == 1);
        assert(!bd_intervention(1));
        ++counts[kCGEventOtherMouseDown];
        deliver(NSEventTypeOtherMouseDown);
        ++counts[kCGEventMouseMoved];
        assert(bd_intervention(1) == 1);
        assert(!bd_intervention(1));
        counts[kCGEventKeyDown] += 2;
        deliver(NSEventTypeKeyDown);
        assert(bd_intervention(1) == 1);
        assert(!bd_intervention(1));
        app.keyWindow = bar;
        bar.keyWindow = YES;
        ++counts[kCGEventKeyDown];
        deliver(NSEventTypeKeyDown);
        assert(!bd_intervention(1));
        ++counts[kCGEventLeftMouseDown];
        assert(bd_intervention(1) == 1);
        app.keyWindow = nil;
        bar.keyWindow = NO;
        checkReview();
        checkTakeover(bar);

        pointer = NSMakePoint(330, 520);
        assert(!bd_intervention(1));
        ++counts[kCGEventMouseMoved];
        ++counts[kCGEventRightMouseDown];
        assert(bd_intervention(1) == 1);
        assert(!bd_intervention(1));
        ++counts[kCGEventKeyDown];
        assert(bd_intervention(1) == 1);
        bar.visible = NO;
        assert(!bd_intervention(1));
        ++counts[kCGEventMouseMoved];
        assert(bd_intervention(1) == 1);

        counts[kCGEventKeyDown] = UINT32_MAX;
        assert(!bd_intervention(1) && handler);
        ++counts[kCGEventKeyDown];
        assert(bd_intervention(1) == 1 && !handler);
        assert(!bd_intervention(1) && handler);
        assert(!bd_intervention(0) && !handler);
        uint32_t idle = reads;
        assert(!bd_intervention(0) && reads == idle);
        unavailable = YES;
        assert(!bd_intervention(1));
        ++counts[kCGEventKeyDown];
        assert(bd_intervention(1) == 1);
        puts("Intervention QA passed (synthetic hardware counters and Studio events)");
    }
}
