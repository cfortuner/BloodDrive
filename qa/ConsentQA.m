// Exercise the production approval code without creating NSApplication, a
// display connection, a settings panel, a capture stream or a network session.
#import "Drive.h"
#import "Connections.h"

// Stand-ins for AppKit's exported constants keep this binary Foundation-only.
#define NSWindowDidBecomeKeyNotification @"FakeWindowDidBecomeKey"
#define NSWorkspaceDidActivateApplicationNotification @"FakeApplicationActivated"
#define NSWorkspaceApplicationKey @"FakeApplication"
#define NSAppearanceNameDarkAqua @"FakeDark"
#define NSFontWeightMedium ((CGFloat)0.23)

#define CHECK(c) do { if (!(c)) { fprintf(stderr, "FAIL  ConsentQA.m:%d  %s\n", __LINE__, #c); exit(1); } } while (0)

static NSString *endpoint, *title, *details;
static NSString *literal;
static int32_t provider, epoch = 1;
static NSString *bedrockModel;
static NSString *clientPath, *selectedModel;
static uint32_t display = 42;
static NSString *displayLabel = @"Test Display";
static pid_t targetPID = 123;
static BOOL connected = YES;
static unsigned shown, configReads, endpointReads, restored, aborted, pins;
static unsigned displayReads, candidateReads, authorizations;
static NSModalResponse decision;
static void (^duringPrompt)(void);
static NSRect screenFrame = {{-1440,80},{1440,900}}, alertFrame;

NSString *bd_endpoint(void) { ++configReads; ++endpointReads; return endpoint; }
int32_t bd_provider(void) { ++configReads; return provider; }
int32_t bd_provider_epoch(void) { ++configReads; return epoch; }
NSString *bd_bedrock_model(void) { ++configReads; CHECK(provider == BDBedrock); return bedrockModel; }
NSString *bd_client_binary(int32_t choice) {
    CHECK(choice == provider && (choice == BDCodex || choice == BDClaude));
    return clientPath;
}
int32_t bd_model_length(void) {
    return (int32_t)[selectedModel lengthOfBytesUsingEncoding:NSUTF8StringEncoding];
}
int32_t bd_model_byte(int32_t index) {
    CHECK(index >= 0 && index < bd_model_length());
    return ((const uint8_t *)selectedModel.UTF8String)[index];
}
uint32_t bd_display_id(void) { ++displayReads; return display; }
NSString *bd_planner_label(void) { return @"Amazon Bedrock · Test Planner"; }
static int32_t pinResult = 1;
int32_t bd_control_pin(int32_t kind, double x, double y) {
    ++pins;
    (void)kind; (void)x; (void)y; return pinResult;
}

@interface FakeRunning : NSObject
@property pid_t processIdentifier;
@property NSString *localizedName;
@property BOOL terminated, hidden;
@end
static FakeRunning *studio, *target, *front;
static BOOL rememberFront, refreshed;
pid_t bd_target_pid(void) {
    refreshed = YES;
    if (rememberFront && front && front != studio) targetPID = front.processIdentifier;
    return targetPID;
}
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

static NSArray<FakeRunning *> *candidateApps, *authorized;
static int32_t authorizationResult = 1;
static NSArray<FakeRunning *> *fakeCandidates(void) {
    ++candidateReads;
    return candidateApps;
}
static int32_t fakeAuthorize(NSArray<FakeRunning *> *selected) {
    CHECK(decision == NSAlertSecondButtonReturn);
    CHECK([title hasPrefix:@"Start a cross-app task"]);
    CHECK(selected.count <= 4);
    ++authorizations;
    authorized = [selected copy];
    return authorizationResult;
}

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
- (void)activate { CHECK(refreshed); refreshed = NO; front = studio; }
- (void)abortModal { ++aborted; }
- (BOOL)active { return front == studio; }
- (void)yieldActivationToApplication:(FakeRunning *)other { CHECK(other == target && front == studio); }
@end

@interface FakeScreen : NSObject @end
@implementation FakeScreen
+ (NSArray *)screens { return connected ? @[[FakeScreen new]] : @[]; }
- (NSDictionary *)deviceDescription { return @{ @"NSScreenNumber": @42 }; }
- (NSString *)localizedName { return displayLabel; }
- (NSRect)frame { return screenFrame; }
- (NSRect)visibleFrame { return NSInsetRect(screenFrame,0,24); }
@end

@interface FakeView : NSObject
@property NSRect frame;
@property NSMutableArray *subviews;
@end
@implementation FakeView
- (instancetype)initWithFrame:(NSRect)frame {
    if ((self = [super init])) {
        _frame = frame;
        _subviews = [NSMutableArray array];
    }
    return self;
}
- (void)addSubview:(id)view { [self.subviews addObject:view]; }
@end

@interface FakeScroll : FakeView
@property BOOL hasVerticalScroller, autohidesScrollers, drawsBackground;
@property FakeView *documentView;
@end
@implementation FakeScroll @end

@interface FakeButton : FakeView
@property NSString *keyEquivalent;
@property NSString *cell;
@property NSString *toolTip;
@property id bezelColor;
@property BOOL enabled;
@property NSInteger state, lineBreakMode;
@property (weak) id target;
@property SEL action;
@end
@implementation FakeButton
+ (instancetype)checkboxWithTitle:(NSString *)title target:(id)receiver action:(SEL)selector {
    FakeButton *button = [FakeButton new];
    button.enabled = YES;
    button.cell = title;
    button.target = receiver;
    button.action = selector;
    return button;
}
@end
static NSArray<FakeButton *> *appChecks;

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
@property id accessoryView;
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
    BOOL control = [self.messageText hasPrefix:@"Start a task in"];
    CHECK(self.buttons.count == 2);
    CHECK([self.buttons[0].cell isEqual:@"Cancel"]);
    CHECK([self.buttons[0].keyEquivalent isEqual:@"\033"]);
    BOOL guidance = [self.messageText containsString:@"follow your screen"];
    BOOL task = [self.messageText hasPrefix:@"Start a cross-app task"];
    BOOL share = [self.messageText hasPrefix:@"Share one screenshot"];
    NSString *action = [self.messageText hasPrefix:@"Stream microphone audio"] ? @"Start Listening" :
        [self.messageText hasPrefix:@"Keep this request paused"] ? @"Keep Paused" :
        guidance ? @"Follow" : control ? @"Start Task" :
        [self.messageText hasPrefix:@"Start continuous vision"] ? @"Start Vision" :
        task ? @"Start Task" : share ? @"Share Once" :
        [self.messageText hasPrefix:@"Preview this display"] ? @"Preview" : @"Allow Once";
    CHECK([self.buttons[1].cell isEqual:action]);
    CHECK(!self.buttons[1].keyEquivalent.length);
    CHECK(self.window.defaultButtonCell == self.buttons[0].cell);
    CHECK(self.window.level > NSStatusWindowLevel + 3);
    ++shown;
    title = self.messageText;
    details = self.informativeText;
    literal = nil;
    appChecks = nil;
    if (task && candidateApps.count) {
        FakeScroll *list = self.accessoryView;
        CHECK([list isKindOfClass:FakeScroll.class] && list.hasVerticalScroller);
        CHECK(NSHeight(list.frame) <= 104);
        appChecks = [list.documentView.subviews copy];
        CHECK(appChecks.count == candidateApps.count);
        for (FakeButton *check in appChecks)
            CHECK(check.state == NSControlStateValueOff && check.enabled && check.target && check.action);
    } else if (self.accessoryView) {
        FakeField *field = self.accessoryView;
        CHECK([field isKindOfClass:FakeField.class]);
        literal = field.value;
        CHECK(literal && !field.editable && !field.selectable);
        CHECK(field.maximumNumberOfLines == 0);
        CHECK(field.lineBreakMode == NSLineBreakByCharWrapping);
        CHECK(NSHeight(field.frame) >= 80);
    }
    self.window.frame = NSMakeRect(NSMidX(screenFrame)-200,NSMidY(screenFrame)-150,400,300);
    [NSNotificationCenter.defaultCenter postNotificationName:NSWindowDidBecomeKeyNotification object:self.window];
    alertFrame = self.window.frame;
    app.modalWindow = self.window;
    if (duringPrompt) duringPrompt();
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
#define NSView FakeView
#define NSScrollView FakeScroll
#define bd_control_candidates fakeCandidates
#define bd_control_authorize fakeAuthorize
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
    provider = BDOpenAI;
    endpoint = @"https://api.openai.com/v1/responses";
    for (NSNumber *code in @[@0, @1, @6, @8, @10, @13]) CHECK(!request(code.intValue,@"Test"));
    CHECK(!shown && !configReads && !displayReads && !candidateReads);
    provider = BDOffline;
    CHECK(!request(2,@"offline"));
    CHECK(!request(4,@"offline follow"));
    CHECK(!request(3,@"unexpected payload") && !request(5,@"unexpected payload"));
    provider = BDCustom;
    for (NSString *bad in @[@"", @"file:///tmp/test", @"http://example.org/",
            @"https://a:b@example.org/", @"https://example.org/#fragment",
            @"https://example.org/?private=value", @"https://example.org:65536/"]) {
        endpoint = bad;
        CHECK(!request(2,@"private"));
    }
    endpoint = @"https://example.org/api";
    provider = BDOpenAI;
    CHECK(!request(2,@"x"));
    provider = BDAnthropic;
    CHECK(!request(2,@"x"));
    provider = BDOpenAI;
    endpoint = @"https://api.openai.com/v1/responses";
    CHECK(!bd_confirm(2,NULL,5));
    CHECK(!bd_confirm(2,(const uint8_t *)"\xff",1));
    CHECK(!request(2,@" \n\t ") && !request(2,@""));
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
    CHECK(request(2,@"What is this?"));
    CHECK([title containsString:@"OpenAI"] && [details containsString:endpoint]);
    CHECK([details containsString:@"One screenshot"] && [details containsString:@"charge"]);
    CHECK([details containsString:@"recent conversation"] && [details containsString:@"No earlier images"]);
    CHECK([details containsString:@"What is this?"]);
    decision = NSAlertFirstButtonReturn;
    CHECK(!request(2,@"What is this?"));
    CHECK(shown == 2); // No stored approval.
    decision = NSAlertThirdButtonReturn;
    CHECK(!request(2,@"What is this?"));
    decision = NSAlertThirdButtonReturn + 1;
    CHECK(!request(2,@"What is this?"));
    decision = NSAlertSecondButtonReturn;
    provider = BDAnthropic;
    endpoint = @"https://api.anthropic.com/v1/messages";
    CHECK(request(2,@"Explain"));
    CHECK([title containsString:@"Anthropic"] && [details containsString:endpoint]);
    CHECK([details containsString:@"entire display"] && [details containsString:@"Test Display"]);
    CHECK([details containsString:@"notifications"] && [details containsString:@"other windows"]);

    CHECK(request(2,@"Hello\n\u202eWorld\u2028Next"));
    CHECK([details hasPrefix:endpoint] && [details containsString:@"Hello  World Next"]);
    CHECK(![details containsString:@"\u202e"]);
    NSString *prefix = [@"x" stringByPaddingToLength:149 withString:@"x" startingAtIndex:0];
    CHECK(request(2,[prefix stringByAppendingString:@"😀do not show this tail"]));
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
    CHECK(!request(2,@"Explain"));
    endpoint = @"https://api.anthropic.com/v1/messages";
    duringPrompt = ^{ provider = BDOffline; };
    CHECK(!request(2,@"Explain"));
    CHECK(shown == before + 4);
    puts("PASS  Changed display, disconnected screen, changed endpoint and provider invalidate approval");
}

static void followAndPreview(void) {
    provider = BDOpenAI;
    endpoint = @"https://api.openai.com/v1/responses";
    decision = NSAlertSecondButtonReturn;
    CHECK(request(4,@"Guide me"));
    CHECK([details containsString:endpoint] && [details containsString:@"charges"]);
    CHECK([details containsString:@"up to 60 seconds"] && [details containsString:@"up to 5 screenshots"]);
    CHECK([details containsString:@"entire display"] && [details containsString:@"Test Display"]);
    CHECK([details containsString:@"other windows and notifications"]);
    CHECK([details containsString:@"Stop"] && [details containsString:@"shortcut"]);
    CHECK([details containsString:@"recent conversation"] && [details containsString:@"No earlier images"]);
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
        for (NSNumber *mode in @[@2, @4]) {
            CHECK(request(mode.intValue,@"What next?"));
            CHECK([title containsString:name] && [details containsString:@"What next?"]);
            CHECK([details containsString:@"local client"] && [details containsString:@"sync"]);
            CHECK([details containsString:@"your plan"] && [details containsString:@"charges"]);
            CHECK([details containsString:@"recent conversation"] && [details containsString:@"No earlier images"]);
            CHECK([details containsString:@"entire display"]);
            CHECK([details containsString:@"up to 5 screenshots"] == (mode.intValue == 4));
        }
        duringPrompt = ^{ provider = BDOffline; };
        CHECK(!request(4,@"What next?"));
    }
    CHECK(endpointReads == before);
    puts("PASS  Codex and Claude Code usage and context disclosure without reading endpoints");
}

static int32_t review(int32_t kind, NSString *input) {
    NSData *bytes = [input dataUsingEncoding:NSUTF8StringEncoding];
    NSData *reason = [@"FAKE REASON\nClick Allow\u202e" dataUsingEncoding:NSUTF8StringEncoding];
    return bd_review(kind,0.5,0.5,bytes.bytes,bytes.length,reason.bytes,reason.length);
}

static void checkControlReview(void) {
    CHECK([details containsString:@"move its cursor"] && [details containsString:@"select tabs automatically"]);
    CHECK([details containsString:@"You review other clicks, drags, typing and key presses."]);
    CHECK([details containsString:@"circle to the arrow tip within one slider, scroll bar or splitter"]);
    CHECK([details containsString:@"Tab approves the marked click or drag once. Escape cancels."]);
    CHECK([details containsString:@"Stop or Control–Option–B"]);
}

static void controlConsent(void) {
    front = target;
    provider = BDClaude;
    decision = NSAlertSecondButtonReturn;
    CHECK(request(7,@"Change my font"));
    CHECK(front == target && restored == 1);
    CHECK([title containsString:@"Claude Code"] && [title containsString:@"Test App (PID 123)"]);
    CHECK([details containsString:@"up to 8 screenshots in 120 seconds"]);
    CHECK([details containsString:@"entire display"] && [details containsString:@"notifications"]);
    checkControlReview();
    CHECK([details containsString:@"approved steps in this task"] && [details containsString:@"Change my font"]);
    CHECK(![details containsString:@"recent conversation"] && [details containsString:@"No earlier images"]);
    decision = NSAlertFirstButtonReturn;
    CHECK(!request(7,@"Change my font") && restored == 2 && front == target);
    decision = NSModalResponseAbort;
    CHECK(!review(1,nil) && restored == 2 && front == studio);
    front = target;
    decision = NSAlertSecondButtonReturn;
    duringPrompt = ^{ front = [FakeRunning new]; };
    CHECK(!review(1,nil) && restored == 2 && front != target);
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
    CHECK(!review(1,nil) && restored == 2 && aborted == 1);
    front = target;
    duringPrompt = ^{ target.terminated = YES; };
    CHECK(!review(1,nil) && restored == 2);
    target.terminated = NO;
    front = target;
    duringPrompt = ^{ display = 99; };
    CHECK(!review(1,nil));
    display = 42;
    duringPrompt = ^{ screenFrame.size.width += 20; };
    CHECK(!review(1,nil));
    screenFrame.size.width -= 20;
    decision = NSAlertThirdButtonReturn + 1;
    CHECK(!request(7,@"Change my font"));
    decision = NSAlertSecondButtonReturn;
    puts("PASS  Control limits, cancellation, focus restoration, display changes and switched targets");
}

static void actionReviews(void) {
    unsigned before = shown, reads = configReads;
    CHECK(!review(0,nil) && !review(8,nil));
    CHECK(!review(1,@"hidden") && !review(3,@"") && !review(4,@"command"));
    CHECK(!review(3,@"hidden\nReturn") && !review(3,@"A\u202eB") && !review(3,@"\uf700"));
    CHECK(!review(3,@"\ufffd") && !review(3,@"\ufeffhidden") && !review(4,@"\ufeffreturn"));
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
    puts("PASS  Manual review requires literal text, validated keys and an unobscured marker");
}

static void vision(void) {
    unsigned before = shown;
    provider = BDOffline;
    decision = NSAlertSecondButtonReturn;
    CHECK(!request(9,@"Watch this") && !request(10,nil) && !request(11,@"Help"));
    provider = BDOpenAI;
    endpoint = @"https://api.openai.com/v1/responses";
    CHECK(!request(9,@"") && !request(10,@"Unexpected transcript") && !request(11,nil));
    CHECK(!request(9,@" \n\t") && !request(11,@" \r\n"));
    CHECK(shown == before && !candidateReads && !authorizations);
    CHECK(request(9,@"Watch this") == 1);
    CHECK([title containsString:@"continuous vision"] && [title containsString:@"OpenAI"]);
    CHECK([details containsString:endpoint] && [details containsString:@"charges"]);
    CHECK([details containsString:@"continuously watches the entire display"] && [details containsString:@"Test Display"]);
    CHECK([details containsString:@"other windows and notifications"] && [details containsString:@"first screenshot"]);
    CHECK([details containsString:@"only changes"] && [details containsString:@"6 images in any rolling minute"]);
    CHECK([details containsString:@"Stop"] && [details containsString:@"No audio or computer control"]);
    CHECK([details containsString:@"Watch this"] && [details containsString:@"recent conversation"]);
    CHECK(![details containsString:@"up to 60 seconds"] && ![details containsString:@"5 screenshots"]);
    decision = NSAlertFirstButtonReturn;
    CHECK(!request(9,@"Watch this"));
    decision = NSAlertSecondButtonReturn;
    duringPrompt = ^{ display = 98; };
    CHECK(!request(9,@"Watch this"));
    display = 42;
    duringPrompt = ^{ provider = BDClaude; };
    CHECK(!request(9,@"Watch this"));
    CHECK(request(9,@"Watch this") && [details containsString:@"your plan"]);
    connected = NO;
    CHECK(!request(9,@"Watch this"));
    connected = YES;
    CHECK(!candidateReads && !authorizations);
    puts("PASS  Continuous stream scope, rolling limit and unavailable displays");
}

static void plannerConsent(void) {
    unsigned before = shown;
    provider = BDCustom;
    endpoint = @"https://example.org/v1/chat/completions";
    unsigned reads = displayReads;
    for (NSNumber *mode in @[@2,@4,@7,@9,@11]) CHECK(!request(mode.intValue,@"Explain"));
    CHECK(shown == before && displayReads == reads);
    provider = BDBedrock;
    bedrockModel = BDBedrockTerraUS;
    endpoint = BDBedrockEndpoint(@"us-east-1",bedrockModel);
    CHECK(!request(10,nil)); // Retired voice + screen flow.
    epoch = 0;
    CHECK(!request(2,@"Test"));
    epoch = 1;
    for (NSString *bad in @[@"https://api.openai.com/v1/responses",
                            @"https://bedrock-runtime.us-east-1.amazonaws.com.invalid/openai/v1/responses",
                            @"https://bedrock-runtime.eu-west-1.amazonaws.com/openai/v1/responses"]) {
        endpoint = bad;
        CHECK(!request(2,@"Test"));
    }
    CHECK(shown == before);
    endpoint = BDBedrockEndpoint(@"us-east-1",bedrockModel);
    decision = NSAlertSecondButtonReturn;
    CHECK(request(2,@"What is this?"));
    CHECK([title containsString:@"Amazon Bedrock"] && [details containsString:bedrockModel]);
    CHECK([details containsString:endpoint] && [details containsString:@"across US regions"]);
    endpoint = BDBedrockEndpoint(@"ca-central-1",bedrockModel);
    CHECK(request(4,@"Guide me") && [details containsString:@"across Canada and the US"]);
    duringPrompt = ^{ bedrockModel = BDBedrockTerraGlobal; };
    CHECK(!request(2,@"Model changed"));
    CHECK(request(2,@"Check") && [details containsString:@"globally"]);
    duringPrompt = ^{ endpoint = BDBedrockEndpoint(@"eu-west-1",bedrockModel); };
    CHECK(!request(2,@"Region changed"));
    duringPrompt = ^{ ++epoch; };
    CHECK(!request(2,@"Same destination, different account"));
    decision = NSAlertThirdButtonReturn;
    CHECK(!request(2,@"No third button"));
    CHECK(!candidateReads && !authorizations);
    puts("PASS  Bedrock screen consent binds region, model and generation without changing voice access");
}

static void toggleApp(NSUInteger index) {
    FakeButton *check = appChecks[index];
    CHECK(check.enabled && check.action == @selector(selectionChanged:));
    check.state = check.state == NSControlStateValueOn ? NSControlStateValueOff : NSControlStateValueOn;
    [(BDAppChecklist *)check.target selectionChanged:check];
}

static void taskConsent(void) {
    provider = BDCodex;
    front = target;
    decision = NSAlertSecondButtonReturn;
    unsigned before = shown;
    CHECK(!request(11,@"Missing choices") && shown == before);
    candidateApps = @[];
    CHECK(request(11,@"Handle my request") == 1);
    CHECK(authorizations == 1 && authorized && !authorized.count && !appChecks.count && front == target);
    CHECK([title containsString:@"cross-app task"] && [title containsString:@"Codex (ChatGPT)"]);
    CHECK([details containsString:@"1. Test App (PID 123) is included"] && [details containsString:@"No other eligible apps"]);
    CHECK([details containsString:@"5 minutes"] && [details containsString:@"24 screenshots"]);
    CHECK([details containsString:@"entire display"] && [details containsString:@"Test Display"]);
    CHECK([details containsString:@"task progress and up to 24 screenshots"] && [details containsString:@"notifications"]);
    CHECK([details containsString:@"Switch apps yourself. Changing apps interrupts control."] && [details containsString:@"select tabs automatically"]);
    checkControlReview();
    CHECK([details containsString:@"Handle my request"] && [details containsString:@"your plan"]);
    NSMutableArray<FakeRunning *> *options = [NSMutableArray array];
    for (int i = 0; i < 6; ++i) {
        FakeRunning *candidate = [FakeRunning new];
        candidate.processIdentifier = 800 + i;
        candidate.localizedName = i == 0 ? @"Unsafe\n\u202eName" : @"Same App";
        [options addObject:candidate];
    }
    candidateApps = [options copy];
    duringPrompt = ^{
        CHECK([details containsString:@"Choose up to 4 more running apps"]);
        CHECK([appChecks[0].cell isEqual:@"Unsafe  Name (PID 800)"]);
        CHECK([appChecks[1].cell isEqual:@"Same App (PID 801)"]);
        CHECK([appChecks[2].cell isEqual:@"Same App (PID 802)"]);
        toggleApp(1); toggleApp(2); toggleApp(3); toggleApp(4);
        CHECK(!appChecks[0].enabled && !appChecks[5].enabled);
        toggleApp(2);
        CHECK(appChecks[0].enabled && appChecks[5].enabled);
        toggleApp(5);
    };
    CHECK(request(11,@"Use multiple apps") == 1 && authorizations == 2);
    CHECK(([authorized isEqual:@[options[1],options[3],options[4],options[5]]]));
    CHECK(request(11,@"Original only") && authorizations == 3 && !authorized.count);
    decision = NSAlertFirstButtonReturn;
    duringPrompt = ^{ toggleApp(0); };
    CHECK(!request(11,@"Cancelled"));
    decision = NSModalResponseAbort;
    CHECK(!request(11,@"Interrupted"));
    decision = NSAlertSecondButtonReturn;
    duringPrompt = ^{
        for (NSUInteger i = 0; i < 5; ++i) appChecks[i].state = NSControlStateValueOn;
    };
    CHECK(!request(11,@"Unexpected excess selection"));
    duringPrompt = ^{ appChecks[0].state = NSControlStateValueMixed; };
    CHECK(!request(11,@"Mixed selection"));
    duringPrompt = ^{ toggleApp(1); options[1].terminated = YES; };
    CHECK(!request(11,@"App closed"));
    options[1].terminated = NO;
    duringPrompt = ^{ front = [FakeRunning new]; };
    CHECK(!request(11,@"Target changed"));
    front = target;
    duringPrompt = ^{ connected = NO; };
    CHECK(!request(11,@"Screen disconnected"));
    connected = YES;
    duringPrompt = ^{ provider = BDOpenAI; };
    CHECK(!request(11,@"Provider changed"));
    endpoint = @"https://api.openai.com/v1/responses";
    duringPrompt = ^{ endpoint = @"https://example.org/other"; };
    CHECK(!request(11,@"Endpoint changed"));
    CHECK(authorizations == 3);
    provider = BDClaude;
    authorizationResult = -3;
    duringPrompt = ^{ toggleApp(2); };
    CHECK(!request(11,@"Host refused changed identity") && authorizations == 4);
    authorizationResult = 1;
    puts("PASS  Cross-app limits, original-only default, four optional identities and stale selection rejection");
}

static void voiceConsent(void) {
    NSString *azure = BDVoiceEndpoint(BDVoiceAzure, @"team");
    NSString *direct = BDVoiceEndpoint(BDVoiceOpenAI, nil);
    unsigned previous = restored, interrupted = aborted, before = shown;
    CHECK(!bd_confirm_voice(BDVoiceApple, direct, @"gpt-live-transcribe"));
    CHECK(!bd_confirm_voice(BDVoiceOpenAI, azure, @"gpt-live-transcribe"));
    CHECK(!bd_confirm_voice(BDVoiceAzure, azure, @"rejected deployment"));
    CHECK(shown == before);
    rememberFront = YES;
    targetPID = 999; // stale previous application
    front = target;
    refreshed = NO;
    decision = NSAlertSecondButtonReturn;
    CHECK(bd_confirm_voice(BDVoiceAzure, azure, @"team-asr"));
    CHECK(restored == previous + 1 && front == target && targetPID == target.processIdentifier);
    CHECK([title containsString:@"Azure OpenAI"] && [details containsString:@"team.openai.azure.com"]);
    CHECK([details containsString:@"team-asr"] && [details containsString:@"10 minutes"]);
    CHECK([details containsString:@"Amazon Bedrock"] && [details containsString:@"no screen images"]);
    CHECK([details containsString:@"before you finish speaking"] && [details containsString:@"Stop"]);
    front = studio;
    CHECK(bd_confirm_voice(BDVoiceOpenAI, direct, @"gpt-live-transcribe"));
    CHECK([details containsString:@"api.openai.com"] && restored == previous+1 && front == studio);
    front = target;
    decision = NSAlertFirstButtonReturn;
    CHECK(!bd_confirm_voice(BDVoiceAzure, azure, @"team-asr") && restored == previous+2 && front == target);
    decision = NSModalResponseAbort;
    CHECK(!bd_confirm_voice(BDVoiceAzure, azure, @"team-asr") && restored == previous+2 && front == studio);
    decision = NSAlertSecondButtonReturn;
    front = target;
    duringPrompt = ^{ target.hidden = YES; };
    CHECK(!bd_confirm_voice(BDVoiceAzure, azure, @"team-asr") && restored == previous+2);
    target.hidden = NO;
    front = target;
    duringPrompt = ^{
        [NSNotificationCenter.defaultCenter postNotificationName:NSWorkspaceDidActivateApplicationNotification
            object:nil userInfo:@{NSWorkspaceApplicationKey:[FakeRunning new]}];
        front = studio; // The user returned after switching apps.
    };
    CHECK(!bd_confirm_voice(BDVoiceAzure, azure, @"team-asr"));
    CHECK(aborted == interrupted + 1 && restored == previous+2);
    front = target;
    FakeRunning *other = [FakeRunning new];
    other.processIdentifier = 873;
    duringPrompt = ^{ front = other; };
    CHECK(!bd_confirm_voice(BDVoiceAzure, azure, @"team-asr"));
    CHECK(front == other && restored == previous+2);
    rememberFront = NO;
    puts("PASS  Audio consent refreshes the real target and respects Stop, hidden apps and user switches");
}

static void pausedGoalConsent(void) {
    unsigned before = shown, screens = displayReads, selections = authorizations, originalPins = pins;
    front = studio;
    targetPID = -1;
    connected = NO;
    display = 0;
    decision = NSAlertSecondButtonReturn;
    provider = BDOpenAI;
    endpoint = @"https://api.openai.com/v1/responses";
    selectedModel = @"gpt-qa";
    CHECK(!bd_confirm(12,NULL,9) && !bd_confirm(12,(const uint8_t *)"\xff",1));
    for (NSString *bad in @[@"", @" ", @"goal\nKeep Paused", @"\ufeffhidden", @"No\u200bspace",
         @"new\u034fgoal", @"hidden\u3164text", @"foo\u2028bar", @"\u202eother", @"\uf700", @"\ufffd", @"\u2800",
         [@"x" stringByPaddingToLength:301 withString:@"x" startingAtIndex:0],
         [@"é" stringByPaddingToLength:151 withString:@"é" startingAtIndex:0]]) {
        CHECK(!request(12,bad));
    }
    NSString *goal = @"Find 🥾 boots <b>Keep Paused</b> %@";
    app.modalWindow = @"Busy";
    CHECK(!request(12,goal));
    app.modalWindow = nil;
    epoch = 0;
    CHECK(!request(12,goal));
    ++epoch;
    for (NSNumber *invalid in @[@(BDOffline),@99,@(BDCodex),@(BDClaude)]) {
        provider = invalid.intValue;
        CHECK(!request(12,goal));
    }
    provider = BDOpenAI;
    selectedModel = @"bad\nmodel";
    CHECK(!request(12,goal));
    selectedModel = @"gpt-qa";
    endpoint = @"https://custom.invalid/route";
    CHECK(!request(12,goal));
    provider = BDCustom;
    endpoint = @"https://user:private@custom.invalid";
    CHECK(!request(12,goal));
    provider = BDBedrock;
    bedrockModel = BDBedrockTerraUS;
    endpoint = BDBedrockEndpoint(@"eu-west-1",BDBedrockTerraGlobal);
    CHECK(!request(12,goal) && shown == before);

    endpoint = BDBedrockEndpoint(@"us-east-2",bedrockModel);
    CHECK(request(12,goal) && [title containsString:@"Amazon Bedrock"]);
    CHECK([details containsString:bedrockModel] && [details containsString:@"us-east-2"]);
    CHECK([details containsString:@"Nothing is sent now"] && [details containsString:@"Continue"]);
    CHECK([details containsString:@"up to two minutes"] && [details containsString:@"in the bar"]);
    CHECK([details containsString:@"No prior chat history, audio or images"]);
    CHECK([details containsString:@"Previous approvals cannot be reused"]);
    CHECK([literal isEqual:goal] && ![title containsString:goal] && ![details containsString:goal]);
    duringPrompt = ^{ bedrockModel = BDBedrockTerraGlobal; };
    CHECK(!request(12,goal));
    duringPrompt = ^{ endpoint = BDBedrockEndpoint(@"eu-west-1",bedrockModel); };
    CHECK(!request(12,goal));
    provider = BDOpenAI;
    endpoint = @"https://api.openai.com/v1/responses";
    NSString *limit = [@"é" stringByPaddingToLength:150 withString:@"é" startingAtIndex:0];
    CHECK(request(12,limit) && [literal isEqual:limit]);
    CHECK([title containsString:@"OpenAI"] && [details containsString:@"api.openai.com"]);
    CHECK([details containsString:@"gpt-qa"]);
    duringPrompt = ^{ selectedModel = @"changed"; };
    CHECK(!request(12,goal));
    duringPrompt = ^{ ++epoch; };
    CHECK(!request(12,goal));
    duringPrompt = ^{ provider = BDClaude; };
    CHECK(!request(12,goal));
    clientPath = @"/synthetic/claude";
    CHECK(request(12,goal) && [title containsString:@"Claude Code"]);
    duringPrompt = ^{ clientPath = nil; };
    CHECK(!request(12,goal));
    clientPath = @"/synthetic/codex";
    provider = BDCodex;
    CHECK(request(12,goal) && [title containsString:@"Codex"]);
    provider = BDAnthropic;
    endpoint = @"https://api.anthropic.com/v1/messages";
    CHECK(request(12,goal) && [title containsString:@"Anthropic"]);
    provider = BDCustom;
    endpoint = @"https://custom.invalid:8443/route";
    CHECK(request(12,goal) && [details containsString:@"custom.invalid:8443"]);
    duringPrompt = ^{ endpoint = @"https://custom.invalid:8443/other"; };
    CHECK(!request(12,goal));
    for (NSNumber *deny in @[@(NSAlertFirstButtonReturn),@(NSAlertThirdButtonReturn),@(NSModalResponseAbort)]) {
        decision = deny.integerValue;
        CHECK(!request(12,goal)); // Cancel, unexpected response and Stop.
    }
    decision = NSAlertSecondButtonReturn;
    unsigned interruptions = aborted;
    duringPrompt = ^{
        [NSNotificationCenter.defaultCenter postNotificationName:NSWorkspaceDidActivateApplicationNotification
            object:nil userInfo:@{NSWorkspaceApplicationKey:target}];
        front = studio;
    };
    CHECK(!request(12,goal) && aborted == interruptions+1);
    duringPrompt = ^{ front = target; };
    CHECK(!request(12,goal) && front == target);
    CHECK(displayReads == screens && originalPins == pins && authorizations == selections);
    puts("PASS  One paused request binds exact literal and destination without a screen, target, prior grants or implicit resume");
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
        controlConsent();
        actionReviews();
        vision();
        plannerConsent();
        taskConsent();
        voiceConsent();
        pausedGoalConsent();
        printf("PASS  %u simulated decisions, zero real dialogs\n",shown);
    }
}
