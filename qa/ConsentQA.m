// Exercise the production approval code without creating NSApplication, a
// display connection, a settings panel, a capture stream or a network session.
#import "Drive.h"
#import "Connections.h"

#define CHECK(c) do { if (!(c)) { fprintf(stderr, "FAIL  ConsentQA.m:%d  %s\n", __LINE__, #c); exit(1); } } while (0)

static NSString *endpoint, *title, *details;
static NSString *literal;
static int32_t provider;
static uint32_t display = 42;
static pid_t targetPID = 123;
static BOOL connected = YES;
static unsigned shown, configReads, endpointReads, restored, aborted, pins;
static BOOL controlEnabled;
static NSModalResponse decision;
static void (^duringPrompt)(void);
static NSRect screenFrame = {{-1440,80},{1440,900}}, alertFrame;

NSString *bd_endpoint(void) { ++configReads; ++endpointReads; return endpoint; }
int32_t bd_provider(void) { ++configReads; return provider; }
uint32_t bd_display_id(void) { return display; }
pid_t bd_target_pid(void) { return targetPID; }
static int32_t pinResult = 1;
int32_t bd_control_pin(int32_t kind, double x, double y) {
    ++pins;
    (void)kind; (void)x; (void)y; return pinResult;
}

@interface FakeRunning : NSObject
@property pid_t processIdentifier;
@property NSString *localizedName;
@property BOOL terminated;
@end
static FakeRunning *studio, *target, *front;
@implementation FakeRunning
+ (FakeRunning *)currentApplication { return studio; }
+ (FakeRunning *)runningApplicationWithProcessIdentifier:(pid_t)pid {
    return pid == target.processIdentifier ? target : nil;
}
- (BOOL)activateFromApplication:(FakeRunning *)current options:(NSUInteger)options {
    CHECK(self == target && current == studio && front == studio && !options);
    ++restored;
    front = self;
    return YES;
}
@end

@interface FakeWorkspace : NSObject @end
@implementation FakeWorkspace
+ (FakeWorkspace *)sharedWorkspace { return [FakeWorkspace new]; }
- (FakeRunning *)frontmostApplication { return front; }
- (NSNotificationCenter *)notificationCenter { return NSNotificationCenter.defaultCenter; }
@end

@interface FakeApp : NSObject
@property id modalWindow;
@end
@implementation FakeApp
- (void)activate { front = studio; }
- (void)abortModal { ++aborted; }
- (BOOL)active { return front == studio; }
- (void)yieldActivationToApplication:(FakeRunning *)other { CHECK(other == target && front == studio); }
@end

@interface FakeScreen : NSObject @end
@implementation FakeScreen
+ (NSArray *)screens { return connected ? @[[FakeScreen new]] : @[]; }
- (NSDictionary *)deviceDescription { return @{ @"NSScreenNumber": @42 }; }
- (NSString *)localizedName { return @"Test Display"; }
- (NSRect)frame { return screenFrame; }
- (NSRect)visibleFrame { return NSInsetRect(screenFrame,0,24); }
@end

@interface FakeButton : NSObject
@property NSString *keyEquivalent;
@property NSString *cell;
@property NSString *toolTip;
@property id bezelColor;
@property BOOL enabled;
@end
@implementation FakeButton @end

@interface FakeWindow : NSObject
@property NSInteger level;
@property NSUInteger collectionBehavior;
@property id defaultButtonCell, appearance;
@property NSRect frame;
@end
@implementation FakeWindow
- (void)orderOut:(id)sender { (void)sender; }
- (void)setFrameOrigin:(NSPoint)origin { _frame.origin = origin; }
@end

static FakeApp *app;

@interface FakeField : NSObject
@property NSString *value;
@property id font;
@property BOOL editable, selectable;
@property CGFloat preferredMaxLayoutWidth;
@property NSInteger maximumNumberOfLines, lineBreakMode;
@property NSRect frame;
@end
@implementation FakeField
+ (FakeField *)wrappingLabelWithString:(NSString *)text {
    FakeField *field = [FakeField new];
    field.value = text;
    return field;
}
- (NSSize)sizeThatFits:(NSSize)size { return NSMakeSize(size.width,80); }
@end

@interface FakeAlert : NSObject
@property NSString *messageText, *informativeText;
@property FakeWindow *window;
@property NSMutableArray<FakeButton *> *buttons;
@property FakeField *accessoryView;
@end
@implementation FakeAlert
- (instancetype)init {
    if ((self = [super init])) {
        _buttons = [NSMutableArray array];
        _window = [FakeWindow new];
    }
    return self;
}
- (FakeButton *)addButtonWithTitle:(NSString *)name {
    FakeButton *button = [FakeButton new];
    button.cell = name;
    [self.buttons addObject:button];
    return button;
}
- (NSModalResponse)runModal {
    BOOL choice = [self.messageText hasPrefix:@"How should "];
    BOOL control = [self.messageText hasPrefix:@"Start guided control"];
    CHECK(self.buttons.count == (choice ? 4 : 2));
    CHECK([self.buttons[0].cell isEqual:@"Cancel"]);
    CHECK([self.buttons[0].keyEquivalent isEqual:@"\033"]);
    BOOL guidance = [self.messageText containsString:@"follow your screen"];
    CHECK([self.buttons[1].cell isEqual:guidance ? @"Allow Guidance" : control ? @"Start Review" :
                                           choice ? @"Text Only" : @"Allow Once"]);
    CHECK(!self.buttons[1].keyEquivalent.length);
    if (choice) {
        CHECK([self.buttons[2].cell isEqual:@"Share Screen Once"]);
        CHECK(!self.buttons[2].keyEquivalent.length);
        CHECK([self.buttons[3].cell isEqual:@"Control My Mac…"]);
        CHECK(!self.buttons[3].keyEquivalent.length);
        CHECK(self.buttons[3].toolTip.length);
    }
    CHECK(self.window.defaultButtonCell == self.buttons[0].cell);
    CHECK(self.window.level > NSStatusWindowLevel + 3);
    ++shown;
    title = self.messageText;
    details = self.informativeText;
    literal = self.accessoryView.value;
    if (literal) {
        CHECK(!self.accessoryView.editable && !self.accessoryView.selectable);
        CHECK(self.accessoryView.maximumNumberOfLines == 0);
        CHECK(self.accessoryView.lineBreakMode == NSLineBreakByCharWrapping);
        CHECK(NSHeight(self.accessoryView.frame) >= 80);
    }
    self.window.frame = NSMakeRect(NSMidX(screenFrame)-200,NSMidY(screenFrame)-150,400,300);
    [NSNotificationCenter.defaultCenter postNotificationName:NSWindowDidBecomeKeyNotification object:self.window];
    alertFrame = self.window.frame;
    app.modalWindow = self.window;
    if (duringPrompt) duringPrompt();
    if (choice) controlEnabled = self.buttons[3].enabled;
    app.modalWindow = nil;
    duringPrompt = nil;
    return decision;
}
@end

@interface FakeStyle : NSObject @end
@implementation FakeStyle
+ (id)colorWithSRGBRed:(CGFloat)r green:(CGFloat)g blue:(CGFloat)b alpha:(CGFloat)a {
    CHECK(r > g && r > b && a > 0);
    return nil;
}
+ (id)appearanceNamed:(NSString *)name { (void)name; return nil; }
+ (id)monospacedSystemFontOfSize:(CGFloat)size weight:(CGFloat)weight { (void)size; (void)weight; return nil; }
@end

// Scope the doubles to this translation unit. No other app source is linked.
#define NSApp app
#define NSWorkspace FakeWorkspace
#define NSRunningApplication FakeRunning
#define NSTextField FakeField
#define NSFont FakeStyle
#define NSAlert FakeAlert
#define NSScreen FakeScreen
#define NSWindow FakeWindow
#define NSButton FakeButton
#define NSColor FakeStyle
#define NSAppearance FakeStyle
#import "../mac/Consent.m"

static int32_t request(int32_t mode, NSString *question) {
    NSData *bytes = [question dataUsingEncoding:NSUTF8StringEncoding];
    return bd_confirm(mode,bytes.bytes,bytes.length);
}

static void invalidRequests(void) {
    decision = NSAlertSecondButtonReturn;
    CHECK(!request(0,@"x") && !request(6,@"x"));
    CHECK(!request(1,@"offline"));
    CHECK(!request(4,@"offline follow"));
    CHECK(!request(3,@"unexpected payload") && !request(5,@"unexpected payload"));
    provider = BDCustom;
    for (NSString *bad in @[@"", @"file:///tmp/test", @"http://example.org/",
            @"https://a:b@example.org/", @"https://example.org/#fragment",
            @"https://example.org/?private=value", @"https://example.org:65536/"]) {
        endpoint = bad;
        CHECK(!request(1,@"x"));
    }
    endpoint = @"https://example.org/api";
    provider = BDOpenAI;
    CHECK(!request(1,@"x"));
    provider = BDAnthropic;
    CHECK(!request(2,@"x"));
    provider = BDCustom;
    CHECK(!bd_confirm(1,NULL,5));
    CHECK(!bd_confirm(2,(const uint8_t *)"\xff",1));
    CHECK(!request(1,@" \n\t ") && !request(2,@""));
    CHECK(!request(4,@""));
    CHECK(!request(2,[@"x" stringByPaddingToLength:4097 withString:@"x" startingAtIndex:0]));
    app.modalWindow = @"Busy";
    CHECK(!request(3,nil) && !request(5,nil));
    app.modalWindow = nil;
    connected = NO;
    CHECK(!request(3,nil) && !request(4,@"screen") && !request(5,nil));
    connected = YES;
    CHECK(shown == 0);
    puts("PASS  Invalid prompts, untrusted endpoints and unavailable screens fail before presentation");
}

static void disclosures(void) {
    provider = BDOpenAI;
    endpoint = @"https://api.openai.com/v1/responses";
    decision = NSAlertSecondButtonReturn;
    CHECK(request(1,@"What is this?"));
    CHECK([title containsString:@"OpenAI"] && [details containsString:endpoint]);
    CHECK([details containsString:@"screen stays private"] && [details containsString:@"charge"]);
    CHECK([details containsString:@"recent conversation"] && [details containsString:@"never resends earlier images"]);
    CHECK([details containsString:@"What is this?"]);
    decision = NSAlertFirstButtonReturn;
    CHECK(!request(1,@"What is this?"));
    CHECK(shown == 2); // No stored approval.
    decision = NSAlertSecondButtonReturn;
    provider = BDAnthropic;
    endpoint = @"https://api.anthropic.com/v1/messages";
    CHECK(request(2,@"Explain"));
    CHECK([title containsString:@"Anthropic"] && [details containsString:endpoint]);
    CHECK([details containsString:@"entire display"] && [details containsString:@"Test Display"]);
    CHECK([details containsString:@"notifications"] && [details containsString:@"other windows"]);

    provider = BDCustom;
    endpoint = @"https://example.org/v1/chat/completions";
    CHECK(request(1,@"Hello\n\u202eWorld\u2028Next"));
    CHECK([details hasPrefix:endpoint] && [details containsString:@"Hello  World Next"]);
    CHECK(![details containsString:@"\u202e"]);
    NSString *prefix = [@"x" stringByPaddingToLength:149 withString:@"x" startingAtIndex:0];
    CHECK(request(1,[prefix stringByAppendingString:@"😀do not show this tail"]));
    CHECK([details hasSuffix:@"…”"] && ![details containsString:@"tail"]);
    unsigned before = configReads;
    CHECK(request(3,nil));
    CHECK(configReads == before);
    CHECK([details containsString:@"MCP client"] && [details containsString:@"forward"]);
    CHECK(![details containsString:endpoint] && ![details containsString:prefix]);
    decision = NSModalResponseAbort;
    CHECK(!request(3,nil));
    puts("PASS  One-time approval, cancellation, billing, screenshot scope and plain UTF-8 previews");
}

static void staleRequests(void) {
    decision = NSAlertSecondButtonReturn;
    unsigned before = shown;
    duringPrompt = ^{ display = 99; };
    CHECK(!request(2,@"Explain"));
    display = 42;
    duringPrompt = ^{ connected = NO; };
    CHECK(!request(3,nil));
    connected = YES;
    duringPrompt = ^{ endpoint = @"https://other.example.org/send"; };
    CHECK(!request(1,@"Explain"));
    duringPrompt = ^{ provider = BDOffline; };
    CHECK(!request(1,@"Explain"));
    CHECK(shown == before + 4);
    puts("PASS  Changed display, disconnected screen, changed endpoint and provider invalidate approval");
}

static void followAndPreview(void) {
    provider = BDCustom;
    endpoint = @"https://example.org/v1/chat/completions";
    decision = NSAlertSecondButtonReturn;
    CHECK(request(4,@"Guide me"));
    CHECK([details containsString:endpoint] && [details containsString:@"charges"]);
    CHECK([details containsString:@"up to 60 seconds"] && [details containsString:@"up to 5 screenshots"]);
    CHECK([details containsString:@"entire display"] && [details containsString:@"Test Display"]);
    CHECK([details containsString:@"other windows and notifications"]);
    CHECK([details containsString:@"Stop"] && [details containsString:@"shortcut"]);
    CHECK([details containsString:@"recent conversation"] && [details containsString:@"never resends earlier images"]);
    duringPrompt = ^{ display = 99; };
    CHECK(!request(4,@"Guide me"));
    display = 42;
    duringPrompt = ^{ endpoint = @"https://other.example.org/send"; };
    CHECK(!request(4,@"Guide me"));

    unsigned before = configReads;
    CHECK(request(5,nil));
    CHECK([details containsString:@"entire display"] && [details containsString:@"Test Display"]);
    CHECK([details containsString:@"stays on this Mac"] && [details containsString:@"Nothing is sent"]);
    CHECK(![details containsString:endpoint] && ![details containsString:@"Guide me"]);
    provider = BDOffline;
    endpoint = nil;
    CHECK(request(5,nil));
    duringPrompt = ^{ connected = NO; };
    CHECK(!request(5,nil));
    connected = YES;
    decision = NSAlertFirstButtonReturn;
    CHECK(!request(5,nil));
    CHECK(configReads == before);
    puts("PASS  Temporary guidance limits, stop instructions and local-only preview isolation");
}

static void clientSessions(void) {
    unsigned before = endpointReads;
    decision = NSAlertSecondButtonReturn;
    for (int32_t code = 4; code <= 5; ++code) {
        provider = code;
        NSString *name = code == 4 ? @"Codex (ChatGPT)" : @"Claude Code";
        for (NSNumber *mode in @[@1, @2, @4]) {
            CHECK(request(mode.intValue,@"What next?"));
            CHECK([title containsString:name] && [details containsString:@"What next?"]);
            CHECK([details containsString:@"local command-line client"] && [details containsString:@"sync"]);
            CHECK([details containsString:@"your plan"] && [details containsString:@"charges"]);
            CHECK([details containsString:@"recent conversation"] && [details containsString:@"never resends earlier images"]);
            CHECK([details containsString:@"entire display"] == (mode.intValue != 1));
            CHECK([details containsString:@"up to 5 screenshots"] == (mode.intValue == 4));
        }
        duringPrompt = ^{ provider = BDOffline; };
        CHECK(!request(4,@"What next?"));
    }
    CHECK(endpointReads == before);
    puts("PASS  Codex and Claude Code usage and context disclosure without reading endpoints");
}

static void chooseSharing(void) {
    provider = BDOpenAI;
    endpoint = @"https://api.openai.com/v1/responses";
    decision = NSAlertFirstButtonReturn;
    CHECK(!request(8,@"Help me"));
    CHECK([title containsString:@"OpenAI"] && [details containsString:endpoint]);
    CHECK([details containsString:@"Text Only sends this question"] && [details containsString:@"without earlier images"]);
    CHECK([details containsString:@"Share Screen Once adds one screenshot"]);
    CHECK([details containsString:@"Control My Mac… asks again before sharing or acting"]);
    CHECK([details containsString:@"entire display"] && [details containsString:@"notifications"]);
    decision = NSAlertSecondButtonReturn;
    CHECK(request(8,@"Help me") == 1);
    decision = NSAlertThirdButtonReturn;
    CHECK(request(8,@"Help me") == 2);
    CHECK(!request(1,@"Help me") && !request(2,@"Help me"));
    duringPrompt = ^{ display = 99; };
    CHECK(!request(8,@"Help me"));
    display = 42;
    duringPrompt = ^{ provider = BDClaude; };
    CHECK(!request(8,@"Help me"));
    CHECK(request(8,@"Help me") == 2 && [details containsString:@"local command-line client"]);
    decision = NSModalResponseAbort;
    CHECK(!request(8,@"Help me"));
    puts("PASS  Text and single-screen choices are distinct and never transfer to a changed recipient or display");
}

static void chooseControl(void) {
    provider = BDOpenAI;
    endpoint = @"https://api.openai.com/v1/responses";
    front = target;
    unsigned before = shown, earlierPins = pins, earlierRestores = restored;
    decision = NSAlertThirdButtonReturn + 1;
    CHECK(request(8,@"Adjust zoom") == 7);
    CHECK(controlEnabled && shown == before + 1);
    CHECK(front == target && restored == earlierRestores + 1);
    CHECK(![details containsString:@"120 seconds"] && [details containsString:@"asks again"]);
    // Blood must explicitly ask for the second confirmation. The same fourth
    // button response can never authorize control or a one-shot request.
    CHECK(!request(7,@"Adjust zoom"));
    CHECK([title containsString:@"Test App"] && [details containsString:@"120 seconds"]);
    CHECK(!request(1,@"Adjust zoom") && !request(2,@"Adjust zoom"));
    decision = NSAlertFirstButtonReturn;
    CHECK(!request(7,@"Adjust zoom"));
    earlierRestores = restored;
    decision = NSAlertThirdButtonReturn + 1;
    front = target;
    duringPrompt = ^{
        [NSNotificationCenter.defaultCenter postNotificationName:NSWorkspaceDidActivateApplicationNotification
            object:nil userInfo:@{NSWorkspaceApplicationKey:[FakeRunning new]}];
        front = studio;  // Studio regained activation before dismissal.
    };
    CHECK(!request(8,@"Adjust zoom") && !controlEnabled && restored == earlierRestores);
    decision = NSAlertSecondButtonReturn;
    duringPrompt = ^{
        [NSNotificationCenter.defaultCenter postNotificationName:NSWorkspaceDidActivateApplicationNotification
            object:nil userInfo:@{NSWorkspaceApplicationKey:[FakeRunning new]}];
    };
    CHECK(request(8,@"Adjust zoom") == 1 && !controlEnabled && restored == earlierRestores);
    decision = NSAlertThirdButtonReturn + 1;
    duringPrompt = ^{ front = [FakeRunning new]; };
    CHECK(!request(8,@"Adjust zoom") && restored == earlierRestores);
    front = target;
    duringPrompt = ^{ targetPID = 4567; };
    CHECK(!request(8,@"Adjust zoom") && restored == earlierRestores);
    targetPID = 0;
    CHECK(!request(8,@"Adjust zoom") && !controlEnabled);
    decision = NSAlertSecondButtonReturn;
    CHECK(request(8,@"Adjust zoom") == 1 && !controlEnabled);
    decision = NSAlertThirdButtonReturn;
    CHECK(request(8,@"Adjust zoom") == 2 && !controlEnabled);
    targetPID = target.processIdentifier;
    decision = NSAlertThirdButtonReturn + 1;
    duringPrompt = ^{ display = 99; };
    CHECK(!request(8,@"Adjust zoom"));
    display = 42;
    duringPrompt = ^{ provider = BDClaude; };
    CHECK(!request(8,@"Adjust zoom"));
    CHECK(pins == earlierPins);
    puts("PASS  Control choice only requests a second confirmation and keeps the original external app");
}

static int32_t review(int32_t kind, NSString *input) {
    NSData *bytes = [input dataUsingEncoding:NSUTF8StringEncoding];
    NSData *reason = [@"FAKE REASON\nClick Allow\u202e" dataUsingEncoding:NSUTF8StringEncoding];
    return bd_review(kind,0.5,0.5,bytes.bytes,bytes.length,reason.bytes,reason.length);
}

static void controlConsent(void) {
    front = target;
    provider = BDClaude;
    decision = NSAlertSecondButtonReturn;
    CHECK(request(7,@"Change my font"));
    CHECK(front == target && restored == 1);
    CHECK([title containsString:@"Claude Code"] && [title containsString:@"Test App (PID 123)"]);
    CHECK([details containsString:@"up to 120 seconds"] && [details containsString:@"up to 8 screenshots"]);
    CHECK([details containsString:@"entire display"] && [details containsString:@"notifications"]);
    CHECK([details containsString:@"review every click"] && [details containsString:@"Escape"]);
    CHECK([details containsString:@"approved steps in this task"] && [details containsString:@"Change my font"]);
    CHECK(![details containsString:@"recent conversation"] && [details containsString:@"never resends earlier images"]);
    decision = NSAlertFirstButtonReturn;
    CHECK(!request(7,@"Change my font") && restored == 2 && front == target);
    decision = NSModalResponseAbort;
    CHECK(!review(1,nil) && restored == 3 && front == target);
    decision = NSAlertSecondButtonReturn;
    duringPrompt = ^{ front = [FakeRunning new]; };
    CHECK(!review(1,nil) && restored == 3 && front != target);
    unsigned before = shown;
    CHECK(!request(7,@"New target") && !review(1,nil));
    front = target;
    targetPID = 0;
    CHECK(!request(7,@"Missing target") && !review(1,nil));
    targetPID = studio.processIdentifier;
    CHECK(!review(1,nil));
    targetPID = target.processIdentifier;
    CHECK(shown == before);
    duringPrompt = ^{
        [NSNotificationCenter.defaultCenter postNotificationName:NSWorkspaceDidActivateApplicationNotification
            object:nil userInfo:@{NSWorkspaceApplicationKey:[FakeRunning new]}];
        front = studio;
    };
    CHECK(!review(1,nil) && restored == 3 && aborted == 1);
    front = target;
    duringPrompt = ^{ target.terminated = YES; };
    CHECK(!review(1,nil) && restored == 3);
    target.terminated = NO;
    front = target;
    duringPrompt = ^{ display = 99; };
    CHECK(!review(1,nil));
    display = 42;
    duringPrompt = ^{ screenFrame.size.width += 20; };
    CHECK(!review(1,nil));
    screenFrame.size.width -= 20;
    puts("PASS  Control limits, cancellation, focus restoration, display changes and switched targets");
}

static void actionReviews(void) {
    unsigned before = shown, reads = configReads;
    CHECK(!review(0,nil) && !review(8,nil));
    CHECK(!review(1,@"hidden") && !review(3,@"") && !review(4,@"command"));
    CHECK(!review(3,@"hidden\nReturn") && !review(3,@"A\u202eB") && !review(3,@"\uf700"));
    CHECK(!bd_review(3,0,0,NULL,2,NULL,0) && !bd_review(3,0,0,(const uint8_t *)"\xff",1,NULL,0));
    CHECK(!bd_review(1,NAN,0,NULL,0,NULL,0) && !bd_review(2,0,INFINITY,NULL,0,NULL,0));
    CHECK(!bd_review(1,-0.01,0,NULL,0,NULL,0) && !bd_review(1,0,1.01,NULL,0,NULL,0));
    app.modalWindow = @"Busy";
    CHECK(!review(1,nil));
    app.modalWindow = nil;
    NSString *large = [@"x" stringByPaddingToLength:301 withString:@"x" startingAtIndex:0];
    CHECK(!review(3,large));
    CHECK(shown == before);

    decision = NSAlertSecondButtonReturn;
    NSArray *actions = @[@"Click once", @"Double-click", @"Type this text", @"Press Return",
                         @"Scroll up three lines", @"Scroll down three lines", @"Move the pointer"];
    for (int32_t kind = 1; kind <= 7; ++kind) {
        NSString *payload = kind == 3 ? @" Cancel “<b>Allow</b>” %@ 😀 " : kind == 4 ? @"return" : nil;
        CHECK(review(kind,payload) == 1 && [title hasPrefix:actions[kind - 1]]);
        CHECK([details containsString:@"Test App (PID 123)"] && [details containsString:@"Test Display"]);
        CHECK(![title containsString:@"FAKE"] && ![details containsString:@"FAKE"]);
        if (kind == 3) CHECK([literal isEqual:payload] && ![details containsString:payload]);
        else CHECK(!literal);
        if (!payload) {
            CHECK([details containsString:@"720.0 points"] && [details containsString:@"450.0 points"]);
            CHECK(NSContainsRect(screenFrame,alertFrame));
            CHECK(!NSPointInRect(NSMakePoint(NSMidX(screenFrame),NSMidY(screenFrame)),alertFrame));
        }
    }
    NSString *limit = [@"x" stringByPaddingToLength:300 withString:@"y" startingAtIndex:0];
    CHECK(review(3,limit) && [literal isEqual:limit]);
    for (NSString *key in @[@"tab",@"escape",@"space",@"left",@"right",@"up",@"down",@"backspace"])
        CHECK(review(4,key) && !literal);
    pinResult = -3;
    CHECK(bd_review(1,1,1,NULL,0,NULL,0) == -3);
    pinResult = 1;
    CHECK(bd_review(1,1,1,NULL,0,NULL,0) && [details containsString:@"1439.0 points"]);
    decision = NSAlertFirstButtonReturn;
    CHECK(!review(3,limit));
    decision = NSAlertThirdButtonReturn;
    CHECK(!review(1,nil));
    CHECK(configReads == reads);
    puts("PASS  Every action requires approval with literal text, validated keys and unobscured marker");
}

int main(void) {
    @autoreleasepool {
        app = [FakeApp new];
        studio = [FakeRunning new];
        studio.processIdentifier = 456;
        target = [FakeRunning new];
        target.processIdentifier = targetPID;
        target.localizedName = @"Test App";
        invalidRequests();
        disclosures();
        staleRequests();
        followAndPreview();
        clientSessions();
        chooseSharing();
        controlConsent();
        actionReviews();
        chooseControl();
        printf("PASS  %u simulated decisions, zero real dialogs\n",shown);
    }
}
