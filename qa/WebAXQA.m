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
static id top, secondHit, resultHit, covering;
static NSMutableDictionary *bar, *systemRoot;
static CGRect displayBounds;
static size_t backing;
static CGPoint lastHit;
static double delay;
static BOOL urlTimeout;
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
    now += delay;
    if ([name isEqual:@"AXRole"]) ++roleReads;
    if ([name isEqual:@"AXValue"]) {
        assert(d == field || d == bar || d == tabs || [d[@"AXRole"] isEqual:@"AXStaticText"] ||
               [d[@"AXRole"] isEqual:@"AXHeading"] || [d[@"AXSubrole"] isEqual:@"AXTabButton"]);
        assert(![d[@"AXSubrole"] isEqual:@"AXSecureTextField"]);
    }
    if (protectedTimeout && [name isEqual:@"AXProtectedContent"]) return kAXErrorCannotComplete;
    if (urlTimeout && [name isEqual:@"AXURL"]) return kAXErrorCannotComplete;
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
    assert((CFEqual(key, kAXChildrenAttribute) || CFEqual(key, CFSTR("AXTabs"))) &&
           index == 0 && n > 0 && n <= BDWebTraversalLimit + 1);
    NSArray *rows = ((__bridge NSDictionary *)node)[(__bridge NSString *)key];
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
    assert((__bridge id)node == rootApp || (__bridge id)node == systemRoot);
    lastHit = CGPointMake(x,y);
    id candidate = y == 20 ? bar : y == 105 ? secondHit : y == 165 ? resultHit : top;
    if (covering && (__bridge id)node == systemRoot) candidate = covering;
    if (!candidate) return kAXErrorNoValue;
    *out = (AXUIElementRef)CFBridgingRetain(candidate);
    return kAXErrorSuccess;
}
static CGError displays(CGPoint point, uint32_t max, CGDirectDisplayID *display, uint32_t *count) {
    assert(max == 1);
    *display = 10;
    *count = CGRectContainsPoint(displayBounds,point) ? 1 : 0;
    return kCGErrorSuccess;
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
#define AXUIElementSetMessagingTimeout(e,t) ((t) > 0 && (t) <= .025f ? kAXErrorSuccess : kAXErrorFailure)
#define AXUIElementCreateSystemWide() ((AXUIElementRef)CFBridgingRetain(systemRoot))
#define CGGetDisplaysWithPoint displays
#define CGDisplayIsActive(d) ((d) == 10)
#define CGDisplayBounds(d) displayBounds
#define CGDisplayCopyDisplayMode(d) ((CGDisplayModeRef)(__bridge void *)rootApp)
#define CGDisplayModeGetPixelWidth(m) ((size_t)displayBounds.size.width * backing)
#define CGDisplayModeGetPixelHeight(m) ((size_t)displayBounds.size.height * backing)
#define CGDisplayModeRelease(m) ((void)(m))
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
#define BD_BROWSER_COMPARISON 1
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
    systemRoot = node(@"AXSystemWide");
    displayBounds = CGRectMake(0,0,1200,800);
    backing = 2;
    resultHit = covering = nil;
    delay = 0;
    urlTimeout = NO;
    rootApp = node(@"AXApplication");
    rootApp[@"AXFrontmost"] = @YES;
    window = node(@"AXWindow");
    document = node(@"AXWebArea");
    tabs = node(@"AXTabGroup");
    tabs[@"AXSelectedChildren"] = @[node(@"AXRadioButton")];
    other = node(@"AXButton");
    field = node(@"AXTextField");
    [field addEntriesFromDictionary:@{@"AXDescription":@"Search books", @"AXEnabled":@YES, @"editable":@YES,
        @"AXPosition":geometry(100,40), @"AXSize":geometry(300,30)}];
    NSMutableDictionary *toolbar = node(@"AXToolbar");
    bar = [field mutableCopy];
    bar[@"AXDescription"] = @"Address and search bar";
    bar[@"AXPosition"] = geometry(100,5);
    bar[@"AXValue"] = @"catalog.example";
    toolbar[@"AXChildren"] = @[bar];
    field[@"AXValue"] = @"";
    top = field;
    secondHit = nil;
    document[@"AXChildren"] = @[other,field];
    document[@"AXURL"] = @"https://catalog.example/";
    document[@"AXLoaded"] = @YES;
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
static BDVisibleField *searchPin(void) {
    return [BDVisibleField locate:browser address:NO origin:[NSURL URLWithString:@"https://catalog.example/"]];
}
static BDVisibleField *addressPin(void) {
    return [BDVisibleField locate:browser address:YES origin:nil];
}
static void noActions(void) { assert(!edits && !presses && !focusRequests); }

static void testBrowserChrome(void) {
    setup();
    document[@"AXURL"] = @"chrome://newtab/";
    BDVisibleField *pin = addressPin();
    assert(pin && pin.window == window && !pin.origin && !pin.focused && !pin.allSelected);
    assert(CGPointEqualToPoint(pin.point, CGPointMake(250,20)) && [pin.value isEqual:@"catalog.example"]);
    assert([pin sameTarget:addressPin()] && !searchPin());
    rootApp[@"AXFocusedUIElement"] = bar;
    assert(pin.focused && !pin.allSelected);
    CFRange selection = CFRangeMake(0, [pin.value length]);
    bar[@"AXSelectedTextRange"] = [NSData dataWithBytes:&selection length:sizeof(selection)];
    assert(pin.allSelected);
    selection.location = 1;
    bar[@"AXSelectedTextRange"] = [NSData dataWithBytes:&selection length:sizeof(selection)];
    assert(!pin.allSelected);
    selection.location = 0;
    --selection.length;
    bar[@"AXSelectedTextRange"] = [NSData dataWithBytes:&selection length:sizeof(selection)];
    assert(!pin.allSelected);
    bar[@"AXValue"] = @"https://catalog.example/";
    assert([pin.value isEqual:@"https://catalog.example/"] && ![pin verified:pin.value]);
    document[@"AXURL"] = @"https://catalog.example.evil.example/";
    assert(![pin verified:@"https://catalog.example/"]);
    document[@"AXURL"] = @"https://www.catalog.example/";
    assert(![pin matches:YES] && !pin.value);
    assert([pin verified:@"https://catalog.example/"] && pin.resultCurrent);
    document[@"AXBusy"] = @YES;
    assert(!pin.resultCurrent);
    assert(![pin verified:@"https://catalog.example/"]);
    document[@"AXBusy"] = @NO;
    tabs[@"AXSelectedChildren"] = @[other];
    assert(![pin verified:@"https://catalog.example/"]);
    noActions();

    setup();
    document[@"AXURL"] = @"about:blank";
    bar[@"AXDescription"] = @"Smart Search Field";
    assert(addressPin());
    [bar removeObjectForKey:@"AXDescription"];
    bar[@"AXIdentifier"] = @"WEB_BROWSER_ADDRESS_AND_SEARCH_FIELD";
    assert(addressPin());
    [bar removeObjectForKey:@"AXIdentifier"];
    bar[@"AXDescription"] = @"Address and search bar for passwords";
    field[@"AXDescription"] = @"Address and search bar";
    field[@"AXIdentifier"] = @"WEB_BROWSER_ADDRESS_AND_SEARCH_FIELD";
    assert(!addressPin()); // page cannot impersonate browser chrome
    bar[@"AXDescription"] = @"Address and search bar";
    NSMutableDictionary *duplicate = [bar mutableCopy];
    duplicate[@"AXPosition"] = geometry(100,90);
    secondHit = duplicate;
    [window[@"AXChildren"] objectAtIndex:1][@"AXChildren"] = @[bar,duplicate];
    assert(!addressPin());
    noActions();
}

static void testBlankPage(void) {
    setup();
    [document removeObjectForKey:@"AXURL"];
    [tabs removeObjectForKey:@"AXSelectedChildren"];
    [bar removeObjectForKey:@"AXDescription"];
    bar[@"AXRoleDescription"] = @"Smart Search Field";
    NSMutableDictionary *first = node(@"AXRadioButton"), *second = node(@"AXRadioButton");
    first[@"AXSubrole"] = second[@"AXSubrole"] = @"AXTabButton";
    first[@"AXValue"] = @YES;
    second[@"AXValue"] = @NO;
    second[@"id"] = @7;
    tabs[@"AXTabs"] = @[first,second];
    BDVisibleField *pin = addressPin();
    assert(pin && !pin.origin && [pin matches:YES] && !searchPin());
    urlTimeout = YES;
    assert(![pin matches:NO] && !addressPin());
    urlTimeout = NO;
    second[@"AXValue"] = @YES;
    assert(![pin matches:NO] && !addressPin());
    first[@"AXValue"] = @NO;
    assert(![pin matches:NO] && addressPin());
    tabs[@"AXTabs"] = @[field];
    assert(!addressPin());
    noActions();
}
static void testPinnedField(void) {
    setup();
    assert(![BDVisibleField locate:browser address:NO origin:nil]);
    for (NSString *url in @[@"http://catalog.example/", @"https://catalog.example.evil.com/",
                            @"https://catalog.example:8443/", @"https://user@catalog.example/"])
        assert(![BDVisibleField locate:browser address:NO origin:[NSURL URLWithString:url]]);
    BDVisibleField *pin = searchPin();
    assert(pin && [pin.value isEqual:@""] && [pin.origin.absoluteString isEqual:@"https://catalog.example/"]);
    assert([pin sameTarget:searchPin()] && ![pin sameTarget:addressPin()]);
    assert(!pin.focused);
    rootApp[@"AXFocusedUIElement"] = field;
    field[@"AXValue"] = @"a";
    assert(pin.focused && [pin.value isEqual:@"a"]);
    [field removeObjectForKey:@"AXValue"];
    assert(!pin.value);
    for (int i = 0; i < 18; ++i) {
        setup();
        pin = searchPin();
        assert(pin && [pin matches:YES] && CGPointEqualToPoint(lastHit,pin.point));
        switch (i) {
            case 0: rootApp[@"AXFrontmost"] = @NO; break;
            case 1: rootApp[@"AXFocusedWindow"] = node(@"AXWindow"); break;
            case 2: field[@"PID"] = @(browser + 1); break;
            case 3: field[@"AXEnabled"] = @NO; break;
            case 4: field[@"AXSubrole"] = @"AXSecureTextField"; break;
            case 5: field[@"AXDescription"] = @"Search movies"; break;
            case 6: field[@"AXPosition"] = geometry(100,41); break;
            case 7: document[@"AXURL"] = @"https://catalog.example/path"; break;
            case 8: tabs[@"AXSelectedChildren"] = @[other]; break;
            case 9: covering = other; break; // browser's own hit still says field
            case 10: protectedTimeout = YES; break;
            case 11: backing = 1; break;
            case 12: displayBounds.size.width--; break;
            case 13: secure = YES; break;
            case 14: document[@"AXChildren"] = @[other]; break;
            case 15: window[@"AXChildren"] = @[tabs,node(@"AXWebArea")]; break;
            case 16: delay = .03; break;
            case 17: {
                NSMutableDictionary *replacement = [field mutableCopy];
                replacement[@"id"] = @7;
                document[@"AXChildren"] = @[replacement];
                top = replacement;
                assert(![pin sameTarget:searchPin()]);
                break;
            }
        }
        assert(![pin matches:YES]);
        noActions();
    }
    setup();
    displayBounds = CGRectMake(-1600,-800,1600,800);
    field[@"AXPosition"] = geometry(-1350,-40);
    pin = searchPin();
    assert(pin && [pin matches:YES] && CGPointEqualToPoint(lastHit,CGPointMake(-1200,-25)));
    assert(CGPointEqualToPoint(lastHit,pin.point));
    field[@"AXPosition"] = geometry(-151,-40);
    assert(!searchPin()); // crosses a screen edge
    noActions();
}

static void testEvidence(void) {
    setup();
    BDVisibleField *pin = searchPin();
    field[@"AXValue"] = query;
    document[@"AXTitle"] = @"Search results for books under $40";
    assert(![pin verified:query]);
    document[@"AXURL"] = @"https://catalog.example/find?q=books+under+%2440";
    assert(![pin verified:query]);
    NSMutableDictionary *heading = node(@"AXHeading");
    [heading addEntriesFromDictionary:@{@"AXPosition":geometry(100,150), @"AXSize":geometry(300,30),
                                        @"AXTitle":@"Loading"}];
    document[@"AXChildren"] = @[field,heading];
    resultHit = heading;
    assert(![pin verified:query]);
    heading[@"AXTitle"] = @"Results for books under $400";
    assert(![pin verified:query]);
    heading[@"AXTitle"] = @"Search results for “books under $40”";
    resultHit = other;
    assert(![pin verified:query]);
    resultHit = heading;
    assert([pin verified:query] && pin.resultCurrent);
    tabs[@"AXSelectedChildren"] = @[other];
    assert(!pin.resultCurrent);
    tabs[@"AXSelectedChildren"] = @[node(@"AXRadioButton")];
    assert(![pin verified:@"books under $4"] && !pin.resultCurrent);
    document[@"AXLoaded"] = @NO;
    assert(![pin verified:query]);
    document[@"AXLoaded"] = @YES;
    document[@"AXURL"] = @"https://catalog.example/find?q=books+under+%2440&q=other";
    assert(![pin verified:query]);
    document[@"AXURL"] = @"https://catalog.example/find?tracking=books+under+%2440";
    assert(![pin verified:query]);
    document[@"AXURL"] = @"https://other.example/find?q=books+under+%2440";
    assert(![pin verified:query]);
    document[@"AXURL"] = @"https://catalog.example/";
    pin = searchPin();
    document[@"AXURL"] = @"https://catalog.example/find?q=books+under+%2440";
    assert(![pin verified:query]); // heading predates submission
    noActions();
}

static void testSinglePageResult(void) {
    setup();
    field[@"AXRole"] = @"AXSearchField";
    field[@"AXDescription"] = @"Find products";
    __block BDVisibleField *pin = nil;
    dispatch_queue_t worker = dispatch_queue_create("qa.visible.queries", DISPATCH_QUEUE_SERIAL);
    dispatch_group_t reads = dispatch_group_create();
    dispatch_group_async(reads, worker, ^{
        assert(!NSThread.isMainThread);
        pin = searchPin();
    });
    assert(!dispatch_group_wait(reads, dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC)));
    assert(pin && !pin.resultCurrent);
    NSMutableDictionary *heading = node(@"AXHeading");
    [heading addEntriesFromDictionary:@{@"AXPosition":geometry(100,150), @"AXSize":geometry(300,30),
                                        @"AXTitle":@"Results for green tea"}];
    document[@"AXChildren"] = @[field,heading];
    resultHit = heading;
    assert(![pin verified:@"green tea"]);
    document[@"AXTitle"] = @"Results for green tea";
    assert(![pin verified:@"green tea"]); // two labels, no exact field
    field[@"AXValue"] = @"green tea";
    heading[@"AXTitle"] = @"Loading results for green tea";
    assert(![pin verified:@"green tea"]);
    heading[@"AXTitle"] = document[@"AXTitle"];
    dispatch_group_async(reads, worker, ^{
        assert(!NSThread.isMainThread && [pin verified:@"green tea"]);
    });
    assert(!dispatch_group_wait(reads, dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC)));
    assert(pin.resultCurrent);
    field[@"AXValue"] = @"other";
    assert(!pin.resultCurrent);
    field[@"AXValue"] = @"green tea";
    heading[@"AXTitle"] = @"Other results";
    assert(!pin.resultCurrent);
    heading[@"AXTitle"] = document[@"AXTitle"];
    window[@"AXChildren"] = @[tabs, node(@"AXWebArea")];
    assert(!pin.resultCurrent);
    noActions();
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
        testBrowserChrome();
        testBlankPage();
        testPinnedField();
        testEvidence();
        testSinglePageResult();
        puts("PASS  Visible browser AX • read-only chrome, stale bindings, exact selection, hit and rendered results");
        puts("PASS  Local browser AX search, handoff, stale target, protected fields and scoped Return");
    }
}
