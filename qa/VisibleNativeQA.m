// Call the production bd_visible entry point. The only destination for input
// is a synthetic Dock or the shop's independent keyboard and receipt log.
#import <AppKit/AppKit.h>
#include <assert.h>
#include "visible/Shop.h"
#ifdef NDEBUG
#error "Visible step QA needs assertions"
#endif

@interface FixtureApp : NSObject
@property pid_t processIdentifier;
@property NSURL *bundleURL;
@property BOOL terminated, hidden;
@end
@implementation FixtureApp
@end

#define NSRunningApplication FixtureApp
#import "Drive.h"
#import "Applications.h"
#import "VisibleInput.h"
#import "VisibleReview.h"
#import "Marker.h"
#import "WebAX.h"

static Shop shop;
static int scenarios;
static FixtureApp *browser, *editor, *front, *adopted, *dockItem;
static id activeWindow;
static NSString *literal, *approved;
static void (^delayedReceipt)(void);
static struct {
    double now, expires, arrivedAt;
    int target, revision, approvedRevision, reviewDecision, tab, document, url;
    int effects, hovers, clicks, approvals, selections, chunks, returns, frames;
    uint32_t display;
    pid_t dockPID;
    CGPoint marker, hover;
    int32_t denied;
    BOOL reduce, takeover, guarded, holdReceipt, missingDock;
    BOOL arrived, coverMarker, presented, hitAfterPresentation, hovered;
    BOOL reviewing, selected, obscureSelection, ignoreInput, takeoverOnHit, takeoverAfterPost;
    BOOL speech, early;
} sim;

static CGRect screenBounds(uint32_t display) {
    return display == sim.display ? CGRectMake(-800, -40, 800, 480) : CGRectZero;
}
static pid_t dockProcess(void) { return sim.dockPID; }
static FixtureApp *frontApp(void) { return front; }
static CGPoint globalPoint(ShopPoint p) { return CGPointMake(p.x - 800, p.y - 40); }
static CGPoint dockPoint(void) { return globalPoint((ShopPoint){240, 445}); }
static BOOL dockHit(CGPoint p, NSURL *bundle) {
    if (sim.missingDock || !CGPointEqualToPoint(p, dockPoint()) || ![bundle isEqual:dockItem.bundleURL]) return NO;
    if (sim.presented) sim.hitAfterPresentation = YES;
    return YES;
}
static void onWorker(void (^work)(void)) { work(); }
static void onMain(void (^work)(void)) {
    if (!sim.holdReceipt) { work(); return; }
    assert(!delayedReceipt);
    delayedReceipt = [work copy];
}
#define BD_VISIBLE_TEST 1
#import "Visible.m"

#ifndef BD_VOICE_BRIDGE_QA
double bd_now(void) { return sim.now; }
int32_t bd_voice_input_blocked(int32_t dock) { return sim.speech && !(dock && sim.early); }
#endif
int32_t bd_reduce(void) { return sim.reduce; }
int32_t bd_preference_flags(void) { return 0; }
uint32_t bd_display_id(void) { return sim.display; }
BOOL bd_intervention_pending(void) { return sim.takeover; }
uint64_t bd_intervention_epoch(void) { return sim.takeover ? 2 : 1; }
int32_t bd_visible_access(void) { return sim.denied ?: BD_VISIBLE_COMPLETE; }

NSInteger bd_visible_bundle_status(NSString *name, NSURL **choice) {
    *choice = [name isEqual:@"Editor"] ? editor.bundleURL : nil;
    return *choice ? BD_VISIBLE_COMPLETE : BD_VISIBLE_NO_APP;
}
NSURL *bd_visible_bundle(NSString *name, BOOL useDefaultBrowser) {
    if (useDefaultBrowser) return browser.bundleURL;
    NSURL *choice = nil;
    bd_visible_bundle_status(name, &choice);
    return choice;
}
BOOL bd_visible_is_browser(NSURL *bundle) { return [bundle isEqual:browser.bundleURL]; }
FixtureApp *bd_app_target(void) { return adopted; }
id bd_app_window(void) { return adopted ? activeWindow : nil; }
void bd_app_adopt(FixtureApp *app) { assert(app == front); adopted = app; }
int32_t bd_dock_locate(const uint8_t *bytes, uint64_t n) {
    NSString *name = [[NSString alloc] initWithBytes:bytes length:n encoding:NSUTF8StringEncoding];
    dockItem = [name isEqual:@"Editor"] ? editor : [name isEqual:@"Browser"] ? browser : nil;
    return dockItem && !sim.missingDock ? 2 : -1;
}
double bd_dock_x(void) { return 240.0 / 800; }
double bd_dock_y(void) { return 445.0 / 480; }

// No system cursor source or sink. The marker has its own origin. The
// import check also rejects CGEvent, pointer reads and warps in this binary.
BOOL bd_marker_origin(CGPoint destination, CGPoint *origin) {
    assert(CGRectContainsPoint(screenBounds(sim.display), destination));
    *origin = globalPoint((ShopPoint){32, 215});
    return YES;
}
BOOL bd_marker_show(CGPoint p, BOOL arrived) {
    assert(CGRectContainsPoint(screenBounds(sim.display), p));
    sim.frames++;
    sim.marker = p;
    sim.arrived = arrived;
    sim.presented = sim.hitAfterPresentation = NO;
    if (arrived) sim.arrivedAt = sim.now;
    return YES;
}
BOOL bd_marker_ready(CGPoint p) {
    sim.presented = !sim.coverMarker && sim.arrived && sim.now > sim.arrivedAt && CGPointEqualToPoint(p, sim.marker);
    return sim.presented;
}
void bd_marker_clear(void) { sim.arrived = sim.presented = sim.hitAfterPresentation = sim.hovered = NO; }

static id fixturePage(void) {
    return @[activeWindow, @(sim.tab), @(sim.document), @(sim.url)];
}
@implementation BDVisibleField {
    int _field;
    CGPoint _point;
    id _window, _pageIdentity, _resultIdentity;
    BDVisibleField *_resultDraft;
}
+ (instancetype)locate:(pid_t)pid address:(BOOL)address origin:(NSURL *)origin {
    if (front != browser || pid != browser.processIdentifier || !activeWindow) return nil;
    if (address ? origin != nil : ![origin.host isEqual:[NSURL URLWithString:@(shop.homepage)].host]) return nil;
    int field = address ? SHOP_ADDRESS : SHOP_SEARCH;
    ShopPoint p = shop_point(&shop, field);
    if (p.x < 0) return nil;
    BDVisibleField *found = [self new];
    found->_field = field;
    found->_pageIdentity = fixturePage();
    found->_window = activeWindow;
    found->_point = globalPoint(p);
    return found;
}
- (CGPoint)point { return _point; }
- (id)window { return _window; }
- (id)pageIdentity { return _pageIdentity; }
- (id)resultIdentity { return _resultIdentity; }
- (BDVisibleField *)resultDraft { return _resultDraft; }
- (NSURL *)origin { return shop.ready ? [NSURL URLWithString:@(shop.homepage)] : nil; }
- (BOOL)focused { return shop.focus == _field; }
- (BOOL)allSelected { return self.focused && sim.selected && !sim.obscureSelection; }
- (NSString *)value { return _field == SHOP_ADDRESS ? @(shop.address) : @(shop.query); }
- (BOOL)sameTarget:(BDVisibleField *)other {
    return other && _field == other->_field && [_pageIdentity isEqual:other->_pageIdentity] &&
           CGPointEqualToPoint(_point, other->_point);
}
- (BOOL)matches:(BOOL)hit {
    if (hit && sim.presented) {
        sim.hitAfterPresentation = YES;
        if (sim.takeoverOnHit) sim.takeover = YES;
    }
    return front == browser && [_pageIdentity isEqual:fixturePage()] &&
           CGPointEqualToPoint(_point, globalPoint(shop_point(&shop, _field)));
}
- (BOOL)resultCurrent { return front == browser && [_resultIdentity isEqual:fixturePage()]; }
- (BOOL)verified:(NSString *)text {
    _resultIdentity = _resultDraft = nil;
    if (front != browser || _window != activeWindow || ![_pageIdentity[1] isEqual:@(sim.tab)]) return NO;
    if (_field == SHOP_ADDRESS) {
        if (!shop.ready || ![text isEqual:@(shop.address)]) return NO;
    } else {
        if (!shop.result || ![text isEqual:@(shop.rendered)]) return NO;
        if ([text isEqual:self.value])
            _resultDraft = [BDVisibleField locate:browser.processIdentifier address:NO origin:self.origin];
    }
    _resultIdentity = fixturePage();
    return YES;
}
@end

// Force several polls even for short strings, keeping Unicode clusters intact.
NSArray<NSString *> *bd_visible_chunks(NSString *text) {
    NSMutableArray *chunks = [NSMutableArray array];
    for (NSUInteger i = 0; i < text.length;) {
        NSRange next = [text rangeOfComposedCharacterSequenceAtIndex:i];
        [chunks addObject:[text substringWithRange:next]];
        i = NSMaxRange(next);
    }
    return chunks;
}
int32_t bd_visible_review(NSString *text, BOOL address, double expires) {
    assert([text isEqual:literal] && address == (sim.target == BD_VISIBLE_HOME));
    assert(expires <= sim.expires && expires > sim.now);
    sim.reviewing = sim.reviewDecision == BD_VISIBLE_PENDING;
    if (sim.reviewDecision == BD_VISIBLE_COMPLETE) {
        approved = [text copy];
        sim.approvedRevision = sim.revision;
        sim.approvals++;
    }
    return sim.reviewDecision;
}
void bd_visible_dismiss(void) { sim.reviewing = NO; }

BOOL bd_visible_guard(pid_t pid, double expires) {
    BOOL dock = sim.target == BD_VISIBLE_APP || sim.target == BD_VISIBLE_BROWSER;
    assert(pid == (dock ? dockProcess() : browser.processIdentifier));
    sim.guarded = !sim.denied && !sim.takeover && sim.now < expires && expires <= sim.expires &&
                  (dock || pid == front.processIdentifier);
    return sim.guarded;
}
static void recordInput(BOOL keyboard) {
    assert(sim.guarded && !sim.denied && !sim.takeover && sim.now < sim.expires);
    sim.guarded = NO;
    sim.effects++;
    if (sim.takeoverAfterPost) sim.takeover = YES;
    if (keyboard) {
        assert(front == browser && activeWindow && sim.approvedRevision == sim.revision);
        assert([approved isEqual:literal] && shop.focus == (sim.target == BD_VISIBLE_HOME ? SHOP_ADDRESS : SHOP_SEARCH));
    }
}
BOOL bd_visible_move(CGPoint p) {
    recordInput(NO);
    BOOL dock = sim.target == BD_VISIBLE_APP || sim.target == BD_VISIBLE_BROWSER;
    int field = sim.target == BD_VISIBLE_HOME ? SHOP_ADDRESS : SHOP_SEARCH;
    CGPoint target = dock ? dockPoint() : globalPoint(shop_point(&shop, field));
    // Only the destination process receives one hover at arrival. The
    // intermediate points of the red cursor belong to the overlay alone.
    assert(!sim.hovered && CGPointEqualToPoint(p, target));
    sim.hover = p;
    sim.hovered = YES;
    sim.hovers++;
    return dock || shop_move(&shop, (int)lround(p.x + 800), (int)lround(p.y + 40));
}
BOOL bd_visible_click(CGPoint p) {
    recordInput(NO);
    assert(sim.presented && sim.hitAfterPresentation && sim.hovered && CGPointEqualToPoint(p, sim.hover));
    sim.clicks++;
    if (sim.target == BD_VISIBLE_APP || sim.target == BD_VISIBLE_BROWSER) {
        assert(dockItem && CGPointEqualToPoint(p, dockPoint()));
        front = dockItem;
        return YES;
    }
    sim.selected = NO;
    return shop_click(&shop);
}
BOOL bd_visible_select_all(void) {
    recordInput(YES);
    sim.selections++;
    sim.selected = YES;
    return YES;
}
BOOL bd_visible_type(NSString *chunk) {
    recordInput(YES);
    sim.chunks++;
    if (sim.ignoreInput) return YES; // Post succeeded, target ignored the key.
    if (sim.selected && shop.keys[0]) assert(shop_clear(&shop));
    sim.selected = NO;
    assert(shop_type(&shop, chunk.UTF8String));
    assert([approved hasPrefix:@(shop.keys)]);
    return YES;
}
BOOL bd_visible_return(void) {
    recordInput(YES);
    assert([approved isEqual:@(shop.keys)]);
    sim.returns++;
    return shop_return(&shop);
}

// One poll models one opportunity to consume a Stop. Never allow a second
// physical primitive to start in the same call, including on the happy path.
static int pollStep(int kind) {
    int before = sim.effects;
    sim.hitAfterPresentation = NO;
    sim.now += 30;
    BOOL ready = shop.ready, rendered = shop.result != 0;
    assert(shop_tick(&shop, (uint64_t)sim.now));
    // Navigation creates a new browser document and URL. Typing into the
    // results field clears shop.result but must not change page identity.
    if ((!ready && shop.ready) || (!rendered && shop.result)) {
        sim.document++;
        sim.url++;
    }
    sim.guarded = NO;
    int result = bd_visible(kind, sim.target, sim.revision, (const uint8_t *)literal.UTF8String,
                            [literal lengthOfBytesUsingEncoding:NSUTF8StringEncoding], sim.expires);
    assert(!shop.failed && sim.effects - before <= 1);
    return result;
}
static int finishStep(int kind) {
    for (int i = 0; i < 1100; i++) {
        int status = pollStep(kind);
        if (status != BD_VISIBLE_PENDING) return status;
    }
    assert(!"step failed to terminate");
    return 0;
}
static void complete(int first, int last) {
    for (int kind = first; kind <= last; kind++) {
        int status = finishStep(kind);
        if (status != BD_VISIBLE_COMPLETE) {
            fprintf(stderr, "target %d revision %d step %d returned %d\n", sim.target, sim.revision, kind, status);
            abort();
        }
    }
}
static int blocked(int kind) {
    int before = sim.effects;
    int status = finishStep(kind);
    if (status >= 0 || sim.effects != before) {
        fprintf(stderr, "scenario %d step %d unexpectedly returned %d with %d effects\n",
                scenarios, kind, status, sim.effects - before);
        abort();
    }
    return status;
}
static void resetHost(void) {
    int before = sim.effects;
    bd_visible(BD_VISIBLE_RESET, 0, 0, NULL, 0, 0);
    assert(sim.effects == before && !sim.reviewing && !sim.arrived);
}
static void request(int target, NSString *text) {
    sim.target = target;
    sim.revision++;
    literal = text;
}
static void start(unsigned seed) {
    resetHost();
    assert(!delayedReceipt);
    scenarios++;
    sim = (typeof(sim)){.display = 7, .now = 1000, .expires = 31000, .reviewDecision = BD_VISIBLE_COMPLETE};
    sim.dockPID = getpid() + 3;
    assert(shop_init(&shop, seed, seed & 1 ? "https://shop.example/" : "https://books.example/"));
    front = browser = [FixtureApp new];
    browser.bundleURL = [NSURL fileURLWithPath:@"/Fixtures/Browser.app" isDirectory:YES];
    browser.processIdentifier = getpid() + 1;
    editor = [FixtureApp new];
    editor.bundleURL = [NSURL fileURLWithPath:@"/Fixtures/Editor.app" isDirectory:YES];
    editor.processIdentifier = getpid() + 2;
    activeWindow = [NSObject new];
    adopted = dockItem = nil;
    approved = nil;
    request(BD_VISIBLE_HOME, @(shop.homepage));
}
static void startSearch(int through) {
    start(3);
    complete(BD_VISIBLE_RESOLVE, BD_VISIBLE_RESULT);
    assert(shop.ready && sim.returns == 1 && sim.approvals == 1);
    request(BD_VISIBLE_SEARCH, @"waterproof hiking shoes in size 10");
    complete(BD_VISIBLE_RESOLVE, through);
}
static void firstChunk(void) {
    for (int i = 0; i < 10 && !shop.query[0]; i++) assert(pollStep(BD_VISIBLE_TYPE) == BD_VISIBLE_PENDING);
    assert(shop.query[0] && strcmp(shop.query, literal.UTF8String) && !shop.submits);
}

static void checkDock(void) {
    start(1);
    request(BD_VISIBLE_APP, @"Editor");
    complete(BD_VISIBLE_RESOLVE, BD_VISIBLE_FOCUS);
    assert(adopted == editor && sim.clicks == 1 && !sim.approvals);
    blocked(BD_VISIBLE_CLICK);
    start(1);
    request(BD_VISIBLE_APP, @"Missing");
    assert(blocked(BD_VISIBLE_RESOLVE) == BD_VISIBLE_NO_APP);
    request(BD_VISIBLE_APP, @"Editor");
    sim.missingDock = YES;
    assert(blocked(BD_VISIBLE_RESOLVE) == BD_VISIBLE_MANUAL);
    start(1);
    request(BD_VISIBLE_APP, @"Editor");
    complete(BD_VISIBLE_RESOLVE, BD_VISIBLE_TRAVEL);
    sim.missingDock = YES;
    blocked(BD_VISIBLE_CLICK);
    start(1);
    request(BD_VISIBLE_APP, @"Editor");
    complete(BD_VISIBLE_RESOLVE, BD_VISIBLE_TRAVEL);
    sim.dockPID++;
    blocked(BD_VISIBLE_CLICK);
    start(1);
    request(BD_VISIBLE_APP, @"Editor");
    complete(BD_VISIBLE_RESOLVE, BD_VISIBLE_CLICK);
    front = browser;
    blocked(BD_VISIBLE_FOCUS);
    assert(!adopted);
}

static void checkSpeech(void) {
    start(1);
    sim.reduce = sim.speech = YES;
    request(BD_VISIBLE_APP, @"Editor");
    complete(BD_VISIBLE_RESOLVE, BD_VISIBLE_RESOLVE);
    assert(pollStep(BD_VISIBLE_TRAVEL) == BD_VISIBLE_PENDING && !sim.arrived && !sim.hovers);
    sim.early = YES;
    complete(BD_VISIBLE_TRAVEL, BD_VISIBLE_TRAVEL);
    sim.early = NO;
    assert(pollStep(BD_VISIBLE_CLICK) == BD_VISIBLE_PENDING && !sim.clicks);
    sim.early = YES;
    complete(BD_VISIBLE_CLICK, BD_VISIBLE_FOCUS);
    assert(adopted == editor && sim.hovers == 1 && sim.clicks == 1);

    start(1);
    sim.reduce = sim.speech = sim.early = YES;
    request(BD_VISIBLE_BROWSER, @(shop.homepage));
    complete(BD_VISIBLE_RESOLVE, BD_VISIBLE_RESOLVE);
    assert(pollStep(BD_VISIBLE_TRAVEL) == BD_VISIBLE_PENDING && !sim.hovers);
    sim.takeover = YES;
    assert(blocked(BD_VISIBLE_TRAVEL) == BD_VISIBLE_TAKEOVER && !sim.effects);

    startSearch(BD_VISIBLE_REVIEW);
    sim.speech = sim.early = YES;
    int before = sim.effects;
    assert(pollStep(BD_VISIBLE_TYPE) == BD_VISIBLE_PENDING && sim.effects == before);
    resetHost();
    startSearch(BD_VISIBLE_FIELD);
    sim.speech = sim.early = YES;
    assert(pollStep(BD_VISIBLE_RETURN) == BD_VISIBLE_PENDING && !shop.submits);
    assert(bd_visible(BD_VISIBLE_HOLD, 0, 0, NULL, 0, 0) == BD_VISIBLE_COMPLETE);
    sim.speech = NO;
    blocked(BD_VISIBLE_RETURN);
    assert(!shop.submits);
    puts("PASS  Speech holds before posting, accepted app focus excludes browser fallback, edits and Return");
}

static void checkHomeAndSearch(void) {
    for (unsigned seed = 1; seed <= 2; seed++) {
        start(seed);
        if (seed == 2) {
            sim.reduce = YES;
            front = editor;
            assert(finishStep(BD_VISIBLE_RESOLVE) == BD_VISIBLE_NEEDS_BROWSER && !sim.effects);
            sim.target = BD_VISIBLE_BROWSER;
            complete(BD_VISIBLE_RESOLVE, BD_VISIBLE_FOCUS);
            assert(adopted == browser);
            sim.target = BD_VISIBLE_HOME;
        }
        complete(BD_VISIBLE_RESOLVE, BD_VISIBLE_RESULT);
        assert(shop.ready && sim.clicks == (int)seed && sim.approvals == 1);
        request(BD_VISIBLE_SEARCH, seed == 1 ? @"running shoes under $100" : @"café guides");
        complete(BD_VISIBLE_RESOLVE, BD_VISIBLE_RETURN);
        assert(shop.submits == 1 && !shop.result);
        assert(pollStep(BD_VISIBLE_RESULT) == BD_VISIBLE_PENDING);
        complete(BD_VISIBLE_RESULT, BD_VISIBLE_RESULT);
        assert(shop_verified(&shop, literal.UTF8String) && sim.returns == 2 && sim.approvals == 2);
        assert(sim.hovers == sim.clicks && (sim.reduce || sim.frames > sim.hovers));
        blocked(BD_VISIBLE_RETURN);
    }
}

static void checkMarkerAndFocus(void) {
    start(1);
    sim.reduce = YES;
    complete(BD_VISIBLE_RESOLVE, BD_VISIBLE_RESOLVE);
    assert(pollStep(BD_VISIBLE_TRAVEL) == BD_VISIBLE_PENDING && sim.arrived);
    sim.coverMarker = YES;
    int before = sim.effects;
    assert(pollStep(BD_VISIBLE_TRAVEL) == BD_VISIBLE_PENDING && sim.effects == before);
    sim.coverMarker = NO;
    complete(BD_VISIBLE_TRAVEL, BD_VISIBLE_TRAVEL);
    sim.coverMarker = YES;
    blocked(BD_VISIBLE_CLICK);

    start(1);
    complete(BD_VISIBLE_RESOLVE, BD_VISIBLE_RESOLVE);
    sim.coverMarker = YES;
    assert(finishStep(BD_VISIBLE_TRAVEL) == BD_VISIBLE_UNVERIFIED && !sim.clicks);
    blocked(BD_VISIBLE_CLICK);

    startSearch(BD_VISIBLE_RESOLVE);
    before = sim.effects;
    assert(pollStep(BD_VISIBLE_TRAVEL) == BD_VISIBLE_PENDING && sim.effects == before);
    assert(shop_relocate(&shop));
    blocked(BD_VISIBLE_TRAVEL); // No hover on a stale target.

    startSearch(BD_VISIBLE_TRAVEL);
    assert(shop_relocate(&shop));
    blocked(BD_VISIBLE_CLICK);
    startSearch(BD_VISIBLE_TRAVEL);
    sim.takeoverOnHit = YES;
    assert(blocked(BD_VISIBLE_CLICK) == BD_VISIBLE_TAKEOVER);
    startSearch(BD_VISIBLE_TRAVEL);
    sim.display++;
    assert(blocked(BD_VISIBLE_CLICK) == BD_VISIBLE_CHANGED);
    startSearch(BD_VISIBLE_CLICK);
    shop.focus = SHOP_NONE;
    blocked(BD_VISIBLE_FOCUS);
    startSearch(BD_VISIBLE_REVIEW);
    shop.focus = SHOP_NONE;
    blocked(BD_VISIBLE_TYPE);
    startSearch(BD_VISIBLE_REVIEW);
    activeWindow = [NSObject new];
    blocked(BD_VISIBLE_TYPE);
    startSearch(BD_VISIBLE_FIELD);
    front = editor;
    blocked(BD_VISIBLE_RETURN);
    startSearch(BD_VISIBLE_FIELD);
    strcpy(shop.query, "externally edited");
    blocked(BD_VISIBLE_RETURN);
}

static void checkAuthority(void) {
    start(1);
    request(BD_VISIBLE_HOME, @"https://shop.example/?q=direct");
    blocked(BD_VISIBLE_RESOLVE);
    start(1);
    request(BD_VISIBLE_SEARCH, @"no verified site");
    blocked(BD_VISIBLE_RESOLVE);
    const int32_t failures[] = {BD_VISIBLE_PERMISSION, BD_VISIBLE_POST_DENIED, BD_VISIBLE_SECURE_INPUT};
    for (size_t i = 0; i < sizeof failures / sizeof failures[0]; i++) {
        start(1);
        request(BD_VISIBLE_APP, @"Editor");
        sim.denied = failures[i];
        assert(blocked(BD_VISIBLE_RESOLVE) == failures[i]);
        assert(!sim.effects && !sim.frames);
    }
    startSearch(BD_VISIBLE_FOCUS);
    sim.reviewDecision = BD_VISIBLE_CANCELLED;
    assert(blocked(BD_VISIBLE_REVIEW) == BD_VISIBLE_CANCELLED);
    blocked(BD_VISIBLE_TYPE);
    startSearch(BD_VISIBLE_FOCUS);
    sim.reviewDecision = BD_VISIBLE_PENDING;
    assert(pollStep(BD_VISIBLE_REVIEW) == BD_VISIBLE_PENDING && sim.reviewing);
    sim.reviewDecision = BD_VISIBLE_COMPLETE;
    strcpy(shop.query, "edited during review");
    blocked(BD_VISIBLE_REVIEW);
    assert(!sim.reviewing && sim.approvals == 1);
    startSearch(BD_VISIBLE_REVIEW);
    blocked(BD_VISIBLE_RETURN); // Skipped type and field verification.
    startSearch(BD_VISIBLE_REVIEW);
    sim.revision++;
    blocked(BD_VISIBLE_TYPE);
    startSearch(BD_VISIBLE_REVIEW);
    literal = @"changed without review";
    blocked(BD_VISIBLE_TYPE);
    startSearch(BD_VISIBLE_REVIEW);
    sim.expires += 300;
    blocked(BD_VISIBLE_TYPE);
    startSearch(BD_VISIBLE_REVIEW);
    firstChunk();
    sim.denied = BD_VISIBLE_PERMISSION;
    assert(blocked(BD_VISIBLE_TYPE) == BD_VISIBLE_PERMISSION);
    startSearch(BD_VISIBLE_FIELD);
    sim.now += 13000; // Local approval expired before the overall route.
    assert(sim.now < sim.expires && blocked(BD_VISIBLE_RETURN) == BD_VISIBLE_EXPIRED);
    startSearch(BD_VISIBLE_FIELD);
    sim.now = sim.expires;
    assert(blocked(BD_VISIBLE_RETURN) == BD_VISIBLE_EXPIRED);
    startSearch(BD_VISIBLE_FIELD);
    sim.takeover = YES;
    assert(blocked(BD_VISIBLE_RETURN) == BD_VISIBLE_TAKEOVER);
}

static void checkTyping(void) {
    startSearch(BD_VISIBLE_CLICK);
    strcpy(shop.query, "pre-existing draft");
    assert(blocked(BD_VISIBLE_FOCUS) == BD_VISIBLE_MANUAL);
    assert(!sim.selections && !shop.submits);

    startSearch(BD_VISIBLE_REVIEW);
    firstChunk();
    sim.tab++;
    request(BD_VISIBLE_SEARCH, @"same prefix in a different tab");
    assert(blocked(BD_VISIBLE_RESOLVE) == BD_VISIBLE_CHANGED);
    assert(!sim.selections && !shop.submits);

    startSearch(BD_VISIBLE_REVIEW);
    firstChunk();
    sim.ignoreInput = YES;
    int attempted = sim.chunks;
    assert(finishStep(BD_VISIBLE_TYPE) < 0);
    assert(sim.chunks == attempted + 1 && !shop.submits);
    blocked(BD_VISIBLE_RETURN);

    startSearch(BD_VISIBLE_TYPE);
    shop.query[strlen(shop.query) - 1] = 0;
    assert(blocked(BD_VISIBLE_FIELD) == BD_VISIBLE_UNVERIFIED);
    assert(!shop.submits);

    startSearch(BD_VISIBLE_REVIEW);
    firstChunk();
    request(BD_VISIBLE_SEARCH, @"waterproof boots");
    complete(BD_VISIBLE_RESOLVE, BD_VISIBLE_RESULT);
    assert(shop_verified(&shop, literal.UTF8String) && sim.selections == 1 && sim.approvals == 3);

    startSearch(BD_VISIBLE_REVIEW);
    firstChunk();
    request(BD_VISIBLE_SEARCH, @"new draft");
    complete(BD_VISIBLE_RESOLVE, BD_VISIBLE_REVIEW);
    sim.obscureSelection = YES;
    attempted = sim.chunks;
    assert(finishStep(BD_VISIBLE_TYPE) < 0 && sim.selections == 1);
    assert(sim.chunks == attempted && !shop.submits);

    startSearch(BD_VISIBLE_REVIEW);
    firstChunk();
    strcpy(shop.query, "someone else's draft");
    blocked(BD_VISIBLE_TYPE);
    assert(!sim.selections && !shop.submits);
}

static void releaseReceipt(void) {
    int before = sim.effects;
    sim.holdReceipt = NO;
    assert(delayedReceipt);
    delayedReceipt();
    delayedReceipt = nil;
    assert(sim.effects == before);
}

static void checkStopAndHold(void) {
    const int interrupted[] = {BD_VISIBLE_TRAVEL, BD_VISIBLE_CLICK, BD_VISIBLE_REVIEW,
                               BD_VISIBLE_TYPE, BD_VISIBLE_RETURN, BD_VISIBLE_RESULT};
    for (size_t i = 0; i < sizeof(interrupted)/sizeof(interrupted[0]); i++) {
        int step = interrupted[i];
        startSearch(step - 1);
        if (step == BD_VISIBLE_TRAVEL) assert(pollStep(step) == BD_VISIBLE_PENDING);
        if (step == BD_VISIBLE_REVIEW) {
            sim.reviewDecision = BD_VISIBLE_PENDING;
            assert(pollStep(step) == BD_VISIBLE_PENDING && sim.reviewing);
        }
        if (step == BD_VISIBLE_TYPE) firstChunk();
        if (step == BD_VISIBLE_RESULT) {
            sim.holdReceipt = YES;
            sim.now += 500;
            assert(pollStep(step) == BD_VISIBLE_PENDING && delayedReceipt);
        }
        shop_stop(&shop);
        resetHost();
        if (delayedReceipt) releaseReceipt();
        sim.reviewDecision = BD_VISIBLE_COMPLETE;
        blocked(step);
        blocked(BD_VISIBLE_RETURN);
        assert(shop_stopped_clean(&shop) && shop.submits == (step == BD_VISIBLE_RESULT));
    }

    // A speech hold invalidates the outstanding approval but preserves a
    // verified task-owned prefix. A fresh review may replace that prefix.
    startSearch(BD_VISIBLE_REVIEW);
    firstChunk();
    assert(pollStep(BD_VISIBLE_HOLD) == BD_VISIBLE_COMPLETE);
    blocked(BD_VISIBLE_TYPE);
    request(BD_VISIBLE_SEARCH, @"replacement");
    complete(BD_VISIBLE_RESOLVE, BD_VISIBLE_RESULT);
    assert(shop_verified(&shop, literal.UTF8String) && sim.approvals == 3);

    // Once Return has reached the target a hold may reconcile its receipt.
    startSearch(BD_VISIBLE_RETURN);
    assert(pollStep(BD_VISIBLE_HOLD) == BD_VISIBLE_COMPLETE);
    complete(BD_VISIBLE_RESULT, BD_VISIBLE_RESULT);
    assert(shop_verified(&shop, literal.UTF8String));
}

static void checkReceipts(void) {
    const int steps[] = { BD_VISIBLE_CLICK, BD_VISIBLE_TYPE, BD_VISIBLE_RETURN };
    for (size_t i = 0; i < sizeof steps / sizeof *steps; ++i) {
        startSearch(steps[i] - 1);
        sim.takeoverAfterPost = YES;
        int before = sim.effects;
        assert(pollStep(steps[i]) == BD_VISIBLE_UNCERTAIN && sim.effects == before + 1);
        sim.takeover = sim.takeoverAfterPost = NO;
        blocked(steps[i]);
        assert(shop.submits == (steps[i] == BD_VISIBLE_RETURN ? 1 : 0));
    }
    start(1);
    sim.holdReceipt = YES;
    assert(pollStep(BD_VISIBLE_RESOLVE) == BD_VISIBLE_PENDING && delayedReceipt);
    request(BD_VISIBLE_APP, @"Editor");
    sim.holdReceipt = NO;
    complete(BD_VISIBLE_RESOLVE, BD_VISIBLE_RESOLVE);
    releaseReceipt();
    complete(BD_VISIBLE_TRAVEL, BD_VISIBLE_FOCUS);
    assert(adopted == editor && sim.clicks == 1);

    startSearch(BD_VISIBLE_RETURN);
    shop.render_at = 0;
    assert(blocked(BD_VISIBLE_RESULT) == BD_VISIBLE_UNVERIFIED);
    assert(shop.submits == 1 && !shop.result);
    blocked(BD_VISIBLE_RETURN);

    for (int sameWindow = 0; sameWindow <= 1; sameWindow++) {
        startSearch(BD_VISIBLE_RETURN);
        sim.now += 500;
        sim.holdReceipt = YES;
        assert(pollStep(BD_VISIBLE_RESULT) == BD_VISIBLE_PENDING && delayedReceipt);
        if (sameWindow) sim.tab++;
        else activeWindow = [NSObject new];
        releaseReceipt();
        blocked(BD_VISIBLE_RESULT);
    }
}

static void checkResultCorrections(void) {
    // A correction arriving after Return can hold the route while the
    // original, read-only receipt establishes the new results document.
    startSearch(BD_VISIBLE_RETURN);
    assert(pollStep(BD_VISIBLE_HOLD) == BD_VISIBLE_COMPLETE);
    complete(BD_VISIBLE_RESULT, BD_VISIBLE_RESULT);
    assert(sim.document == 2 && sim.url == 2 && sim.approvals == 2);
    NSString *original = literal;
    request(BD_VISIBLE_SEARCH, @"replacement after submission");
    complete(BD_VISIBLE_RESOLVE, BD_VISIBLE_RESULT);
    assert(shop_revised(&shop, original.UTF8String, literal.UTF8String));
    assert(sim.returns == 3 && sim.approvals == 3 && sim.selections == 1);

    // The window and site are identical. Even a blank field on another
    // tab or page must not receive a hover, click, keystroke or Return.
    for (int change = 0; change < 3; ++change) {
        start(3);
        complete(BD_VISIBLE_RESOLVE, BD_VISIBLE_RESULT);
        assert(!shop.query[0]);
        if (!change) sim.tab++;
        else if (change == 1) sim.document++;
        else sim.url++;
        request(BD_VISIBLE_SEARCH, @"different page");
        assert(blocked(BD_VISIBLE_RESOLVE) == BD_VISIBLE_CHANGED);
        assert(sim.hovers == 1 && sim.clicks == 1 && sim.approvals == 1 && !shop.submits);
    }

    startSearch(BD_VISIBLE_RESULT);
    sim.tab++;
    request(BD_VISIBLE_SEARCH, @"same text in a different tab");
    assert(blocked(BD_VISIBLE_RESOLVE) == BD_VISIBLE_CHANGED);
    assert(sim.clicks == 2 && shop.submits == 1 && !sim.selections);

    for (int change = 0; change < 3; ++change) {
        startSearch(BD_VISIBLE_RETURN);
        NSString *first = literal;
        if (!change) strcpy(shop.query, "not echoed at verification");
        complete(BD_VISIBLE_RESULT, BD_VISIBLE_RESULT);
        if (!change) strcpy(shop.query, first.UTF8String);
        else if (change == 1) strcpy(shop.query, "someone else's new draft");
        else assert(shop_relocate(&shop));
        request(BD_VISIBLE_SEARCH, @"do not replace");
        complete(BD_VISIBLE_RESOLVE, BD_VISIBLE_CLICK);
        assert(blocked(BD_VISIBLE_FOCUS) == BD_VISIBLE_MANUAL);
        assert(sim.approvals == 2 && shop.submits == 1 && !sim.selections);
    }

    startSearch(BD_VISIBLE_RESULT);
    request(BD_VISIBLE_SEARCH, @"declined correction");
    complete(BD_VISIBLE_RESOLVE, BD_VISIBLE_FOCUS);
    sim.reviewDecision = BD_VISIBLE_CANCELLED;
    assert(blocked(BD_VISIBLE_REVIEW) == BD_VISIBLE_CANCELLED);
    assert(sim.approvals == 2 && shop.submits == 1 && !sim.selections);
    puts("PASS  Verified results correction with fresh approval, same-site tab and draft isolation");
}

#ifdef BD_VOICE_BRIDGE_QA
int visibleFixtureSuite(void) {
#else
int main(void) {
#endif
    @autoreleasepool {
        checkDock();
        checkSpeech();
        checkHomeAndSearch();
        puts("PASS  Synthetic Dock, browser launch, two storefronts and independent submit and render receipts");
        checkMarkerAndFocus();
        checkAuthority();
        puts("PASS  Independent cursor, targeted hover, marker, focus, approval, expiry and takeover");
        checkTyping();
        checkStopAndHold();
        checkReceipts();
        checkResultCorrections();
        resetHost();
        puts("PASS  Partial keys, correction, Stop, hold and stale result isolation");
        printf("PASS  %d offline native scenarios\n", scenarios);
    }
    return 0;
}

#ifdef BD_VOICE_BRIDGE_QA
#import "VoiceBridgeDockQA.h"
#endif
