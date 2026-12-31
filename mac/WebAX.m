// Read just enough of the focused browser's AX tree to identify the document,
// a human check and a visible search field. Never inspect the address bar,
// read unrelated field contents or fall back to clicking a page control.
#import "WebAX.h"
#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#import <Carbon/Carbon.h>
#include <unistd.h>

@interface BDWebPage ()
@property(nonatomic,strong) id searchField, tabGroup, previousFocus;
@property(nonatomic) NSTimeInterval focusUntil;
@property(nonatomic,copy) NSString *filledQuery;
@property(nonatomic) BOOL ambiguous, submitted;
@end
@implementation BDWebPage
@end

static AXUIElementRef element(id node) { return (__bridge AXUIElementRef)node; }
static BOOL owned(id node, pid_t pid) {
    pid_t owner = 0;
    if (!node || CFGetTypeID((__bridge CFTypeRef)node) != AXUIElementGetTypeID() ||
        AXUIElementGetPid(element(node), &owner) != kAXErrorSuccess || pid != owner) return NO;
    AXUIElementSetMessagingTimeout(element(node), 0.025f);
    return YES;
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
static NSURL *address(id document, id window) {
    id raw = readAX(document, kAXURLAttribute) ?: readAX(window, kAXDocumentAttribute);
    return [raw isKindOfClass:NSURL.class] ? raw : [NSURL URLWithString:string(raw)];
}
id bd_web_window(pid_t pid) {
    id window = readAX(application(pid), kAXFocusedWindowAttribute);
    return owned(window, pid) ? window : nil;
}

// Never trust website-provided accessible names as commands. These labels
// can only narrow what we allow or cause an immediate handoff.
static BOOL challenge(NSString *label, BOOL heading) {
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
    // A storefront can offer a sign-in button without requiring a login.
    return heading && ([s isEqual:@"sign in"] || [s isEqual:@"log in"] || [s isEqual:@"login"]);
}

static BOOL textRole(NSString *role) {
    return [role isEqual:@"AXSearchField"] || [role isEqual:@"AXTextField"] || [role isEqual:@"AXComboBox"];
}
static NSDictionary *fieldInfo(id field) {
    return metadata(field, @[@"AXRole", @"AXSubrole", @"AXProtectedContent", @"AXEnabled",
                              @"AXTitle", @"AXDescription", @"AXPlaceholderValue"]);
}
static BOOL fieldChallenge(NSDictionary *info) {
    return [info[@"AXSubrole"] isEqual:@"AXSecureTextField"] || challenge(string(info[@"AXTitle"]), NO) ||
           challenge(string(info[@"AXDescription"]), NO) || challenge(string(info[@"AXPlaceholderValue"]), NO);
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
static BOOL isSearch(id field, NSDictionary *info, pid_t pid) {
    id role = info[@"AXRole"], subrole = info[@"AXSubrole"];
    if (!textRole(role) || ![info[@"AXEnabled"] isEqual:@YES] ||
        (info[@"AXProtectedContent"] && ![info[@"AXProtectedContent"] isEqual:@NO])) return NO;
    if (subrole && ![@[@"", @"AXUnknown", @"AXSearchField", @"AXTextField", @"AXComboBox"]
                      containsObject:subrole]) return NO;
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
    if (!search && !(indirect && inSearchRegion(field, pid))) return NO;
    Boolean writable = false;
    return AXUIElementIsAttributeSettable(element(field), kAXValueAttribute, &writable) == kAXErrorSuccess && writable;
}

// A center hit in the browser itself rules out background tabs, stale field
// handles and controls covered by an intervening page or dialog.
static BOOL visible(id app, id field, pid_t pid) {
    id position = readAX(field, kAXPositionAttribute), size = readAX(field, kAXSizeAttribute);
    CGRect r = CGRectZero;
    if (!position || !size ||
        CFGetTypeID((__bridge CFTypeRef)position) != AXValueGetTypeID() ||
        CFGetTypeID((__bridge CFTypeRef)size) != AXValueGetTypeID() ||
        !AXValueGetValue((__bridge AXValueRef)position, kAXValueCGPointType, &r.origin) ||
        !AXValueGetValue((__bridge AXValueRef)size, kAXValueCGSizeType, &r.size) ||
        r.size.width < 8 || r.size.height < 8 || !isfinite(CGRectGetMidX(r)) || !isfinite(CGRectGetMidY(r))) return NO;
    AXUIElementRef hit = NULL;
    AXError err = AXUIElementCopyElementAtPosition(element(app), CGRectGetMidX(r), CGRectGetMidY(r), &hit);
    id node = CFBridgingRelease(hit);
    if (err != kAXErrorSuccess) return NO;
    for (int i = 0; i < 4 && owned(node, pid); ++i) {
        if ([node isEqual:field]) return YES;
        node = readAX(node, kAXParentAttribute);
    }
    return NO;
}

static id selectedTab(id group) {
    id selected = readAX(group, kAXSelectedChildrenAttribute);
    if ([selected isKindOfClass:NSArray.class] && [selected count] == 1) return [selected firstObject];
    id value = readAX(group, kAXValueAttribute);
    return value && CFGetTypeID((__bridge CFTypeRef)value) == AXUIElementGetTypeID() ? value : nil;
}

// Keep each breadth-first queue bounded, including nodes already visited.
// Request one extra child to detect an incomplete window inspection.
static BOOL enqueue(NSMutableArray *queue, id node, NSUInteger limit) {
    NSUInteger room = limit - queue.count;
    CFArrayRef values = NULL;
    AXError result = AXUIElementCopyAttributeValues(element(node), kAXChildrenAttribute, 0, room + 1, &values);
    NSArray *children = CFBridgingRelease(values);
    if (result == kAXErrorNoValue || result == kAXErrorAttributeUnsupported) return YES;
    if (result == kAXErrorIllegalArgument) {
        // Index zero can be out of bounds for an empty AXChildren array.
        CFIndex count = -1;
        return AXUIElementGetAttributeValueCount(element(node), kAXChildrenAttribute, &count) == kAXErrorSuccess && !count;
    }
    if (result != kAXErrorSuccess || ![children isKindOfClass:NSArray.class]) return NO;
    BOOL complete = children.count <= room;
    [queue addObjectsFromArray:complete ? children : [children subarrayWithRange:NSMakeRange(0, room)]];
    return complete;
}
static BOOL containerRole(NSString *role) {
    return [@[@"AXGroup", @"AXSplitGroup", @"AXScrollArea", @"AXTabGroup", @"AXLayoutArea",
              @"AXSection", @"AXForm", @"AXLandmark", @"AXList", @"AXListItem", @"AXGenericContainer",
              @"AXSearch", @"AXBanner", @"AXToolbar", @"AXUnknown"] containsObject:role];
}
static BOOL searchLandmark(id node, NSString *role) {
    if ([role isEqual:@"AXSearch"] || [role isEqual:@"AXBanner"] || [role isEqual:@"AXForm"]) return YES;
    if (![role isEqual:@"AXGroup"] && ![role isEqual:@"AXLandmark"]) return NO;
    id subrole = readAX(node, kAXSubroleAttribute);
    return [subrole isEqual:@"AXLandmarkSearch"] || [subrole isEqual:@"AXLandmarkBanner"];
}
static NSDictionary *documentInfo(id document) {
    return metadata(document, @[@"AXTitle", @"AXLoaded", @"AXBusy"]);
}
static BOOL loaded(NSDictionary *info) {
    return info && ![info[@"AXLoaded"] isEqual:@NO] && ![info[@"AXBusy"] isEqual:@YES];
}
BDWebPage *bd_web_page(pid_t pid, BOOL inspectSearch, BOOL (^cancelled)(void)) {
    id app = application(pid);
    id window = readAX(app, kAXFocusedWindowAttribute);
    if (!owned(window, pid)) return nil;
    BDWebPage *page = [BDWebPage new];
    page.window = window;
    NSTimeInterval end = NSProcessInfo.processInfo.systemUptime + 0.4;
    NSMutableArray *queue = [NSMutableArray array];
    const NSUInteger chromeLimit = BDWebTraversalLimit;
    if (!enqueue(queue, window, chromeLimit)) return nil;
    // Stop at each web area. An ambiguous split view cannot be targeted safely.
    for (NSUInteger n = 0; n < queue.count; ++n) {
        if (cancelled() || NSProcessInfo.processInfo.systemUptime >= end) return nil;
        id node = queue[n];
        if (!owned(node, pid)) continue;
        NSString *role = string(readAX(node, kAXRoleAttribute));
        if ([role isEqual:@"AXWebArea"]) {
            if (page.document && ![page.document isEqual:node]) return nil;
            page.document = node;
        } else if ([role isEqual:@"AXTabGroup"]) {
            id tab = selectedTab(node);
            if (owned(tab, pid)) {
                if (page.tab && ![page.tab isEqual:tab]) return nil;
                page.tab = tab;
                page.tabGroup = node;
            }
            if (!enqueue(queue, node, chromeLimit)) return nil;
        } else if ([role isEqual:@"AXSheet"] || [role isEqual:@"AXDialog"]) {
            page.humanCheck = YES;
        } else if (containerRole(role) && !enqueue(queue, node, chromeLimit)) return nil;
    }
    if (!page.document) return nil;
    id document = page.document;
    page.url = address(document, window);
    if (!page.url.host.length) return nil;
    NSDictionary *info = documentInfo(document);
    if (!info) return nil;
    page.title = string(info[@"AXTitle"]);
    if (!page.title.length) page.title = string(readAX(window, kAXTitleAttribute));
    page.loaded = loaded(info);
    if (challenge(page.title, YES)) page.humanCheck = YES;

    // A large navigation list before the header must not starve the search
    // landmark. Prefer its descendants while retaining one total visit cap.
    [queue removeAllObjects];
    NSMutableArray *header = [NSMutableArray array], *lists = [NSMutableArray array];
    NSUInteger limit = inspectSearch ? BDWebTraversalLimit : 96;
    enqueue(queue, document, limit);
    NSUInteger next = 0, preferred = 0, deferred = 0;
    while (!page.humanCheck && next + preferred + deferred < limit) {
        if (cancelled() || NSProcessInfo.processInfo.systemUptime >= end) return nil;
        BOOL inHeader = preferred < header.count;
        BOOL inList = !inHeader && next == queue.count;
        if (inList && deferred == lists.count) break;
        id node = inHeader ? header[preferred++] : inList ? lists[deferred++] : queue[next++];
        if (!owned(node, pid)) continue;
        NSString *role = string(readAX(node, kAXRoleAttribute));
        if (textRole(role)) {
            NSDictionary *field = fieldInfo(node);
            if (!field) return nil;
            if (fieldChallenge(field)) {
                page.humanCheck = YES;
            } else if (inspectSearch && isSearch(node, field, pid) && visible(app, node, pid)) {
                if (page.searchField && ![page.searchField isEqual:node]) page.ambiguous = YES;
                page.searchField = node;
            }
        } else if ([role isEqual:@"AXHeading"] || [role isEqual:@"AXStaticText"]) {
            NSString *title = string(readAX(node, kAXTitleAttribute));
            if (!title.length) title = string(readAX(node, kAXValueAttribute));
            page.humanCheck = challenge(title, [role isEqual:@"AXHeading"]);
        } else if ([role isEqual:@"AXWebArea"] || [role isEqual:@"AXImage"] ||
                   [role isEqual:@"AXCheckBox"] || [role isEqual:@"AXButton"]) {
            // A frame label can signal a challenge. Never enter that frame.
            page.humanCheck = challenge(string(readAX(node, kAXTitleAttribute)), NO) ||
                              challenge(string(readAX(node, kAXDescriptionAttribute)), NO);
        } else if (containerRole(role)) {
            BOOL list = [role isEqual:@"AXList"] || [role isEqual:@"AXListItem"];
            NSMutableArray *branch = list ? lists : (inHeader || searchLandmark(node, role)) ? header :
                                      inList ? lists : queue;
            if (branch.count < limit) enqueue(branch, node, limit);
        }
    }
    if (cancelled() || ![window isEqual:readAX(app, kAXFocusedWindowAttribute)] ||
        (page.tab && ![page.tab isEqual:selectedTab(page.tabGroup)]) ||
        ![page.url isEqual:address(document, window)]) return nil;
    return page;
}

static BOOL ready(pid_t pid) {
    CGEventSourceStateID state = kCGEventSourceStateCombinedSessionState;
    CGEventFlags modifiers = kCGEventFlagMaskShift | kCGEventFlagMaskControl | kCGEventFlagMaskAlternate |
                             kCGEventFlagMaskCommand | kCGEventFlagMaskSecondaryFn;
    return NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier == pid &&
        !NSApp.keyWindow && !IsSecureEventInputEnabled() && !(CGEventSourceFlagsState(state) & modifiers) &&
        !CGEventSourceButtonState(state, kCGMouseButtonLeft) && !CGEventSourceButtonState(state, kCGMouseButtonRight);
}

static int32_t check(pid_t pid, BDWebPage *page, NSString *query, id *focus, NSTimeInterval deadline) {
    if (!NSThread.isMainThread || !query.length || query.length > 512 ||
        [query rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].length ||
        [query rangeOfCharacterFromSet:NSCharacterSet.newlineCharacterSet].length ||
        ![page.url.scheme.lowercaseString isEqual:@"https"] || page.url.user || page.url.password) return -4;
    if (page.humanCheck) return -5;
    if (!page.loaded) return 1;
    if (page.ambiguous) return -6;
    if (!page.searchField) return -1;
    if (!AXIsProcessTrusted() || !CGPreflightPostEventAccess()) return -2;
    if (!ready(pid) || NSProcessInfo.processInfo.systemUptime >= deadline) return -3;

    id field = page.searchField;
    id app = application(pid);
    if (!owned(field, pid) || !owned(page.document, pid) || !owned(page.window, pid) ||
        ![page.window isEqual:readAX(app, kAXFocusedWindowAttribute)] ||
        (page.tab && ![page.tab isEqual:selectedTab(page.tabGroup)]) ||
        ![page.url isEqual:address(page.document, page.window)]) return -3;
    NSDictionary *doc = documentInfo(page.document), *info = fieldInfo(field);
    if (challenge(string(doc[@"AXTitle"]), YES) || fieldChallenge(info)) return -5;
    if (!loaded(doc) || !isSearch(field, info, pid) || !visible(app, field, pid)) return -3;
    *focus = readAX(app, kAXFocusedUIElementAttribute);
    if (!ready(pid) || NSProcessInfo.processInfo.systemUptime >= deadline) return -3;
    return 2;
}

int32_t bd_web_fill(pid_t pid, BDWebPage *page, NSString *query) {
    if (page.filledQuery || page.submitted) return -4;
    // Multiple AX calls may each be quick but add up to a stale decision.
    NSTimeInterval deadline = NSProcessInfo.processInfo.systemUptime + 0.12;
    id focus = nil;
    int32_t result = check(pid, page, query, &focus, deadline);
    if (result != 2) return result;
    AXUIElementRef field = element(page.searchField);
    NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    if (page.focusUntil && now >= page.focusUntil) return -3;
    if (![page.searchField isEqual:focus]) {
        // The browser may acknowledge AXFocused before publishing the new
        // focused element. Wait only for the original focus or an empty one.
        if (page.focusUntil) return !focus || [focus isEqual:page.previousFocus] ? 1 : -3;
        page.previousFocus = focus;
        page.focusUntil = now + 0.25;
        if (AXUIElementSetAttributeValue(field, kAXFocusedAttribute, kCFBooleanTrue) != kAXErrorSuccess) return -7;
        return 1;
    }
    if (AXUIElementSetAttributeValue(field, kAXValueAttribute, (__bridge CFStringRef)query) != kAXErrorSuccess) return -7;
    page.filledQuery = query;
    return 2;
}

int32_t bd_web_submit(pid_t pid, BDWebPage *page, NSString *query) {
    if (![page.filledQuery isEqual:query] || page.submitted) return -4;
    NSTimeInterval deadline = NSProcessInfo.processInfo.systemUptime + 0.12;
    id focus = nil;
    int32_t result = check(pid, page, query, &focus, deadline);
    if (result != 2) return result;
    if (![page.searchField isEqual:focus]) return -3;
    if (![query isEqual:readAX(page.searchField, kAXValueAttribute)]) return -7;
    CGEventRef down = CGEventCreateKeyboardEvent(NULL, kVK_Return, true);
    CGEventRef up = CGEventCreateKeyboardEvent(NULL, kVK_Return, false);
    BOOL send = down && up && [page.searchField isEqual:readAX(application(pid), kAXFocusedUIElementAttribute)] &&
                ready(pid) && NSProcessInfo.processInfo.systemUptime < deadline;
    if (send) {
        page.submitted = YES;
        CGEventSetFlags(down, 0);
        CGEventSetFlags(up, 0);
        CGEventPostToPid(pid, down);
        CGEventPostToPid(pid, up);
    }
    if (down) CFRelease(down);
    if (up) CFRelease(up);
    return send ? 2 : -3;
}
