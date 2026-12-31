// No AppKit process or real input. Only counter values and local event types.
#import "../mac/Drive.h"
#include <assert.h>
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
@property TestWindow *keyWindow;
@end
@implementation TestApp
@end
static TestApp *app;

@interface TestEvent : NSObject
@property NSEventType type;
@end
static NSPoint pointer;
static TestEvent *(^handler)(TestEvent *);
static NSEventMask mask;
static BOOL unavailable;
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
    assert(handler(event) == event);
}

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

        // Clicking a review button can dismiss the dialog inside a modal loop.
        counts[kCGEventMouseMoved] += 20;
        ++counts[kCGEventLeftMouseDown];
        deliver(NSEventTypeLeftMouseDown);
        assert(!bd_intervention(1));
        counts[kCGEventLeftMouseDragged] += 4;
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
        assert(!bd_intervention(1));
        ++counts[kCGEventLeftMouseDown];
        assert(bd_intervention(1) == 1);
        app.keyWindow = nil;
        bar.keyWindow = NO;
        checkReview();

        pointer = NSMakePoint(330, 520);
        assert(!bd_intervention(1));
        ++counts[kCGEventMouseMoved];
        ++counts[kCGEventRightMouseDown];
        assert(!bd_intervention(1));
        ++counts[kCGEventKeyDown];
        assert(bd_intervention(1) == 1);
        bar.visible = NO;
        assert(!bd_intervention(1));
        ++counts[kCGEventMouseMoved];
        assert(bd_intervention(1) == 1);

        counts[kCGEventKeyDown] = UINT32_MAX;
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
