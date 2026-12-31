// Main-thread poll. Blood decides which operations should yield to the user.
#import "Drive.h"

// Consult the hardware source, not the combined login session. Control and
// WebAX post to a PID. A cursor warp alone is not a physical mouse movement.
static uint32_t hardware(CGEventType type) {
    return CGEventSourceCounterForEventType(kCGEventSourceStateHIDSystemState, type);
}

typedef struct {
    uint32_t keys, clicks, moves, drags, scrolls;
    BOOL command;
    NSPoint pointer;
} Activity;
typedef struct { uint32_t keys, clicks, scrolls; } LocalCounts;
static Activity previous;
static LocalCounts local;
static id monitor;
static BOOL tracking;

static uint32_t drags(void) {
    return hardware(kCGEventLeftMouseDragged) + hardware(kCGEventRightMouseDragged) +
           hardware(kCGEventOtherMouseDragged);
}

static BOOL commandHeld(void) {
    return (CGEventSourceFlagsState(kCGEventSourceStateHIDSystemState) & kCGEventFlagMaskCommand) != 0;
}

static Activity sample(void) {
    return (Activity){
        .keys = hardware(kCGEventKeyDown),
        .clicks = hardware(kCGEventLeftMouseDown) + hardware(kCGEventRightMouseDown) +
                  hardware(kCGEventOtherMouseDown),
        .moves = hardware(kCGEventMouseMoved),
        .drags = drags(),
        .scrolls = hardware(kCGEventScrollWheel),
        .command = commandHeld(),
        .pointer = NSEvent.mouseLocation
    };
}

// AppKit may finish a modal review or resign the editor before the next
// poll. Account for events delivered to Studio using only their types.
static NSEvent *(^const studioEvent)(NSEvent *) = ^NSEvent *(NSEvent *event) {
    switch (event.type) {
        case NSEventTypeKeyDown:
            // A delayed event or an autorepeat may have no new HID press.
            // It must not mask the user's next press in another app.
            if (hardware(kCGEventKeyDown) - previous.keys > local.keys) ++local.keys;
            break;
        case NSEventTypeFlagsChanged: previous.command = commandHeld(); break;
        case NSEventTypeScrollWheel: ++local.scrolls; break;
        case NSEventTypeLeftMouseDragged:
        case NSEventTypeRightMouseDragged:
        case NSEventTypeOtherMouseDragged:
            // AppKit coalesces drags and keeps delivering them to the bar
            // even when the pointer is no longer inside its previous frame.
            previous.drags = drags();
            break;
        default:
            ++local.clicks;
            // Include movement to an approval button that just disappeared.
            previous.moves = hardware(kCGEventMouseMoved);
            break;
    }
    return event;
};

static BOOL overStudio(NSPoint point) {
    for (NSWindow *window in NSApp.windows) {
        if (window.visible && !window.ignoresMouseEvents && NSPointInRect(point, window.frame)) return YES;
    }
    return NO;
}

static CGFloat distanceSquared(NSPoint p, NSRect rect) {
    CGFloat dx = p.x - MIN(MAX(p.x, NSMinX(rect)), NSMaxX(rect));
    CGFloat dy = p.y - MIN(MAX(p.y, NSMinY(rect)), NSMaxY(rect));
    return dx * dx + dy * dy;
}

static void disarm(void) {
    if (monitor) [NSEvent removeMonitor:monitor];
    monitor = nil;
    tracking = NO;
    previous = (Activity){0};
    local = (LocalCounts){0};
}

int32_t bd_intervention(int32_t armed) {
    @autoreleasepool {
        if (!armed) { disarm(); return 0; }
        if (!tracking) {
            previous = sample();
            tracking = YES;
            monitor = [NSEvent addLocalMonitorForEventsMatchingMask:
                NSEventMaskKeyDown | NSEventMaskFlagsChanged | NSEventMaskLeftMouseDown | NSEventMaskRightMouseDown |
                NSEventMaskOtherMouseDown | NSEventMaskLeftMouseDragged | NSEventMaskRightMouseDragged |
                NSEventMaskOtherMouseDragged | NSEventMaskScrollWheel handler:studioEvent];
            return 0;
        }
        Activity now = sample();
        NSWindow *keyWindow = NSApp.keyWindow;
        BOOL focused = keyWindow.visible && keyWindow.keyWindow;
        BOOL review = focused && [keyWindow.identifier isEqualToString:@"BloodDrive.ClickReview"];
        // Unsigned differences also handle a wrapping WindowServer counter.
        // A pending review retains key status through Tab. Only a key that
        // was actually delivered locally is exempt while reviewing.
        BOOL key = (now.keys - previous.keys > local.keys || (now.command && !previous.command)) &&
                   (!focused || (review && monitor));
        BOOL move = now.moves != previous.moves;
        // Allow motion toward the approval buttons. Never extend that
        // exception to a click, drag or scroll in the underlying application.
        if (move && review) {
            NSRect frame = keyWindow.frame;
            move = distanceSquared(now.pointer, frame) >= distanceSquared(previous.pointer, frame);
        }
        BOOL pointer = move || now.drags != previous.drags ||
                       now.clicks - previous.clicks > local.clicks ||
                       now.scrolls - previous.scrolls > local.scrolls;
        previous = now;
        local = (LocalCounts){0};
        if (!key && (!pointer || overStudio(now.pointer))) return 0;
        disarm();
        return 1;
    }
}
