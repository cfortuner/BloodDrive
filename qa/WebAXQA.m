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
static BOOL trusted, secure, protectedTimeout;
static id top, secondHit, resultHit, covering;
static NSMutableDictionary *bar, *systemRoot;
static CGRect displayBounds;
static size_t backing;
static CGPoint lastHit;
static double delay;
static BOOL urlTimeout;
static int roleReads;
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
#define NSProcessInfo TestClock
#define AXIsProcessTrusted() trusted
#define IsSecureEventInputEnabled() secure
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
#define AXUIElementCopyElementAtPosition testHit
#define AXValueGetTypeID CFDataGetTypeID
#define AXValueGetValue(v,type,out) testValue(v,type,out)
#import "../mac/WebAX.m"

static BDWebPage *snapshot(BOOL search) {
    return readPage(browser, search, NO, ^BOOL{ return NO; });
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
    trusted = YES;
    protectedTimeout = secure = NO;
    now = 100;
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
static BDVisibleField *searchPin(void) {
    return [BDVisibleField locate:browser address:NO origin:[NSURL URLWithString:@"https://catalog.example/"]];
}
static BDVisibleField *addressPin(void) {
    return [BDVisibleField locate:browser address:YES origin:nil];
}

static void testFocus(void) {
    BDWebPage *page = setup();
    assert(page.loaded && !page.humanCheck && page.window == window && page.document == document);
    assert(page.tab == [tabs[@"AXSelectedChildren"] firstObject] && page.searchField == field);
    BDVisibleField *pin = searchPin();
    assert(pin);
    rootApp[@"AXFocusedUIElement"] = document;
    assert(!pin.focused);
    [rootApp removeObjectForKey:@"AXFocusedUIElement"];
    assert(!pin.focused);
    rootApp[@"AXFocusedUIElement"] = field;
    assert(pin.focused);
    rootApp[@"AXFocusedUIElement"] = other;
    assert(!pin.focused);
    trusted = NO;
    assert(![pin matches:YES] && !searchPin() && !addressPin());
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
    assert(!searchPin());
    field[@"AXPlaceholderValue"] = @"Search";
    field[@"AXSubrole"] = @"AXSearchField";
    for (NSString *wrong in @[@"Search or type a URL", @"Email address", @"Send message",
                              @"Recipient", @"Search or start a chat", @"Password", @"Add a comment"]) {
        field[@"AXDescription"] = wrong;
        assert(!snapshot(YES).searchField);
    }
}
static void testScope(void) {
    setup();
    assert(!snapshot(NO).searchField);
    document[@"AXChildren"] = @[];
    assert(!searchPin()); // ignore omnibox
    // Real AX elements have object identity independent of matching attributes.
    NSMutableDictionary *duplicate = [field mutableCopy];
    duplicate[@"id"] = @2;
    document[@"AXChildren"] = @[field, duplicate];
    BDWebPage *page = snapshot(YES);
    assert(page.searchField == field && !page.ambiguous); // only one visible
    duplicate[@"AXPosition"] = geometry(100,90);
    secondHit = duplicate;
    assert(snapshot(YES).ambiguous && !searchPin());
    NSMutableDictionary *iframe = node(@"AXWebArea");
    iframe[@"AXChildren"] = @[field];
    document[@"AXChildren"] = @[iframe];
    assert(!snapshot(YES).searchField);
    window[@"AXChildren"] = @[document, node(@"AXWebArea")];
    assert(!snapshot(YES)); // split view
    setup();
    field[@"AXSubrole"] = @"AXSecureTextField";
    assert(snapshot(YES).humanCheck && !searchPin());
    setup();
    field[@"AXProtectedContent"] = @YES;
    assert(!snapshot(YES).searchField && !searchPin());
    setup();
    protectedTimeout = YES;
    assert(!searchPin());
    protectedTimeout = NO;
    field[@"AXDescription"] = @"Send message";
    assert(!snapshot(YES).searchField && !searchPin());
    field[@"AXDescription"] = @"Search books";
    field[@"AXSubrole"] = @"AXSearchField";
    assert(searchPin());
    document[@"AXLoaded"] = @NO;
    assert(!searchPin());
    document[@"AXLoaded"] = @YES;
    document[@"AXTitle"] = @"Robot check";
    assert(!searchPin());
    document[@"AXTitle"] = @"Library";
    NSMutableDictionary *heading = node(@"AXStaticText");
    heading[@"AXValue"] = @"Please verify you are human";
    document[@"AXChildren"] = @[heading,field];
    assert(!searchPin());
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
    assert(!searchPin());
    NSMutableDictionary *box = node(@"AXCheckBox");
    box[@"AXDescription"] = @"I am human";
    document[@"AXChildren"] = @[field,box];
    assert(snapshot(NO).humanCheck);
    assert(!searchPin());
    [box removeObjectForKey:@"AXDescription"];
    box[@"AXTitle"] = @"I’m human";
    assert(snapshot(YES).humanCheck);
    document[@"AXChildren"] = @[other,field];
    document[@"AXTitle"] = @"Sign in";
    assert(snapshot(YES).humanCheck);
}
static void testLargeTrees(void) {
    setup();
    NSMutableArray *items = [NSMutableArray array];
    for (int i = 0; i < 500; ++i) [items addObject:node(@"AXLink")];
    items[71] = field;
    document[@"AXChildren"] = items;
    // An incomplete document could hide a second search field. Refuse it.
    assert(!searchPin());
    document[@"AXChildren"] = [items subarrayWithRange:NSMakeRange(0, BDWebTraversalLimit)];
    roleReads = 0;
    assert(snapshot(YES).searchField == field && roleReads < 260);
    roleReads = 0;
    assert(!readPage(browser, YES, NO, ^BOOL{ return roleReads >= 12; }));
    assert(roleReads == 12);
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
    assert([pin.resultIdentity isEqual:searchPin().pageIdentity] && !pin.resultDraft);
    document[@"AXBusy"] = @YES;
    assert(!pin.resultCurrent);
    assert(![pin verified:@"https://catalog.example/"]);
    document[@"AXBusy"] = @NO;
    tabs[@"AXSelectedChildren"] = @[other];
    assert(![pin verified:@"https://catalog.example/"]);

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
    for (int i = 0; i < 22; ++i) {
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
            case 17: document[@"AXBusy"] = @YES; break;
            case 18: document[@"AXTitle"] = @"Verify you are human"; break;
            case 19: field[@"AXTitle"] = @"Send message"; break;
            case 20: field[@"AXPlaceholderValue"] = @"Verification code"; break;
            case 21: {
                NSMutableDictionary *replacement = [field mutableCopy];
                replacement[@"id"] = @7;
                document[@"AXChildren"] = @[replacement];
                top = replacement;
                assert(![pin sameTarget:searchPin()]);
                break;
            }
        }
        assert(![pin matches:YES]);
    }
    setup();
    displayBounds = CGRectMake(-1600,-800,1600,800);
    field[@"AXPosition"] = geometry(-1350,-40);
    pin = searchPin();
    assert(pin && [pin matches:YES] && CGPointEqualToPoint(lastHit,CGPointMake(-1200,-25)));
    assert(CGPointEqualToPoint(lastHit,pin.point));
    field[@"AXPosition"] = geometry(-151,-40);
    assert(!searchPin()); // crosses a screen edge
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
    assert([pin.resultDraft sameTarget:searchPin()] && [pin.resultIdentity isEqual:pin.pageIdentity]);
    field[@"AXValue"] = @"other";
    assert(!pin.resultCurrent);
    field[@"AXValue"] = @"green tea";
    heading[@"AXTitle"] = @"Other results";
    assert(!pin.resultCurrent);
    heading[@"AXTitle"] = document[@"AXTitle"];
    window[@"AXChildren"] = @[tabs, node(@"AXWebArea")];
    assert(!pin.resultCurrent);
}

static void testResultsDocument(void) {
    setup();
    BDVisibleField *original = searchPin();
    assert(original && !original.resultIdentity && !original.resultDraft);
    field[@"AXValue"] = query;
    // Real navigation can replace both the document and its search element.
    document = [document mutableCopy];
    document[@"AXURL"] = @"https://catalog.example/find?q=books+under+%2440";
    document[@"AXTitle"] = @"Books";
    field = [field mutableCopy];
    field[@"id"] = @42;
    top = field;
    NSMutableDictionary *heading = node(@"AXHeading");
    [heading addEntriesFromDictionary:@{@"AXPosition":geometry(100,150), @"AXSize":geometry(300,30),
                                        @"AXTitle":@"Results for books under $40"}];
    resultHit = heading;
    document[@"AXChildren"] = @[field,heading];
    window[@"AXChildren"] = @[tabs,document];
    assert([original verified:query] && original.resultCurrent);
    BDVisibleField *current = searchPin();
    assert(![original sameTarget:current] && ![original.pageIdentity isEqual:current.pageIdentity]);
    assert([original.resultIdentity isEqual:current.pageIdentity]);
    assert([original.resultDraft sameTarget:current] && [current.value isEqual:query]);

    field[@"AXValue"] = @"a new draft";
    assert([original verified:query] && original.resultCurrent && !original.resultDraft);
    field[@"AXValue"] = query;
    assert(!original.resultDraft);
    [field removeObjectForKey:@"AXValue"];
    assert([original verified:query] && original.resultCurrent && !original.resultDraft);
    document[@"AXChildren"] = @[heading];
    assert([original verified:query] && original.resultCurrent && !original.resultDraft);
    document[@"AXChildren"] = @[field,heading];
    field[@"AXValue"] = query;
    assert([original verified:query] && original.resultDraft);
    // Give the replacement a distinct AX identity while leaving the text,
    // metadata, URL, document, tab and position unchanged.
    field = [field mutableCopy];
    field[@"id"] = @44;
    top = field;
    document[@"AXChildren"] = @[field,heading];
    assert(![original.resultDraft sameTarget:searchPin()]);
    tabs[@"AXSelectedChildren"] = @[other];
    assert(![original.resultIdentity isEqual:searchPin().pageIdentity] && !original.resultCurrent);
    assert(![original verified:query] && !original.resultIdentity && !original.resultDraft);
}

int main(void) {
    @autoreleasepool {
        testFocus();
        testNames();
        testScope();
        testHandoffs();
        testLargeTrees();
        testBrowserChrome();
        testBlankPage();
        testPinnedField();
        testEvidence();
        testSinglePageResult();
        testResultsDocument();
        puts("PASS  Verified results rebind only an exact query echo in the same tab");
        puts("PASS  Visible browser AX • read-only chrome, stale bindings, exact selection, hit and rendered results");
        puts("PASS  Bounded browser AX traversal, cancellation, protected fields and manual handoff");
    }
}
