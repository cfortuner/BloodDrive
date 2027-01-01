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
static NSMutableDictionary *rootApp, *window, *field, *toolbar, *other, *systemRoot;
static NSMapTable *parents;
static BOOL trusted, secure, protectedTimeout, countChanges;
static id appHit, systemHit;
static int countReads;
static CGRect displayBounds;
static NSTimeInterval now, delay;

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
    // Classification may inspect counts, never an address or selection.
    assert(![name isEqual:@"AXValue"] && ![name isEqual:@"AXSelectedText"]);
    if (protectedTimeout && [name isEqual:@"AXProtectedContent"]) return kAXErrorCannotComplete;
    id value = [name isEqual:@"AXParent"] ? [parents objectForKey:d] : d[name];
    if ([name isEqual:@"AXNumberOfCharacters"] && ++countReads > 1 && countChanges) value = @12;
    if (!value) return kAXErrorAttributeUnsupported;
    *out = CFBridgingRetain(value);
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
    assert(CFEqual(key, kAXChildrenAttribute) && index == 0 && n > 0 && n <= 240);
    NSArray *rows = ((__bridge NSDictionary *)node)[@"AXChildren"];
    if (!rows) return kAXErrorNoValue;
    *out = (CFArrayRef)CFBridgingRetain([rows subarrayWithRange:NSMakeRange(0, MIN(rows.count, (NSUInteger)n))]);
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
    assert(x == 250 && y == 20);
    id candidate = (__bridge id)node == systemRoot ? systemHit : appHit;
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
#define AXUIElementGetPid fakePID
#define AXUIElementCopyAttributeValue fakeAttr
#define AXUIElementCopyMultipleAttributeValues multiple
#define AXUIElementCopyAttributeValues children
#define AXUIElementIsAttributeSettable settable
#define AXUIElementCopyElementAtPosition testHit
#define AXValueGetTypeID CFDataGetTypeID
#define AXValueGetValue(v,type,out) testValue(v,type,out)
#import "../mac/WebAX.m"

static NSData *geometry(CGFloat x, CGFloat y) {
    CGPoint p = CGPointMake(x,y);
    return [NSData dataWithBytes:&p length:sizeof(p)];
}
static NSMutableDictionary *node(NSString *role) {
    return [@{@"PID":@(browser), @"AXRole":role} mutableCopy];
}
static void attach(NSMutableDictionary *child, NSMutableDictionary *parent) {
    [parents setObject:parent forKey:child];
    parent[@"AXChildren"] = @[child];
}
static void setup(void) {
    browser = getpid() + 1;
    trusted = YES;
    secure = protectedTimeout = countChanges = NO;
    countReads = 0;
    now = 100;
    delay = 0;
    displayBounds = CGRectMake(0,0,1200,800);
    parents = [NSMapTable mapTableWithKeyOptions:NSPointerFunctionsObjectPointerPersonality
                                   valueOptions:NSPointerFunctionsStrongMemory];
    rootApp = node(@"AXApplication");
    rootApp[@"AXFrontmost"] = @YES;
    systemRoot = node(@"AXSystemWide");
    other = node(@"AXButton");
    window = node(@"AXWindow");
    toolbar = node(@"AXToolbar");
    field = node(@"AXTextField");
    [field addEntriesFromDictionary:@{@"AXDescription":@"Address and search bar", @"AXEnabled":@YES,
        @"editable":@YES, @"AXPosition":geometry(100,5), @"AXSize":geometry(300,30), @"AXNumberOfCharacters":@0}];
    rootApp[@"AXFocusedWindow"] = window;
    rootApp[@"AXFocusedUIElement"] = field;
    appHit = systemHit = field;
    attach(field, toolbar);
    attach(toolbar, window);
}
static void selectRange(CFIndex start, CFIndex length) {
    CFRange range = CFRangeMake(start, length);
    field[@"AXSelectedTextRange"] = [NSData dataWithBytes:&range length:sizeof(range)];
}
static BOOL omnibox(BOOL initial) {
    return bd_web_omnibox_field(field,window,browser,initial);
}

static void testSelection(void) {
    setup();
    assert(omnibox(YES) && omnibox(NO));
    assert(bd_web_search_field(field,window,browser,YES));
    assert(!bd_web_search_field(field,window,browser,NO));
    field[@"AXNumberOfCharacters"] = @11;
    assert(!omnibox(YES) && omnibox(NO));
    selectRange(1,10);
    assert(!omnibox(YES));
    selectRange(0,10);
    assert(!omnibox(YES));
    selectRange(0,12);
    assert(!omnibox(YES));
    selectRange(0,11);
    assert(omnibox(YES));
    countReads = 0;
    countChanges = YES;
    assert(!omnibox(YES));
    countChanges = NO;
    for (id invalid in @[@(-1), @0.5, @NO, @"11"]) {
        field[@"AXNumberOfCharacters"] = invalid;
        assert(!omnibox(YES));
    }
    [field removeObjectForKey:@"AXNumberOfCharacters"];
    assert(!omnibox(YES) && omnibox(NO));
}

static void testChrome(void) {
    setup();
    [field removeObjectForKey:@"AXDescription"];
    assert(!omnibox(NO));
    field[@"AXRoleDescription"] = @"Smart Search Field";
    assert(omnibox(YES));
    [field removeObjectForKey:@"AXRoleDescription"];
    for (NSString *identifier in @[@"WEB_BROWSER_ADDRESS_AND_SEARCH_FIELD", @"Omnibox", @"AddressAndSearchField"]) {
        field[@"AXIdentifier"] = identifier;
        assert(omnibox(YES));
    }
    for (NSString *label in @[@"Password", @"Email", @"Verification code", @"Enter your passcode"]) {
        field[@"AXTitle"] = label;
        assert(!omnibox(NO));
    }
    [field removeObjectForKey:@"AXTitle"];
    NSMutableDictionary *group = node(@"AXGroup");
    attach(toolbar, group);
    attach(group,window);
    assert(omnibox(YES));
    // Even a real toolbar role and identifier are insufficient inside HTML.
    for (NSString *role in @[@"AXWebArea", @"AXSheet", @"AXDialog", @"AXWindow", @"AXPopover"]) {
        group[@"AXRole"] = role;
        assert(!omnibox(YES) && !omnibox(NO));
        assert(!bd_web_search_field(field,window,browser,YES));
    }
}

static void testDenials(void) {
    for (int i = 0; i < 22; ++i) {
        setup();
        switch (i) {
            case 0: rootApp[@"AXFrontmost"] = @NO; break;
            case 1: rootApp[@"AXFocusedWindow"] = other; break;
            case 2: rootApp[@"AXFocusedUIElement"] = other; break;
            case 3: field[@"PID"] = @(browser + 1); break;
            case 4: field[@"AXEnabled"] = @NO; break;
            case 5: field[@"AXProtectedContent"] = @YES; break;
            case 6: field[@"AXSubrole"] = @"AXSecureTextField"; break;
            case 7: secure = YES; break;
            case 8: trusted = NO; break;
            case 9: protectedTimeout = YES; break;
            case 10: toolbar[@"AXChildren"] = @[other]; break;
            case 11: toolbar[@"AXRole"] = @"AXGroup"; break;
            case 12: toolbar[@"PID"] = @(browser + 1); break;
            case 13: appHit = other; break;
            case 14: systemHit = other; break;
            case 15: field[@"editable"] = @NO; break;
            case 16: displayBounds.size.width = 300; break;
            case 17: field[@"AXRole"] = @"AXTextArea"; break;
            case 18: window[@"AXModal"] = @YES; break;
            case 19: window[@"AXSubrole"] = @"AXDialog"; break;
            case 20: delay = .03; break;
            case 21: [parents removeObjectForKey:toolbar]; break;
        }
        assert(!omnibox(YES) && !omnibox(NO));
    }
}

static void testSearch(void) {
    setup();
    NSMutableDictionary *document = node(@"AXWebArea");
    NSMutableDictionary *region = node(@"AXGroup");
    attach(field,region);
    attach(region,document);
    attach(document,window);
    assert(!omnibox(YES) && !bd_web_search_field(field,window,browser,YES));
    for (NSString *label in @[@"Search", @"Search books", @"Search…", @"Type to search", @"Site search"]) {
        field[@"AXDescription"] = label;
        assert(bd_web_search_field(field,window,browser,YES) && !omnibox(NO));
    }
    field[@"AXDescription"] = @"What are you looking for?";
    assert(!bd_web_search_field(field,window,browser,YES));
    region[@"AXSubrole"] = @"AXLandmarkSearch";
    assert(bd_web_search_field(field,window,browser,YES));
    field[@"AXSubrole"] = @"AXSearchField";
    field[@"AXPlaceholderValue"] = @"Search";
    for (NSString *otherPurpose in @[@"Search or type a URL", @"Email address", @"Send message",
                                     @"Recipient", @"Search or start a chat", @"Password", @"Add a comment"]) {
        field[@"AXDescription"] = otherPurpose;
        assert(!bd_web_search_field(field,window,browser,YES));
    }
    field[@"AXDescription"] = @"Search";
    assert(bd_web_search_field(field,window,browser,YES));
    field[@"AXProtectedContent"] = @YES;
    assert(!bd_web_search_field(field,window,browser,YES));
}

int main(void) {
    @autoreleasepool {
        testSelection();
        testChrome();
        testDenials();
        testSearch();
        puts("PASS  Focused browser toolbar, initial selection, protected surfaces and page impersonation");
        puts("PASS  Reviewed search field classification without reading field contents");
    }
}
