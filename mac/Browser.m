#import "Drive.h"

// Preserve the old ABI for callers built against the original desktop port.
// Only the visible scheduler can request navigation or submit a search.
int32_t bd_web_open(const uint8_t *url, uint64_t n) {
    (void)url;
    (void)n;
    return -4;
}

int32_t bd_web_search(const uint8_t *query, uint64_t n) {
    (void)query;
    (void)n;
    return -4;
}

int32_t bd_web_route(const uint8_t *path, uint64_t pn, const uint8_t *key, uint64_t kn,
                     const uint8_t *query, uint64_t qn) {
    (void)path;
    (void)pn;
    (void)key;
    (void)kn;
    (void)query;
    (void)qn;
    return -4;
}

int32_t bd_web_state(void) { return -4; }
void bd_web_reset(void) {}

#ifdef BD_BROWSER_COMPARISON
// Offline comparison with the old direct delivery route, using fake services.
// The Blood session supplies the destination and query. AX observations are
// local. Without AX, Launch Services can accept a URL but cannot verify a
// page or search result. Callbacks never dispatch the next action.
#import "Applications.h"
#import "WebAX.h"
#import "Discovery.h"
#import <ApplicationServices/ApplicationServices.h>

enum { Opening, Launched, Navigating, Ready, Locating, Submitting, Verifying,
       PageDelivered, Discovering, SearchOpening, SearchDelivered };
enum { Pending = 1, Verified = 2, PageAccepted = 5, SearchAccepted = 6,
       Missing = -1, Denied = -2, Changed = -3,
       Invalid = -4, Handoff = -5, Unverified = -7 };

static NSRunningApplication *browser, *origin;
static NSURL *destination, *handler, *replacementRoute;
static id window, tab;
static BDWebPage *pinned, *field, *observation, *candidate;
static NSString *query, *replacement;
static double deadline, nextRead, sampled, fieldRetryUntil;
static _Atomic uint64_t generation;
static int phase, failure;
static BOOL reading, waiting, resumed;

static void invalidateRead(void) {
    ++generation;
    observation = nil;
    reading = NO;
    nextRead = 0;
}

static void comparison_reset(void) {
    invalidateRead();
    bd_discovery_reset();
    browser = origin = nil;
    destination = handler = replacementRoute = nil;
    window = tab = nil;
    pinned = field = candidate = nil;
    query = replacement = nil;
    failure = 0;
    waiting = resumed = NO;
    phase = Opening;
}

static int32_t fail(int32_t status) {
    comparison_reset();
    return status;
}

static BOOL permittedURL(NSURL *url) {
    return [url.scheme.lowercaseString isEqual:@"https"] && [url.host containsString:@"."] &&
        !url.port && !url.user && !url.password;
}

// Defense at the FFI boundary. Blood additionally rejects non-public names,
// address literals and ambiguous spoken destinations before entering this port.
static NSURL *parseURL(const uint8_t *bytes, uint64_t n) {
    if (!bytes || !n || n > 2048) return nil;
    NSString *s = [[NSString alloc] initWithBytes:bytes length:n encoding:NSASCIIStringEncoding];
    if (![s hasPrefix:@"https://"] ||
        [s rangeOfString:@"^https://[a-zA-Z0-9.-]+\\.[a-zA-Z]{2,63}(/[a-zA-Z0-9._~/-]*)?\\z"
                 options:NSRegularExpressionSearch].location == NSNotFound) return nil;
    NSURL *url = [NSURL URLWithString:s];
    if (!permittedURL(url) || ![url.absoluteString isEqual:s]) return nil;
    for (NSString *part in url.pathComponents)
        if ([part isEqual:@"."] || [part isEqual:@".."]) return nil;
    return url;
}

static BOOL foreground(NSRunningApplication *app) {
    return app.processIdentifier > 0 && !app.terminated && !app.hidden &&
        [app isEqual:NSWorkspace.sharedWorkspace.frontmostApplication];
}

static BOOL sameBundle(NSURL *a, NSURL *b) {
    return a.isFileURL && b.isFileURL && [a.path isEqual:b.path];
}

static BOOL sameBrowser(void) {
    return [browser isEqual:bd_app_target()] && sameBundle(browser.bundleURL, handler) && foreground(browser);
}

static void launch(NSURL *url, BOOL search) {
    uint64_t ticket = ++generation;
    NSWorkspaceOpenConfiguration *config = NSWorkspaceOpenConfiguration.configuration;
    config.createsNewApplicationInstance = NO;
    config.allowsRunningApplicationSubstitution = NO;
    config.promptsUserIfNeeded = NO;
    [NSWorkspace.sharedWorkspace openURLs:@[url] withApplicationAtURL:handler configuration:config
       completionHandler:^(NSRunningApplication *app, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (ticket != generation || phase != (search ? SearchOpening : Opening)) return;
            if (error || !app) { failure = Unverified; return; }
            if (!sameBundle(app.bundleURL, handler) || (browser && ![browser isEqual:app])) {
                failure = Changed;
                return;
            }
            browser = app;
            phase = search ? SearchDelivered : Launched;
        });
    }];
}

static int32_t comparison_open(const uint8_t *bytes, uint64_t n) {
    @autoreleasepool {
        comparison_reset();
        destination = parseURL(bytes, n);
        if (!destination) return Invalid;
        NSWorkspace *workspace = NSWorkspace.sharedWorkspace;
        // Resolve a generic HTTPS handler, even for sites with universal links.
        NSURL *probe = [NSURL URLWithString:@"https://example.invalid/"];
        NSRunningApplication *target = bd_app_target();
        handler = [workspace URLForApplicationToOpenURL:probe];
        for (NSURL *option in [workspace URLsForApplicationsToOpenURL:probe]) {
            if (!sameBundle(option, target.bundleURL)) continue;
            if (!foreground(target)) return fail(Changed);
            handler = target.bundleURL;
            browser = target;
            if (AXIsProcessTrusted()) {
                window = bd_web_window(target.processIdentifier);
                if (bd_app_window() && ![window isEqual:bd_app_window()]) return fail(Changed);
            }
            if (!foreground(target)) return fail(Changed);
            break;
        }
        if (!handler.isFileURL) return fail(Missing);
        origin = workspace.frontmostApplication;
        deadline = bd_now() + 20000;
        launch(destination, NO);
        return Pending;
    }
}

static BOOL unobserved(void) {
    return phase == PageDelivered || phase == Discovering || phase == SearchOpening || phase == SearchDelivered;
}

static int32_t discover(NSString *next) {
    if (!sameBrowser() || AXIsProcessTrusted()) return fail(Changed);
    bd_discovery_reset();
    query = next;
    replacement = nil;
    phase = Discovering;
    int32_t status = bd_discovery_start(destination, query);
    return status == Pending ? Pending : fail(status < 0 ? status : Invalid);
}

static NSString *literalQuery(const uint8_t *bytes, uint64_t n) {
    if (!bytes || !n || n > 300) return nil;
    NSString *value = [[NSString alloc] initWithBytes:bytes length:n encoding:NSUTF8StringEncoding];
    if (![value stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length ||
        [value rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].length ||
        [value rangeOfCharacterFromSet:NSCharacterSet.newlineCharacterSet].length) return nil;
    return value;
}

static BOOL deliveringSearch(void) {
    return phase == SearchOpening || (phase == SearchDelivered && query);
}

static int32_t correctDelivery(NSString *next, NSURL *route) {
    // Wait for the previous Launch Services callback. Only the latest edit
    // may be dispatched, and only from a subsequent poll after user input.
    replacement = [next isEqual:query] ? nil : next;
    replacementRoute = replacement ? route : nil;
    return Pending;
}

static int32_t comparison_search(const uint8_t *bytes, uint64_t n) {
    @autoreleasepool {
        if (failure) return fail(failure);
        if ((!pinned && !unobserved()) || !sameBrowser()) return fail(Changed);
        NSString *next = literalQuery(bytes, n);
        if (!next) return fail(Invalid);
        if (deliveringSearch()) return correctDelivery(next, nil);
        invalidateRead();
        deadline = bd_now() + 20000;
        if (unobserved()) return discover(next);
        resumed = waiting || resumed;
        waiting = NO;
        field = nil;
        if (phase == Verifying) {
            // A Return already dispatched cannot be undone. Verify its result
            // before targeting the replacement query at that page.
            replacement = [next isEqual:query] ? nil : next;
        } else {
            query = next;
            fieldRetryUntil = bd_now() + 2200;
            phase = Locating;
        }
        return Pending;
    }
}

// Polls never block the overlay on traversal of the browser's AX tree. A
// correction or Stop revokes the observation, including any late completion.
static void observe(double now) {
    if (reading || now < nextRead) return;
    reading = YES;
    sampled = now;
    pid_t pid = browser.processIdentifier;
    uint64_t ticket = generation;
    BOOL search = phase == Locating;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        @autoreleasepool {
            if (ticket != generation) return;
            BDWebPage *page = bd_web_page(pid, search, ^BOOL{ return ticket != generation; });
            dispatch_async(dispatch_get_main_queue(), ^{
                if (ticket != generation) return;
                reading = NO;
                observation = page;
                // Allow the second stable read promptly. Back off on missing
                // or loading pages so a slow browser can finish responding.
                nextRead = bd_now() + (phase == Navigating && page.loaded ? 75 : 125);
            });
        }
    });
}

static BOOL matchesSite(NSURL *url) {
    if (!permittedURL(url)) return NO;
    NSString *host = url.host.lowercaseString;
    NSString *wanted = destination.host.lowercaseString;
    if ([host isEqual:wanted]) return YES;
    return [wanted hasPrefix:@"www."] ? [host isEqual:[wanted substringFromIndex:4]] :
                                       [host isEqual:[@"www." stringByAppendingString:wanted]];
}

// Discovery can supply only an absolute, public GET search URL for the
// submitted site and the current literal query. Never use it as the next
// discovery source, even when correcting a search that was already delivered.
static BOOL searchURL(NSURL *url, NSString *literal) {
    if (!matchesSite(url) || url.baseURL || url.fragment) return NO;
    NSURLComponents *parts = [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO];
    if (![parts.percentEncodedHost.lowercaseString isEqual:url.host.lowercaseString]) return NO;
    parts.percentEncodedQuery = [parts.percentEncodedQuery stringByReplacingOccurrencesOfString:@"+" withString:@"%20"];
    NSArray<NSURLQueryItem *> *items = parts.queryItems;
    return items.count == 1 && items.firstObject.name.length && [items.firstObject.value isEqual:literal];
}

static int32_t deliverSearch(NSURL *url, NSString *literal) {
    if (!searchURL(url, literal)) return fail(Invalid);
    if (!sameBrowser() || NSApp.keyWindow || AXIsProcessTrusted()) return fail(Changed);
    query = literal;
    replacement = nil;
    replacementRoute = nil;
    deadline = bd_now() + 20000;
    phase = SearchOpening;
    launch(url, YES);
    return Pending;
}

// A route suggestion can choose only two tokens. The URL's authority comes
// exclusively from the user's pinned homepage, and the query is literal text.
static int32_t comparison_route(const uint8_t *path, uint64_t pn, const uint8_t *key, uint64_t kn,
                     const uint8_t *bytes, uint64_t n) {
    @autoreleasepool {
        if (failure) return fail(failure);
        if ((phase != PageDelivered && phase != SearchDelivered && phase != SearchOpening) ||
            !sameBrowser() || NSApp.keyWindow || AXIsProcessTrusted()) return fail(Changed);
        if (!path || !pn || pn > 16 || !key || !kn || kn > 16) return fail(Invalid);
        NSString *route = [[NSString alloc] initWithBytes:path length:pn encoding:NSASCIIStringEncoding];
        NSString *name = [[NSString alloc] initWithBytes:key length:kn encoding:NSASCIIStringEncoding];
        NSString *literal = literalQuery(bytes, n);
        if (!literal || !route || !name ||
            ![@[@"/search", @"/s", @"/results", @"/find", @"/search/results", @"/"] containsObject:route] ||
            ![@[@"q", @"k", @"query", @"search", @"keywords", @"field-keywords", @"search_query",
                @"term", @"s"] containsObject:name]) return fail(Invalid);
        NSURLComponents *parts = [NSURLComponents componentsWithURL:destination resolvingAgainstBaseURL:NO];
        if (!permittedURL(destination) || parts.query || parts.fragment ||
            (parts.percentEncodedPath.length && ![parts.percentEncodedPath isEqual:@"/"])) return fail(Invalid);
        NSString *host = parts.host.lowercaseString;
        if ([host rangeOfString:@"^(?:www\\.)?(?!xn--)[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\\."
                                "(?!(?:local|localhost|lan|home|corp|internal|arpa|onion|test|example|"
                                "invalid|private|intranet|localdomain)\\z)[a-z]{2,63}\\z"
                        options:NSRegularExpressionSearch].location == NSNotFound) return fail(Invalid);
        NSCharacterSet *unreserved = [NSCharacterSet characterSetWithCharactersInString:
            @"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~"];
        NSString *encoded = [literal stringByAddingPercentEncodingWithAllowedCharacters:unreserved];
        if (!encoded.length) return fail(Invalid);
        parts.path = route;
        parts.percentEncodedQueryItems = @[[NSURLQueryItem queryItemWithName:name value:encoded]];
        NSURL *url = parts.URL;
        if (![url.host isEqual:destination.host]) return fail(Invalid);
        if (deliveringSearch()) return correctDelivery(literal, url);
        return deliverSearch(url, literal);
    }
}

static int32_t pollHandoff(void) {
    if (!sameBrowser()) return fail(Changed);
    if (phase == PageDelivered) return PageAccepted;
    if (phase == SearchOpening) return Pending;
    if (phase == SearchDelivered && !replacement) {
        query = nil;
        return SearchAccepted;
    }
    if (NSApp.keyWindow) return Pending;
    if (phase == SearchDelivered) {
        if (replacementRoute) return deliverSearch(replacementRoute, replacement);
        deadline = bd_now() + 20000;
        return discover(replacement);
    }
    int32_t status = bd_discovery_status();
    if (status == Pending) return Pending;
    if (status != Verified) return fail(status < 0 ? status : Invalid);
    NSURL *url = bd_discovery_result();
    bd_discovery_reset();
    return deliverSearch(url, query);
}

static BOOL titleHasQuery(NSString *title) {
    if (!title.length) return NO;
    // Do not count "coats" in "raincoats" as evidence of the new query.
    NSCharacterSet *word = NSCharacterSet.alphanumericCharacterSet;
    NSRange rest = NSMakeRange(0, title.length);
    while (rest.length) {
        NSRange match = [title rangeOfString:query options:NSCaseInsensitiveSearch range:rest];
        if (match.location == NSNotFound || !match.length) break;
        NSUInteger end = NSMaxRange(match);
        if ((!match.location || ![word characterIsMember:[title characterAtIndex:match.location - 1]]) &&
            (end == title.length || ![word characterIsMember:[title characterAtIndex:end]])) return YES;
        rest = NSMakeRange(end, title.length - end);
    }
    return NO;
}

static BOOL addressHasQuery(NSURL *url) {
    NSURLComponents *parts = [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO];
    // Decode form-style spaces without turning an encoded literal plus into one.
    parts.percentEncodedQuery = [parts.percentEncodedQuery stringByReplacingOccurrencesOfString:@"+" withString:@"%20"];
    for (NSURLQueryItem *item in parts.queryItems)
        if (item.value && [item.value caseInsensitiveCompare:query] == NSOrderedSame) return YES;
    return NO;
}

static BOOL showsQuery(BDWebPage *page) {
    // An unrelated title or tracking parameter change cannot turn evidence
    // that was already on the old page into a successful search.
    return (![page.url isEqual:pinned.url] && addressHasQuery(page.url) && !addressHasQuery(pinned.url)) ||
           (![page.title isEqual:pinned.title] && titleHasQuery(page.title) && !titleHasQuery(pinned.title));
}

static int32_t handoff(void) {
    field = candidate = nil;
    if (phase == Submitting) phase = Locating;
    waiting = YES;
    return Handoff;
}

static int32_t inspectPage(BDWebPage *page) {
    if (!page.window || !page.document || !page.url) return Pending;
    if ((window && ![window isEqual:page.window]) || (tab && ![tab isEqual:page.tab])) return fail(Changed);
    if (candidate.tab && ![candidate.tab isEqual:page.tab]) return fail(Changed);
    if (!matchesSite(page.url)) {
        // The previous page can still be visible during initial navigation.
        candidate = nil;
        return phase == Navigating && !tab ? Pending : fail(Changed);
    }
    if (page.humanCheck) {
        window = page.window;
        tab = page.tab;
        return handoff();
    }
    if (!page.loaded) { candidate = nil; return Pending; }
    if (phase == Navigating) {
        if (destination.path.length > 1 && ![page.url.path isEqual:destination.path]) return Pending;
        // Launch Services may report success while the previous tab is still
        // active. Require a stable destination on two independent reads.
        if (![candidate.url isEqual:page.url] || ![candidate.window isEqual:page.window] ||
            ![candidate.document isEqual:page.document] || (!candidate.tab && page.tab)) {
            candidate = page;
            return Pending;
        }
        candidate = nil;
        window = page.window;
        tab = page.tab;
        bd_app_adopt(browser);
        if (![browser isEqual:bd_app_target()] || (bd_app_window() && ![window isEqual:bd_app_window()]))
            return fail(Changed);
    } else if (phase == Locating) {
        // After a human check the browser may have reloaded the document.
        // Rebind only in the same identifiable tab, at the exact original URL.
        if (![page.url isEqual:pinned.url] ||
            (![page.document isEqual:pinned.document] && !(resumed && pinned.tab))) return fail(Changed);
        int32_t status = bd_web_fill(browser.processIdentifier, page, query);
        // Some pages construct the field after reporting loaded. Missing is
        // a preflight status. Never retry a potentially dispatched edit.
        if (status == Pending) { field = page; return Pending; }
        if (status == Missing && !field && bd_now() < fieldRetryUntil) return Pending;
        if (status == Handoff) return handoff();
        if (status != Verified) return fail(status);
        field = page;
        resumed = NO;
        phase = Submitting;
        return Pending;
    } else if (!showsQuery(page)) {
        return Pending;
    }
    pinned = page;
    resumed = NO;
    query = replacement;
    replacement = nil;
    phase = query ? Locating : Ready;
    if (query) fieldRetryUntil = bd_now() + 2200;
    return query ? Pending : Verified;
}

static int32_t comparison_state(void) {
    @autoreleasepool {
        if (!destination) return Missing;
        if (failure) return fail(failure);
        double now = bd_now();
        // The Blood session resumes polling only on the user's "ready".
        if (waiting) {
            waiting = NO;
            resumed = YES;
            deadline = now + 20000;
            fieldRetryUntil = now + 2200;
            invalidateRead();
        }
        if (phase != Ready && phase != PageDelivered && phase != SearchDelivered && now >= deadline)
            return fail(Unverified);
        if (phase == Opening) return Pending;
        if (!foreground(browser)) {
            if (phase == Launched && origin && !browser.terminated &&
                [origin isEqual:NSWorkspace.sharedWorkspace.frontmostApplication]) return Pending;
            return fail(Changed);
        }
        origin = nil;
        if (unobserved()) return pollHandoff();
        if (phase == Launched) {
            if (!AXIsProcessTrusted()) {
                bd_app_adopt(browser);
                phase = PageDelivered;
                return pollHandoff();
            }
            phase = Navigating;
        }
        // Loss of trust mid-observation cannot downgrade an AX task into a
        // separate, unverified network request.
        if (!AXIsProcessTrusted()) return fail(Denied);
        if (pinned && ![browser isEqual:bd_app_target()]) return fail(Changed);
        if (phase == Ready) return Verified;
        if (NSApp.keyWindow) return Pending;
        // Re-enter through the Blood input loop between focus, fill and Return.
        // A correction discards this snapshot before another edit is possible.
        if (phase == Locating && field) return inspectPage(field);
        if (phase == Submitting) {
            int32_t status = bd_web_submit(browser.processIdentifier, field, query);
            if (status == Handoff) return handoff();
            if (status != Verified) return fail(status == Pending ? Unverified : status);
            field = nil;
            phase = Verifying;
            nextRead = now + 80;
            return Pending;
        }
        BDWebPage *page = observation;
        observation = nil;
        if (!page || now - sampled >= 2000) { observe(now); return Pending; }
        return inspectPage(page);
    }
}
#endif
