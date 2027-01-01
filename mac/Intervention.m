// Blood decides when to arm and when to resume. The main-thread executor
// can sample after blocking OS reads without consuming the pending takeover.
#import "Drive.h"
#import "VisibleInput.h"
#include <unistd.h>

// Only the hardware source counts. Our posts target a specific PID,
// downstream of the HID counters. Never subtract synthetic events from HID.
static uint32_t hardware(CGEventType type) {
    return CGEventSourceCounterForEventType(kCGEventSourceStateHIDSystemState, type);
}

static const CGEventType watched[] = {
    kCGEventKeyDown, kCGEventMouseMoved, kCGEventScrollWheel,
    kCGEventLeftMouseDown, kCGEventRightMouseDown, kCGEventOtherMouseDown,
    kCGEventLeftMouseDragged, kCGEventRightMouseDragged, kCGEventOtherMouseDragged
};
typedef struct {
    uint32_t count[kCGEventOtherMouseDragged + 1];
    CGEventFlags modifiers;
    NSPoint pointer;
} Activity;
static Activity previous, local;
static id monitor;
static BOOL tracking, latched;
static uint64_t epoch;

static CGEventFlags modifiers(void) {
    return CGEventSourceFlagsState(kCGEventSourceStateHIDSystemState) &
        (kCGEventFlagMaskCommand | kCGEventFlagMaskControl | kCGEventFlagMaskAlternate |
         kCGEventFlagMaskShift | kCGEventFlagMaskSecondaryFn);
}

static Activity sample(void) {
    Activity now = {.pointer = NSEvent.mouseLocation, .modifiers = modifiers()};
    for (size_t i = 0; i < sizeof(watched) / sizeof(*watched); ++i)
        now.count[watched[i]] = hardware(watched[i]);
    return now;
}

static BOOL reviewWindow(NSWindow *window) {
    return window.visible && window.keyWindow &&
           [window.identifier isEqualToString:@"BloodDrive.ClickReview"];
}

// Count only events actually delivered locally. A repeat without a new HID
// press gets no credit, and a click never wipes out unrelated movement.
static NSEvent *(^const studioEvent)(NSEvent *) = ^NSEvent *(NSEvent *event) {
    CGEventRef raw = event.CGEvent;
    if (!tracking || latched || (raw &&
        CGEventGetIntegerValueField(raw, kCGEventSourceUserData) == BD_INPUT_TAG &&
        CGEventGetIntegerValueField(raw, kCGEventSourceUnixProcessID) == getpid())) return event;
    if (event.type == NSEventTypeFlagsChanged) {
        local.modifiers |= modifiers();
        return event;
    }
    CGEventType type = (CGEventType)event.type;
    if (type > kCGEventOtherMouseDragged) return event;
    // A coalesced mouse-moved callback can be delivered *after* entering a
    // Studio window. It cannot exempt travel that began outside that window.
    if (type == kCGEventMouseMoved && (!event.window ||
        !NSPointInRect(previous.pointer, event.window.frame) ||
        !NSPointInRect(NSEvent.mouseLocation, event.window.frame))) return event;
    uint32_t delta = hardware(type) - previous.count[type];
    if (delta > local.count[type]) ++local.count[type];
    // A modal can close before the next poll. Only the approach to the
    // actual approval panel can be exempted, never travel back to the bar.
    if (type == kCGEventLeftMouseDown && event.window &&
        (reviewWindow(event.window) || event.window == NSApp.modalWindow) &&
        NSPointInRect(NSEvent.mouseLocation, event.window.frame)) {
        local.count[kCGEventMouseMoved] = hardware(kCGEventMouseMoved) - previous.count[kCGEventMouseMoved];
    }
    return event;
};

static CGFloat distanceSquared(NSPoint p, NSRect rect) {
    CGFloat dx = p.x - MIN(MAX(p.x, NSMinX(rect)), NSMaxX(rect));
    CGFloat dy = p.y - MIN(MAX(p.y, NSMinY(rect)), NSMaxY(rect));
    return dx * dx + dy * dy;
}

static BOOL approachingReview(NSPoint point) {
    NSWindow *panel = NSApp.keyWindow;
    if (!reviewWindow(panel)) return NO;
    for (NSWindow *window in NSApp.windows) {
        if (window != panel && window.visible && !window.ignoresMouseEvents &&
            NSPointInRect(point, window.frame)) return NO;
    }
    NSRect frame = panel.frame;
    return NSPointInRect(point, frame) ||
           distanceSquared(point, frame) < distanceSquared(previous.pointer, frame);
}

uint64_t bd_intervention_epoch(void) { return tracking ? epoch : 0; }

BOOL bd_intervention_pending(void) {
    if (!tracking || latched) return YES;
    Activity now = sample();
    if (now.modifiers & ~(previous.modifiers | local.modifiers)) latched = YES;
    for (size_t i = 0; i < sizeof(watched) / sizeof(*watched); ++i) {
        CGEventType type = watched[i];
        // Unsigned deltas also handle wrapping WindowServer counters.
        if (now.count[type] - previous.count[type] <= local.count[type]) continue;
        if (type == kCGEventMouseMoved && approachingReview(now.pointer)) continue;
        latched = YES;
    }
    previous = now;
    local = (Activity){0};
    // Native posting can observe a takeover before Blood consumes it.
    // No early speech permission may survive the detector's next epoch.
    if (latched) bd_voice_gate(0);
    return latched;
}

static void disarm(void) {
    if (monitor) [NSEvent removeMonitor:monitor];
    monitor = nil;
    tracking = latched = NO;
    previous = local = (Activity){0};
}

int32_t bd_intervention(int32_t armed) {
    @autoreleasepool {
        if (!armed) { disarm(); return 0; }
        if (!tracking) {
            previous = sample();
            ++epoch;
            tracking = YES;
            NSEventMask mask = NSEventMaskFlagsChanged;
            for (size_t i = 0; i < sizeof(watched) / sizeof(*watched); ++i)
                mask |= NSEventMaskFromType((NSEventType)watched[i]);
            monitor = [NSEvent addLocalMonitorForEventsMatchingMask:mask handler:studioEvent];
            return 0;
        }
        if (!bd_intervention_pending()) return 0;
        disarm();
        return 1;
    }
}
