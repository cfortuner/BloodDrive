// Synthetic, manually stepped callbacks, no web, apps, or AX access.
#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#import <assert.h>
#import "../mac/WebAX.h"
#import "../mac/Discovery.h"
#ifdef NDEBUG
#error "Browser QA must run with assertions"
#endif

@interface TestApp : NSObject
@property pid_t processIdentifier;
@property BOOL terminated, hidden;
@property NSURL *bundleURL;
@end
@implementation TestApp @end

@interface TestConfig : NSObject
@property BOOL createsNewApplicationInstance, allowsRunningApplicationSubstitution, promptsUserIfNeeded;
@end
@implementation TestConfig
+ (instancetype)configuration { return [TestConfig new]; }
@end
@interface TestWorkspace : NSObject
@property TestApp *frontmostApplication;
@property id keyWindow;
@property NSArray<NSURL *> *handlers;
@end
static TestWorkspace *workspace;
static void (^launched)(TestApp *, NSError *);
static NSURL *opened, *usedHandler;
static int opens;
@implementation TestWorkspace
+ (TestWorkspace *)sharedWorkspace { return workspace; }
- (NSURL *)URLForApplicationToOpenURL:(NSURL *)url {
    assert([url.scheme isEqual:@"https"]);
    return self.handlers.firstObject;
}
- (NSArray<NSURL *> *)URLsForApplicationsToOpenURL:(NSURL *)url {
    assert([url.scheme isEqual:@"https"]);
    return self.handlers;
}
- (void)openURLs:(NSArray<NSURL *> *)urls withApplicationAtURL:(NSURL *)app configuration:(TestConfig *)config
        completionHandler:(void (^)(TestApp *, NSError *))handler {
    assert(!config.createsNewApplicationInstance && !config.promptsUserIfNeeded &&
           !config.allowsRunningApplicationSubstitution && urls.count == 1);
    opened = urls.firstObject;
    usedHandler = app;
    launched = handler;
    ++opens;
}
@end

#define NSWorkspace TestWorkspace
#define NSWorkspaceOpenConfiguration TestConfig
#define NSRunningApplication TestApp
#define NSApp workspace
#define AXIsProcessTrusted() trusted
static NSMutableArray<dispatch_block_t> *callbacks;
#define dispatch_async(queue, ...) [callbacks addObject:[(__VA_ARGS__) copy]]
static void drain(void) {
    while (callbacks.count) {
        dispatch_block_t block = callbacks.firstObject;
        [callbacks removeObjectAtIndex:0];
        block();
    }
}
static BOOL trusted;
static double clockMS;
static TestApp *target, *client, *other;
static id appWindow;
static BDWebPage *tree, *filled;
static NSString *typed, *submitted;
static int fills, submissions, reads, fillStatus, submitStatus;
static BOOL (^readCancelled)(void);
static int discoveries, discoveryStatus, startStatus = 1;
static NSURL *source, *result;
static NSString *searchText;
static BOOL changeOnResult;
int32_t bd_discovery_start(NSURL *url, NSString *value) {
    assert(!source && !searchText && !result && !discoveryStatus);
    assert(!trusted && target == workspace.frontmostApplication);
    ++discoveries;
    source = url;
    searchText = value;
    return discoveryStatus = startStatus;
}
int32_t bd_discovery_status(void) { assert(source); return discoveryStatus; }
NSURL *bd_discovery_result(void) {
    assert(discoveryStatus == 2);
    if (changeOnResult) workspace.frontmostApplication = other;
    return result;
}
void bd_discovery_reset(void) {
    source = result = nil;
    searchText = nil;
    discoveryStatus = 0;
}
double bd_now(void) { return clockMS; }
TestApp *bd_app_target(void) { return target; }
id bd_app_window(void) { return appWindow; }
void bd_app_adopt(TestApp *app) { target = app; }
@implementation BDWebPage @end
id bd_web_window(pid_t pid) { assert(pid == client.processIdentifier); return @"window"; }
BDWebPage *bd_web_page(pid_t pid, BOOL inspectSearch, BOOL (^cancelled)(void)) {
    assert(pid == client.processIdentifier);
    assert(!cancelled());
    readCancelled = cancelled;
    ++reads;
    if (inspectSearch) filled = nil;
    return tree;
}
int32_t bd_web_fill(pid_t pid, BDWebPage *page, NSString *value) {
    assert(pid == client.processIdentifier && page == tree && tree.loaded && !tree.humanCheck);
    if (fillStatus != 2) return fillStatus;
    ++fills;
    typed = value;
    filled = page;
    return 2;
}
int32_t bd_web_submit(pid_t pid, BDWebPage *page, NSString *value) {
    assert(pid == client.processIdentifier && page == filled && [typed isEqual:value]);
    if (submitStatus != 2) return submitStatus;
    ++submissions;
    submitted = value;
    return 2;
}

#define BD_BROWSER_COMPARISON
#import "../mac/Browser.m"

static void visibleOnly(void) {
    const uint8_t *url = (const uint8_t *)"https://shop.example";
    const uint8_t *text = (const uint8_t *)"books";
    assert(bd_web_open(url, 20) < 0);
    assert(bd_web_search(text, 5) < 0);
    assert(bd_web_route((const uint8_t *)"/search", 7, (const uint8_t *)"q", 1, text, 5) < 0);
    assert(bd_web_state() < 0);
    bd_web_reset();
    assert(!opens && !reads && !fills && !submissions && !discoveries && !callbacks.count);
    puts("PASS  Production browser ports refuse direct delivery and submit no work (offline)");
}

static void page(NSString *url) {
    tree = [BDWebPage new];
    tree.url = [NSURL URLWithString:url];
    tree.window = @"window";
    tree.tab = @"tab";
    tree.document = @"document";
    tree.title = @"Catalog";
    tree.loaded = YES;
}

static int32_t openSite(NSString *url) {
    return comparison_open((const uint8_t *)url.UTF8String, strlen(url.UTF8String));
}
static int32_t search(NSString *value) {
    return comparison_search((const uint8_t *)value.UTF8String, strlen(value.UTF8String));
}
static int32_t route(NSString *path, NSString *name, NSString *text) {
    return comparison_route((const uint8_t *)path.UTF8String, [path lengthOfBytesUsingEncoding:NSUTF8StringEncoding],
                        (const uint8_t *)name.UTF8String, [name lengthOfBytesUsingEncoding:NSUTF8StringEncoding],
                        (const uint8_t *)text.UTF8String, [text lengthOfBytesUsingEncoding:NSUTF8StringEncoding]);
}
static int32_t poll(void) {
    clockMS += 300;
    drain();
    return comparison_state();
}
static void begin(void) {
    comparison_reset();
    trusted = YES;
    fillStatus = submitStatus = 2;
    target = workspace.frontmostApplication = client;
    appWindow = @"window";
    page(@"https://www.shop.example/");
    assert(openSite(@"https://shop.example") == Pending);
    assert([opened.host isEqual:@"shop.example"] && [usedHandler isEqual:client.bundleURL]);
    launched(client, nil);
    assert(poll() == Pending);
}
static void settled(void) { assert(poll() == Pending && poll() == Pending && poll() == Verified); }
static void ready(void) { begin(); settled(); }
static void rejectedTargets(void) {
    for (NSString *bad in @[@"", @"file:///tmp/message", @"javascript:go()", @"http://shop.example/",
              @"https://secret@shop.example", @"https://shop.example:8000", @"https://shop.example/a/../b",
              @"https://shop.example?q=value", @"https://foo%2eexample", @"https://evil.example\n"]) {
        assert(openSite(bad) == Invalid);
    }
    assert(!opens);
    target = client;
    workspace.frontmostApplication = other;
    assert(openSite(@"https://shop.example") == Changed && !opens);
    workspace.frontmostApplication = client;
    trusted = YES;
    appWindow = @"different";
    assert(openSite(@"https://shop.example") == Changed && !opens);
    target = nil;
    assert(openSite(@"https://shop.example") == Pending && [usedHandler isEqual:other.bundleURL]);
    comparison_reset();
    launched(other, nil);
    assert(poll() == Missing && !reads && !target);
    begin();
    trusted = NO;
    assert(poll() == Denied && !fills);
    begin();
    tree.window = @"new";
    assert(poll() == Changed);
    begin();
    page(@"https://shop.example.evil.example");
    assert(poll() == Pending);
    clockMS += 20000;
    assert(poll() == Unverified);
    assert(!fills && !submissions);
}
static void steering(void) {
    begin();
    tree.humanCheck = YES;
    assert(poll() == Handoff);
    clockMS += 90000;
    page(@"https://www.shop.example/");
    assert(poll() == Pending);
    settled();
    assert(search(@"shoes") == Pending && poll() == Pending);
    // A queued observation for the old utterance cannot trigger a stale fill.
    assert(search(@"running shoes under $100") == Pending);
    assert(poll() == Pending && !fills);
    assert(poll() == Pending && fills == 1 && [typed isEqual:@"running shoes under $100"]);
    assert(!submissions && poll() == Pending && submissions == 1 && [submitted isEqual:typed]);
    // Old page, no proof of success.
    assert(poll() == Pending && poll() == Pending);
    page(@"https://www.shop.example/search?term=running+shoes+under+%24100");
    tree.document = @"results";
    assert(poll() == Pending && poll() == Verified);
    assert(search(@"boots") == Pending && poll() == Pending && poll() == Pending);
    assert(fills == 2 && [typed isEqual:@"boots"]);
    comparison_reset();
    comparison_reset();
    assert(poll() == Missing && submissions == 1);
    ready();
    assert(search(@"winter") == Pending && poll() == Pending && poll() == Pending);
    assert(search(@"summer") == Pending && poll() == Pending && poll() == Pending);
    assert(poll() == Pending && submissions == 2 && [submitted isEqual:@"summer"]);
    // A correction after Return waits for a verified destination before editing.
    assert(search(@"autumn") == Pending);
    page(@"https://www.shop.example/?q=summer");
    assert(poll() == Pending && poll() == Pending);
    assert(poll() == Pending && poll() == Pending && [typed isEqual:@"autumn"]);
    assert(poll() == Pending && submissions == 3);
    page(@"https://www.shop.example/?q=autumn");
    tree.humanCheck = YES;
    assert(poll() == Pending && poll() == Handoff);
    tree.humanCheck = NO;
    assert(poll() == Pending && poll() == Verified && submissions == 3);
}
static void safety(void) {
    int old = submissions;
    ready();
    assert(search(@"snow\nboots") == Invalid);
    ready();
    assert(search(@"boots") == Pending);
    page(@"https://www.shop.example/");
    tree.tab = @"new tab";
    assert(poll() == Pending && poll() == Changed);
    ready();
    assert(search(@"boots") == Pending);
    page(@"https://www.shop.example/different");
    assert(poll() == Pending && poll() == Changed);
    ready();
    assert(search(@"boots") == Pending && poll() == Pending && poll() == Pending);
    workspace.frontmostApplication = other;
    assert(poll() == Changed);
    ready();
    assert(search(@"boots") == Pending && poll() == Pending);
    fillStatus = -6;
    assert(poll() == -6);
    ready();
    assert(search(@"boots") == Pending && poll() == Pending);
    int queued = reads;
    comparison_reset();
    assert(poll() == Missing && submissions == old && reads == queued);
    ready();
    assert(search(@"boots") == Pending && poll() == Pending && poll() == Pending && poll() == Pending);
    page(@"https://www.shop.example/?q=other");
    assert(poll() == Pending && poll() == Pending);
    clockMS += 20000;
    assert(poll() == Unverified && submissions == old + 1);
    ready();
    assert(search(@"boots") == Pending);
    tree.humanCheck = YES;
    assert(poll() == Pending && poll() == Handoff);
    page(@"https://www.shop.example/");
    tree.document = @"refreshed";
    workspace.keyWindow = @"typing";
    int prior = fills;
    assert(poll() == Pending && poll() == Pending && fills == prior);
    workspace.keyWindow = nil;
    assert(poll() == Pending && poll() == Pending && fills == prior + 1);
    comparison_reset();
    ready();
    assert(search(@"boots") == Pending);
    tree.humanCheck = YES;
    assert(poll() == Pending && poll() == Handoff);
    page(@"https://www.shop.example/");
    tree.tab = @"replaced";
    assert(poll() == Pending && poll() == Changed && fills == prior + 1);
}

static void delayedField(void) {
    int old = submissions, prior = fills;
    ready();
    assert(search(@"coats") == Pending);
    fillStatus = Missing;
    assert(poll() == Pending && poll() == Pending && fills == prior);
    fillStatus = Handoff;
    assert(poll() == Pending && poll() == Handoff && fills == prior);
    fillStatus = Verified;
    assert(poll() == Pending && poll() == Pending && fills == prior + 1);
    submitStatus = Handoff;
    assert(poll() == Handoff && submissions == old);
    submitStatus = Verified;
    page(@"https://www.shop.example/");
    tree.document = @"refreshed";
    assert(search(@"raincoats") == Pending);
    assert(poll() == Pending && poll() == Pending && fills == prior + 2);
    assert(poll() == Pending && submissions == old + 1 && [submitted isEqual:@"raincoats"]);
    page(@"https://www.shop.example/search");
    tree.title = @"Raincoats — catalog";
    assert(poll() == Pending && poll() == Verified);
    ready();
    assert(search(@"coats") == Pending);
    fillStatus = Missing;
    assert(poll() == Pending && poll() == Pending);
    clockMS += 2600;
    assert(poll() == Pending && poll() == Missing && submissions == old + 1);
}

static void delayedFocus(void) {
    int old = submissions, prior = fills;
    ready();
    assert(search(@"gloves") == Pending && poll() == Pending);
    drain();
    assert(!readCancelled());
    assert(search(@"red gloves") == Pending && readCancelled());
    fillStatus = Pending;
    assert(poll() == Pending && poll() == Pending && fills == prior);
    int count = reads;
    assert(poll() == Pending && reads == count && fills == prior);
    assert(search(@"blue gloves") == Pending && readCancelled());
    assert(poll() == Pending && poll() == Pending && fills == prior);
    fillStatus = Verified;
    assert(poll() == Pending && fills == prior + 1 && [typed isEqual:@"blue gloves"]);
    assert(poll() == Pending && submissions == old + 1 && [submitted isEqual:@"blue gloves"]);
    ready();
    fillStatus = Pending;
    assert(search(@"scarf") == Pending && poll() == Pending && poll() == Pending);
    comparison_reset();
    fillStatus = Verified;
    assert(poll() == Missing && fills == prior + 1 && submissions == old + 1);
}

static void evidence(void) {
    begin();
    assert(poll() == Pending);
    page(@"https://www.shop.example/");
    tree.tab = @"same URL, different tab";
    assert(poll() == Pending && poll() == Changed);

    begin();
    page(@"https://www.shop.example/?previous=coats");
    settled();
    assert(search(@"coats") == Pending && poll() == Pending && poll() == Pending && poll() == Pending);
    page(@"https://www.shop.example/?previous=coats&tracking=1");
    tree.title = @"Raincoats";
    assert(poll() == Pending && poll() == Pending);
    tree.title = @"Catalog · “COATS”";
    assert(poll() == Pending && poll() == Verified);
    assert(search(@"c++ book") == Pending && poll() == Pending && poll() == Pending && poll() == Pending);
    page(@"https://www.shop.example/?term=c%2B%2B+book");
    // A fast result can be observed well before a quarter-second has elapsed.
    clockMS += 80;
    assert(comparison_state() == Pending);
    drain();
    assert(comparison_state() == Verified);
}

static void deliverHomepage(NSString *url) {
    trusted = NO;
    target = workspace.frontmostApplication = client;
    assert(openSite(url) == Pending && poll() == Pending);
    assert([opened.absoluteString isEqual:url] && [usedHandler isEqual:client.bundleURL]);
    launched(client, nil);
    assert(poll() == 5 && target == client && poll() == 5);
}

static void withoutAX(void) { deliverHomepage(@"https://shop.example"); }

static void discovered(NSString *url) {
    assert(source && searchText);
    result = [NSURL URLWithString:url];
    discoveryStatus = 2;
}

static void launchOnly(void) {
    int axReads = reads, edits = fills, sent = submissions;
    withoutAX();
    clockMS += 60000;
    assert(poll() == 5 && !discoveries);
    int count = opens;
    assert(search(@"boots") == Pending && poll() == Pending);
    discovered(@"https://shop.example/results?q=boots");
    assert(search(@"c++ book") == Pending && discoveries == 2 && !result);
    assert([source.absoluteString isEqual:@"https://shop.example"] && [searchText isEqual:@"c++ book"]);
    workspace.keyWindow = @"typing";
    discovered(@"https://www.shop.example/results?q=c%2B%2B%20book");
    assert(poll() == Pending && opens == count);
    workspace.keyWindow = nil;
    assert(poll() == Pending && opens == ++count && !source);
    assert([opened.absoluteString isEqual:@"https://www.shop.example/results?q=c%2B%2B%20book"]);
    assert([usedHandler isEqual:client.bundleURL] && poll() == Pending && opens == count);
    // Polling can be paused after dispatch, including while the callback runs.
    launched(client,nil);
    drain();
    assert(search(@"c++ book") == Pending && !source);
    clockMS += 60000;
    assert(poll() == 6 && poll() == 6 && opens == count);
    assert(search(@"shoes") == Pending && [source.absoluteString isEqual:@"https://shop.example"]);
    discovered(@"https://shop.example/?term=shoes");
    assert(poll() == Pending && opens == ++count);
    assert(search(@"coats") == Pending && search(@"shirts") == Pending);
    assert(!source && poll() == Pending && opens == count);
    launched(client,nil);
    drain();
    assert(!source && poll() == Pending && [searchText isEqual:@"shirts"]);
    assert([source.absoluteString isEqual:@"https://shop.example"] && opens == count);
    discovered(@"https://shop.example/?term=shirts");
    assert(poll() == Pending && opens == ++count);
    launched(client,nil);
    assert(poll() == 6 && opens == count);
    // A default browser launched from another app must actually come forward.
    target = nil;
    assert(openSite(@"https://shop.example") == Pending && [usedHandler isEqual:other.bundleURL]);
    launched(other,nil);
    assert(poll() == Pending && !target);
    workspace.frontmostApplication = other;
    assert(poll() == 5 && target == other && !source);
    assert(reads == axReads && fills == edits && submissions == sent);
}

static void rejectDiscovery(void) {
    for (NSString *bad in @[@"http://shop.example/?q=boots", @"https://shop.example.evil.example/?q=boots",
              @"https://sub.shop.example/?q=boots", @"https://www.www.shop.example/?q=boots",
              @"https://shop.example:443/?q=boots", @"https://user@shop.example/?q=boots",
              @"https://shop.example/?q=boots#go", @"https://shop.example/?q=old",
              @"https://shop.example/?a=1&q=boots", @"https://shop.example/no-query", @""]) {
        withoutAX();
        int count = opens;
        assert(search(@"boots") == Pending);
        discovered(bad);
        assert(poll() == Invalid && !source && opens == count);
    }
    withoutAX();
    startStatus = Missing;
    assert(search(@"boots") == Missing && !source);
    startStatus = Pending;
    withoutAX();
    assert(search(@"boots") == Pending);
    discoveryStatus = Missing;
    assert(poll() == Missing && !source);
    withoutAX();
    assert(search(@"c++") == Pending);
    discovered(@"https://shop.example/?q=c++");
    assert(poll() == Invalid && !source); // unencoded plus would become space
    for (int i = 0; i < 6; ++i) {
        withoutAX();
        int count = opens;
        assert(search(@"boots") == Pending);
        discovered(@"https://shop.example/search?q=boots");
        switch (i) {
            case 0: comparison_reset(); break;
            case 1: workspace.frontmostApplication = other; break;
            case 2: target = other; break;
            case 3: changeOnResult = YES; break;
            case 4: clockMS += 20000; break;
            case 5: trusted = YES; break;
        }
        assert(poll() < 0 && opens == count && !source);
        changeOnResult = NO;
    }
    withoutAX();
    assert(search(@"boots") == Pending);
    discovered(@"https://shop.example/?q=boots");
    assert(poll() == Pending);
    launched(other,nil);
    assert(poll() == Changed && !source);
    withoutAX();
    assert(search(@"boots") == Pending);
    discovered(@"https://shop.example/?q=boots");
    assert(poll() == Pending);
    launched(nil,[NSError errorWithDomain:@"fixture" code:1 userInfo:nil]);
    assert(poll() == Unverified && !source);
    withoutAX();
    assert(search(@"boots") == Pending);
    discovered(@"https://shop.example/?q=boots");
    assert(poll() == Pending);
    comparison_reset();
    launched(client,nil);
    assert(poll() == Missing && !source);
    ready();
    trusted = NO;
    int started = discoveries;
    assert(search(@"boots") == Pending && poll() == Denied && discoveries == started);
}

static void boundedRoute(void) {
    int started = discoveries, axReads = reads;
    deliverHomepage(@"https://shop-qa.org");
    for (NSString *path in @[@"/search", @"/s", @"/results", @"/find", @"/search/results", @"/"]) {
        for (NSString *key in @[@"q", @"k", @"query", @"search", @"keywords", @"field-keywords",
                                @"search_query", @"term", @"s"]) {
            int count = opens;
            NSString *literal = @"c++ &x=1#猫 ?%20";
            assert(route(path,key,literal) == Pending && opens == count + 1);
            NSURLComponents *parts = [NSURLComponents componentsWithURL:opened resolvingAgainstBaseURL:NO];
            assert([parts.host isEqual:@"shop-qa.org"] && [parts.scheme isEqual:@"https"] &&
                   [parts.path isEqual:path] && !parts.fragment && !parts.port && !parts.user && !parts.password);
            assert(parts.queryItems.count == 1 && [parts.queryItems.firstObject.name isEqual:key] &&
                   [parts.queryItems.firstObject.value isEqual:literal] &&
                   [parts.percentEncodedQuery containsString:@"c%2B%2B%20%26x%3D1%23"]);
            assert(poll() == Pending && [usedHandler isEqual:client.bundleURL]);
            launched(client,nil);
            assert(poll() == 6 && poll() == 6 && opens == count + 1);
        }
    }
    deliverHomepage(@"https://www.shop-qa.org/");
    int count = opens;
    assert(route(@"/s",@"k",@"boots") == Pending && opens == count + 1);
    assert(route(@"/find",@"term",@"shoes") == Pending && opens == count + 1);
    assert(route(@"/search",@"query",@"blue shoes") == Pending && opens == count + 1);
    launched(client,nil);
    drain();
    assert(opens == count + 1); // no dispatch from a completion callback
    assert(poll() == Pending && opens == count + 2);
    assert([opened.absoluteString isEqual:@"https://www.shop-qa.org/search?query=blue%20shoes"]);
    launched(client,nil);
    assert(poll() == 6 && opens == count + 2);
    assert(route(@"/search",@"q",@"red shoes") == Pending);
    assert(route(@"/search",@"q",@"yellow shoes") == Pending);
    comparison_reset();
    launched(client,nil);
    assert(poll() == Missing && opens == count + 3 && discoveries == started && reads == axReads);
}

static void rejectRoute(void) {
    int started = discoveries;
    NSString *home = @"https://shop-qa.org";
    for (NSString *site in @[@"https://shop-qa.org/store", @"https://sub.shop-qa.org", @"https://shop.local",
                             @"https://example.test", @"https://xn--secret.org", @"https://www.www.shop-qa.org"]) {
        deliverHomepage(site);
        int count = opens;
        assert(route(@"/s",@"k",@"books") == Invalid && opens == count);
    }
    for (NSString *path in @[@"", @"/Search", @"/search/", @"/s?a=b", @"//other.org", @"/buy",
                             @"/search#next", @"/%73earch", @"https://other.org/search"]) {
        deliverHomepage(home);
        int count = opens;
        assert(route(path,@"q",@"books") == Invalid && opens == count);
    }
    for (NSString *key in @[@"", @"Q", @"sku", @"q&x", @"query=", @"q\n", @"q#next", @"s\0more"]) {
        deliverHomepage(home);
        int count = opens;
        assert(route(@"/search",key,@"books") == Invalid && opens == count);
    }
    NSString *longQuery = [@"猫" stringByPaddingToLength:101 withString:@"猫" startingAtIndex:0];
    for (NSString *text in @[@"", @"  ", @"books\n", longQuery]) {
        deliverHomepage(home);
        int count = opens;
        assert(route(@"/search",@"q",text) == Invalid && opens == count);
    }
    for (int i = 0; i < 5; ++i) {
        deliverHomepage(home);
        int count = opens;
        switch (i) {
            case 0: trusted = YES; break;
            case 1: workspace.frontmostApplication = other; break;
            case 2: target = other; break;
            case 3: workspace.keyWindow = @"editing"; break;
            case 4: comparison_reset(); break;
        }
        assert(route(@"/s",@"k",@"boots") == Changed && opens == count);
        workspace.keyWindow = nil;
    }
    deliverHomepage(home);
    assert(route(@"/s",@"k",@"boots") == Pending);
    assert(route(@"/s",@"k",@"shoes") == Pending);
    int count = opens;
    launched(client,nil);
    workspace.frontmostApplication = other;
    assert(poll() == Changed && opens == count && discoveries == started);
    deliverHomepage(home);
    assert(search(@"books") == Pending && source);
    count = opens;
    assert(route(@"/search",@"q",@"boots") == Changed && !source && opens == count);
    ready();
    trusted = NO;
    count = opens;
    assert(route(@"/search",@"q",@"boots") == Changed && opens == count);
}

int main(void) {
    @autoreleasepool {
        callbacks = [NSMutableArray array];
        workspace = [TestWorkspace new];
        client = [TestApp new];
        client.processIdentifier = 100;
        client.bundleURL = [NSURL fileURLWithPath:@"/Applications/Browser.app"];
        other = [TestApp new];
        other.processIdentifier = 200;
        other.bundleURL = [NSURL fileURLWithPath:@"/Applications/Default.app"];
        workspace.handlers = @[other.bundleURL, client.bundleURL];
        visibleOnly();
        rejectedTargets();
        steering();
        safety();
        delayedField();
        delayedFocus();
        evidence();
        launchOnly();
        rejectDiscovery();
        boundedRoute();
        rejectRoute();
        puts("PASS  Legacy comparison of browser launch, verified search, corrections, handoff, stale callbacks, target checks and Stop (offline)");
        puts("PASS  Legacy comparison of unverified URL handoffs, same-site discovery, corrections, pauses and cancellation (offline)");
        puts("PASS  Legacy comparison of bounded paths and keys, literal queries, exact host, stale corrections and Stop (offline)");
    }
    return 0;
}
