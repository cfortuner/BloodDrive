// Drive the production app state machine without enumerating installations,
// launching processes, opening windows, or querying the computer's AX tree.
#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#import <Carbon/Carbon.h>
#include <assert.h>
#include <unistd.h>
#ifdef NDEBUG
#error "Applications QA must run with assertions"
#endif

@interface TestApp : NSObject
@property pid_t processIdentifier;
@property BOOL terminated, hidden;
@property NSURL *bundleURL;
@property NSApplicationActivationPolicy activationPolicy;
@end
@implementation TestApp @end
typedef void (^Completion)(TestApp *, NSError *);

@interface TestConfig : NSObject
@property BOOL allowsRunningApplicationSubstitution, promptsUserIfNeeded;
@end
@implementation TestConfig
+ (TestConfig *)configuration { return [TestConfig new]; }
@end

@interface TestWorkspace : NSObject
@property TestApp *frontmostApplication;
@property NSURL *defaultHandler;
@property NSArray<NSURL *> *handlers;
@end
static TestWorkspace *workspace;
static Completion launchResult;
static NSURL *requested;
static int launches;
@implementation TestWorkspace
+ (TestWorkspace *)sharedWorkspace { return workspace; }
- (NSURL *)URLForApplicationToOpenURL:(NSURL *)url {
    assert([url.absoluteString isEqual:@"https://example.invalid/"]);
    return self.defaultHandler;
}
- (NSArray<NSURL *> *)URLsForApplicationsToOpenURL:(NSURL *)url {
    assert([url.absoluteString isEqual:@"https://example.invalid/"]);
    return self.handlers;
}
- (void)openApplicationAtURL:(NSURL *)url configuration:(TestConfig *)config completionHandler:(Completion)reply {
    assert(!config.allowsRunningApplicationSubstitution && !config.promptsUserIfNeeded);
    launchResult = reply;
    requested = url;
    ++launches;
}
@end

static double now;
static uint32_t selectedDisplay;
static NSInteger decision;
static BOOL visible, trusted, secure;
static CGEventFlags heldModifiers;
static NSArray *apps, *windows;
static NSDictionary *focused, *button;
static int presses;
static NSArray *installed(NSString *name) { assert(name.length); return apps; }
static void dismissReview(void) { visible = NO; }
static NSInteger reviewDecision(void) { return decision; }
static void showReview(void) { decision = 0; visible = YES; }
uint32_t bd_display_id(void) { return selectedDisplay; }
double bd_now(void) { return now; }

static AXError readAttribute(AXUIElementRef ref, CFStringRef key, CFTypeRef *out) {
    NSDictionary *element = (__bridge NSDictionary *)ref;
    NSString *name = (__bridge NSString *)key;
    assert(![name isEqual:@"AXValue"] && ![name isEqual:@"AXTitle"]);
    id value = element[name];
    if ([name isEqual:@"AXFocusedWindow"]) value = focused;
    if ([name isEqual:@"AXWindows"]) value = windows;
    if ([name isEqual:@"AXCloseButton"]) value = button;
    if ([name isEqual:@"AXWindow"]) value = focused;
    if (!value) return kAXErrorAttributeUnsupported;
    *out = CFBridgingRetain(value);
    return kAXErrorSuccess;
}
static AXError readPID(AXUIElementRef ref, pid_t *out) {
    *out = [((__bridge NSDictionary *)ref)[@"pid"] intValue];
    return kAXErrorSuccess;
}
static AXError press(AXUIElementRef ref, CFStringRef action) {
    assert((__bridge id)ref == button && CFEqual(action,kAXPressAction));
    ++presses;
    return kAXErrorSuccess;
}

#define BD_APP_TEST
#define NSRunningApplication TestApp
#define NSWorkspace TestWorkspace
#define NSWorkspaceOpenConfiguration TestConfig
#define AXIsProcessTrusted() trusted
#define IsSecureEventInputEnabled() secure
#define CGEventSourceFlagsState(source) heldModifiers
#define AXUIElementCreateApplication(pid) ((AXUIElementRef)CFBridgingRetain(@{@"pid":@(pid)}))
#define AXUIElementGetTypeID CFDictionaryGetTypeID
#define AXUIElementSetMessagingTimeout(e,t) kAXErrorSuccess
#define AXUIElementCopyAttributeValue readAttribute
#define AXUIElementGetPid readPID
#define AXUIElementPerformAction press
#define dispatch_async(queue,block) (block)()
#import "../mac/Applications.m"

static int32_t openName(NSString *name) {
    return comparisonOpen((const uint8_t *)name.UTF8String, [name lengthOfBytesUsingEncoding:NSUTF8StringEncoding]);
}

static TestApp *fake(NSString *path) {
    TestApp *app = [TestApp new];
    app.bundleURL = [NSURL fileURLWithPath:path isDirectory:YES];
    app.processIdentifier = getpid() + 1;
    return app;
}

static void visibleResolution(TestApp *editor, TestApp *another, TestApp *exact) {
    // No process is running. Resolve from installations, never from a title,
    // an arbitrary path, or a substring of another application's name.
    NSURL *choice = exact.bundleURL;
    apps = @[editor.bundleURL, another.bundleURL];
    assert(bd_visible_bundle_status(@"Editor", &choice) == -3 && !choice);
    assert(bd_visible_bundle_status(@"itor", &choice) == -1 && !choice);
    assert(bd_visible_bundle_status(@"../Editor", &choice) == -3 && !choice);
    assert(bd_visible_bundle_status(@"Plain Editor", NULL) == -3);
    assert([bd_visible_bundle(@"Plain Editor", NO) isEqual:editor.bundleURL]);
    assert([bd_visible_bundle(@"oTher Editor.app", NO) isEqual:another.bundleURL]);
    assert(!bd_visible_bundle(@"Editor", NO));
    apps = @[editor.bundleURL, exact.bundleURL, another.bundleURL];
    assert(bd_visible_bundle_status(@"Editor", &choice) == 2 && [choice isEqual:exact.bundleURL]);
    apps = @[editor.bundleURL, editor.bundleURL];
    assert([bd_visible_bundle(@"Editor", NO) isEqual:editor.bundleURL]);
    NSURL *duplicate = [NSURL fileURLWithPath:@"/other/Plain Editor.app" isDirectory:YES];
    apps = @[editor.bundleURL, duplicate];
    assert(bd_visible_bundle_status(@"Plain Editor", &choice) == -3 && !choice);

    // Only the exact installed, registered generic HTTPS handler is eligible.
    apps = @[editor.bundleURL, another.bundleURL];
    workspace.handlers = @[editor.bundleURL, another.bundleURL];
    assert(!bd_visible_bundle(nil, YES));
    workspace.defaultHandler = another.bundleURL;
    assert([bd_visible_bundle(@"https://store.example", YES) isEqual:another.bundleURL]);
    assert(bd_visible_is_browser(editor.bundleURL) && !bd_visible_is_browser(duplicate));
    assert(!bd_visible_is_browser([NSURL URLWithString:@"https://store.example/Browser.app"]));
    workspace.handlers = @[editor.bundleURL];
    assert(!bd_visible_bundle(nil, YES));
    workspace.defaultHandler = duplicate;
    workspace.handlers = @[duplicate];
    assert(!bd_visible_bundle(nil, YES));
    workspace.defaultHandler = editor.bundleURL;
    workspace.handlers = @[editor.bundleURL];
    apps = @[duplicate, editor.bundleURL];
    assert(!bd_visible_bundle(nil, YES));
    apps = @[editor.bundleURL];
    assert(bd_app_open((const uint8_t *)"Editor", 6) < 0);
    assert(!launches && !presses && !bd_app_target() && !workspace.frontmostApplication);
    puts("PASS  Read-only visible bundle resolution, ambiguity and exact HTTPS handler (synthetic)");
}

int main(int argc, char **argv) {
    @autoreleasepool {
        assert(argc == 2);
        NSArray *roots = @[[NSString stringWithUTF8String:argv[1]].stringByResolvingSymlinksInPath];
        NSArray<NSURL *> *found = bundlesIn(@"editor",roots);
        assert(found.count == 1 && [found.firstObject.lastPathComponent isEqual:@"Plain Editor.app"]);
        assert(!bundlesIn(@"Plain",roots).count);
        workspace = [TestWorkspace new];
        TestApp *editor = fake(@"/Applications/Plain Editor.app");
        TestApp *another = fake(@"/Applications/Other Editor.app");
        TestApp *exact = fake(@"/Applications/Editor.app");
        visibleResolution(editor, another, exact);
        selectedDisplay = 6;
        trusted = YES;
        NSNumber *pid = @(editor.processIdentifier);
        NSDictionary *first = @{@"pid":pid, @"AXSubrole":@"AXStandardWindow", @"id":@1};
        NSDictionary *second = @{@"pid":pid, @"AXSubrole":@"AXStandardWindow", @"id":@2};
        button = @{@"pid":pid, @"AXSubrole":@"AXCloseButton", @"AXEnabled":@YES};
        focused = first;
        windows = @[first,second];

        apps = @[editor.bundleURL, another.bundleURL];
        for (NSString *bad in @[@"", @"  ", @"../Editor", @"Editor:cmd", @"bad\nname", @"file:///tmp/Editor.app",
                                @"~/Applications/Editor", @"app\u202ename", @".app", @"\\test"]) {
            assert(openName(bad) == -4);
        }
        assert(comparisonOpen(NULL,5) == -4 && comparisonOpen((const uint8_t *)"x",161) == -4);
        assert(openName(@"itor") == -1 && openName(@"Plain") == -1);
        assert(openName(@"editor") == -6 && !launches);
        apps = @[editor.bundleURL, another.bundleURL, exact.bundleURL];
        assert(openName(@"  eDiTor.app ") == 1 && [requested isEqual:exact.bundleURL]);
        Completion stale = launchResult;
        bd_app_reset();
        apps = @[editor.bundleURL];
        assert(openName(@"editor") == 1 && [requested isEqual:editor.bundleURL]);
        stale(exact,nil);
        workspace.frontmostApplication = exact;
        assert(bd_app_state() == 1 && !bd_app_target());
        launchResult(editor,nil);
        assert(bd_app_state() == 1 && !bd_app_target());
        workspace.frontmostApplication = editor;
        focused = nil; // Early launch reports a foreground app before a window.
        assert(bd_app_state() == 1 && !bd_app_target() && !bd_app_window());
        now += 100;
        focused = first;
        assert(bd_app_state() == 2 && bd_app_target() == editor && bd_app_window() == first);
        assert(openName(@"nothing") == -1 && bd_app_target() == editor);
        assert(openName(@"Plain Editor") == 1);
        launchResult(another,nil);
        assert(bd_app_state() == -7 && !bd_app_target());
        assert(openName(@"Editor") == 1);
        now += 10001;
        assert(bd_app_state() == -7 && !bd_app_target());
        launchResult(editor,nil);
        assert(!bd_app_target());

        trusted = NO;
        assert(openName(@"Editor") == 1);
        launchResult(editor,nil);
        assert(bd_app_state() == 2 && bd_app_target() == editor);
        assert(bd_app_close() == -2);
        trusted = YES;
        assert(bd_app_close() == -3); // New access cannot create a past pin.
        bd_app_adopt(editor);
        workspace.frontmostApplication = another; // Same PID, different instance.
        assert(bd_app_close() == -3);
        workspace.frontmostApplication = editor;
        selectedDisplay++;
        assert(bd_app_close() == -3);
        selectedDisplay--;
        focused = second;
        assert(bd_app_close() == -3);
        focused = first;
        secure = YES;
        assert(bd_app_close() == -4);
        secure = NO;
        heldModifiers = kCGEventFlagMaskAlternate;
        assert(bd_app_close() == -4);
        heldModifiers = 0;
        assert(bd_app_close() == 1 && visible && !presses);
        decision = -1;
        assert(bd_app_state() == -8 && !visible && !presses);

        bd_app_adopt(editor);
        assert(bd_app_close() == 1);
        decision = 1;
        assert(bd_app_state() == 1 && !visible && !presses);
        bd_app_reset(); // Stop after approval, before dispatch.
        now += 200;
        assert(bd_app_state() < 0 && !presses && !bd_app_target());
        bd_app_adopt(editor);
        assert(bd_app_close() == 1);
        decision = 1;
        assert(bd_app_state() == 1);
        focused = second;
        now += 200;
        assert(bd_app_state() == -3 && !presses);
        focused = first;
        bd_app_adopt(editor);
        assert(bd_app_close() == 1);
        decision = 1;
        assert(bd_app_state() == 1 && !presses);
        now += 200;
        assert(bd_app_state() == 1 && presses == 1);
        now += 200;
        assert(bd_app_state() == 1 && presses == 1); // Window is still there.
        windows = @[second];
        now += 200;
        assert(bd_app_state() == 2 && !bd_app_target() && presses == 1);
        puts("PASS  Legacy launch comparison, cancellation, close review and window verification (synthetic)");
    }
}
