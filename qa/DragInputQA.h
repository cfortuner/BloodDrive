#pragma once
// Included in ControlQA. These use its synthetic AX tree, private-source
// allocator, marker and PID-only sink, including a negative-origin display.
static const BDDragRequest request = {{0.25,0.5}, {0.75,0.5}, 3000};

static void prepareDrag(NSString *role, BOOL granted) {
    setup();
    NSDictionary *window = @{@"PID":@(selectedPID), @"AXRole":@"AXWindow", @"id":@1,
        @"AXPosition":pointData(-950,200), @"AXSize":pointData(900,400)};
    focus[@"AXWindow"] = window;
    hit = [@{@"PID":@(selectedPID), @"AXRole":role, @"AXWindow":window, @"AXEnabled":@YES,
             @"AXPosition":pointData(-800,380), @"AXSize":pointData(600,40)} mutableCopy];
    assert(bd_control_bind() == 1);
    if (granted) assert(bd_control_enable_navigation() == 1);
    assert(bd_control_check() == 1);
}

static int32_t dragPoll(void) {
    return bd_drag_apply(request.start.x,request.start.y,request.end.x,request.end.y,request.expires);
}

extern void testDragPanelDecision(BOOL allow);
void testDragPanelKey(BOOL visible) { workspace.keyWindow = visible ? @YES : nil; }

static int32_t reviewDrag(void) {
    return bd_drag_review(request.start.x,request.start.y,request.end.x,request.end.y,request.expires);
}

static uint64_t pinDrag(void) {
    uint64_t ticket = 0;
    assert(BDPinDrag(request,&ticket) == 1 && ticket && !drag.approved);
    return ticket;
}

static void approveDrag(void) {
    prepareDrag(@"AXSlider",YES);
    assert(BDDecideDrag(pinDrag(),YES));
    assert(dragPoll() == 2 && moves.count == 1 && !events.count && !drag.up);
}

static void holdDrag(void) {
    approveDrag();
    assert(dragPoll() == 2 && events.count == 1 && drag.up && drag.watchdog.valid);
    assert([events.firstObject[@"type"] intValue] == kCGEventLeftMouseDown);
}

static void assertReleased(NSUInteger count, double x) {
    assert(!drag.ticket && !drag.up && !drag.watchdog && !drag.source && !markerVisible);
    assert(events.count == count && [events.firstObject[@"type"] intValue] == kCGEventLeftMouseDown);
    assert([events.lastObject[@"type"] intValue] == kCGEventLeftMouseUp);
    assert([events.firstObject[@"x"] doubleValue] == -750 && [events.lastObject[@"x"] doubleValue] == x);
    assert([events.lastObject[@"time"] unsignedLongLongValue] > 0);
    for (NSUInteger i = 0; i < count; ++i) {
        assert([events[i][@"y"] doubleValue] == 400);
        assert(events[i][@"source"] == events.firstObject[@"source"]);
        if (i && i + 1 < count) assert([events[i][@"type"] intValue] == kCGEventLeftMouseDragged);
    }
    // No second release, even after replaying the whole reviewed payload.
    bd_control_clear();
    assert(dragPoll() < 0 && events.count == count);
}

static void checkDragPins(void) {
    uint64_t ticket = 0;
    prepareDrag(@"AXSlider",NO);
    assert(BDPinDrag(request,&ticket) < 0 && !ticket);
    assert(!BDDecideDrag(0,YES) && dragPoll() < 0);
    // A single app within an approved cross-app grant is also eligible.
    assert(bd_control_authorize(@[]) == 1);
    ticket = pinDrag();
    assert(!BDDecideDrag(ticket,NO) && !BDDecideDrag(ticket,YES));
    assert(dragPoll() < 0 && !events.count && !moves.count);
    assert(pinDrag() != ticket && !BDDecideDrag(ticket,YES));
    assert(dragPoll() < 0 && !events.count && !moves.count);
    for (NSString *role in @[@"AXTextArea", @"AXTextField", @"AXButton", @"AXImage", @"AXWebArea",
                              @"AXRow", @"AXList", @"AXWindow", @"AXLink", @"AXGroup"]) {
        prepareDrag(role,YES);
        assert(BDPinDrag(request,&ticket) < 0 && !drag.ticket);
    }
    prepareDrag(@"AXSlider",YES);
    assert(bd_control_pin(Drag,0.25,0.5) < 0 && singlePin(Drag) < 0 && dispatchPinned(Drag,nil) < 0);
    assert(BDPinDrag((BDDragRequest){{0.25,0.5},{0.26,0.5},3000},&ticket) < 0);
    assert(BDPinDrag((BDDragRequest){{0.25,0.5},{NAN,0.5},3000},&ticket) < 0);
    assert(BDPinDrag((BDDragRequest){{0.25,0.5},{0.75,0.5},INFINITY},&ticket) < 0);
    assert(BDPinDrag((BDDragRequest){{0.25,0.5},{0.95,0.5},3000},&ticket) < 0); // outside track
    hit[@"AXEnabled"] = @NO;
    assert(BDPinDrag(request,&ticket) < 0);
    hit[@"AXEnabled"] = @YES;
    endHit = [hit mutableCopy];
    endHit[@"id"] = @99;
    assert(BDPinDrag(request,&ticket) < 0); // different slider in the same window
    endHit = [hit mutableCopy];
    endHit[@"AXWindow"] = @{@"PID":@(selectedPID),@"id":@2};
    assert(BDPinDrag(request,&ticket) < 0);
    endHit = [hit mutableCopy];
    endHit[@"PID"] = @(selectedPID+99);
    assert(BDPinDrag(request,&ticket) < 0);
    endHit = [hit mutableCopy];
    endHit[@"AXProtectedContent"] = @YES;
    assert(BDPinDrag(request,&ticket) < 0);
    assert(!events.count && !moves.count && !drag.ticket);
}

static void checkDragTravel(void) {
    for (NSString *role in @[@"AXSlider", @"AXScrollBar", @"AXSplitter"]) {
        prepareDrag(role,YES);
        uint64_t ticket = pinDrag();
        assert(BDDecideDrag(ticket,YES));
        presented = NO;
        assert(dragPoll() == 2 && moves.count == 1 && !events.count);
        assert(dragPoll() == 2 && !events.count); // no mouse-down before arrival presentation
        presented = YES;
        assert(dragPoll() == 2 && events.count == 1 && drag.up);
        currentFrame = NO; // down may change the preview, but never extends the capture grant
        focus = hit; // focusing only this slider is permitted
        assert(dragPoll() == 2 && events.count == 2 && arrived);
        presented = NO;
        assert(dragPoll() == 2 && events.count == 2);
        presented = YES;
        assert(dragPoll() == 1 && !BDDecideDrag(ticket,YES));
        assertReleased(3,-250);
    }
    prepareDrag(@"AXSlider",YES);
    reduced = NO;
    assert(BDDecideDrag(pinDrag(),YES));
    assert(dragPoll() == 2 && !moves.count && !events.count);
    now += 180;
    assert(dragPoll() == 2 && moves.count == 1 && !events.count);
    assert(dragPoll() == 2 && events.count == 1);
    for (int i = 1; i <= DragSteps; ++i) {
        now += 20;
        assert(dragPoll() == 2 && events.count == (NSUInteger)i+1);
        assert([events.lastObject[@"x"] doubleValue] == -750 + i*100);
        assert([events.lastObject[@"x"] doubleValue] == markerPoint.x);
    }
    now += 120;
    assert(dragPoll() == 1);
    assertReleased(DragSteps + 2,-250);
}

static void checkDragRevocation(void) {
    NSArray<void (^)(void)> *before = @[
        ^{ failSource = YES; }, ^{ failUp = YES; }, ^{ takeoverOnAllocation = YES; },
        ^{ replaceTrackOnAllocation = YES; },
        ^{ currentFrame = NO; }, ^{ takeoverOnHit = YES; }, ^{ ++epoch; },
        ^{ endHit = [hit mutableCopy]; endHit[@"id"] = @4; },
        ^{ hit[@"AXPosition"] = pointData(-799,380); },
        ^{ assert(bd_drag_apply(0.26,0.5,0.75,0.5,3000) < 0); },
        ^{ assert(bd_drag_apply(0.25,0.5,0.74,0.5,3000) < 0); },
        ^{ assert(bd_drag_apply(0.25,0.5,0.75,0.5,3001) < 0); }
    ];
    for (void (^interrupt)(void) in before) {
        approveDrag();
        interrupt();
        assert(dragPoll() < 0 && !events.count && !markerVisible && !drag.ticket);
    }
    NSArray<void (^)(void)> *during = @[
        ^{ bd_control_clear(); }, ^{ ++epoch; }, ^{ activeGrant = NO; }, ^{ ++displayID; },
        ^{ secureInput = YES; }, ^{ heldButton = YES; }, ^{ heldModifiers = kCGEventFlagMaskCommand; },
        ^{ authorized = NO; }, ^{ canPost = NO; }, ^{ voiceOnset = early = YES; }, ^{ takeover = YES; },
        ^{ failDrag = YES; }, ^{ takeoverOnAllocation = YES; }, ^{ takeoverOnHit = YES; },
        ^{ replaceTrackOnAllocation = YES; },
        ^{ workspace.frontmostApplication = studio; }, ^{ workspace.frontmostApplication = other; },
        ^{ visibleWindows = @[windowInfo(selectedPID,12,0,1)]; },
        ^{ hit[@"AXProtectedContent"] = @YES; }, ^{ hit[@"AXEnabled"] = @NO; },
        ^{ hit = [hit mutableCopy]; hit[@"id"] = @2; },
        ^{ endHit = [hit mutableCopy]; endHit[@"AXRole"] = @"AXButton"; },
        ^{ hit[@"AXWindow"] = @{@"PID":@(selectedPID),@"id":@2}; },
        ^{ focus = [focus mutableCopy]; focus[@"id"] = @99; },
        ^{ hit[@"AXSize"] = pointData(650,40); }, ^{ now = 1501; }, ^{ now = 3000; },
        ^{ [drag.watchdog fire]; }, ^{ assert(bd_drag_apply(0.25,0.5,0.76,0.5,3000) < 0); },
        ^{ assert(bd_drag_apply(0.25,0.5,0.75,0.5,2999) < 0); }
    ];
    for (void (^interrupt)(void) in during) {
        holdDrag();
        interrupt();
        assert(dragPoll() < 0);
        assertReleased(2,-750);
    }
    approveDrag();
    stopOnDown = YES;
    assert(dragPoll() < 0);
    assertReleased(2,-750);
    approveDrag();
    takeoverOnDown = YES;
    assert(dragPoll() < 0);
    assertReleased(2,-750);
    holdDrag();
    stopOnDrag = YES;
    assert(dragPoll() < 0);
    assertReleased(3,-750);
    holdDrag();
    assert(dragPoll() == 2);
    endHit = [hit mutableCopy];
    endHit[@"id"] = @3; // replacement between final move and actual release
    assert(dragPoll() < 0);
    assertReleased(3,-750);
    holdDrag();
    runningApps = @[newApp(@"Replacement",1)];
    assert(dragPoll() < 0 && events.count == 1 && !drag.up && !drag.ticket); // never release to recycled PID
}

static void checkDragHandoff(void) {
    prepareDrag(@"AXSlider",YES);
    assert(reviewDrag() == 2 && !drag.approved && !events.count && !moves.count);
    testDragPanelDecision(NO);
    assert(reviewDrag() == 0 && !drag.ticket && !workspace.keyWindow);
    assert(dragPoll() < 0 && !events.count && !moves.count);

    prepareDrag(@"AXSlider",YES);
    assert(reviewDrag() == 2);
    testDragPanelDecision(YES);
    assert(!bd_click_review(0,0,0)); // Stop after Tab, before the owner polls.
    assert(!drag.ticket && dragPoll() < 0 && !events.count && !moves.count);

    prepareDrag(@"AXSlider",YES);
    assert(reviewDrag() == 2);
    testDragPanelDecision(YES);
    assert(reviewDrag() == 1 && !workspace.keyWindow && !events.count && !moves.count);
    now += 150;
    assert(dragPoll() == 2 && moves.count == 1 && !events.count);
    assert(dragPoll() == 2 && events.count == 1 && drag.up);
    assert(dragPoll() == 2 && events.count == 2);
    assert(dragPoll() == 1);
    assertReleased(3,-250);
}

static void checkDrags(void) {
    checkDragPins();
    checkDragTravel();
    checkDragRevocation();
    checkDragHandoff();
    puts("PASS  Reviewed drag, same track and window, PID-only movement, held-button cancellation and exactly one release");
}
