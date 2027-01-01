#pragma once
// Included by Control.m so dragging uses the same private target, AX pins,
// marker, generation and last-moment checks as clicks. No detached producer
// can continue a gesture. Blood must poll for each successive input event.
#include <time.h>

typedef struct {
    BDDragRequest request;
    InputFence fence;
    uint64_t ticket;
    BOOL approved;
    CGRect track, window;
    CGPoint start, end;
    CGEventSourceRef source;
    CGEventRef up;
    NSTimer *watchdog;
    double heldUntil;
    int step;
} DragState;
static DragState drag;
static uint64_t dragSerial;
enum { DragSteps = 5 };

// Reserve a matching up before pressing. Cancellation can only release at
// the original point, even if AX, the view, or the approval has gone away.
// A replacement process must never inherit the release via a recycled PID.
static BOOL releaseDrag(BOOL complete) {
    InputFence fence = drag.fence;
    CGEventRef up = drag.up;
    CGEventSourceRef source = drag.source;
    CGPoint end = drag.end;
    double heldUntil = drag.heldUntil;
    [drag.watchdog invalidate];
    // Disarm before posting. A reentrant Stop cannot produce a second up.
    drag = (DragState){0};
    if (!up) return NO;
    BOOL same = fence.pid > 0 && !fence.app.terminated && fence.app.processIdentifier == fence.pid &&
        [fence.app isEqual:[NSRunningApplication runningApplicationWithProcessIdentifier:fence.pid]];
    BOOL accepted = complete && same && ready(fence) && bd_now() < fmin(heldUntil, axUntil);
    if (same) {
        if (accepted) CGEventSetLocation(up, end);
        CGEventSetTimestamp(up, clock_gettime_nsec_np(CLOCK_UPTIME_RAW));
        CGEventPostToPid(fence.pid, up);
    }
    CFRelease(up);
    CFRelease(source);
    return accepted;
}

static void cancelDrag(void) {
    if (drag.ticket) releaseDrag(NO);
}

// Never drag arbitrary content. Require an enabled, bounded track inside
// the focused standard window. The whole path must fit that same control.
// Neither a file, a tab, a web area nor another control can be a drop zone.
static BOOL dragGeometry(BOOL pin) {
    if (!pinnedWindow || !observedWindow ||
        !CFEqual((__bridge CFTypeRef)pinnedWindow, (__bridge CFTypeRef)observedWindow) ||
        ![@[@"AXSlider/", @"AXScrollBar/", @"AXSplitter/"] containsObject:pinnedRole]) return NO;
    AXUIElementRef element = (__bridge AXUIElementRef)pinnedElement;
    AXUIElementRef window = (__bridge AXUIElementRef)pinnedWindow;
    NSString *role;
    CGRect trackFrame, windowFrame;
    if (!safeElement(window, NO, &role) ||
        (![role isEqual:@"AXWindow/"] && ![role isEqual:@"AXWindow/AXStandardWindow"]) ||
        ![attribute(element, kAXEnabledAttribute, NULL) isEqual:@YES] ||
        !elementFrame(element, &trackFrame) || !elementFrame(window, &windowFrame) ||
        CGRectIsInfinite(trackFrame) || CGRectIsInfinite(windowFrame) ||
        !CGRectContainsRect(windowFrame, trackFrame) ||
        !CGRectContainsPoint(trackFrame, drag.start) || !CGRectContainsPoint(trackFrame, drag.end) ||
        bd_now() >= axUntil) return NO;
    if (pin) {
        drag.track = trackFrame;
        drag.window = windowFrame;
    }
    return CGRectEqualToRect(drag.track, trackFrame) && CGRectEqualToRect(drag.window, windowFrame);
}

static BOOL dragIntact(uint64_t ticket) {
    return ticket && ticket == drag.ticket && pinnedKind == Drag &&
        generation == drag.fence.generation && ready(drag.fence) &&
        ticket == drag.ticket && (!drag.up || bd_now() < drag.heldUntil);
}

static BOOL inspectDrag(uint64_t ticket, CGPoint point, BOOL pin) {
    return dragIntact(ticket) && inspect(Drag, point, pin) == Allowed &&
        dragGeometry(pin) && dragIntact(ticket) && bd_now() < axUntil;
}

int32_t BDPinDrag(BDDragRequest request, uint64_t *ticket) {
    if (!NSThread.isMainThread) return Invalid;
    clearProof();
    if (pinnedKind) { clearPin(); return Changed; }
    if (!ticket || !BDDragValid(request, bd_now())) return Invalid;
    if ((!singleNavigation && ![approved containsObject:boundApp]) || !observedWindow ||
        !boundWindow || !bd_capture_current()) return Changed;
    CGPoint start = displayPoint(request.start.x, request.start.y);
    CGPoint end = displayPoint(request.end.x, request.end.y);
    if (!BDDragSeparated(start, end)) return Invalid;
    pinnedKind = Drag;
    pinEpoch = bd_intervention_epoch();
    drag.request = request;
    drag.start = start;
    drag.end = end;
    drag.fence = (InputFence){boundPID, boundDisplay, bounds, request.expires,
                              pinEpoch, generation, YES, NO, boundApp};
    uint64_t serial = drag.ticket = ++dragSerial;
    if (!inspectDrag(serial, start, YES) || !inspectDrag(serial, end, NO)) {
        clearPin();
        return Changed;
    }
    *ticket = serial;
    return Allowed;
}

BOOL BDDecideDrag(uint64_t ticket, BOOL allow) {
    if (!NSThread.isMainThread || !ticket || ticket != drag.ticket) return NO;
    if (!allow || drag.approved || !BDDragValid(drag.request, bd_now()) ||
        drag.fence.generation != generation || pinEpoch != bd_intervention_epoch() ||
        !bd_capture_current() || bd_voice_input_blocked(0)) {
        clearPin();
        return NO;
    }
    drag.approved = YES;
    return YES;
}

static int32_t beginDrag(uint64_t ticket) {
    CGEventSourceRef source = CGEventSourceCreate(kCGEventSourceStatePrivate);
    if (!source) return Invalid;
    CGEventRef down = CGEventCreateMouseEvent(source, kCGEventLeftMouseDown, drag.start, kCGMouseButtonLeft);
    CGEventRef up = CGEventCreateMouseEvent(source, kCGEventLeftMouseUp, drag.start, kCGMouseButtonLeft);
    if (!down || !up) {
        if (down) CFRelease(down);
        if (up) CFRelease(up);
        CFRelease(source);
        return Invalid;
    }
    prepare(down, 0);
    prepare(up, 0);
    CGEventSetIntegerValueField(down, kCGMouseEventClickState, 1);
    CGEventSetIntegerValueField(up, kCGMouseEventClickState, 1);
    // A nested event loop must not keep the button held indefinitely. The
    // timer may only cancel the gesture, never advance it.
    double now = bd_now();
    double remaining = fmin(1500, drag.request.expires - now);
    NSTimer *timer = [NSTimer timerWithTimeInterval:fmax(1, remaining) / 1000 repeats:NO
        block:^(NSTimer *sender) {
            if (sender == drag.watchdog && ticket == drag.ticket) clearPin();
        }];
    if (timer) [NSRunLoop.mainRunLoop addTimer:timer forMode:NSRunLoopCommonModes];
    // Allocation and presentation can take time. Re-hit both endpoints
    // after creating the events, ending with the point about to be pressed.
    if (!timer || remaining <= 0 || !inspectDrag(ticket, drag.end, NO) ||
        !inspectDrag(ticket, drag.start, NO) || !bd_marker_ready(drag.start) ||
        !dragIntact(ticket) || bd_now() >= fmin(axUntil, now + remaining)) {
        [timer invalidate];
        CFRelease(down);
        CFRelease(up);
        CFRelease(source);
        return Changed;
    }
    drag.source = source;
    drag.up = up;
    drag.watchdog = timer;
    drag.heldUntil = now + remaining;
    travel.clicked = YES;
    CGEventPostToPid(drag.fence.pid, down);
    CFRelease(down);
    return dragIntact(ticket) ? ContinueAction : Changed;
}

static int32_t dragStep(BDDragRequest request) {
    uint64_t ticket = drag.ticket;
    if (!drag.approved || !BDDragMatches(drag.request, request) || !BDDragValid(request, bd_now()) ||
        !dragIntact(ticket)) return Changed;
    if (!drag.up) {
        if (!travel.arrived) {
            if (!inspectDrag(ticket, drag.start, NO)) return Changed;
            return moveStep(drag.fence, drag.start);
        }
        if (!bd_marker_ready(drag.start)) return ContinueAction;
        return beginDrag(ticket);
    }
    if (drag.step == DragSteps) {
        if (!inspectDrag(ticket, drag.end, NO)) return Changed;
        if (!bd_marker_ready(drag.end)) return ContinueAction;
        if (!dragIntact(ticket)) return Changed;
        return releaseDrag(YES) ? Allowed : Changed;
    }
    BOOL last = drag.step + 1 == DragSteps || bd_reduce() || (bd_preference_flags() & 64);
    double t = (drag.step + 1) / (double)DragSteps;
    CGPoint point = last ? drag.end : CGPointMake(drag.start.x + t * (drag.end.x - drag.start.x),
                                                   drag.start.y + t * (drag.end.y - drag.start.y));
    if (!bd_marker_show(point, last) || !dragIntact(ticket)) return Changed;
    CGEventRef move = CGEventCreateMouseEvent(drag.source, kCGEventLeftMouseDragged, point, kCGMouseButtonLeft);
    if (!move) return Invalid;
    prepare(move, 0);
    BOOL allowed = inspectDrag(ticket, point, NO);
    if (allowed) {
        drag.step = last ? DragSteps : drag.step + 1;
        CGEventPostToPid(drag.fence.pid, move);
    }
    CFRelease(move);
    return allowed && dragIntact(ticket) ? ContinueAction : Changed;
}

int32_t bd_drag_apply(double x, double y, double endX, double endY, double expires) {
    @autoreleasepool {
        if (!NSThread.isMainThread) return Invalid;
        int32_t result = dragStep((BDDragRequest){{x, y}, {endX, endY}, expires});
        if (result == Allowed) observedFocus = observedWindow = observedRole = nil;
        if (result != ContinueAction) clearPin();
        return result;
    }
}
