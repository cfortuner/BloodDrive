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
static BOOL changedOnWrite, changedMenu;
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
    return YES;
}
@end

static int pastes, drafts, values;
static BOOL trusted, secure, testWritable;
static double now;
static BOOL delayed;
double bd_now(void) { return now; }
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
    ++drafts;
    nodes[@"field"][@"AXValue"] = (__bridge NSString *)value;
    return kAXErrorSuccess;
}
static AXError dispatchPaste(AXUIElementRef node, CFStringRef action) {
    assert([(__bridge NSString *)node isEqual:@"paste"] && CFEqual(action, kAXPressAction));
    assert([board.types containsObject:@"public.file-url"]);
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
                    @"AXMenuItemCmdModifiers":@0} mutableCopy]
    };
}

static BDComposer *pin(void) {
    int32_t status = 0;
    BDComposer *composer = [BDComposer pinPID:pid error:&status];
    assert(status == 0 && [composer.destination isEqual:@"Test Chat — Review"]);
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
    assert([composer draft:@"Please review this."] == 1 && drafts == 1);
    assert([composer verifyDraft:@"Please review this."] == 2);
    assert([composer draft:@"Second"] < 0 && pastes == 1 && drafts == 1);
    nodes[@"group"][@"AXChildren"] = @[@"field"];
    assert([composer verifyDraft:@"Please review this."] < 0);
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

static void pipeline(NSURL *directory) {
    setup();
    clip = [directory URLByAppendingPathComponent:@"clip.mov"];
    assert([@"fixture" writeToURL:clip atomically:YES encoding:NSUTF8StringEncoding error:nil]);
    assert(bd_transfer_start(3, NULL, 0) == 1);
    [pending selected:clip];
    assert(tick() == 1 && !pastes && !drafts);
    [pending approveDraft:@"Review this recording."];
    assert(tick() == 1 && !pastes && !drafts);
    assert(tick() == 1 && pastes == 1 && !drafts);
    assert(tick() == 1 && !drafts);
    nodes[@"group"][@"AXChildren"] = @[@"button", @"field"];
    assert(tick() == 1 && !drafts && !board.types.count);
    assert(tick() == 1 && drafts == 1);
    assert(tick() == 2 && !pending && pastes == 1 && drafts == 1);
    assert([nodes[@"field"][@"AXValue"] isEqual:@"Review this recording."]);
}

int main(int argc, char **argv) {
    @autoreleasepool {
        assert(argc == 2);
        happy();
        denied();
        changed();
        clipboard();
        pipeline([NSURL fileURLWithPath:@(argv[1]) isDirectory:YES]);
        puts("PASS  Synthetic composer • reviewed paste, unsent draft, target validation and cancellation");
    }
}
