// Exercise the production AppKit views with no TCC, audio, screen pixels,
// Keychain, provider, system pane, event posting or persistent defaults.
#import "../mac/Drive.h"
#import "../mac/Connections.h"
#import "../mac/RealtimeAudio.h"
#import "../mac/SetupArtwork.h"
#import <AVFoundation/AVFoundation.h>
#import <ApplicationServices/ApplicationServices.h>
#include <assert.h>

static int grants, requests, received;
static BOOL finished, connected;
static void (^reply)(BOOL);
#ifndef BD_NATIVE_SETUP
static NSString *shortcut = @"⌃ Space", *output;
NSString *bd_shortcut_name(void) { return shortcut; }
#endif
static NSURL *opened;
static AVAuthorizationStatus auth;
static NSWindow *modal;
static NSString *bundlePath = @"/Applications/BloodDrive.app", *frontID, *paneTitle;
static int windowID, activations;
static BOOL hidden;
static CFArrayRef fixtureWindows(void) {
    if (!windowID) return NULL;
    NSDictionary *bounds = CFBridgingRelease(CGRectCreateDictionaryRepresentation(CGRectMake(80,80,720,600)));
    return CFBridgingRetain(@[@{(id)kCGWindowOwnerPID:@42, (id)kCGWindowLayer:@0,
        (id)kCGWindowNumber:@(windowID), (id)kCGWindowBounds:bounds, (id)kCGWindowName:paneTitle ?: @""}]);
}
int32_t bd_voice_provider(void) { return BDVoiceOpenAI; }
NSString *bd_voice_endpoint(void) { return connected ? @"wss://fixture.invalid" : nil; }
@interface Fixture : NSObject
@end
@implementation Fixture
+ (Fixture *)sharedWorkspace { return [self new]; }
+ (Fixture *)mainBundle { return [self new]; }
+ (NSScreen *)mainScreen { return (id)[self new]; }
+ (NSArray<NSScreen *> *)screens { return @[[self mainScreen]]; }
- (NSRect)frame { return NSMakeRect(0,0,1440,900); }
- (NSRect)visibleFrame { return NSMakeRect(0,30,1440,840); }
- (NSString *)bundlePath { return bundlePath; }
- (NSURL *)bundleURL { return [NSURL fileURLWithPath:bundlePath isDirectory:YES]; }
- (NSString *)bundleIdentifier { return frontID; }
- (BOOL)isHidden { return hidden; }
- (pid_t)processIdentifier { return 42; }
- (NSRunningApplication *)frontmostApplication { return frontID ? (id)self : nil; }
- (NSNotificationCenter *)notificationCenter {
    static NSNotificationCenter *center;
    if (!center) center = [NSNotificationCenter new];
    return center;
}
+ (Fixture *)standardUserDefaults { return [self new]; }
+ (AVAuthorizationStatus)authorizationStatusForMediaType:(id)type { return auth; }
+ (void)authorize:(void (^)(BOOL))callback { ++requests; reply = callback; }
- (BOOL)boolForKey:(NSString *)key { assert([key isEqual:@"BloodDrive.SetupCompleted"]); return finished; }
- (void)setBool:(BOOL)value forKey:(NSString *)key { assert([key isEqual:@"BloodDrive.SetupCompleted"]); finished = value; }
- (NSImage *)iconForFile:(NSString *)path { return [NSWorkspace.sharedWorkspace iconForFile:path]; }
- (BOOL)accessibilityDisplayShouldReduceMotion { return YES; }
- (BOOL)openURL:(NSURL *)url { opened = url; return YES; }
- (NSImage *)applicationIconImage { return [[NSImage alloc] initWithContentsOfFile:@"Resources/AppIcon.icns"]; }
- (NSWindow *)modalWindow { return modal; }
- (void)activate { ++activations; }
- (NSModalResponse)runModalForWindow:(NSWindow *)window { abort(); }
- (void)stopModalWithCode:(NSModalResponse)code { received = (int)code; }
- (void)abortModal { received = 0; }
@end
#ifndef BD_NATIVE_SETUP
@interface TestPanel : NSPanel
@property BOOL shown;
@end
@implementation TestPanel
- (void)makeKeyAndOrderFront:(id)sender {}
- (BOOL)isVisible { return _shown; }
- (void)orderFrontRegardless { _shown = YES; }
- (void)orderOut:(id)sender { _shown = NO; }
@end
#define NSPanel TestPanel
static Fixture *app;
#define NSApp app
#endif
#define AVMediaTypeAudio @"audio"
#define AVCaptureDevice Fixture
#define BDRealtimeAudio Fixture
#define NSWorkspace Fixture
#define NSUserDefaults Fixture
#define NSBundle Fixture
#define NSScreen Fixture
#define AXIsProcessTrusted() ((grants & 1) != 0)
#define CGPreflightScreenCaptureAccess() ((grants & 2) != 0)
#define CGWindowListCopyWindowInfo(a,b) fixtureWindows()
#import "../mac/Setup.m"
#undef NSApp

#ifdef BD_NATIVE_SETUP
// The normal Mac integration target runs the real Blood startup and AppKit
// modal loops. A private Carbon event exercises the registered shortcut.
extern void qa_setup_press_shortcut(void);
int32_t qa_setup_start(void) {
    __block int index = 0;
    NSTimer *timer = [NSTimer timerWithTimeInterval:0.10 repeats:YES block:^(NSTimer *tick) {
        BDSetup *page = activeSetup;
        if (!page || NSApp.modalWindow != page.panel) return;
        assert(!requests);
        switch (index) {
            case 0: {
                assert(page.page == AccessPage && !page.next.enabled);
                frontID = @"com.apple.systempreferences";
                windowID = 41;
                [page.access performClick:nil];
                assert([opened.absoluteString hasSuffix:@"Privacy_Accessibility"]);
                NSPanel *helper = page.helper;
                assert(helper.visible);
                frontID = @"com.apple.finder";
                [page positionGuide];
                assert(!helper.visible && !page.helper);
                frontID = @"com.apple.systempreferences";
                [page.access performClick:nil];
                helper = page.helper;
                assert(helper.visible);
                BDAppDrag *drag = (id)helper.contentView.subviews.lastObject;
                [drag draggingSession:(id)helper endedAtPoint:NSMakePoint(400,600) operation:NSDragOperationCopy];
                assert(!helper.visible && !page.helper && !page.next.enabled && !page.record.enabled);
                puts("PASS  Native helper hides on app switch and drop before a simulated delayed grant");
                grants = DesktopAX;
                break;
            }
            case 1:
                if (!page.record.enabled) return;
                assert(!page.helper && !page.next.enabled);
                [page.record performClick:nil];
                assert([opened.absoluteString hasSuffix:@"Privacy_ScreenCapture"]);
                grants = DesktopReady;
                break;
            case 2:
                if (!page.next.enabled) return;
                [page.next performClick:nil];
                break;
            case 3: case 5:
                assert(page.page == ShortcutPage);
                if (bd_shortcut_name()) qa_setup_press_shortcut();
                else [page.next performClick:nil];
                break;
            case 4:
                assert(page.page == VoicePage);
                [page back:nil];
                break;
            default:
                assert(page.page == VoicePage && !requests);
                [tick invalidate];
                [page.next performClick:nil];
                puts("PASS  Mac setup, two simulated grants, shortcut, Back and Continue without voice");
        }
        ++index;
    }];
    [NSRunLoop.mainRunLoop addTimer:timer forMode:NSModalPanelRunLoopMode];
    return bd_setup_start();
}
#else
// Use AppKit's actual termination path inside a modal session. The delegate
// cancels only so this isolated fixture can report whether AppKit consulted it.
@interface SetupQuitProbe : NSObject <NSApplicationDelegate>
@property BOOL consulted;
@end
@implementation SetupQuitProbe
- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication *)sender {
    self.consulted = YES;
    return NSTerminateCancel;
}
@end

static BOOL quitDuringSetup(NSPanel *window) {
    NSApplication *application = NSApplication.sharedApplication;
    id<NSApplicationDelegate> previous = application.delegate;
    SetupQuitProbe *probe = [SetupQuitProbe new];
    application.delegate = probe;
    NSTimer *timer = [NSTimer timerWithTimeInterval:0.01 repeats:NO block:^(NSTimer * __unused tick) {
        assert(application.modalWindow == window);
        NSAppleEventDescriptor *quit = [NSAppleEventDescriptor
            appleEventWithEventClass:kCoreEventClass eventID:kAEQuitApplication
            targetDescriptor:NSAppleEventDescriptor.currentProcessDescriptor
            returnID:kAutoGenerateReturnID transactionID:kAnyTransactionID];
        AppleEvent replyEvent = {typeNull, NULL};
        OSErr error = [NSAppleEventManager.sharedAppleEventManager dispatchRawAppleEvent:quit.aeDesc
            withRawReply:&replyEvent handlerRefCon:(SRefCon)&replyEvent];
        AEDisposeDesc(&replyEvent);
        assert(error == noErr);
        [application abortModal];
    }];
    [NSRunLoop.mainRunLoop addTimer:timer forMode:NSModalPanelRunLoopMode];
    [application runModalForWindow:window];
    application.delegate = previous;
    return probe.consulted;
}

static void render(NSView *view, NSString *name) {
    [view layoutSubtreeIfNeeded];
    NSBitmapImageRep *rep = [view bitmapImageRepForCachingDisplayInRect:view.bounds];
    assert(rep);
    [view cacheDisplayInRect:view.bounds toBitmapImageRep:rep];
    NSData *png = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    assert([png writeToFile:[output stringByAppendingPathComponent:name] atomically:YES]);
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        assert(argc == 2);
        output = @(argv[1]);
        [[NSApplication sharedApplication] finishLaunching];
        app = [Fixture new];
        assert(bd_setup_start() == 2);
        activeSetup = [BDSetup new];
        BDSetup *setup = activeSetup;
        modal = setup.panel;
        NSString *installed = bundlePath;
        bundlePath = [NSHomeDirectory() stringByAppendingPathComponent:@"Downloads/Unpacked/BloodDrive.app"];
        [setup loadPage:AccessPage];
        [setup allow:setup.access];
        assert(!setup.access.enabled && !setup.record.enabled && !setup.helper && !opened);
        assert([setup.instructions.stringValue containsString:@"Applications"]);
        render(setup.root,@"00-move-to-applications.png");
        assert(needsInstall(@"/Volumes/BloodDrive/BloodDrive.app",NSHomeDirectory()));
        assert(needsInstall(@"/private/tmp/AppTranslocation/X/d/BloodDrive.app",NSHomeDirectory()));
        assert(!needsInstall(@"/Users/test/Downloads-old/App.app",@"/Users/test"));
        assert(!needsInstall(@"/Users/test/Applications/App.app",@"/Users/test"));
        bundlePath = installed;
        puts("PASS  No file drag or permission handoff from Downloads, installer or translocated app");
        [setup loadPage:AccessPage];
        assert(setup.access.enabled && !setup.record.enabled && !setup.next.enabled);
        [setup advance:nil];
        assert(!received && !opened && !requests);
        [setup allow:setup.record];
        assert(!opened && !setup.helper);
        render(setup.root,@"01-permissions.png");
        grants = DesktopScreen;
        [setup refresh:grants];
        assert(setup.access.enabled && setup.record.hidden && ![setup.record.superview viewWithTag:100].hidden && !setup.next.enabled);
        [setup allow:setup.access];
        assert([opened.absoluteString hasSuffix:@"Privacy_Accessibility"] && setup.helper.worksWhenModal);
        assert(!setup.helper.visible);
        render(setup.helper.contentView,@"02-drag-guide.png");
        setup.opened -= 4;
        [setup positionGuide];
        assert(!setup.helper && !activations); // No fake frame or stolen focus after timeout.
        frontID = @"com.apple.systempreferences";
        windowID = 77;
        [setup allow:setup.access];
        assert(setup.helper.visible && setup.settingsWindow == 77);
        NSPanel *old = setup.helper;
        frontID = @"com.apple.finder";
        [app.notificationCenter postNotificationName:NSWorkspaceDidActivateApplicationNotification
            object:nil userInfo:@{NSWorkspaceApplicationKey:app}];
        assert(!old.visible && !setup.helper && !activations);
        frontID = @"com.apple.systempreferences";
        [setup positionGuide];
        assert(!setup.helper);
        [setup allow:setup.access];
        hidden = YES;
        [setup positionGuide];
        assert(!setup.helper && !activations);
        hidden = NO;
        [setup allow:setup.access];
        windowID = 0;
        [setup positionGuide];
        assert(!setup.helper && !activations);
        windowID = 77;
        [setup allow:setup.access];
        windowID = 78;
        [setup positionGuide];
        assert(!setup.helper);
        paneTitle = @"Accessibility";
        [setup allow:setup.access];
        setup.opened -= 1;
        [setup positionGuide];
        paneTitle = @"Wi-Fi";
        [setup positionGuide];
        assert(!setup.helper && !activations);
        paneTitle = nil;
        [setup allow:setup.access];
        frontID = @"com.apple.finder";
        [setup positionGuide];
        assert(!setup.helper && !activations);
        frontID = @"com.apple.systempreferences";
        [setup allow:setup.access];
        puts("PASS  No helper on background switch, hide, close, window or visible title change, or missing window");
        assert([setup.helper.contentView.subviews.lastObject isKindOfClass:BDAppDrag.class]);
        BDAppDrag *drag = (id)setup.helper.contentView.subviews.lastObject;
        assert([drag draggingSession:(id)app sourceOperationMaskForDraggingContext:NSDraggingContextOutsideApplication] & NSDragOperationCopy);
        assert(!([drag draggingSession:(id)app sourceOperationMaskForDraggingContext:NSDraggingContextOutsideApplication] & NSDragOperationDelete));
        assert(NSWidth(setup.helper.frame) > 0 && NSHeight(setup.helper.frame) > 0);
        NSPoint drop = NSMakePoint(NSMidX(setup.settingsBounds),NSMidY(setup.settingsBounds));
        [drag draggingSession:(id)app endedAtPoint:NSMakePoint(-10000,-10000) operation:NSDragOperationNone];
        assert(setup.helper.visible);
        [drag draggingSession:(id)app endedAtPoint:drop operation:NSDragOperationCopy];
        assert(!setup.helper && setup.access.enabled && !setup.next.enabled && !activations);
        assert([setup.feedback.stringValue containsString:@"older entry"]);
        // An enabled switch belonging to another signature gives this
        // process no access. The first real grant must clear the hint and
        // expose Done, even if the drag guide has already disappeared.
        [setup refresh:desktopBits()];
        assert(!setup.access.hidden && setup.access.enabled && !setup.next.enabled);
        grants = DesktopAX;
        [setup refresh:desktopBits()];
        assert(setup.access.hidden && ![setup.access.superview viewWithTag:100].hidden);
        assert(!setup.feedback.stringValue.length && setup.record.enabled && !setup.next.enabled);
        assert(activations == 1); // Return to setup when the real grant arrives while Settings is in front.
        grants = DesktopScreen;
        [setup refresh:desktopBits()];
        assert(!setup.access.hidden && !setup.next.enabled);
        puts("PASS  A delayed grant replaces Allow with Done and clears stale feedback, then revocation restores Allow");
        [setup allow:setup.access];
        [drag draggingSession:(id)app endedAtPoint:drop operation:NSDragOperationCopy];
        assert(setup.helper.visible); // A late callback cannot dismiss the new panel.
        drag = (id)setup.helper.contentView.subviews.lastObject;
        [drag draggingSession:(id)app endedAtPoint:drop operation:NSDragOperationNone];
        assert(!setup.helper && setup.access.enabled && !setup.next.enabled);
        [setup allow:setup.access];
        assert(activations == 1);
        [setup dismissGuide:nil];
        assert(!setup.helper && activations == 2);
        puts("PASS  Accepted and duplicate drops dismiss without granting access, cancellation retries, stale callback ignored");
        grants = DesktopAX;
        [setup refresh:grants];
        assert(!setup.access.enabled && setup.record.enabled && !setup.next.enabled);
        [setup allow:setup.record];
        assert([opened.absoluteString hasSuffix:@"Privacy_ScreenCapture"]);
        drag = (id)setup.helper.contentView.subviews.lastObject;
        [drag draggingSession:(id)app endedAtPoint:drop operation:NSDragOperationCopy];
        assert(!setup.helper && !setup.next.enabled && !setup.record.hidden);
        assert([setup.feedback.stringValue containsString:@"Quit & Reopen"]);
        assert(quitDuringSetup(setup.panel));
        assert(!finished && !requests);
        grants = DesktopReady;
        BDSetup *reopened = [BDSetup new];
        [reopened loadPage:AccessPage];
        assert(reopened.next.enabled && reopened.access.hidden && reopened.record.hidden);
        assert(!reopened.feedback.stringValue.length && !requests && !finished);
        [reopened end];
        puts("PASS  Modal screen setup delivers Quit to AppKit's delegate and a fresh panel rechecks both grants");
        [setup refresh:grants];
        assert(!setup.helper && setup.next.enabled && !setup.record.enabled && !requests);
        render(setup.root,@"03-ready.png");
        [setup advance:nil];
        assert(received == 1);
        NSRect safe = NSMakeRect(-1440,24,1440,876);
        NSRect dest = helperFrame(NSMakeRect(-985,102,722,717),safe);
        assert(NSContainsRect(safe,dest) && NSMaxX(dest) == -275 && NSMinY(dest) == 115);
        assert(NSContainsRect(safe,helperFrame(NSMakeRect(-1450,-130,720,410),safe)));
        puts("PASS  Two ordered permissions, existing grants, drag URL target, grant refresh and secondary display geometry");
        [setup loadPage:ShortcutPage];
        assert([setup.art.shortcut isEqual:shortcut]);
        render(setup.root,@"04-shortcut.png");
        shortcut = nil;
        [setup loadPage:ShortcutPage];
        assert(setup.next.enabled && setup.next.superview == setup.root);
        [setup back:nil];
        assert(received == -1);
        [setup loadPage:VoicePage];
        assert([setup.feedback.stringValue containsString:@"API key"] && !requests);
        render(setup.root,@"05-voice.png");
        [setup advance:nil];
        assert(received == 1 && !requests);
        connected = YES;
        [setup loadPage:VoicePage];
        assert(![setup.feedback.stringValue containsString:@"API key"] && !requests);
        auth = AVAuthorizationStatusDenied;
        [setup speak:setup.mic];
        assert(!requests && [opened.absoluteString hasSuffix:@"Privacy_Microphone"]);
        auth = AVAuthorizationStatusNotDetermined;
        [setup speak:setup.mic];
        [setup speak:setup.mic];
        assert(requests == 1);
        [setup advance:nil];
        reply(YES);
        assert(received == 1);
        [setup loadPage:VoicePage];
        [setup speak:setup.mic];
        reply(NO);
        assert(requests == 2 && setup.mic.enabled && received == 1);
        [setup speak:setup.mic];
        [setup back:nil];
        reply(YES);
        assert(received == -1);
        auth = AVAuthorizationStatusAuthorized;
        [setup loadPage:VoicePage];
        [setup speak:setup.mic];
        reply(YES);
        assert(received == 2);
        modal = nil;
        grants = 0;
        assert(bd_setup(FinishSetup) == -1 && !finished);
        grants = DesktopReady;
        assert(bd_setup(FinishSetup) == 1 && finished && !activeSetup && bd_setup_start() == 1);
        grants = DesktopScreen;
        assert(bd_setup_start() == 3);
        puts("PASS  Shortcut fallback, skip without mic access, denial, late grants, explicit voice and repair after revocation");
    }
    return 0;
}
#endif
