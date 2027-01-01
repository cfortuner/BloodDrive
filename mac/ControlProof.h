#pragma once
// Included privately by Control.m. One successful, reviewed action may
// supply evidence after a later screenshot. Retain only its binding, never
// a copy of the expected literal, field contents or screenshot.
typedef struct {
    id element, window;
    NSString *role;
    int32_t kind;
    CGPoint point;
    uint64_t generation, epoch;
    double posted;
} BDControlProof;

static BDControlProof lastProof;

static void clearProof(void) { lastProof = (BDControlProof){0}; }

static void recordProof(int32_t kind) {
    clearProof();
    if (automatic || kind != pinnedKind || !pinEpoch || !pinnedElement || !pinnedWindow) return;
    BOOL field = kind == Type && ([pinnedRole isEqual:@"AXTextField/"] ||
        [pinnedRole isEqual:@"AXTextArea/"] || [pinnedRole isEqual:@"AXTextField/AXSearchField"]);
    BOOL box = kind == Click && [pinnedRole isEqual:@"AXCheckBox/"];
    if (!field && !box) return;
    lastProof = (BDControlProof){pinnedElement, pinnedWindow, pinnedRole, kind,
        displayPoint(pinnedXY.x, pinnedXY.y), generation, pinEpoch, bd_now()};
}

static BOOL proofCurrent(BDControlProof proof, double frameID) {
    if (proof.generation != generation || pinnedKind || checkTarget() != Allowed ||
        restrictedApp(boundApp) || windowFocus(YES) != 1 || !bd_capture_current() ||
        frameID <= 0 || frameID != bd_frame(BD_FRAME_ID) || bd_frame(BD_FRAME_DISPLAY) != boundDisplay)
        return NO;
    double acquired = bd_frame(BD_FRAME_ACQUIRED_MS);
    return acquired > proof.posted && acquired <= bd_now() && !bd_voice_input_blocked(0) &&
        !bd_intervention_pending() && proof.epoch == bd_intervention_epoch() &&
        proof.generation == generation && bd_now() < axUntil;
}

// Compare the exact UTF-8 bytes, including normalization and whitespace.
static BOOL literalMatches(NSString *value, const uint8_t *expected, uint64_t n) {
    if (value.length > n || [value lengthOfBytesUsingEncoding:NSUTF8StringEncoding] != n) return NO;
    const char *bytes = value.UTF8String;
    return bytes && !memcmp(bytes, expected, n);
}

static BOOL proofTarget(BDControlProof proof, const uint8_t *expected, uint64_t n) {
    AXUIElementRef root = AXUIElementCreateSystemWide();
    if (!root) return NO;
    BOOL field = proof.kind == Type;
    id found = field ? attribute(root, kAXFocusedUIElementAttribute, NULL) : hitAt(root, proof.point);
    AXUIElementSetMessagingTimeout(root, 0);
    CFRelease(root);
    if (!belongsToTarget(found) ||
        !CFEqual((__bridge CFTypeRef)found, (__bridge CFTypeRef)proof.element)) return NO;
    AXUIElementRef element = (__bridge AXUIElementRef)found;
    NSString *role = nil, *windowRole = nil;
    if (!safeElement(element, field, &role) || ![proof.role isEqual:role]) return NO;
    id window = containingWindow(found, role);
    if (!window || !CFEqual((__bridge CFTypeRef)window, (__bridge CFTypeRef)proof.window) ||
        !safeElement((__bridge AXUIElementRef)window, NO, &windowRole) ||
        (![windowRole isEqual:@"AXWindow/"] && ![windowRole isEqual:@"AXWindow/AXStandardWindow"])) return NO;
    CGRect rect;
    if (!elementFrame(element, &rect) || !CGRectContainsRect(bounds, rect) ||
        ![attribute(element, kAXEnabledAttribute, NULL) isEqual:@YES]) return NO;
    if (field) return YES;
    NSString *title = attribute(element, kAXTitleAttribute, NULL);
    return CGRectContainsPoint(rect, proof.point) && [title isKindOfClass:NSString.class] &&
        literalMatches(title, expected, n);
}

int32_t bd_control_proof(int32_t kind, const uint8_t *expected, uint64_t n) {
    @autoreleasepool {
        if (!NSThread.isMainThread) return 0;
        BDControlProof proof = lastProof;
        clearProof(); // No second query, including after denial or mismatch.
        BOOL field = kind == Type;
        if (!expected || !n || n > 300 || (!field && kind != 20 && kind != 21) ||
            proof.kind != (field ? Type : Click) || !proof.epoch) return 0;
        NSString *literal = [[NSString alloc] initWithBytes:expected length:n encoding:NSUTF8StringEncoding];
        if (!bd_visible_chunks(literal).count) return 0;
        axUntil = bd_now() + 65;
        double frameID = bd_frame(BD_FRAME_ID);
        if (!proofCurrent(proof, frameID) || !proofTarget(proof, expected, n) ||
            !proofCurrent(proof, frameID)) return 0;
        AXUIElementRef element = (__bridge AXUIElementRef)proof.element;
        AXError error;
        if (field) {
            // A text area may expose a whole document. Check the character
            // count before requesting any text. Do not inspect a selection
            // or fall back to substring matching in a larger document.
            NSNumber *length = attribute(element, kAXNumberOfCharactersAttribute, &error);
            if (error != kAXErrorSuccess || ![length isKindOfClass:NSNumber.class] ||
                !proofCurrent(proof, frameID)) return 0;
            if (![length isEqual:@(literal.length)]) return -1;
        }
        id value = attribute(element, kAXValueAttribute, &error);
        if (error != kAXErrorSuccess || !value || !proofCurrent(proof, frameID) ||
            !proofTarget(proof, expected, n) || !proofCurrent(proof, frameID)) return 0;
        if (field) {
            if (![value isKindOfClass:NSString.class]) return 0;
            return literalMatches(value, expected, n) ? 1 : -1;
        }
        if (![value isKindOfClass:NSNumber.class] || (![value isEqual:@0] && ![value isEqual:@1])) return 0;
        return [value isEqual:@(kind == 20)] ? 1 : -1;
    }
}
