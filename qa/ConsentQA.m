// Exercise the production approval code without creating NSApplication, a
// display connection, a settings panel, a capture stream or a network session.
#import "Drive.h"
#import "Connections.h"

#define CHECK(c) do { if (!(c)) { fprintf(stderr, "FAIL  ConsentQA.m:%d  %s\n", __LINE__, #c); exit(1); } } while (0)

static NSString *endpoint, *title, *details;
static int32_t provider;
static uint32_t display = 42;
static BOOL connected = YES;
static unsigned shown, configReads, endpointReads;
static NSModalResponse decision;
static void (^duringPrompt)(void);

NSString *bd_endpoint(void) { ++configReads; ++endpointReads; return endpoint; }
int32_t bd_provider(void) { ++configReads; return provider; }
uint32_t bd_display_id(void) { return display; }

@interface FakeApp : NSObject
@property id modalWindow;
@end
@implementation FakeApp
- (void)activate {}
@end

@interface FakeScreen : NSObject @end
@implementation FakeScreen
+ (NSArray *)screens { return connected ? @[[FakeScreen new]] : @[]; }
- (NSDictionary *)deviceDescription { return @{ @"NSScreenNumber": @42 }; }
- (NSString *)localizedName { return @"Test Display"; }
@end

@interface FakeButton : NSObject
@property NSString *keyEquivalent;
@property NSString *cell;
@property id bezelColor;
@end
@implementation FakeButton @end

@interface FakeWindow : NSObject
@property NSInteger level;
@property NSUInteger collectionBehavior;
@property id defaultButtonCell, appearance;
@end
@implementation FakeWindow
- (void)orderOut:(id)sender { (void)sender; }
@end

@interface FakeAlert : NSObject
@property NSString *messageText, *informativeText;
@property FakeWindow *window;
@property NSMutableArray<FakeButton *> *buttons;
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
    CHECK(self.buttons.count == 2);
    CHECK([self.buttons[0].cell isEqual:@"Cancel"]);
    CHECK([self.buttons[0].keyEquivalent isEqual:@"\033"]);
    BOOL guidance = [self.messageText containsString:@"follow your screen"];
    CHECK([self.buttons[1].cell isEqual:guidance ? @"Allow Guidance" : @"Allow Once"]);
    CHECK(!self.buttons[1].keyEquivalent.length);
    CHECK(self.window.defaultButtonCell == self.buttons[0].cell);
    CHECK(self.window.level > NSStatusWindowLevel + 3);
    ++shown;
    title = self.messageText;
    details = self.informativeText;
    if (duringPrompt) duringPrompt();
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
@end

// Scope the doubles to this translation unit. No other app source is linked.
static FakeApp *app;
#define NSApp app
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

int main(void) {
    @autoreleasepool {
        app = [FakeApp new];
        invalidRequests();
        disclosures();
        staleRequests();
        followAndPreview();
        clientSessions();
        printf("PASS  %u simulated decisions, zero real dialogs\n",shown);
    }
}
