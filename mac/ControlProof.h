#pragma once
// Included privately by Control.m. Only one successful action may supply
// evidence after a later screenshot. Keep the pinned search bytes through
// verification of that one Return. Never retain AX contents.
typedef struct {
    id element, window;
    NSString *role;
    int32_t kind;
    CGPoint point;
    uint64_t generation, epoch;
    double posted;
    BOOL omnibox;
} BDControlProof;

static BDControlProof lastProof;
static BDControlProof pendingSearch;
static NSMutableData *enteredQuery;
static NSMutableData *pendingLiteral;
static double pendingFrame;

static void clearProof(void) {
    lastProof = pendingSearch = (BDControlProof){0};
    [enteredQuery resetBytesInRange:NSMakeRange(0,enteredQuery.length)];
    enteredQuery = nil;
    [pendingLiteral resetBytesInRange:NSMakeRange(0,pendingLiteral.length)];
    pendingLiteral = nil;
    pendingFrame = 0;
}

static void recordProof(int32_t kind) {
    clearProof();
    if (automatic || kind != pinnedKind || !pinEpoch || !pinnedElement || !pinnedWindow) return;
    // Browsers can expose AXUnknown or AXComboBox for the omnibox. Retain
    // that binding solely for the independently classified search proof.
    BOOL field = kind == Type && ([pinnedRole hasPrefix:@"AXTextField/"] ||
        [pinnedRole isEqual:@"AXTextArea/"] || [pinnedRole hasPrefix:@"AXSearchField/"] ||
        [pinnedRole hasPrefix:@"AXComboBox/"]);
    BOOL box = kind == Click && [pinnedRole isEqual:@"AXCheckBox/"];
    if (!field && !box) return;
    if (field && browserPin) enteredQuery = [browserPin mutableCopy];
    lastProof = (BDControlProof){pinnedElement, pinnedWindow, pinnedRole, kind,
        displayPoint(pinnedXY.x, pinnedXY.y), generation, pinEpoch, bd_now(), enteredQuery != nil};
}

static BOOL proofCurrent(BDControlProof proof, double frameID) {
    if (proof.generation != generation || (pinnedKind && !(pinnedKind == Key && pendingLiteral)) ||
        checkTarget() != Allowed ||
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

static BOOL searchField(BDControlProof proof) {
    if ([proof.role hasPrefix:@"AXTextArea/"]) return NO;
    // A shortcut or webpage cannot upgrade ordinary field proof to a
    // browser search. A previously verified omnibox may not degrade to a
    // page-defined search field between entry and Return.
    if (proof.omnibox) return browserTyped && singleNavigation && !approved &&
        bd_visible_is_browser(boundApp.bundleURL) &&
        bd_web_omnibox_field(proof.element,proof.window,boundPID,NO);
    return bd_web_search_field(proof.element,proof.window,boundPID,bd_visible_is_browser(boundApp.bundleURL));
}

// Pin and then dispatch recheck the same editable field and literal. A
// browser autocomplete suffix, changed document or different field stops it.
static BOOL checkPendingSearch(NSString *key) {
    if (!pendingLiteral) return YES;
    BDControlProof proof = pendingSearch;
    NSData *literal = pendingLiteral;
    double frameID = pendingFrame;
    if ((key && ![key isEqual:@"return"]) || ![proof.element isEqual:pinnedElement] ||
        ![proof.window isEqual:pinnedWindow] || ![proof.role isEqual:pinnedRole] ||
        !proofCurrent(proof,frameID) || !searchField(proof) ||
        !proofTarget(proof,literal.bytes,literal.length) || !proofCurrent(proof,frameID)) return NO;
    AXError error;
    id value = attribute((__bridge AXUIElementRef)proof.element,kAXValueAttribute,&error);
    return error == kAXErrorSuccess && [value isKindOfClass:NSString.class] &&
        literalMatches(value,literal.bytes,literal.length) && pendingLiteral == literal &&
        proofCurrent(proof,frameID);
}

int32_t bd_control_proof(int32_t kind, const uint8_t *expected, uint64_t n) {
    @autoreleasepool {
        if (!NSThread.isMainThread) return 0;
        BDControlProof proof = lastProof;
        BOOL exactQuery = !proof.omnibox || (kind == Key && expected && n && enteredQuery.length == n &&
                                               !memcmp(enteredQuery.bytes,expected,n));
        clearProof(); // Consume this edit even on denial or mismatch.
        BOOL field = kind == Type || kind == Key;
        if (!exactQuery || !expected || !n || n > 300 || (!field && kind != 20 && kind != 21) ||
            proof.kind != (field ? Type : Click) || !proof.epoch) return 0;
        if (kind == Type && ![proof.role isEqual:@"AXTextField/"] &&
            ![proof.role isEqual:@"AXTextArea/"] && ![proof.role isEqual:@"AXTextField/AXSearchField"]) return 0;
        NSString *literal = [[NSString alloc] initWithBytes:expected length:n encoding:NSUTF8StringEncoding];
        if (!bd_visible_chunks(literal).count) return 0;
        axUntil = bd_now() + 150;
        double frameID = bd_frame(BD_FRAME_ID);
        if (!proofCurrent(proof, frameID) || !proofTarget(proof, expected, n) ||
            (kind == Key && !searchField(proof)) ||
            !proofCurrent(proof, frameID)) return 0;
        AXUIElementRef element = (__bridge AXUIElementRef)proof.element;
        AXError error;
        if (field) {
            // A text area may expose a whole document. Check the character
            // count before requesting any text. Do not inspect a selection
            // or fall back to substring matching in a larger document.
            NSNumber *length = attribute(element, kAXNumberOfCharactersAttribute, &error);
            BOOL unavailable = kind == Key && (error == kAXErrorAttributeUnsupported || error == kAXErrorNoValue);
            if ((!unavailable && (error != kAXErrorSuccess || ![length isKindOfClass:NSNumber.class])) ||
                !proofCurrent(proof, frameID)) return 0;
            if (!unavailable && ![length isEqual:@(literal.length)]) return -1;
        }
        id value = attribute(element, kAXValueAttribute, &error);
        if (error != kAXErrorSuccess || !value || !proofCurrent(proof, frameID) ||
            !proofTarget(proof, expected, n) || !proofCurrent(proof, frameID)) return 0;
        if (field) {
            if (![value isKindOfClass:NSString.class]) return 0;
            if (!literalMatches(value, expected, n)) return -1;
            if (kind == Key) {
                pendingSearch = proof;
                pendingLiteral = [NSMutableData dataWithBytes:expected length:n];
                pendingFrame = frameID;
            }
            return 1;
        }
        if (![value isKindOfClass:NSNumber.class] || (![value isEqual:@0] && ![value isEqual:@1])) return 0;
        return [value isEqual:@(kind == 20)] ? 1 : -1;
    }
}
