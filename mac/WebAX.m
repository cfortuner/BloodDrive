// Classify only the user's focused field. No page traversal, text reads,
// focus changes or input. The controller owns the review and exact literal.
#import "WebAX.h"
#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#import <Carbon/Carbon.h>
#include <unistd.h>

static AXUIElementRef element(id node) { return (__bridge AXUIElementRef)node; }
static BOOL owned(id node, pid_t pid) {
    pid_t owner = 0;
    if (!node || CFGetTypeID((__bridge CFTypeRef)node) != AXUIElementGetTypeID() ||
        AXUIElementGetPid(element(node), &owner) != kAXErrorSuccess || pid != owner) return NO;
    return AXUIElementSetMessagingTimeout(element(node), 0.012f) == kAXErrorSuccess;
}
static id application(pid_t pid) {
    if (pid <= 0 || pid == getpid() || !AXIsProcessTrusted()) return nil;
    id app = CFBridgingRelease(AXUIElementCreateApplication(pid));
    return owned(app, pid) ? app : nil;
}
static id readAX(id node, CFStringRef attr) {
    if (!node) return nil;
    CFTypeRef value = NULL;
    AXError err = AXUIElementCopyAttributeValue(element(node), attr, &value);
    id result = CFBridgingRelease(value);
    return err == kAXErrorSuccess ? result : nil;
}
static BOOL before(NSTimeInterval deadline) {
    return NSProcessInfo.processInfo.systemUptime < deadline;
}
static BOOL foreground(id app, id window) {
    return [readAX(app, kAXFrontmostAttribute) isEqual:@YES] &&
           [window isEqual:readAX(app, kAXFocusedWindowAttribute)] && !IsSecureEventInputEnabled();
}

// One IPC round trip for related scalar attributes. AX can report missing
// entries as CFNull or embedded AX errors. A timeout is never "unprotected".
static NSDictionary *metadata(id node, NSArray<NSString *> *keys) {
    CFArrayRef raw = NULL;
    AXError error = AXUIElementCopyMultipleAttributeValues(element(node), (__bridge CFArrayRef)keys, 0, &raw);
    NSArray *values = CFBridgingRelease(raw);
    if (error != kAXErrorSuccess || values.count != keys.count) return nil;
    NSMutableDictionary *result = [NSMutableDictionary dictionaryWithCapacity:keys.count];
    for (NSUInteger i = 0; i < keys.count; ++i) {
        id value = values[i];
        if (value == NSNull.null) continue;
        if (CFGetTypeID((__bridge CFTypeRef)value) == AXValueGetTypeID()) {
            if (!AXValueGetValue((__bridge AXValueRef)value, kAXValueAXErrorType, &error) ||
                (error != kAXErrorNoValue && error != kAXErrorAttributeUnsupported)) return nil;
        } else result[keys[i]] = value;
    }
    return result;
}
static NSString *string(id value) {
    return [value isKindOfClass:NSString.class] && [value length] <= 4096 ? value : @"";
}
// Never trust website-provided accessible names as commands. These labels
// can only narrow what we allow or cause an immediate handoff.
static BOOL challenge(NSString *label) {
    if (!label.length) return NO;
    NSString *s = [label.lowercaseString stringByReplacingOccurrencesOfString:@"’" withString:@"'"];
    for (NSString *hint in @[@"captcha", @"robot check", @"not a robot", @"verify you're", @"verify you are",
             @"human verification", @"verify that you", @"checking your browser", @"security check",
             @"check the box to continue", @"check the box below to continue", @"i am human", @"i'm human",
             @"enter the characters", @"click the button below to continue", @"verify your identity",
             @"sign in to continue", @"log in to continue", @"confirm you're human",
             @"verification code", @"one-time passcode", @"authentication required", @"are you a robot"]) {
        if ([s containsString:hint]) return YES;
    }
    return NO;
}

static BOOL textRole(NSString *role) {
    return [role isEqual:@"AXSearchField"] || [role isEqual:@"AXTextField"] || [role isEqual:@"AXComboBox"];
}
static NSDictionary *fieldInfo(id field) {
    return metadata(field, @[@"AXRole", @"AXSubrole", @"AXProtectedContent", @"AXEnabled",
                              @"AXTitle", @"AXDescription", @"AXPlaceholderValue", @"AXIdentifier", @"AXRoleDescription"]);
}
static BOOL fieldChallenge(NSDictionary *info) {
    return [info[@"AXSubrole"] isEqual:@"AXSecureTextField"] || challenge(string(info[@"AXTitle"])) ||
           challenge(string(info[@"AXDescription"])) || challenge(string(info[@"AXPlaceholderValue"]));
}
static BOOL inSearchRegion(id node, pid_t pid) {
    for (int i = 0; i < 5; ++i) {
        node = readAX(node, kAXParentAttribute);
        if (!owned(node, pid)) break;
        id role = readAX(node, kAXRoleAttribute);
        if ([role isEqual:@"AXWebArea"]) break;
        if ([role isEqual:@"AXSearch"] || [readAX(node, kAXSubroleAttribute) isEqual:@"AXLandmarkSearch"]) return YES;
    }
    return NO;
}
static BOOL safeField(NSDictionary *info) {
    id role = info[@"AXRole"], subrole = info[@"AXSubrole"];
    if (!textRole(role) || ![info[@"AXEnabled"] isEqual:@YES] ||
        (info[@"AXProtectedContent"] && ![info[@"AXProtectedContent"] isEqual:@NO])) return NO;
    if (subrole && ![@[@"", @"AXUnknown", @"AXSearchField", @"AXTextField", @"AXComboBox"]
                      containsObject:subrole]) return NO;
    for (NSString *key in @[@"AXTitle", @"AXDescription", @"AXPlaceholderValue", @"AXIdentifier"])
        if (info[key] && ![info[key] isEqual:string(info[key])]) return NO;
    return !fieldChallenge(info);
}
static BOOL editable(id field) {
    Boolean writable = false;
    return AXUIElementIsAttributeSettable(element(field), kAXValueAttribute, &writable) == kAXErrorSuccess && writable;
}

// Chromium can support keyboard editing while disallowing direct AXValue
// mutation. Require positive editability metadata in that case. All callers
// also check the native toolbar ancestry, secure input, focus and visibility.
static BOOL addressEditable(id field) {
    if (editable(field)) return YES;
    return [readAX(field, kAXIsEditableAttribute) isEqual:@YES];
}

// Use only known browser identifiers or exact labels. Even a recognized
// identifier cannot override conflicting credential or challenge metadata.
static BOOL isAddress(id field, NSDictionary *info) {
    if (!safeField(info)) return NO;
    BOOL known = [@[@"web_browser_address_and_search_field", @"omnibox", @"addressandsearchfield"]
                  containsObject:string(info[@"AXIdentifier"]).lowercaseString];
    for (NSString *key in @[@"AXIdentifier", @"AXDescription", @"AXTitle", @"AXPlaceholderValue", @"AXRoleDescription"]) {
        NSString *value = string(info[key]);
        if (info[key] && ![info[key] isEqual:value]) return NO;
        NSString *label = value.lowercaseString;
        for (NSString *hint in @[@"password", @"passcode", @"credential", @"verification code", @"one-time",
                                @"security code", @"credit card", @"username", @"email", @"e-mail", @"secret"])
            if ([label containsString:hint]) return NO;
        if (![key isEqual:@"AXIdentifier"] &&
            [@[@"smart search field", @"address and search bar", @"search or enter website name",
               @"search or type a url", @"address and search field", @"address bar"] containsObject:label])
            known = YES;
    }
    return known && addressEditable(field);
}
static BOOL isSearch(id field, NSDictionary *info, pid_t pid) {
    if (!safeField(info)) return NO;
    id role = info[@"AXRole"], subrole = info[@"AXSubrole"];
    BOOL search = [role isEqual:@"AXSearchField"] || [subrole isEqual:@"AXSearchField"];
    BOOL indirect = NO;
    for (NSString *key in @[@"AXTitle", @"AXDescription", @"AXPlaceholderValue"]) {
        NSString *label = [string(info[key]).lowercaseString
                           stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (!label.length) continue;
        // A search-like placeholder cannot overrule a conflicting field name.
        for (NSString *other in @[@"password", @"passcode", @"address", @"type a url", @"enter a url",
                @"recipient", @"email", @"e-mail", @"message", @"chat", @"comment", @"reply",
                @"compose", @"send ", @"command", @"search or "])
            if ([label containsString:other]) return NO;
        label = [label stringByTrimmingCharactersInSet:NSCharacterSet.punctuationCharacterSet];
        if ([label isEqual:@"search"] || [label hasPrefix:@"search "] || [label hasPrefix:@"search:"] ||
            [@[@"site search", @"product search", @"catalog search", @"type to search",
               @"enter search terms", @"enter search term", @"enter your search"] containsObject:label]) search = YES;
        if ([label isEqual:@"what are you looking for"] || [label hasPrefix:@"find "] ||
            [label isEqual:@"keywords"]) indirect = YES;
    }
    return (search || (indirect && inSearchRegion(field, pid))) && editable(field);
}

// A center hit in the browser itself rules out background tabs, stale field
// handles and controls covered by an intervening page or dialog.
static BOOL fieldRect(id field, CGRect *out) {
    id position = readAX(field, kAXPositionAttribute), size = readAX(field, kAXSizeAttribute);
    CGRect r = CGRectZero;
    if (!position || !size ||
        CFGetTypeID((__bridge CFTypeRef)position) != AXValueGetTypeID() ||
        CFGetTypeID((__bridge CFTypeRef)size) != AXValueGetTypeID() ||
        !AXValueGetValue((__bridge AXValueRef)position, kAXValueCGPointType, &r.origin) ||
        !AXValueGetValue((__bridge AXValueRef)size, kAXValueCGSizeType, &r.size) ||
        r.size.width < 8 || r.size.height < 8 || !isfinite(CGRectGetMidX(r)) || !isfinite(CGRectGetMidY(r))) return NO;
    *out = r;
    return YES;
}
static BOOL hits(id app, id field, pid_t pid, CGRect r) {
    AXUIElementRef hit = NULL;
    AXError err = AXUIElementCopyElementAtPosition(element(app), CGRectGetMidX(r), CGRectGetMidY(r), &hit);
    id node = CFBridgingRelease(hit);
    if (err != kAXErrorSuccess) return NO;
    for (int i = 0; i < 4 && owned(node, pid); ++i) {
        if ([node isEqual:field]) return YES;
        // An embedded button, menu item or another input is not a hit on
        // its parent. Only traverse inert text and grouping wrappers.
        NSString *role = string(readAX(node, kAXRoleAttribute));
        if (![role isEqual:@"AXStaticText"] && ![role isEqual:@"AXGroup"]) return NO;
        node = readAX(node, kAXParentAttribute);
    }
    return NO;
}

static BOOL visible(id app, id field, pid_t pid) {
    CGRect rect;
    return fieldRect(field, &rect) && hits(app, field, pid, rect);
}

// AXUIElementSetMessagingTimeout on the system-wide element would change
// every AX client in this process. Isolate only the topmost IPC instead,
// with at most one outstanding read even if an application stops answering.
static BOOL topmost(id field, pid_t pid, CGRect rect, NSTimeInterval deadline) {
    static dispatch_semaphore_t slot;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ slot = dispatch_semaphore_create(1); });
    NSTimeInterval available = deadline - NSProcessInfo.processInfo.systemUptime;
    if (available <= 0 || dispatch_semaphore_wait(slot, DISPATCH_TIME_NOW)) return NO;
    dispatch_group_t read = dispatch_group_create();
    __block BOOL matched = NO;
    dispatch_group_async(read, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        @autoreleasepool {
            id system = CFBridgingRelease(AXUIElementCreateSystemWide());
            matched = system && hits(system, field, pid, rect);
            dispatch_semaphore_signal(slot);
        }
    });
    return dispatch_group_wait(read, dispatch_time(DISPATCH_TIME_NOW, available * NSEC_PER_SEC)) == 0 && matched;
}

static BOOL onDisplay(CGRect rect) {
    CGDirectDisplayID display;
    uint32_t count = 0;
    CGPoint center = CGPointMake(CGRectGetMidX(rect), CGRectGetMidY(rect));
    if (CGGetDisplaysWithPoint(center, 1, &display, &count) != kCGErrorSuccess || count != 1 ||
        !display || !CGDisplayIsActive(display)) return NO;
    CGRect bounds = CGDisplayBounds(display);
    return !CGRectIsEmpty(bounds) && !CGRectIsInfinite(bounds) && CGRectContainsRect(bounds, rect);
}

// Check each link in both directions. A detached object can still answer
// queries, and an HTML form can provide an AXToolbar below its AXWebArea.
static BOOL inBrowserToolbar(id field, id window, pid_t pid, NSTimeInterval deadline) {
    BOOL toolbar = NO;
    id child = field;
    for (NSUInteger depth = 0; depth < 24 && before(deadline); depth++) {
        id parent = readAX(child, kAXParentAttribute);
        if (!owned(parent, pid) || !before(deadline)) return NO;
        CFArrayRef raw = NULL;
        AXError error = AXUIElementCopyAttributeValues(element(parent), kAXChildrenAttribute, 0, 240, &raw);
        NSArray *children = CFBridgingRelease(raw);
        if (error != kAXErrorSuccess || ![children isKindOfClass:NSArray.class] ||
            ![children containsObject:child] || !before(deadline)) return NO;
        id role = readAX(parent, kAXRoleAttribute);
        if ([parent isEqual:window]) return toolbar && [role isEqual:@"AXWindow"];
        if ([role isEqual:@"AXToolbar"]) toolbar = YES;
        else if (![role isEqual:@"AXGroup"] && ![role isEqual:@"AXSplitGroup"] &&
                 ![role isEqual:@"AXLayoutArea"] && ![role isEqual:@"AXTabGroup"]) return NO;
        child = parent;
    }
    return NO;
}

// A focused address can still contain a user's partial edit. Check the
// full UTF-16 range without reading the address, selection text or clipboard.
static BOOL replaceableAddress(id field) {
    id count = readAX(field, kAXNumberOfCharactersAttribute);
    CFNumberRef number = (__bridge CFNumberRef)count;
    CFIndex length = 0;
    if (!count || CFGetTypeID(number) != CFNumberGetTypeID() || CFNumberIsFloatType(number) ||
        !CFNumberGetValue(number, kCFNumberCFIndexType, &length) || length < 0) return NO;
    if (length) {
        id value = readAX(field, kAXSelectedTextRangeAttribute);
        CFRange range;
        if (!value || CFGetTypeID((__bridge CFTypeRef)value) != AXValueGetTypeID() ||
            !AXValueGetValue((__bridge AXValueRef)value, kAXValueCFRangeType, &range) ||
            range.location != 0 || range.length != length) return NO;
    }
    return [count isEqual:readAX(field, kAXNumberOfCharactersAttribute)];
}

BOOL bd_web_omnibox_field(id field, id window, pid_t pid, BOOL replaceable) {
    NSTimeInterval deadline = NSProcessInfo.processInfo.systemUptime + 0.060;
    if (IsSecureEventInputEnabled() || !owned(field, pid) || !owned(window, pid)) return NO;
    id app = application(pid);
    if (!app || !foreground(app, window) || ![field isEqual:readAX(app, kAXFocusedUIElementAttribute)]) return NO;
    NSDictionary *frame = metadata(window, @[@"AXRole", @"AXSubrole", @"AXModal", @"AXProtectedContent"]);
    if (![frame[@"AXRole"] isEqual:@"AXWindow"] ||
        (frame[@"AXSubrole"] && ![frame[@"AXSubrole"] isEqual:@"AXStandardWindow"]) ||
        (frame[@"AXModal"] && ![frame[@"AXModal"] isEqual:@NO]) ||
        (frame[@"AXProtectedContent"] && ![frame[@"AXProtectedContent"] isEqual:@NO])) return NO;
    NSDictionary *info = fieldInfo(field);
    if (!isAddress(field, info)) return NO;
    CGRect rect, fresh;
    if (!before(deadline) || !fieldRect(field, &rect) || !onDisplay(rect) ||
        !hits(app, field, pid, rect) || !topmost(field, pid, rect, deadline) ||
        !inBrowserToolbar(field, window, pid, deadline)) return NO;
    return before(deadline) && [info isEqual:fieldInfo(field)] && addressEditable(field) &&
           fieldRect(field, &fresh) && CGRectEqualToRect(rect, fresh) && before(deadline) &&
           (!replaceable || replaceableAddress(field)) && foreground(app, window) &&
           [field isEqual:readAX(app, kAXFocusedUIElementAttribute)] && before(deadline);
}

BOOL bd_web_search_field(id field, id window, pid_t pid, BOOL browser) {
    NSTimeInterval deadline = NSProcessInfo.processInfo.systemUptime + 0.045;
    if (!owned(field, pid) || !owned(window, pid) || IsSecureEventInputEnabled()) return NO;
    id app = application(pid);
    if (!app || !foreground(app, window) || ![field isEqual:readAX(app, kAXFocusedUIElementAttribute)] ||
        !visible(app, field, pid)) return NO;
    NSDictionary *info = fieldInfo(field);
    if (browser && isAddress(field, info)) return bd_web_omnibox_field(field, window, pid, NO);
    if (!isSearch(field, info, pid)) return NO;
    id node = field;
    for (NSUInteger depth = 0; depth < 24 && before(deadline); depth++) {
        node = readAX(node, kAXParentAttribute);
        if (!owned(node, pid)) return NO;
        if ([node isEqual:window]) return before(deadline) && foreground(app, window) &&
            [field isEqual:readAX(app, kAXFocusedUIElementAttribute)] && before(deadline);
        NSString *role = string(readAX(node, kAXRoleAttribute));
        if (!role.length || [@[@"AXSheet", @"AXDialog", @"AXButton", @"AXWindow", @"AXMenu",
                               @"AXPopover", @"AXMenuItem"] containsObject:role]) return NO;
    }
    return NO;
}
