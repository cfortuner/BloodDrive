#pragma once
// Included by ControlQA.m with the same fake AX objects and input sink.
// Any AXValue read outside one explicitly expected observation is a failure.
static double proofFrameID, proofFrameTime, proofDisplay;
static id expectedRead;
static int valueReads;
static void (^duringRead)(void);

double bd_frame(int32_t field) {
    switch (field) {
        case BD_FRAME_ID: return proofFrameID;
        case BD_FRAME_ACQUIRED_MS: return proofFrameTime;
        case BD_FRAME_DISPLAY: return proofDisplay;
        default: assert(0); return 0;
    }
}

static void proofValueRead(AXUIElementRef element) {
    assert(expectedRead && (__bridge id)element == expectedRead);
    assert(++valueReads == 1);
    if (duringRead) duringRead();
}

static void prepareProof(int kind) {
    setup();
    assert(!expectedRead);
    focus[@"AXEnabled"] = @YES;
    hit[@"AXEnabled"] = @YES;
    hit[@"AXRole"] = @"AXCheckBox";
    hit[@"AXTitle"] = @"Show guides";
    hit[@"AXPosition"] = pointData(-780, 380);
    hit[@"AXSize"] = pointData(120, 40);
    assert(bd_control_bind() == 1 && bd_control_check() == 1);
    assert(apply(kind, kind == Type ? @"Café" : nil) == 1);
    assert(events.count == 2);
    focus[@"AXValue"] = @"Café";
    focus[@"AXNumberOfCharacters"] = @4;
    hit[@"AXValue"] = @1;
    proofFrameID = 42;
    proofFrameTime = now + 20;
    proofDisplay = displayID;
    now += 40;
}

static void expectProof(int kind, NSString *literal, int result, id permitted) {
    NSData *data = [literal dataUsingEncoding:NSUTF8StringEncoding];
    expectedRead = permitted;
    valueReads = 0;
    NSUInteger before = events.count, hovers = moves.count;
    assert(bd_control_proof(kind, data.bytes, data.length) == result);
    assert(valueReads == (permitted ? 1 : 0));
    expectedRead = nil;
    duringRead = nil;
    assert(!bd_control_proof(kind, data.bytes, data.length)); // never an oracle for a second guess
    assert(events.count == before && moves.count == hovers);
}

static void checkProof(void) {
    prepareProof(Type);
    expectProof(Type, @"Café", 1, focus);
    for (NSString *subrole in @[@"", @"AXSearchField", @"AXUnknown"]) {
        setup();
        focus[@"AXRole"] = @"AXTextField";
        focus[@"AXEnabled"] = @YES;
        if (subrole.length) focus[@"AXSubrole"] = subrole;
        assert(bd_control_bind() == 1 && apply(Type, @"Café") == 1);
        focus[@"AXValue"] = @"Café";
        focus[@"AXNumberOfCharacters"] = @4;
        proofFrameTime = now + 20;
        now += 40;
        BOOL supported = ![subrole isEqual:@"AXUnknown"];
        expectProof(Type, @"Café", supported, supported ? focus : nil);
    }
    prepareProof(Type);
    focus[@"AXValue"] = @"Cafe\u0301";
    expectProof(Type, @"Café", -1, focus); // canonically equivalent, different bytes
    prepareProof(Type);
    focus[@"AXValue"] = @"Café ";
    focus[@"AXNumberOfCharacters"] = @5;
    expectProof(Type, @"Café", -1, nil);
    prepareProof(Type);
    [focus removeObjectForKey:@"AXNumberOfCharacters"];
    expectProof(Type, @"Café", 0, nil);
    prepareProof(Type);
    [focus removeObjectForKey:@"AXValue"];
    expectProof(Type, @"Café", 0, focus);
    prepareProof(Type);
    focus[@"AXValue"] = @0;
    expectProof(Type, @"Café", 0, focus);
    prepareProof(Click);
    expectProof(20, @"Show guides", 1, hit);
    prepareProof(Click);
    hit[@"AXValue"] = @NO;
    expectProof(21, @"Show guides", 1, hit);
    prepareProof(Click);
    expectProof(21, @"Show guides", -1, hit);
    prepareProof(Click);
    hit[@"AXValue"] = @2; // mixed
    expectProof(20, @"Show guides", 0, hit);
    prepareProof(Click);
    expectProof(20, @"Show rulers", 0, nil);
    prepareProof(Click);
    hit = [hit mutableCopy];
    hit[@"id"] = @42;
    expectProof(20, @"Show guides", 0, nil);
    prepareProof(Click);
    hit[@"AXPosition"] = pointData(-600, 380);
    expectProof(20, @"Show guides", 0, nil);
    prepareProof(Click);
    expectProof(Type, @"Café", 0, nil);
    prepareProof(Type);
    expectProof(Type, nil, 0, nil);

    // Invalidating a scope, target, frame or user grant before verification
    // must deny even a read of the value left on the old element.
    NSArray<void (^)(void)> *interruptions = @[
        ^{ proofFrameTime = now - 40; }, ^{ proofFrameTime = now + 1; },
        ^{ proofFrameID = 0; }, ^{ proofDisplay++; }, ^{ currentFrame = NO; }, ^{ activeGrant = NO; },
        ^{ bd_control_clear(); }, ^{ assert(bd_control_pin(Type, 0.25, 0.5) == 1); },
        ^{ assert(bd_control_navigate(Type, 0.25, 0.5) != 1); },
        ^{ assert(bd_control_auto_pin(Type, 0.25, 0.5, NULL, 0) != 1); },
        ^{ ++epoch; }, ^{ takeover = YES; }, ^{ voiceOnset = YES; }, ^{ secureInput = YES; },
        ^{ authorized = NO; }, ^{ displayID++; }, ^{ workspace.frontmostApplication = studio; },
        ^{ visibleWindows = @[windowInfo(selectedPID, 12, 0, 1)]; },
        ^{ focus = [focus mutableCopy]; focus[@"id"] = @43; },
        ^{ focus[@"AXWindow"] = @{@"PID":@(selectedPID), @"AXRole":@"AXWindow", @"id":@2}; },
        ^{ focus[@"AXRole"] = @"AXTextField"; }, ^{ focus[@"AXSubrole"] = @"AXSecureTextField"; },
        ^{ focus[@"AXEnabled"] = @NO; }, ^{ focus[@"AXProtectedContent"] = @YES; },
        ^{ focus[@"AXPosition"] = pointData(400, 250); }
    ];
    for (void (^interrupt)(void) in interruptions) {
        prepareProof(Type);
        interrupt();
        expectProof(Type, @"Café", 0, nil);
    }
    NSArray<void (^)(void)> *races = @[
        ^{ currentFrame = NO; }, ^{ proofFrameID++; }, ^{ takeover = YES; },
        ^{ now += 70; }, ^{ bd_control_clear(); }, ^{ focus[@"AXProtectedContent"] = @YES; }
    ];
    for (void (^interrupt)(void) in races) {
        prepareProof(Type);
        duringRead = interrupt;
        expectProof(Type, @"Café", 0, focus);
    }
    puts("PASS  One-shot reviewed text and named checkbox evidence, fresh frame, protected fields and late revocation");
}
