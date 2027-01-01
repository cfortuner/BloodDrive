// Fake chat, AX node IDs and in-memory pasteboard. No AppKit objects, real
// clipboard, events, user settings or network services.
#import "../mac/Drive.h"
#import <ApplicationServices/ApplicationServices.h>
#import <Carbon/Carbon.h>
#include <assert.h>
#include <unistd.h>
#ifdef NDEBUG
#error "Composer QA requires assertions"
#endif

@interface FakeChat : NSObject
@property pid_t processIdentifier;
@property BOOL hidden, terminated;
@property NSString *localizedName;
@property FakeChat *frontmostApplication;
@end
static FakeChat *chat, *studio;
static NSURL *clip;
@implementation FakeChat
+ (FakeChat *)runningApplicationWithProcessIdentifier:(pid_t)pid {
    return chat.processIdentifier == pid ? chat : nil;
}
+ (FakeChat *)sharedWorkspace { return chat; }
+ (FakeChat *)currentApplication { return studio; }
- (NSNotificationCenter *)notificationCenter { return NSNotificationCenter.defaultCenter; }
- (id)modalWindow { return nil; }
- (void)yieldActivationToApplication:(FakeChat *)app { assert(app == chat); }
- (BOOL)activateFromApplication:(FakeChat *)app options:(NSUInteger)options {
    assert(self == chat && app == studio && !options);
    chat.frontmostApplication = self;
    return YES;
}
@end

@interface TestBoard : NSObject
@property NSInteger changeCount;
@property NSArray *types;
@property NSMutableDictionary *data;
@end
static TestBoard *board;
static double now;
static BOOL changedOnWrite, changedMenu, replaceOnWrite, takeoverOnWrite, takeover, blocked, watching;
static BOOL expireOnWrite, speechOnWrite, voiceBlocked;
static NSDictionary<NSString *,NSMutableDictionary *> *nodes;
@implementation TestBoard
+ (TestBoard *)generalPasteboard { return board; }
- (NSInteger)prepareForNewContentsWithOptions:(NSUInteger)option {
    assert(option == NSPasteboardContentsCurrentHostOnly);
    return [self clearContents];
}
- (NSInteger)clearContents { _types = @[]; return ++_changeCount; }
- (BOOL)setString:(NSString *)value forType:(NSString *)key {
    assert([key isEqual:@"public.file-url"] && [value isEqual:clip.absoluteString]);
    _data = [@{key:value} mutableCopy];
    return YES;
}
- (BOOL)setData:(NSData *)value forType:(NSString *)key { _data[key] = value; return YES; }
- (BOOL)writeObjects:(NSArray<TestBoard *> *)items {
    assert(items.count == 1 && items.firstObject.data[@"org.nspasteboard.TransientType"]);
    _types = items.firstObject.data.allKeys;
    ++_changeCount;
    if (changedOnWrite) chat.hidden = YES;
    if (changedMenu) nodes[@"paste"][@"AXTitle"] = @"Send";
    if (takeoverOnWrite) takeover = YES;
    if (speechOnWrite) voiceBlocked = YES;
    if (expireOnWrite) now += 20;
    if (replaceOnWrite)
        assert([@"changed" writeToURL:clip atomically:YES encoding:NSUTF8StringEncoding error:nil]);
    return YES;
}
@end

static int pastes, drafts, values;
static BOOL trusted, secure, testWritable;
static BOOL delayed;
double bd_now(void) { return now; }
uint32_t bd_display_id(void) { return 1; }
int32_t bd_provider(void) { return 2; }
int32_t bd_voice_input_blocked(int32_t dock) { assert(!dock); return voiceBlocked; }
int32_t bd_intervention(int32_t active) { watching = active; return active && takeover; }
static pid_t pid;
pid_t bd_target_pid(void) { return pid; }
int32_t bd_control_bind(void) { return trusted ? 1 : -2; }
void bd_control_clear(void) {}

static AXError fakeAttribute(AXUIElementRef node, CFStringRef key, CFTypeRef *out) {
    NSString *label = (__bridge NSString *)key;
    if (delayed && [label isEqual:@"AXMenuItemCmdChar"]) now += 200;
    if ([label isEqual:@"AXValue"]) {
        assert([(__bridge NSString *)node isEqual:@"field"]);
        ++values;
    }
    id value = [label isEqual:@"AXNumberOfCharacters"] ?
        @([nodes[(__bridge NSString *)node][@"AXValue"] length]) : nodes[(__bridge NSString *)node][label];
    if (!value) return kAXErrorAttributeUnsupported;
    *out = CFBridgingRetain(value);
    return kAXErrorSuccess;
}
static AXError writeDraft(AXUIElementRef node, CFStringRef key, CFTypeRef value) {
    assert([(__bridge NSString *)node isEqual:@"field"] && CFEqual(key, kAXValueAttribute));
    assert(!blocked && !secure && !takeover && ![nodes[@"field"][@"AXValue"] length]);
    ++drafts;
    nodes[@"field"][@"AXValue"] = (__bridge NSString *)value;
    return kAXErrorSuccess;
}
static AXError dispatchPaste(AXUIElementRef node, CFStringRef action) {
    assert([(__bridge NSString *)node isEqual:@"paste"] && CFEqual(action, kAXPressAction));
    assert([board.types containsObject:@"public.file-url"]);
    assert(!blocked && !secure && !takeover && ![nodes[@"field"][@"AXValue"] length]);
    ++pastes;
    return kAXErrorSuccess;
}
#define NSRunningApplication FakeChat
#define NSWorkspace FakeChat
#define NSPasteboard TestBoard
#define NSPasteboardItem TestBoard
#define NSPasteboardTypeFileURL @"public.file-url"
#define AXIsProcessTrusted() trusted
#define IsSecureEventInputEnabled() secure
#define AXUIElementGetTypeID CFStringGetTypeID
#define AXUIElementGetPid(node,out) ((*(out) = pid), kAXErrorSuccess)
#define AXUIElementCreateApplication(p) ((AXUIElementRef)CFRetain(CFSTR("app")))
#define AXUIElementSetMessagingTimeout(node,t) ((void)0)
#define AXUIElementCopyAttributeValue fakeAttribute
#define AXUIElementIsAttributeSettable(node,key,out) ((*(out) = testWritable), kAXErrorSuccess)
#define AXUIElementSetAttributeValue writeDraft
#define AXUIElementPerformAction dispatchPaste
#import "../mac/Composer.m"
#define NSApp studio
#define NSWorkspaceDidActivateApplicationNotification @"FakeActivation"
#define NSWorkspaceApplicationKey @"FakeApplication"
#define BD_TEST_TRANSFER
#import "../mac/Transfer.m"

@implementation BDTransfer (Presentation)
- (void)choose { chat.frontmostApplication = studio; }
- (void)review { chat.frontmostApplication = studio; }
- (void)dismiss {}
@end

static void setup(void) {
    assert(!pending && !watching);
    pid = getpid()+1;
    clip = [NSURL fileURLWithPath:@"/fixture/clip.mov" isDirectory:NO];
    chat = [FakeChat new];
    studio = [FakeChat new];
    studio.processIdentifier = getpid();
    chat.processIdentifier = pid;
    chat.localizedName = @"Test Chat";
    chat.frontmostApplication = chat;
    board = [TestBoard new];
    trusted = testWritable = YES;
    changedOnWrite = changedMenu = secure = delayed = NO;
    replaceOnWrite = takeoverOnWrite = takeover = blocked = expireOnWrite = NO;
    speechOnWrite = voiceBlocked = NO;
    now = 0;
    pastes = drafts = values = 0;
    nodes = @{
        @"app":[@{@"AXFocusedWindow":@"window", @"AXFocusedUIElement":@"field", @"AXMenuBar":@"bar"} mutableCopy],
        @"window":[@{@"AXTitle":@"Review", @"AXDocument":@"https://example.invalid/one"} mutableCopy],
        @"field":[@{@"AXRole":@"AXTextArea", @"AXWindow":@"window", @"AXParent":@"group", @"AXValue":@"",
                    @"AXEnabled":@YES, @"AXPlaceholderValue":@"Write a message"} mutableCopy],
        @"group":[@{@"AXRole":@"AXGroup", @"AXParent":@"window", @"AXChildren":@[@"field"]} mutableCopy],
        @"web":[@{@"AXRole":@"AXWebArea", @"AXURL":@"https://example.invalid/chat/one"} mutableCopy],
        @"button":[@{@"AXRole":@"AXButton", @"AXTitle":@"Remove file clip.mov"} mutableCopy],
        @"bar":[@{@"AXChildren":@[@"edit"]} mutableCopy],
        @"edit":[@{@"AXRole":@"AXMenuBarItem", @"AXTitle":@"Edit", @"AXChildren":@[@"menu"]} mutableCopy],
        @"menu":[@{@"AXRole":@"AXMenu", @"AXChildren":@[@"paste"]} mutableCopy],
        @"paste":[@{@"AXRole":@"AXMenuItem", @"AXTitle":@"Paste", @"AXMenuItemCmdChar":@"v",
                    @"AXMenuItemCmdModifiers":@0, @"AXEnabled":@YES} mutableCopy]
    };
}

static BDComposer *pin(void) {
    int32_t status = 0;
    BDComposer *composer = [BDComposer pinPID:pid error:&status];
    assert(status == 0 && [composer.destination isEqual:@"Test Chat — Review"]);
    composer.permit = ^BOOL { return !blocked; };
    return composer;
}

static void happy(void) {
    setup();
    BDComposer *composer = pin();
    assert([composer attach:clip] == 1 && pastes == 1);
    assert([composer verifyAttachment:clip] == 1);
    assert([composer attach:clip] < 0 && [composer draft:@"Premature"] < 0);
    nodes[@"group"][@"AXChildren"] = @[@"field", @"button"];
    nodes[@"button"][@"AXTitle"] = @"Remove file other.mov";
    assert([composer verifyAttachment:clip] == 1);
    nodes[@"button"][@"AXTitle"] = @"Remove file clip.mov";
    assert([composer verifyAttachment:clip] == 2 && board.types.count == 0);
    assert(composer.upload == BDUploadUnknown);
    assert([composer draft:@"Please review this."] == 1 && drafts == 1);
    assert([composer verifyDraft:@"Please review this."] == 2);
    assert([composer draft:@"Second"] < 0 && pastes == 1 && drafts == 1);
    nodes[@"group"][@"AXChildren"] = @[@"field"];
    assert([composer verifyDraft:@"Please review this."] == -14);
    [composer cancel];
}

static void denied(void) {
    setup();
    int32_t status = 0;
    trusted = NO;
    assert(![BDComposer pinPID:pid error:&status] && status == -2);
    trusted = YES;
    nodes[@"field"][@"AXProtectedContent"] = @YES;
    assert(![BDComposer pinPID:pid error:NULL] && !values);
    nodes[@"field"][@"AXProtectedContent"] = @NO;
    nodes[@"field"][@"AXSubrole"] = @"AXSecureTextField";
    assert(![BDComposer pinPID:pid error:NULL] && !values);
    [nodes[@"field"] removeObjectForKey:@"AXSubrole"];
    nodes[@"field"][@"AXPlaceholderValue"] = @"Search messages";
    assert(![BDComposer pinPID:pid error:NULL] && !values);
    nodes[@"field"][@"AXPlaceholderValue"] = @"Compose message";
    nodes[@"field"][@"AXValue"] = @"Existing draft";
    assert(![BDComposer pinPID:pid error:NULL]);
    assert(!drafts && !pastes && !values);

    setup();
    BDComposer *composer = [BDComposer pinPID:pid error:NULL];
    assert([composer attach:clip] < 0 && [composer draft:@"Missing permit"] < 0);
    assert(!drafts && !pastes && !board.changeCount);
    composer.permit = ^BOOL { return !blocked; };
    blocked = YES;
    assert([composer attach:clip] < 0 && [composer draft:@"Revoked permit"] < 0);
    assert(!drafts && !pastes && !board.changeCount);
}

static void changed(void) {
    for (NSString *key in @[@"AXDocument", @"AXTitle", @"AXFocusedUIElement", @"AXFocusedWindow",
                             @"AXParent", @"AXWindow", @"AXValue"]) {
        setup();
        BDComposer *composer = pin();
        NSString *node = [key hasPrefix:@"AXFocused"] ? @"app" : nodes[@"window"][key] ? @"window" : @"field";
        nodes[node][key] = @"changed";
        assert([composer draft:@"Hello"] < 0 && [composer attach:clip] < 0 && !pastes && !drafts);
    }
    setup();
    BDComposer *composer = pin();
    assert([composer draft:@"Hello\n"] < 0 && !drafts);
    secure = YES;
    assert([composer draft:@"Hello"] < 0 && !drafts);
    secure = NO;
    testWritable = NO;
    assert([composer draft:@"Hello"] < 0 && !drafts);
    testWritable = YES;
    [composer cancel];
    assert([composer draft:@"Hello"] < 0 && [composer attach:clip] < 0 && !pastes && !drafts);
    setup();
    nodes[@"group"][@"AXParent"] = @"web";
    composer = [BDComposer pinPID:pid error:NULL];
    assert([composer.destination isEqual:@"Test Chat · example.invalid — Review"]);
    composer.permit = ^BOOL { return YES; };
    nodes[@"web"][@"AXURL"] = @"https://example.invalid/chat/two";
    assert([composer draft:@"Hello"] < 0 && [composer attach:clip] < 0 && !pastes && !drafts);
    nodes[@"web"][@"AXURL"] = @"http://example.invalid/chat/one";
    assert(![BDComposer pinPID:pid error:NULL]);
}

static void clipboard(void) {
    setup();
    BDComposer *composer = pin();
    board.types = @[@"org.nspasteboard.ConcealedType"];
    assert([composer attach:clip] < 0 && !board.changeCount && !pastes);
    board.types = @[];
    nodes[@"group"][@"AXChildren"] = @[@"field", @"button"];
    assert([composer attach:clip] < 0 && !board.changeCount && !pastes);
    nodes[@"group"][@"AXChildren"] = @[@"field"];
    nodes[@"paste"][@"AXTitle"] = @"Send";
    assert([composer attach:clip] < 0 && !board.changeCount && !pastes);
    nodes[@"paste"][@"AXTitle"] = @"Paste";
    delayed = YES;
    assert([composer attach:clip] < 0 && !board.changeCount && !pastes);
    delayed = NO;
    changedOnWrite = YES;
    assert([composer attach:clip] < 0 && !board.types.count && !pastes);
    setup();
    composer = pin();
    changedMenu = YES;
    assert([composer attach:clip] < 0 && !board.types.count && !pastes);
    setup();
    composer = pin();
    assert([composer attach:clip] == 1);
    ++board.changeCount;
    board.types = @[@"user-copy"];
    nodes[@"group"][@"AXChildren"] = @[@"button", @"field"];
    assert([composer verifyAttachment:clip] < 0 && [composer draft:@"Unexpected"] < 0);
    [composer cancel];
    assert([board.types isEqual:@[@"user-copy"]]);
    setup();
    composer = pin();
    assert([composer attach:clip] == 1 && board.types.count);
    [composer cancel];
    assert(!board.types.count && [composer verifyAttachment:clip] < 0);
}

// Drive the production transfer and composer together. Only the panels,
// desktop APIs and AX target are simulated. The file exists in a test dir.
static int tick(void) {
    now += 250;
    return bd_transfer_state();
}

static void approved(NSURL *directory) {
    setup();
    clip = [directory URLByAppendingPathComponent:@"clip.mov"];
    assert([@"fixture" writeToURL:clip atomically:YES encoding:NSUTF8StringEncoding error:nil]);
    assert(bd_transfer_start(3, NULL, 0) == 1);
    [pending selected:clip];
    assert(tick() == 1 && !pastes && !drafts);
    [pending approveDraft:@"Review this recording."];
    assert(tick() == 1 && !pastes && !drafts);
}

static void pasted(NSURL *directory) {
    approved(directory);
    assert(tick() == 1 && pastes == 1 && !drafts);
    assert(tick() == 1 && !drafts);
    nodes[@"group"][@"AXChildren"] = @[@"button", @"field"];
}

static void pipeline(NSURL *directory) {
    pasted(directory);
    nodes[@"button"][@"AXValueDescription"] = @"Upload complete";
    assert(tick() == 1 && !drafts && !board.types.count && pending.composer.upload == BDUploadComplete);
    assert(tick() == 1 && drafts == 1);
    assert(tick() == 2 && !pending && pastes == 1 && drafts == 1);
    assert([nodes[@"field"][@"AXValue"] isEqual:@"Review this recording."]);

    // Q23. A Remove button alone proves only that a new chip appeared.
    pasted(directory);
    assert(tick() == 1 && !drafts && !board.types.count);
    assert(tick() == 1 && drafts == 1);
    assert(tick() == 5 && !pending && pastes == 1 && drafts == 1);

    pasted(directory);
    nodes[@"button"][@"AXDescription"] = @"Uploading";
    assert(tick() == 1 && !drafts && !board.types.count);
    assert(tick() == 1 && !drafts);
    nodes[@"button"][@"AXDescription"] = @"Upload failed";
    assert(tick() == -9 && !pending && !drafts && pastes == 1);

    pasted(directory);
    nodes[@"button"][@"AXValueDescription"] = @"Error";
    assert(tick() == -9 && !pending && !drafts && pastes == 1);

    pasted(directory);
    nodes[@"button"][@"AXDescription"] = @"Uploaded";
    assert(tick() == 1 && !drafts);
    nodes[@"button"][@"AXDescription"] = @"Upload rejected";
    assert(tick() == -9 && !drafts && pastes == 1);

    pasted(directory);
    assert(tick() == 1 && tick() == 1 && drafts == 1);
    nodes[@"button"][@"AXHelp"] = @"Could not upload file";
    assert(tick() == -13 && drafts == 1 && pastes == 1);

    pasted(directory);
    nodes[@"button"][@"AXDescription"] = @"Upload complete";
    assert(tick() == 1 && tick() == 1 && drafts == 1);
    nodes[@"field"][@"AXValue"] = @"Review this recording. ";
    assert(tick() == 3 && drafts == 1 && pastes == 1 && tick() == -1);

    pasted(directory);
    assert(tick() == 1 && tick() == 1 && drafts == 1);
    nodes[@"group"][@"AXChildren"] = @[@"field"];
    assert(tick() == -14 && drafts == 1 && pastes == 1);

    pasted(directory);
    nodes[@"button"][@"AXFilename"] = @"/other/clip.mov";
    assert(tick() == -7 && !drafts && !board.types.count);
    pasted(directory);
    nodes[@"group"][@"AXChildren"] = @[@"button", @"field", @"button"];
    assert(tick() == -7 && !drafts && !board.types.count);
}

static void interrupted(NSURL *directory) {
    // Replacing a selected file or taking over during clipboard preparation
    // must still prevent the Paste command and clear only our own item.
    approved(directory);
    replaceOnWrite = YES;
    assert(tick() == -12 && !pastes && !drafts && !board.types.count);
    approved(directory);
    takeoverOnWrite = YES;
    assert(tick() == -12 && !pastes && !drafts && !board.types.count);
    approved(directory);
    speechOnWrite = YES;
    assert(tick() == -12 && !pastes && !drafts && !board.types.count);
    approved(directory);
    now = pending.phaseUntil - 260;
    expireOnWrite = YES;
    assert(tick() == -12 && !pastes && !drafts && !board.types.count);
    approved(directory);
    nodes[@"group"][@"AXIdentifier"] = @"different-thread";
    assert(tick() == -3 && !pastes && !drafts && !board.changeCount);
    approved(directory);
    nodes[@"app"][@"AXFocusedUIElement"] = @"different-field";
    assert(tick() == -3 && !pastes && !drafts && !board.changeCount);

    // Q24. Post-paste partial effects survive expiry and cancellation.
    approved(directory);
    assert(tick() == 1 && pastes == 1 && board.types.count);
    now = pending.phaseUntil;
    [pending.watchdog fire];
    assert(!board.types.count && !pending.url && !pending.composer && !watching);
    assert(tick() == -7 && !drafts && !pending);
    pasted(directory);
    assert(tick() == 1 && pending.attached && !drafts);
    bd_transfer_reset();
    assert(!pending && !watching && !board.types.count && tick() == -1 && !drafts);

    pasted(directory);
    assert(tick() == 1 && !drafts);
    nodes[@"field"][@"AXValue"] = @"A human draft";
    assert(tick() == 6 && !drafts && !values && [nodes[@"field"][@"AXValue"] isEqual:@"A human draft"]);
    pasted(directory);
    assert(tick() == 1 && !drafts);
    nodes[@"field"][@"AXSubrole"] = @"AXSecureTextField";
    assert(tick() == 6 && !drafts && !values);
    pasted(directory);
    assert(tick() == 1 && !drafts);
    nodes[@"window"][@"AXDocument"] = @"https://example.invalid/two";
    assert(tick() == 6 && !drafts && !values);
}

int main(int argc, char **argv) {
    @autoreleasepool {
        assert(argc == 2);
        happy();
        denied();
        changed();
        clipboard();
        NSURL *directory = [NSURL fileURLWithPath:@(argv[1]) isDirectory:YES];
        pipeline(directory);
        interrupted(directory);
        puts("PASS  Q23/Q24 · synthetic clipboard, upload evidence, unsent draft and dispatch guards");
    }
}
