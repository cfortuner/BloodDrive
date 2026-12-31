// A dictionary-backed browser tree. No app, screen or input permission.
#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#import <Carbon/Carbon.h>
#import "../mac/WebAX.h"
#include <assert.h>
#include <unistd.h>
#ifdef NDEBUG
#error "Web AX QA must run with assertions"
#endif

static pid_t browser;
static NSMutableDictionary *rootApp, *window, *document, *field, *tabs, *other;
static BOOL trusted, secure, canPost, focusChanged, protectedTimeout, failUp, lagging;
static id top, secondHit;
static int edits, presses, focusRequests, roleReads, batches;
static CGEventFlags held;
static NSTimeInterval now;

@interface TestClock : NSObject
@property NSTimeInterval systemUptime;
@end
@implementation TestClock
+ (TestClock *)processInfo {
    static TestClock *clock;
    if (!clock) clock = [TestClock new];
    clock.systemUptime = now;
    return clock;
}
@end

@interface TestWorkspace : NSObject
@property pid_t processIdentifier;
@property id keyWindow;
@end
static TestWorkspace *workspace;
@implementation TestWorkspace
+ (TestWorkspace *)sharedWorkspace { return workspace; }
- (TestWorkspace *)frontmostApplication { return self; }
@end

static AXError fakeAttr(AXUIElementRef node, CFStringRef key, CFTypeRef *out) {
    NSDictionary *d = (__bridge NSDictionary *)node;
    NSString *name = (__bridge NSString *)key;
    if ([name isEqual:@"AXRole"]) ++roleReads;
    if ([name isEqual:@"AXValue"]) {
        assert(d == field || d == tabs || [d[@"AXRole"] isEqual:@"AXStaticText"]);
        assert(![d[@"AXSubrole"] isEqual:@"AXSecureTextField"]);
    }
    if (protectedTimeout && [name isEqual:@"AXProtectedContent"]) return kAXErrorCannotComplete;
    if (!d[name]) return kAXErrorAttributeUnsupported;
    *out = CFBridgingRetain(d[name]);
    return kAXErrorSuccess;
}
static AXError multiple(AXUIElementRef node, CFArrayRef keys, AXCopyMultipleAttributeOptions options, CFArrayRef *out) {
    assert(options == 0);
    ++batches;
    NSMutableArray *values = [NSMutableArray array];
    for (NSString *key in (__bridge NSArray *)keys) {
        assert(![key isEqual:@"AXValue"]);
        CFTypeRef raw = NULL;
        AXError error = fakeAttr(node, (__bridge CFStringRef)key, &raw);
        if (error == kAXErrorSuccess) [values addObject:CFBridgingRelease(raw)];
        else if (error == kAXErrorAttributeUnsupported && [key isEqual:@"AXSubrole"]) [values addObject:NSNull.null];
        else [values addObject:[NSData dataWithBytes:&error length:sizeof(error)]];
    }
    *out = (CFArrayRef)CFBridgingRetain(values);
    return kAXErrorSuccess;
}
static AXError children(AXUIElementRef node, CFStringRef key, CFIndex index, CFIndex n, CFArrayRef *out) {
    assert(CFEqual(key, kAXChildrenAttribute) && index == 0 && n > 0 && n <= BDWebTraversalLimit + 1);
    NSArray *rows = ((__bridge NSDictionary *)node)[@"AXChildren"];
    if (!rows) return kAXErrorNoValue;
    if (!rows.count) return kAXErrorIllegalArgument;
    *out = (CFArrayRef)CFBridgingRetain([rows subarrayWithRange:NSMakeRange(0, MIN(rows.count, (NSUInteger)n))]);
    return kAXErrorSuccess;
}
static AXError childCount(AXUIElementRef node, CFStringRef key, CFIndex *out) {
    assert(CFEqual(key, kAXChildrenAttribute));
    *out = [((__bridge NSDictionary *)node)[@"AXChildren"] count];
    return kAXErrorSuccess;
}
static AXError fakePID(AXUIElementRef node, pid_t *pid) {
    *pid = [((__bridge NSDictionary *)node)[@"PID"] intValue];
    return kAXErrorSuccess;
}
static AXError settable(AXUIElementRef node, CFStringRef key, Boolean *out) {
    assert(CFEqual(key, kAXValueAttribute));
    *out = [((__bridge NSDictionary *)node)[@"editable"] boolValue];
    return kAXErrorSuccess;
}
static AXError set(AXUIElementRef node, CFStringRef key, CFTypeRef value) {
    assert((__bridge id)node == field);
    if (CFEqual(key, kAXFocusedAttribute)) {
        ++focusRequests;
        if (!lagging) rootApp[@"AXFocusedUIElement"] = focusChanged ? other : field;
    } else {
        assert(CFEqual(key, kAXValueAttribute) && rootApp[@"AXFocusedUIElement"] == field);
        ++edits;
        field[@"AXValue"] = (__bridge NSString *)value;
    }
    return kAXErrorSuccess;
}
static BOOL testValue(AXValueRef value, AXValueType type, void *out) {
    NSData *bytes = (__bridge NSData *)value;
    size_t length = type == kAXValueAXErrorType ? sizeof(AXError) : sizeof(CGPoint);
    assert(bytes.length == length);
    [bytes getBytes:out length:length];
    return YES;
}
static AXError testHit(AXUIElementRef node, CGFloat x, CGFloat y, AXUIElementRef *out) {
    assert((__bridge id)node == rootApp && x == 250 && (y == 55 || y == 105));
    *out = (AXUIElementRef)CFBridgingRetain(y == 55 ? top : secondHit);
    return kAXErrorSuccess;
}
static CGEventRef keyboard(CGKeyCode key, bool down) {
    assert(key == kVK_Return);
    if (failUp && !down) return NULL;
    return (CGEventRef)CFBridgingRetain(@(down));
}
static void post(pid_t pid, CGEventRef event) {
    assert(pid == browser && [(__bridge NSNumber *)event boolValue] == !(presses % 2));
    ++presses;
}

#define NSWorkspace TestWorkspace
#define NSProcessInfo TestClock
#define NSApp workspace
#define AXIsProcessTrusted() trusted
#define CGPreflightPostEventAccess() canPost
#define IsSecureEventInputEnabled() secure
#define CGEventSourceFlagsState(source) ((void)(source),held)
#define CGEventSourceButtonState(source,button) false
#define AXUIElementCreateApplication(pid) ((AXUIElementRef)CFBridgingRetain(rootApp))
#define AXUIElementGetTypeID CFDictionaryGetTypeID
#define AXUIElementSetMessagingTimeout(e,t) ((void)0)
#define AXUIElementGetPid fakePID
#define AXUIElementCopyAttributeValue fakeAttr
#define AXUIElementCopyMultipleAttributeValues multiple
#define AXUIElementCopyAttributeValues children
#define AXUIElementGetAttributeValueCount childCount
#define AXUIElementIsAttributeSettable settable
#define AXUIElementSetAttributeValue set
#define AXUIElementCopyElementAtPosition testHit
#define AXValueGetTypeID CFDataGetTypeID
#define AXValueGetValue(v,type,out) testValue(v,type,out)
#define CGEventCreateKeyboardEvent(source,key,down) keyboard(key,down)
#define CGEventSetFlags(e,f) assert((f) == 0)
#define CGEventPostToPid post
#import "../mac/WebAX.m"

static BDWebPage *snapshot(BOOL search) {
    return bd_web_page(browser, search, ^BOOL{ return NO; });
}
static NSData *geometry(CGFloat x, CGFloat y) {
    CGPoint p = CGPointMake(x,y);
    return [NSData dataWithBytes:&p length:sizeof(p)];
}
static NSMutableDictionary *node(NSString *role) {
    return [@{@"PID":@(browser), @"AXRole":role} mutableCopy];
}
static BDWebPage *setup(void) {
    browser = getpid() + 1;
    workspace = [TestWorkspace new];
    workspace.processIdentifier = browser;
    trusted = canPost = YES;
    focusChanged = protectedTimeout = secure = failUp = lagging = NO;
    edits = presses = focusRequests = batches = 0;
    now = 100;
    held = 0;
    rootApp = node(@"AXApplication");
    window = node(@"AXWindow");
    document = node(@"AXWebArea");
    tabs = node(@"AXTabGroup");
    tabs[@"AXSelectedChildren"] = @[node(@"AXRadioButton")];
    other = node(@"AXButton");
    field = node(@"AXTextField");
    [field addEntriesFromDictionary:@{@"AXDescription":@"Search books", @"AXEnabled":@YES, @"editable":@YES,
        @"AXPosition":geometry(100,40), @"AXSize":geometry(300,30)}];
    NSMutableDictionary *toolbar = node(@"AXToolbar");
    toolbar[@"AXChildren"] = @[[field mutableCopy]];
    top = field;
    secondHit = nil;
    document[@"AXChildren"] = @[other,field];
    document[@"AXURL"] = @"https://catalog.example/";
    document[@"AXTitle"] = @"Library";
    window[@"AXChildren"] = @[tabs,toolbar,document];
    rootApp[@"AXFocusedWindow"] = window;
    return snapshot(YES);
}
static NSString *query = @"books under $40";
static void testDispatch(void) {
    BDWebPage *page = setup();
    assert(page.loaded && !page.humanCheck && page.window == window && page.document == document);
    assert(page.tab == [tabs[@"AXSelectedChildren"] firstObject] && page.searchField == field);
    assert(page.window == bd_web_window(browser));
    assert(bd_web_submit(browser,page,query) == -4);
    assert(bd_web_fill(browser,page,query) == 1 && !edits && focusRequests == 1);
    assert(bd_web_fill(browser,page,query) == 2 && [field[@"AXValue"] isEqual:query]);
    assert(edits == 1 && !presses && focusRequests == 1);
    assert(bd_web_fill(browser,page,query) == -4);
    assert(bd_web_submit(browser,page,query) == 2 && presses == 2);
    assert(bd_web_submit(browser,page,query) == -4 && presses == 2);
    assert(batches == 8); // one document and one field read per step
}
static void testFocus(void) {
    BDWebPage *page = setup();
    lagging = YES;
    rootApp[@"AXFocusedUIElement"] = document;
    assert(bd_web_fill(browser,page,query) == 1 && focusRequests == 1);
    now += .030;
    assert(bd_web_fill(browser,page,query) == 1 && !edits && focusRequests == 1);
    [rootApp removeObjectForKey:@"AXFocusedUIElement"];
    now += .035;
    assert(bd_web_fill(browser,page,query) == 1 && !edits && focusRequests == 1);
    rootApp[@"AXFocusedUIElement"] = field;
    now += .010;
    assert(bd_web_fill(browser,page,query) == 2 && edits == 1 && focusRequests == 1);
    assert(bd_web_submit(browser,page,query) == 2 && presses == 2);
    page = setup();
    rootApp[@"AXFocusedUIElement"] = field;
    assert(bd_web_fill(browser,page,query) == 2 && edits == 1 && !focusRequests);
    for (int i = 0; i < 5; ++i) {
        page = setup();
        assert(bd_web_fill(browser,page,query) == 1);
        switch (i) {
            case 0: now += .251; break; // stale focus callback
            case 1: tabs[@"AXSelectedChildren"] = @[other]; break;
            case 2: field[@"AXPlaceholderValue"] = @"Verification code"; break;
            case 3: document[@"AXLoaded"] = @NO; break;
            case 4: document[@"AXURL"] = @"https://catalog.example/other"; break;
        }
        assert(bd_web_fill(browser,page,query) < 0 && focusRequests == 1 && !edits && !presses);
    }
}
static void testNames(void) {
    setup();
    [field removeObjectForKey:@"AXDescription"];
    field[@"AXRole"] = @"AXComboBox";
    for (NSString *key in @[@"AXTitle", @"AXDescription", @"AXPlaceholderValue"]) {
        for (NSString *name in @[@" Search... ", @"Search…", @"SEARCH: titles", @"Site Search",
                                  @"Product search", @"Type to search", @"Enter search terms"]) {
            field[key] = name;
            assert(snapshot(YES).searchField == field);
        }
        [field removeObjectForKey:key];
    }
    field[@"AXPlaceholderValue"] = @"What are you looking for?";
    assert(!snapshot(YES).searchField);
    NSMutableDictionary *region = node(@"AXGroup");
    region[@"AXSubrole"] = @"AXLandmarkSearch";
    field[@"AXParent"] = region;
    BDWebPage *page = snapshot(YES);
    assert(page.searchField == field);
    region[@"AXSubrole"] = @"AXLandmarkBanner";
    assert(bd_web_fill(browser,page,query) == -3 && !focusRequests);
    field[@"AXPlaceholderValue"] = @"Search";
    field[@"AXSubrole"] = @"AXSearchField";
    for (NSString *wrong in @[@"Search or type a URL", @"Email address", @"Send message",
                              @"Recipient", @"Search or start a chat", @"Password", @"Add a comment"]) {
        field[@"AXDescription"] = wrong;
        assert(!snapshot(YES).searchField);
    }
    assert(!focusRequests && !edits && !presses);
}
static void testScope(void) {
    setup();
    assert(!snapshot(NO).searchField);
    document[@"AXChildren"] = @[];
    assert(bd_web_fill(browser,snapshot(YES),query) == -1); // ignore omnibox
    // Real AX elements have object identity independent of matching attributes.
    NSMutableDictionary *duplicate = [field mutableCopy];
    duplicate[@"id"] = @2;
    document[@"AXChildren"] = @[field, duplicate];
    BDWebPage *page = snapshot(YES);
    assert(page.searchField == field && !page.ambiguous); // only one visible
    duplicate[@"AXPosition"] = geometry(100,90);
    secondHit = duplicate;
    assert(bd_web_fill(browser,snapshot(YES),query) == -6);
    NSMutableDictionary *iframe = node(@"AXWebArea");
    iframe[@"AXChildren"] = @[field];
    document[@"AXChildren"] = @[iframe];
    assert(!snapshot(YES).searchField);
    window[@"AXChildren"] = @[document, node(@"AXWebArea")];
    assert(!snapshot(YES)); // split view
    page = setup();
    field[@"AXSubrole"] = @"AXSecureTextField";
    assert(snapshot(YES).humanCheck && bd_web_fill(browser,page,query) < 0);
    page = setup();
    field[@"AXProtectedContent"] = @YES;
    assert(!snapshot(YES).searchField && bd_web_fill(browser,page,query) < 0);
    page = setup();
    protectedTimeout = YES;
    assert(bd_web_fill(browser,page,query) < 0);
    protectedTimeout = NO;
    field[@"AXDescription"] = @"Send message";
    assert(!snapshot(YES).searchField && bd_web_fill(browser,page,query) < 0);
    field[@"AXSubrole"] = @"AXSearchField";
    document[@"AXLoaded"] = @NO;
    assert(bd_web_fill(browser,snapshot(YES),query) == 1);
    document[@"AXLoaded"] = @YES;
    document[@"AXTitle"] = @"Robot check";
    assert(bd_web_fill(browser,snapshot(YES),query) == -5);
    document[@"AXTitle"] = @"Library";
    NSMutableDictionary *heading = node(@"AXStaticText");
    heading[@"AXValue"] = @"Please verify you are human";
    document[@"AXChildren"] = @[heading,field];
    assert(bd_web_fill(browser,snapshot(YES),query) == -5);
    assert(!edits && !presses && !focusRequests);
}
static void testHandoffs(void) {
    setup();
    other[@"AXTitle"] = @"Sign in";
    NSMutableDictionary *caption = node(@"AXStaticText");
    caption[@"AXValue"] = @"Sign in";
    document[@"AXChildren"] = @[other,caption,field];
    BDWebPage *store = snapshot(YES);
    assert(store.searchField == field && !store.humanCheck);
    caption[@"AXValue"] = @"Check the box to continue.";
    assert(snapshot(NO).humanCheck);
    assert(bd_web_fill(browser,snapshot(YES),query) == -5);
    NSMutableDictionary *box = node(@"AXCheckBox");
    box[@"AXDescription"] = @"I am human";
    document[@"AXChildren"] = @[field,box];
    assert(snapshot(NO).humanCheck);
    assert(bd_web_fill(browser,snapshot(YES),query) == -5);
    [box removeObjectForKey:@"AXDescription"];
    box[@"AXTitle"] = @"I’m human";
    assert(snapshot(YES).humanCheck);
    document[@"AXChildren"] = @[other,field];
    document[@"AXTitle"] = @"Sign in";
    assert(snapshot(YES).humanCheck);
    assert(!edits && !presses && !focusRequests);
}
static void testLargeTrees(void) {
    setup();
    NSMutableArray *items = [NSMutableArray array];
    for (int i = 0; i < 500; ++i) [items addObject:node(@"AXLink")];
    items[71] = field;
    document[@"AXChildren"] = items;
    roleReads = 0;
    assert(snapshot(YES).searchField == field && roleReads < 260);
    roleReads = 0;
    assert(!bd_web_page(browser, YES, ^BOOL{ return roleReads >= 12; }));
    assert(roleReads == 12 && !focusRequests && !edits);
    items[71] = node(@"AXLink");
    NSMutableDictionary *menu = node(@"AXList"), *banner = node(@"AXGroup"), *form = node(@"AXGroup");
    menu[@"AXChildren"] = items;
    banner[@"AXSubrole"] = @"AXLandmarkBanner";
    banner[@"AXChildren"] = @[form];
    form[@"AXChildren"] = @[other,field];
    document[@"AXChildren"] = @[menu,banner];
    roleReads = 0;
    assert(snapshot(YES).searchField == field && roleReads < 260);
    [banner removeObjectForKey:@"AXSubrole"];
    assert(snapshot(YES).searchField == field);
    other[@"AXTitle"] = @"I am human";
    assert(snapshot(NO).humanCheck);
    // Refuse a window whose unseen children might include a second document.
    NSMutableArray *manyWindows = [items mutableCopy];
    manyWindows[0] = document;
    window[@"AXChildren"] = manyWindows;
    assert(!snapshot(YES));
}
static void testChanges(void) {
    BDWebPage *page = setup();
    assert(bd_web_fill(browser,page,@"text\n") == -4);
    trusted = NO;
    assert(bd_web_fill(browser,page,query) == -2 && !bd_web_window(browser));
    trusted = YES;
    canPost = NO;
    assert(bd_web_fill(browser,page,query) == -2);
    canPost = YES;
    secure = YES;
    assert(bd_web_fill(browser,page,query) < 0);
    secure = NO;
    focusChanged = YES;
    assert(bd_web_fill(browser,page,query) == 1 && !edits);
    assert(bd_web_fill(browser,page,query) == -3 && !edits);
    for (int i = 0; i < 16; ++i) {
        page = setup();
        assert(bd_web_fill(browser,page,query) == 1);
        assert(bd_web_fill(browser,page,query) == 2);
        switch (i) {
            case 0: workspace.processIdentifier++; break;
            case 1: rootApp[@"AXFocusedWindow"] = node(@"AXWindow"); break;
            case 2: rootApp[@"AXFocusedUIElement"] = other; break;
            case 3: tabs[@"AXSelectedChildren"] = @[other]; break;
            case 4: document[@"AXURL"] = @"https://catalog.example/redirect"; break;
            case 5: field[@"AXValue"] = @"edited"; break;
            case 6: held = kCGEventFlagMaskCommand; break;
            case 7: field[@"AXEnabled"] = @NO; break;
            case 8: field[@"PID"] = @(browser+1); break;
            case 9: top = other; break;
            case 10: failUp = YES; break;
            case 11: workspace.keyWindow = @YES; break;
            case 12: document[@"AXTitle"] = @"Verify you are human"; break;
            case 13: field[@"AXSubrole"] = @"AXSecureTextField"; break;
            case 14: document[@"AXBusy"] = @YES; break;
            case 15: field[@"AXTitle"] = @"Send message"; break;
        }
        assert(bd_web_submit(browser,page,query) < 0 && !presses);
    }
}
int main(void) {
    @autoreleasepool {
        testDispatch();
        testFocus();
        testNames();
        testScope();
        testHandoffs();
        testLargeTrees();
        testChanges();
        puts("PASS  Local browser AX search, handoff, stale target, protected fields and scoped Return");
    }
}
