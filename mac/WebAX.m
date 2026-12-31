// Read just enough of the focused browser's AX tree to identify the document,
// a human check and a visible field. Only explicit address lookup inspects
// browser controls. Never read the contents of unrelated fields.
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
@property(nonatomic,strong) id addressField;
@property(nonatomic,copy) NSDictionary *fieldMetadata;
@property(nonatomic,copy) NSArray *documentPath, *fieldPath, *tabPath;
@property(nonatomic,strong) NSMutableDictionary<NSString *, NSArray *> *results;
@property(nonatomic,copy) NSString *verifiedLabel;
@end
@implementation BDWebPage
@end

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
static id attributeStatus(id node, CFStringRef attr, AXError *status) {
    if (!node) {
        if (status) *status = kAXErrorInvalidUIElement;
        return nil;
    }
    CFTypeRef value = NULL;
    AXError err = AXUIElementCopyAttributeValue(element(node), attr, &value);
    if (status) *status = err;
    id result = CFBridgingRelease(value);
    return err == kAXErrorSuccess ? result : nil;
}
static id readAX(id node, CFStringRef attr) {
    return attributeStatus(node, attr, NULL);
}
static BOOL absent(AXError error) {
    return error == kAXErrorNoValue || error == kAXErrorAttributeUnsupported;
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
    AXError error;
    id raw = attributeStatus(document, kAXURLAttribute, &error);
    if (absent(error)) raw = attributeStatus(window, kAXDocumentAttribute, &error);
    // Some start pages have no address. A timeout is never a blank page.
    if (absent(error)) return [NSURL URLWithString:@""];
    if ([raw isKindOfClass:NSURL.class]) return raw;
    if (![raw isKindOfClass:NSString.class] || [raw length] > 4096) return nil;
    return [NSURL URLWithString:raw];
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
                              @"AXTitle", @"AXDescription", @"AXPlaceholderValue", @"AXIdentifier", @"AXRoleDescription"]);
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
// A page cannot impersonate the omnibox. This predicate is only used in
// browser chrome and requires a known identifier or an exact toolbar label.
static BOOL isAddress(id field, NSDictionary *info, BOOL toolbar) {
    if (!safeField(info)) return NO;
    NSString *identifier = string(info[@"AXIdentifier"]);
    BOOL known = [@[@"WEB_BROWSER_ADDRESS_AND_SEARCH_FIELD", @"Omnibox", @"AddressAndSearchField"]
                  containsObject:identifier];
    for (NSString *key in @[@"AXDescription", @"AXTitle", @"AXPlaceholderValue", @"AXRoleDescription"]) {
        NSString *label = string(info[key]).lowercaseString;
        if ([label containsString:@"password"] || [label containsString:@"passcode"]) return NO;
        if (toolbar && [@[@"smart search field", @"address and search bar", @"search or enter website name",
                        @"search or type a url", @"address and search field", @"address bar"]
                        containsObject:label]) known = YES;
    }
    return known && editable(field);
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

static id selectedTab(id group, pid_t pid, NSTimeInterval deadline) {
    AXError error;
    id selected = attributeStatus(group, kAXSelectedChildrenAttribute, &error);
    if (!selected && !absent(error)) return nil;
    if ([selected isKindOfClass:NSArray.class] && [selected count])
        return [selected count] == 1 ? [selected firstObject] : nil;
    id value = attributeStatus(group, kAXValueAttribute, &error);
    if (!value && !absent(error)) return nil;
    if (value && CFGetTypeID((__bridge CFTypeRef)value) == AXUIElementGetTypeID()) return value;
    // Some tab bars report selection only on the individual tab buttons.
    // Never inspect a text-field value as a possible selection flag.
    CFArrayRef raw = NULL;
    error = AXUIElementCopyAttributeValues(element(group), CFSTR("AXTabs"), 0, 65, &raw);
    NSArray *buttons = CFBridgingRelease(raw);
    if (error != kAXErrorSuccess || ![buttons isKindOfClass:NSArray.class] || buttons.count > 64) return nil;
    id match = nil;
    for (id button in buttons) {
        if (NSProcessInfo.processInfo.systemUptime >= deadline || !owned(button, pid)) return nil;
        NSDictionary *info = metadata(button, @[@"AXRole", @"AXSubrole", @"AXSelected"]);
        if (![info[@"AXRole"] isEqual:@"AXTab"] &&
            !([info[@"AXRole"] isEqual:@"AXRadioButton"] && [info[@"AXSubrole"] isEqual:@"AXTabButton"]))
            return nil;
        id active = info[@"AXSelected"] ?: readAX(button, kAXValueAttribute);
        if ([active isEqual:@NO]) continue;
        if (match || ![active isEqual:@YES]) return nil;
        match = button;
    }
    return match;
}

// Keep each breadth-first queue bounded, including nodes already visited.
// Request one extra child to detect an incomplete window inspection.
static BOOL enqueue(NSMutableArray *queue, id node, NSUInteger limit, NSMapTable *parents) {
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
    if (!complete) children = [children subarrayWithRange:NSMakeRange(0, room)];
    [queue addObjectsFromArray:children];
    if (parents) for (id child in children) [parents setObject:node forKey:child];
    return complete;
}

// Retain only the paths to this exact field and document. A detached AX
// object may still answer queries after a tab or control was replaced.
static NSArray *pathTo(id node, id ancestor, NSMapTable *parents) {
    if (!parents) return nil;
    NSMutableArray *path = [NSMutableArray array];
    while (node && path.count < 32) {
        [path addObject:node];
        if (node == ancestor) return path;
        node = [parents objectForKey:node];
    }
    return nil;
}
static BOOL toolbarPath(NSArray *path) {
    for (id node in path)
        if ([readAX(node, kAXRoleAttribute) isEqual:@"AXToolbar"]) return YES;
    return NO;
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
static NSString *pageTitle(NSDictionary *info, id window) {
    NSString *title = string(info[@"AXTitle"]);
    return title.length ? title : string(readAX(window, kAXTitleAttribute));
}
static NSString *resultText(id node) {
    NSString *label = string(readAX(node, kAXTitleAttribute));
    if (!label.length) label = string(readAX(node, kAXDescriptionAttribute));
    return label.length ? label : string(readAX(node, kAXValueAttribute));
}
static BDWebPage *readPage(pid_t pid, BOOL inspectSearch, BOOL inspectAddress, BOOL binding,
                           BOOL (^cancelled)(void)) {
    id app = application(pid);
    if (binding && (![readAX(app, kAXFrontmostAttribute) isEqual:@YES] || IsSecureEventInputEnabled())) return nil;
    id window = readAX(app, kAXFocusedWindowAttribute);
    if (!owned(window, pid)) return nil;
    BDWebPage *page = [BDWebPage new];
    page.window = window;
    NSMapTable *parents = binding ? [NSMapTable mapTableWithKeyOptions:NSPointerFunctionsObjectPointerPersonality
                                                         valueOptions:NSPointerFunctionsStrongMemory] : nil;
    NSTimeInterval end = NSProcessInfo.processInfo.systemUptime + 0.4;
    NSMutableArray *queue = [NSMutableArray array];
    const NSUInteger chromeLimit = BDWebTraversalLimit;
    if (!enqueue(queue, window, chromeLimit, parents)) return nil;
    // Stop at each web area. An ambiguous split view cannot be targeted safely.
    for (NSUInteger n = 0; n < queue.count; ++n) {
        if (cancelled() || NSProcessInfo.processInfo.systemUptime >= end) return nil;
        id node = queue[n];
        if (!owned(node, pid)) { if (binding) return nil; continue; }
        NSString *role = string(readAX(node, kAXRoleAttribute));
        if (binding && !role.length) return nil;
        if (inspectAddress && textRole(role)) {
            NSDictionary *info = fieldInfo(node);
            if (!info) return nil;
            NSArray *path = pathTo(node, window, parents);
            if (path && isAddress(node, info, toolbarPath(path)) && visible(app, node, pid)) {
                if (page.addressField && ![page.addressField isEqual:node]) return nil;
                page.addressField = node;
                page.fieldMetadata = info;
                page.fieldPath = path;
            }
        } else if ([role isEqual:@"AXWebArea"]) {
            if (page.document && ![page.document isEqual:node]) return nil;
            page.document = node;
        } else if ([role isEqual:@"AXTabGroup"]) {
            id tab = selectedTab(node, pid, end);
            if (owned(tab, pid)) {
                if (page.tab && ![page.tab isEqual:tab]) return nil;
                page.tab = tab;
                page.tabGroup = node;
                page.tabPath = pathTo(node, window, parents);
            } else if (binding) return nil;
            if (!enqueue(queue, node, chromeLimit, parents)) return nil;
        } else if ([role isEqual:@"AXSheet"] || [role isEqual:@"AXDialog"]) {
            page.humanCheck = YES;
        } else if (containerRole(role) && !enqueue(queue, node, chromeLimit, parents)) return nil;
    }
    if (!page.document) return nil;
    page.documentPath = pathTo(page.document, window, parents);
    id document = page.document;
    page.url = address(document, window);
    BOOL blank = page.tab && page.addressField && [page.url.absoluteString isEqual:@""];
    if (!page.url.host.length && !(inspectAddress && (page.url.scheme.length || blank))) return nil;
    NSDictionary *info = documentInfo(document);
    if (!info) return nil;
    page.title = pageTitle(info, window);
    page.loaded = loaded(info);
    if (challenge(page.title, YES)) page.humanCheck = YES;

    // A large navigation list before the header must not starve the search
    // landmark. Prefer its descendants while retaining one total visit cap.
    if (binding && inspectSearch) page.results = [NSMutableDictionary dictionary];
    [queue removeAllObjects];
    NSMutableArray *header = [NSMutableArray array], *lists = [NSMutableArray array];
    NSUInteger limit = inspectSearch ? BDWebTraversalLimit : 96;
    if (!enqueue(queue, document, limit, parents) && binding && inspectSearch) return nil;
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
                if (binding) page.fieldMetadata = field;
                page.fieldPath = pathTo(node, document, parents);
            }
        } else if ([role isEqual:@"AXHeading"] || [role isEqual:@"AXStaticText"]) {
            NSString *title = resultText(node);
            page.humanCheck = challenge(title, [role isEqual:@"AXHeading"]);
            if (page.results && [title.lowercaseString containsString:@"results for "] &&
                visible(app, node, pid)) page.results[title] = pathTo(node, document, parents);
        } else if ([role isEqual:@"AXWebArea"] || [role isEqual:@"AXImage"] ||
                   [role isEqual:@"AXCheckBox"] || [role isEqual:@"AXButton"]) {
            // A frame label can signal a challenge. Never enter that frame.
            page.humanCheck = challenge(string(readAX(node, kAXTitleAttribute)), NO) ||
                              challenge(string(readAX(node, kAXDescriptionAttribute)), NO);
        } else if (containerRole(role)) {
            BOOL list = [role isEqual:@"AXList"] || [role isEqual:@"AXListItem"];
            NSMutableArray *branch = list ? lists : (inHeader || searchLandmark(node, role)) ? header :
                                      inList ? lists : queue;
            if (branch.count < limit) enqueue(branch, node, limit, parents);
        }
    }
    if (cancelled() || ![window isEqual:readAX(app, kAXFocusedWindowAttribute)] ||
        (page.tab && ![page.tab isEqual:selectedTab(page.tabGroup, pid, end)]) ||
        ![page.url isEqual:address(document, window)]) return nil;
    return page;
}

BDWebPage *bd_web_page(pid_t pid, BOOL inspectSearch, BOOL (^cancelled)(void)) {
    return readPage(pid, inspectSearch, NO, NO, cancelled);
}

// The historical direct route exists only for the comparison fixture.
#ifdef BD_BROWSER_COMPARISON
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
        (page.tab && ![page.tab isEqual:selectedTab(page.tabGroup, pid, deadline)]) ||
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

#else
int32_t bd_web_fill(pid_t pid, BDWebPage *page, NSString *query) {
    (void)pid; (void)page; (void)query;
    return -4;
}
int32_t bd_web_submit(pid_t pid, BDWebPage *page, NSString *query) {
    (void)pid; (void)page; (void)query;
    return -4;
}
#endif

// MARK: - Visible operator. The binding below never requests focus, assigns
// AX values, activates an application or posts input.
static BOOL before(NSTimeInterval deadline) {
    return NSProcessInfo.processInfo.systemUptime < deadline;
}
static BOOL foreground(id app, id window) {
    return [readAX(app, kAXFrontmostAttribute) isEqual:@YES] &&
           [window isEqual:readAX(app, kAXFocusedWindowAttribute)] && !IsSecureEventInputEnabled();
}
static BOOL sameObject(id a, id b) {
    return a == b || [a isEqual:b];
}
static BOOL sameSite(NSURL *a, NSURL *b) {
    if (!a || !b) return NO;
    for (NSURL *url in @[a,b]) {
        if (![url isKindOfClass:NSURL.class] || url.baseURL || url.user || url.password || url.port ||
            ![url.scheme.lowercaseString isEqual:@"https"] || ![url.host containsString:@"."] ||
            ![[NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO].percentEncodedHost.lowercaseString
               isEqual:url.host.lowercaseString]) return NO;
    }
    NSString *left = a.host.lowercaseString, *right = b.host.lowercaseString;
    return [left isEqual:right] ||
        ([left hasPrefix:@"www."] ? [[left substringFromIndex:4] isEqual:right] :
                                   [[@"www." stringByAppendingString:left] isEqual:right]);
}
static BOOL currentPath(NSArray *path, pid_t pid, NSTimeInterval deadline) {
    if (path.count < 2) return NO;
    for (NSUInteger i = 1; i < path.count; ++i) {
        id parent = path[i];
        if (!before(deadline) || !owned(parent, pid)) return NO;
        // A detached/reused browser group must never acquire the authority
        // of the original field by turning into a web area or a sheet.
        NSString *role = string(readAX(parent, kAXRoleAttribute));
        if (!containerRole(role) && !(i == path.count - 1 && ([role isEqual:@"AXWindow"] ||
                                                              [role isEqual:@"AXWebArea"]))) return NO;
        if (!before(deadline)) return NO;
        NSMutableArray *children = [NSMutableArray array];
        // The selected child must still belong to this exact parent. Ignore
        // siblings beyond the original traversal cap, never search for a substitute.
        enqueue(children, parent, BDWebTraversalLimit, nil);
        if (![children containsObject:path[i-1]]) return NO;
    }
    return before(deadline);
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

typedef struct {
    CGDirectDisplayID display;
    CGRect bounds;
    size_t width, height;
} FieldDisplay;

static BOOL displayForRect(CGRect rect, FieldDisplay *out) {
    CGDirectDisplayID display;
    uint32_t count = 0;
    CGPoint center = CGPointMake(CGRectGetMidX(rect), CGRectGetMidY(rect));
    if (CGGetDisplaysWithPoint(center, 1, &display, &count) != kCGErrorSuccess || count != 1 ||
        !display || !CGDisplayIsActive(display)) return NO;
    CGRect bounds = CGDisplayBounds(display);
    if (CGRectIsEmpty(bounds) || CGRectIsInfinite(bounds) || !CGRectContainsRect(bounds, rect)) return NO;
    CGDisplayModeRef mode = CGDisplayCopyDisplayMode(display);
    if (!mode) return NO;
    *out = (FieldDisplay){display, bounds, CGDisplayModeGetPixelWidth(mode), CGDisplayModeGetPixelHeight(mode)};
    CGDisplayModeRelease(mode);
    return out->width && out->height;
}

static BOOL submitted(NSURL *url, NSString *literal) {
    NSURLComponents *parts = [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO];
    parts.percentEncodedQuery = [parts.percentEncodedQuery stringByReplacingOccurrencesOfString:@"+" withString:@"%20"];
    BOOL found = NO;
    for (NSURLQueryItem *item in parts.queryItems) {
        if (![@[@"q", @"k", @"query", @"search", @"keywords", @"field-keywords", @"search_query",
                @"term", @"s", @"keyword", @"searchterm"] containsObject:item.name.lowercaseString]) continue;
        if (found || ![item.value isEqual:literal]) return NO;
        found = YES;
    }
    return found;
}
static BOOL resultLabel(NSString *label, NSString *literal) {
    NSRange prefix = [label rangeOfString:@"^(?:search |[0-9,– -]+(?:of (?:over )?[0-9,]+ )?)?results for "
                                 options:NSCaseInsensitiveSearch | NSRegularExpressionSearch];
    if (prefix.location == NSNotFound) return NO;
    NSString *shown = [label substringFromIndex:NSMaxRange(prefix)];
    return [shown isEqual:literal] || [shown isEqual:[NSString stringWithFormat:@"\"%@\"",literal]] ||
           [shown isEqual:[NSString stringWithFormat:@"“%@”",literal]] ||
           [shown isEqual:[NSString stringWithFormat:@"'%@'",literal]];
}
static BOOL liveDocument(BDWebPage *page, pid_t pid, NSTimeInterval deadline) {
    if (!currentPath(page.documentPath, pid, deadline) || !owned(page.document, pid) ||
        ![readAX(page.document, kAXRoleAttribute) isEqual:@"AXWebArea"]) return NO;
    if (page.tab && (!currentPath(page.tabPath, pid, deadline) || !owned(page.tabGroup, pid) ||
                     ![page.tab isEqual:selectedTab(page.tabGroup, pid, deadline)])) return NO;
    if (!before(deadline) || ![page.url isEqual:address(page.document, page.window)] || !before(deadline)) return NO;
    NSDictionary *info = documentInfo(page.document);
    return loaded(info) && [page.title isEqual:pageTitle(info, page.window)] && before(deadline);
}

@interface BDVisibleField ()
@property(atomic,strong) BDWebPage *lastResult;
@end
@implementation BDVisibleField {
    pid_t _pid;
    BOOL _address;
    BDWebPage *_page;
    id _field;
    NSDictionary *_info;
    CGRect _rect;
    FieldDisplay _screen;
}

+ (instancetype)locate:(pid_t)pid address:(BOOL)addressBar origin:(NSURL *)origin {
    if (IsSecureEventInputEnabled() || (addressBar ? origin != nil : !sameSite(origin, origin))) return nil;
    NSTimeInterval deadline = NSProcessInfo.processInfo.systemUptime + 0.5;
    BDWebPage *page = readPage(pid, !addressBar, addressBar, YES, ^BOOL{ return !before(deadline); });
    if (!page.loaded || page.humanCheck || page.ambiguous || !page.documentPath || !page.fieldPath ||
        (!addressBar && !sameSite(origin, page.url))) return nil;
    BDVisibleField *pin = [self new];
    pin->_pid = pid;
    pin->_page = page;
    pin->_address = addressBar;
    pin->_field = addressBar ? page.addressField : page.searchField;
    pin->_info = page.fieldMetadata;
    if (!pin->_info || !fieldRect(pin->_field, &pin->_rect) ||
        !displayForRect(pin->_rect, &pin->_screen) || !before(deadline) || ![pin matches:YES] || !before(deadline))
        return nil;
    return pin;
}
- (CGPoint)point { return CGPointMake(CGRectGetMidX(_rect), CGRectGetMidY(_rect)); }
- (id)window { return _page.window; }
- (NSURL *)origin {
    return sameSite(_page.url, _page.url) ?
        [NSURL URLWithString:[NSString stringWithFormat:@"https://%@/", _page.url.host.lowercaseString]] : nil;
}
- (BOOL)sameTarget:(BDVisibleField *)other {
    return other && _pid == other->_pid && _address == other->_address &&
        [_page.window isEqual:other->_page.window] && [_page.document isEqual:other->_page.document] &&
        sameObject(_page.tab, other->_page.tab) && [_page.url isEqual:other->_page.url] &&
        _screen.display == other->_screen.display && CGRectEqualToRect(_screen.bounds, other->_screen.bounds) &&
        _screen.width == other->_screen.width && _screen.height == other->_screen.height &&
        [_field isEqual:other->_field] && [_info isEqual:other->_info] && CGRectEqualToRect(_rect, other->_rect);
}
- (BOOL)displayCurrent {
    FieldDisplay active;
    return displayForRect(_rect, &active) && active.display == _screen.display &&
           CGRectEqualToRect(active.bounds, _screen.bounds) && active.width == _screen.width &&
           active.height == _screen.height;
}
- (BOOL)matches:(BOOL)hit {
    NSTimeInterval deadline = NSProcessInfo.processInfo.systemUptime + 0.060;
    id app = application(_pid);
    if (!app || !foreground(app, _page.window) || ![self displayCurrent] ||
        !liveDocument(_page, _pid, deadline) || !currentPath(_page.fieldPath, _pid, deadline) ||
        !owned(_field, _pid)) return NO;
    CGRect frame;
    NSDictionary *info = fieldInfo(_field);
    if (![_info isEqual:info] || !fieldRect(_field, &frame) || !CGRectEqualToRect(_rect, frame) ||
        !before(deadline) || !editable(_field))
        return NO;
    if (hit && (!topmost(_field, _pid, frame, deadline) || !liveDocument(_page, _pid, deadline) ||
                ![_info isEqual:fieldInfo(_field)] || !fieldRect(_field, &frame) ||
                !CGRectEqualToRect(_rect, frame) || ![self displayCurrent])) return NO;
    return before(deadline) && foreground(app, _page.window) && before(deadline);
}
- (BOOL)focused {
    return [self matches:NO] && [_field isEqual:readAX(application(_pid), kAXFocusedUIElementAttribute)];
}
- (NSString *)value {
    if (![self matches:NO]) return nil;
    id raw = readAX(_field, kAXValueAttribute);
    return [raw isKindOfClass:NSString.class] && [raw length] <= 4096 ? raw : nil;
}
- (BOOL)allSelected {
    NSString *text = self.value;
    if (!text.length || ![_field isEqual:readAX(application(_pid), kAXFocusedUIElementAttribute)]) return NO;
    id value = readAX(_field, kAXSelectedTextRangeAttribute);
    CFRange range;
    return value && CFGetTypeID((__bridge CFTypeRef)value) == AXValueGetTypeID() &&
           AXValueGetValue((__bridge AXValueRef)value, kAXValueCFRangeType, &range) &&
           range.location == 0 && range.length == (CFIndex)text.length &&
           [text isEqual:self.value];
}
- (BOOL)verified:(NSString *)literal {
    self.lastResult = nil;
    if (!literal.length || literal.length > 2048 || ![self displayCurrent]) return NO;
    NSTimeInterval deadline = NSProcessInfo.processInfo.systemUptime + 0.5;
    BDWebPage *page = readPage(_pid, !_address, NO, YES, ^BOOL{ return !before(deadline); });
    if (!page.loaded || page.humanCheck || page.ambiguous || ![_page.window isEqual:page.window] ||
        !sameObject(_page.tab, page.tab) || (!page.tab && ![_page.document isEqual:page.document]) ||
        !liveDocument(page, _pid, deadline) || !foreground(application(_pid), page.window)) return NO;
    BOOL changed = ![_page.document isEqual:page.document] || ![_page.url isEqual:page.url];
    if (_address) {
        NSURL *destination = [NSURL URLWithString:literal];
        if (!changed || !sameSite(destination, page.url) || destination.query || destination.fragment ||
            (destination.path.length && ![destination.path isEqual:@"/"])) return NO;
        NSDictionary *doc = documentInfo(page.document);
        if (!loaded(doc) || !([doc[@"AXLoaded"] isEqual:@YES] || [doc[@"AXBusy"] isEqual:@NO])) return NO;
    } else {
        // A new rendered result is mandatory. A title, query parameter,
        // text in a field or unrelated visual change alone cannot prove it.
        if (!sameSite(_page.url, page.url)) return NO;
        for (NSString *label in page.results) {
            if (!_page.results[label] && resultLabel(label, literal)) {
                page.verifiedLabel = label;
                break;
            }
        }
        if (!page.verifiedLabel) return NO;
        if ([_page.url isEqual:page.url]) {
            // Single-page search keeps the URL. Require independent title,
            // field and rendered result agreement on this exact submission.
            if ([_page.title isEqual:page.title] || !resultLabel(page.title, literal) ||
                ![_field isEqual:page.searchField] || ![_info isEqual:fieldInfo(_field)] ||
                ![literal isEqual:readAX(_field, kAXValueAttribute)]) return NO;
        } else if (!submitted(page.url, literal) || submitted(_page.url, literal)) return NO;
    }
    if (!before(deadline)) return NO;
    self.lastResult = page;
    return YES;
}
- (BOOL)resultCurrent {
    BDWebPage *page = self.lastResult;
    if (!page) return NO;
    NSTimeInterval deadline = NSProcessInfo.processInfo.systemUptime + 0.060;
    id app = application(_pid);
    if (![self displayCurrent] || !foreground(app, page.window) || !liveDocument(page, _pid, deadline)) return NO;
    if (page.verifiedLabel) {
        NSArray *path = page.results[page.verifiedLabel];
        id node = path.firstObject;
        if (!currentPath(path, _pid, deadline) || !owned(node, _pid)) return NO;
        id role = readAX(node, kAXRoleAttribute);
        if (!([role isEqual:@"AXHeading"] || [role isEqual:@"AXStaticText"]) ||
            ![page.verifiedLabel isEqual:resultText(node)] || !before(deadline) || !visible(app, node, _pid))
            return NO;
        if ([_page.url isEqual:page.url]) {
            if (!currentPath(page.fieldPath, _pid, deadline) || ![_info isEqual:fieldInfo(_field)]) return NO;
            NSString *text = string(readAX(_field, kAXValueAttribute));
            if (!text.length || !resultLabel(page.verifiedLabel, text)) return NO;
        }
    }
    return before(deadline) && foreground(app, page.window) && before(deadline) && self.lastResult == page;
}
@end
