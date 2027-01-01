// Real AppKit controls, never ordered on screen. The production panel is
// compiled against local substitutes for modals, pasteboard and system links.
#import "../mac/Drive.h"
#import <Security/Security.h>
#import <LocalAuthentication/LocalAuthentication.h>
#define CHECK(c) do { if (!(c)) { fprintf(stderr,"FAIL  ConnectionsQA.m:%d  %s\n",__LINE__,#c); exit(1); } } while (0)

static NSString *copied;
static unsigned writes;
static int32_t flags;
static unsigned preferenceChanges;
int32_t bd_preference_flags(void) { return flags; }
void bd_send(int32_t event, double x, double y) {
    CHECK(x == 0 && y == 0);
    CHECK(event == BD_INVERT || event == BD_REDUCE || event == BD_READ_ALOUD);
    flags ^= event == BD_INVERT ? 32 : event == BD_REDUCE ? 64 : 4096;
    ++preferenceChanges;
}

static NSURL *openedPane;
@interface FakeWorkspace : NSObject @end
@implementation FakeWorkspace
+ (instancetype)sharedWorkspace { return [self new]; }
- (void)activateFileViewerSelectingURLs:(NSArray *)urls {
    CHECK([urls isEqual:@[NSBundle.mainBundle.bundleURL]]);
}
- (BOOL)openURL:(NSURL *)url {
    openedPane = url;
    return YES;
}
@end

@interface MemoryBoard : NSObject @end
@implementation MemoryBoard
+ (instancetype)generalPasteboard { return [self new]; }
- (void)clearContents { copied = nil; }
- (BOOL)setString:(NSString *)text forType:(NSString *)type {
    CHECK([type isEqual:NSPasteboardTypeString]);
    copied = [text copy];
    ++writes;
    return YES;
}
@end

@class BDConnections;
static void (^exercise)(BDConnections *);
static NSModalResponse result;
static BOOL remembered;
pid_t bd_target_pid(void) { remembered = YES; return -1; }
@interface ModalFixture : NSObject
@property(nonatomic, weak) NSWindow *modalWindow;
@end
@implementation ModalFixture
- (NSImage *)applicationIconImage { return NSApplication.sharedApplication.applicationIconImage; }
- (void)activate { CHECK(remembered); remembered = NO; }
- (void)runModalForWindow:(BDConnections *)panel {
    self.modalWindow = (NSWindow *)panel;
    exercise(panel);
    self.modalWindow = nil;
}
- (void)stopModal { result = NSModalResponseOK; }
- (void)abortModal { result = NSModalResponseAbort; }
@end

static ModalFixture *fixture;
// Only the synthetic home directory can supply clients. No client process
// or real account is required, even on machines with neither CLI installed.
static NSString *installed;
static NSString *home = @"/Users/BloodDriveFixture";
static BOOL writableByOthers;
static unsigned fileID = 10;
@interface ClientFiles : NSObject @end
@implementation ClientFiles
+ (instancetype)defaultManager { return [self new]; }
- (BOOL)isExecutableFileAtPath:(NSString *)path { return [path isEqual:installed]; }
- (NSDictionary *)attributesOfItemAtPath:(NSString *)path error:(NSError **)error {
    (void)error;
    CHECK([path isEqual:installed]);
    return @{NSFileType:NSFileTypeRegular, NSFileOwnerAccountID:@0, NSFileSystemNumber:@1,
             NSFileSystemFileNumber:@(fileID), NSFileSize:@200, NSFileModificationDate:NSDate.distantPast,
             NSFilePosixPermissions:writableByOthers ? @0777 : @0755};
}
@end

// All production SecItem calls are replaced at compile time. The only
// persistent state in this test is a byte string held by this process.
static NSData *saved;
static BOOL denied;
static BOOL explicitRestore;
static unsigned keychainWrites, keychainReads;
static NSDictionary *checkQuery(CFDictionaryRef query) {
    NSDictionary *q = (__bridge NSDictionary *)query;
    CHECK([q[(__bridge id)kSecClass] isEqual:(__bridge id)kSecClassGenericPassword]);
    CHECK([q[(__bridge id)kSecAttrService] isEqual:@"app.blooddrive.studio"]);
    CHECK([q[(__bridge id)kSecAttrAccount] isEqual:@"selected-providers-v1"]);
    CHECK([q[(__bridge id)kSecAttrSynchronizable] isEqual:@NO]);
    return q;
}
static OSStatus memoryRead(CFDictionaryRef query, CFTypeRef *value) {
    ++keychainReads;
    NSDictionary *q = checkQuery(query);
    LAContext *context = q[(__bridge id)kSecUseAuthenticationContext];
    CHECK(!NSThread.isMainThread);
    CHECK(context && context.interactionNotAllowed == !explicitRestore);
    CHECK([q[(__bridge id)kSecReturnData] isEqual:@YES]);
    CHECK([q[(__bridge id)kSecMatchLimit] isEqual:(__bridge id)kSecMatchLimitOne]);
    if (denied) return errSecAuthFailed;
    if (!saved) return errSecItemNotFound;
    *value = CFBridgingRetain(saved);
    return errSecSuccess;
}
static OSStatus memoryUpdate(CFDictionaryRef query, CFDictionaryRef change) {
    checkQuery(query);
    if (denied) return errSecAuthFailed;
    if (!saved) return errSecItemNotFound;
    saved = [((__bridge NSDictionary *)change)[(__bridge id)kSecValueData] copy];
    CHECK(saved.length);
    ++keychainWrites;
    return errSecSuccess;
}
static OSStatus memoryAdd(CFDictionaryRef query, CFTypeRef *value) {
    NSDictionary *q = checkQuery(query);
    CHECK(!saved && !value && !denied);
    saved = [q[(__bridge id)kSecValueData] copy];
    CHECK(saved.length);
    ++keychainWrites;
    return errSecSuccess;
}

#define SecItemCopyMatching memoryRead
#define SecItemUpdate memoryUpdate
#define SecItemAdd memoryAdd
#define NSApp fixture
#define NSPasteboard MemoryBoard
#define NSHomeDirectory() home
#define NSFileManager ClientFiles
#define NSWorkspace FakeWorkspace
#import "../mac/Connections.m"
#undef NSWorkspace
#undef NSFileManager
#undef NSHomeDirectory
#undef NSPasteboard
#undef NSApp
#undef SecItemCopyMatching
#undef SecItemUpdate
#undef SecItemAdd

static void restoreAndWait(void) {
    bd_restore_connections();
    NSDate *limit = [NSDate dateWithTimeIntervalSinceNow:3.0];
    while (bd_provider_pending() == 1 && limit.timeIntervalSinceNow > 0)
        [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
    CHECK(bd_provider_pending() != 1);
}

static void restoreFromPanel(BDConnections *panel) {
    explicitRestore = YES;
    [panel restoreSaved:nil];
    NSDate *limit = [NSDate dateWithTimeIntervalSinceNow:3.0];
    while (bd_provider_pending() == 1 && limit.timeIntervalSinceNow > 0)
        [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
    explicitRestore = NO;
    CHECK(bd_provider_pending() != 1);
}

static void checkPanelEffects(NSModalResponse expected, BOOL changed, BOOL persisted, void (^test)(BDConnections *)) {
    __block NSSecureTextField *key, *speech;
    int32_t before = bd_provider_epoch();
    unsigned writesBefore = keychainWrites;
    CHECK(before > 0);
    result = 0;
    exercise = ^(BDConnections *panel) {
        key = [panel valueForKey:@"keyField"];
        speech = [panel valueForKey:@"voiceKeyField"];
        CHECK(!panel.visible && [key isKindOfClass:NSSecureTextField.class] && !key.stringValue.length);
        CHECK([speech isKindOfClass:NSSecureTextField.class] && !speech.stringValue.length);
        test(panel);
    };
    bd_connections_show();
    exercise = nil;
    CHECK(result == expected && !key.stringValue.length && !speech.stringValue.length);
    CHECK(bd_provider_epoch() == before + changed);
    CHECK(keychainWrites == writesBefore + persisted);
}

static void checkPanel(NSModalResponse expected, void (^test)(BDConnections *)) {
    checkPanelEffects(expected, expected == NSModalResponseOK, expected == NSModalResponseOK, test);
}

static void choose(NSPopUpButton *menu, NSInteger tag) {
    CHECK([menu selectItemWithTag:tag]);
    CHECK([menu sendAction:menu.action to:menu.target]);
}

static void checkSettings(void) {
    flags = 32 | 512;
    checkPanel(NSModalResponseAbort, ^(BDConnections *panel) {
        CHECK([panel.title isEqual:@"Settings"] && !openedPane);
        NSArray<NSButton *> *boxes = [panel valueForKey:@"preferences"];
        CHECK(boxes.count == 3 && !boxes[0].state && boxes[1].state && !boxes[2].state);
        boxes[0].state = NSControlStateValueOn;
        NSArray<NSButton *> *links = [panel valueForKey:@"permissions"];
        NSArray *panes = @[@"Accessibility", @"ScreenCapture"];
        CHECK(links.count == panes.count);
        for (NSUInteger i = 0; i < links.count; ++i) {
            CHECK(links[i].accessibilityLabel.length);
            CHECK([links[i] sendAction:links[i].action to:links[i].target]);
            NSString *prefix = @"x-apple.systempreferences:com.apple.preference.security?Privacy_";
            CHECK([openedPane.absoluteString isEqual:[prefix stringByAppendingString:panes[i]]]);
        }
        [panel cancelOperation:nil];
    });
    CHECK(!preferenceChanges && flags == (32 | 512));
    checkPanel(NSModalResponseOK, ^(BDConnections *panel) {
        NSArray<NSButton *> *boxes = [panel valueForKey:@"preferences"];
        boxes[0].state = NSControlStateValueOn;
        boxes[1].state = NSControlStateValueOff;
        boxes[2].state = NSControlStateValueOn;
        CHECK(!preferenceChanges);
        [panel save:nil];
    });
    CHECK(preferenceChanges == 3 && flags == (4096 | 64 | 512));
    checkPanel(NSModalResponseOK, ^(BDConnections *panel) { [panel save:nil]; });
    CHECK(preferenceChanges == 3);
    puts("PASS  Session preferences save once, Cancel discards changes, permission links use a fake workspace");
}

static void checkAgents(BDConnections *panel) {
    NSPopUpButton *agent = [panel valueForKey:@"agent"];
    NSButton *copy = [panel valueForKey:@"copySetup"];
    NSString *path = NSBundle.mainBundle.executablePath;
    NSString *quoted = [path stringByReplacingOccurrencesOfString:@"'" withString:@"'\\''"];
    NSPopUpButton *choices = [panel valueForKey:@"choices"];
    CHECK(choices.selectedTag == BDOffline && [choices.titleOfSelectedItem isEqual:@"Disconnected"]);
    CHECK([choices itemAtIndex:0].tag == BDCodex && [choices itemAtIndex:1].tag == BDClaude);
    CHECK(agent.numberOfItems == 4 && bd_path_byte(-1) == -1);
    for (unsigned i = 0; i < 4; ++i) {
        [agent selectItemAtIndex:i];
        CHECK([agent sendAction:agent.action to:agent.target]);
        CHECK(copy.enabled && writes == i);
        [panel copySetup:copy]; // Compiled exclusively against MemoryBoard.
        CHECK(writes == i + 1 && [copy.toolTip isEqual:path]);
        if (i < 2) {
            NSString *cli = i ? @"codex mcp add" : @"claude mcp add --scope local --transport stdio";
            NSString *expected = [NSString stringWithFormat:@"%@ blooddrive -- '%@' --mcp",cli,quoted];
            CHECK([copied isEqual:expected]);
        } else {
            NSData *bytes = [copied dataUsingEncoding:NSUTF8StringEncoding];
            NSDictionary *json = [NSJSONSerialization JSONObjectWithData:bytes options:0 error:nil];
            if (i == 2) {
                NSDictionary *server = json[@"mcp"][@"servers"][@"blooddrive"];
                CHECK([server[@"type"] isEqual:@"local"]);
                CHECK(([server[@"command"] isEqual:@[path,@"--mcp"]]));
            } else {
                NSDictionary *server = json[@"mcpServers"][@"blooddrive"];
                CHECK([server[@"command"] isEqual:path] && [server[@"args"] isEqual:@[@"--mcp"]]);
            }
        }
    }
    [panel cancelOperation:nil];
}

static void checkPreference(void) {
    int32_t before = bd_provider_epoch();
    CHECK(bd_prefer_codex() == BDOffline);
    installed = [home stringByAppendingPathComponent:@".local/bin/claude"];
    CHECK(bd_prefer_codex() == BDOffline);
    installed = [home stringByAppendingPathComponent:@".local/bin/codex"];
    writableByOthers = YES;
    CHECK(bd_prefer_codex() == BDOffline);
    writableByOthers = NO;
    CHECK(bd_provider_epoch() == before);
    CHECK(bd_prefer_codex() == BDCodex && [bd_client_binary(BDCodex) isEqual:installed]);
    CHECK(bd_provider_epoch() == before + 1);
    CHECK(!bd_model_length() && !bd_endpoint() && !bd_api_key() && !writes);
    ++fileID; // Replacing the binary at the same location invalidates selection.
    CHECK(!bd_client_binary(BDCodex));
    CHECK(bd_prefer_codex() == BDCodex && !bd_client_binary(BDCodex));
    CHECK(bd_provider_epoch() == before + 1);
    --fileID;
    home = @"/Users/OtherFixture";
    installed = [home stringByAppendingPathComponent:@".local/bin/codex"];
    CHECK(!bd_client_binary(BDCodex)); // A fallback installation cannot silently take over.
    checkPanel(NSModalResponseAbort, ^(BDConnections *panel) { [panel cancelOperation:nil]; });
    CHECK(!bd_client_binary(BDCodex));
    checkPanel(NSModalResponseOK, ^(BDConnections *panel) {
        CHECK([[[panel valueForKey:@"clientPath"] stringValue] isEqual:installed]);
        [panel save:nil];
    });
    CHECK([bd_client_binary(BDCodex) isEqual:installed]);
    bd_disconnect();
    installed = nil;
    home = @"/Users/BloodDriveFixture";
    CHECK(!bd_provider() && !bd_client_binary(BDCodex));
    puts("PASS  Launch preference checks availability only, changed files and paths require confirmation");
}

static void editEndpoint(BDConnections *panel, NSString *address) {
    NSTextField *url = [panel valueForKey:@"urlField"];
    url.stringValue = address;
    [panel controlTextDidChange:[NSNotification notificationWithName:NSControlTextDidChangeNotification object:url]];
}

// Exercise impossible and stale combinations as well as the normal session.
// No window, audio input, network client or key store is involved.
static void checkRealtimeScope(void) {
    CHECK(bd_voice_provider() == BDVoiceOpenAI && !bd_voice_endpoint() && !bd_voice_model() && !bd_voice_key());
    endpoint = fixedEndpoint(BDOpenAI);
    apiKey = @"synthetic-fixture";
    for (NSNumber *other in @[@(BDOffline), @(BDCodex), @(BDClaude), @(BDCustom),
                              @(BDAnthropic), @(BDOpenAI), @(BDBedrock)]) {
        provider = other.intValue;
        CHECK(!bd_voice_key());
    }
    voiceProvider = BDVoiceAzure;
    voiceModel = @"gpt-live-transcribe";
    voiceKey = @"synthetic-voice";
    for (NSString *bad in @[@"wss://api.openai.com/v1/realtime?intent=transcription",
          @"wss://a.b.openai.azure.com/openai/v1/realtime?intent=transcription",
          @"wss://az.openai.azure.com.evil.invalid/openai/v1/realtime?intent=transcription",
          @"wss://az.openai.azure.com:443/openai/v1/realtime?intent=transcription",
          @"wss://az.openai.azure.com/openai/v1/realtime?intent=transcription#fragment",
          @"wss://user@az.openai.azure.com/openai/v1/realtime?intent=transcription",
          @"ws://az.openai.azure.com/openai/v1/realtime?intent=transcription"]) {
        voiceEndpoint = bad;
        CHECK(!bd_voice_endpoint() && !bd_voice_model() && !bd_voice_key());
    }
    voiceEndpoint = @"wss://az.openai.azure.com/openai/v1/realtime?intent=transcription";
    CHECK([bd_voice_key() isEqual:@"synthetic-voice"]);
    voiceProvider = BDVoiceOpenAI;
    CHECK(!bd_voice_key());
    voiceEndpoint = @"wss://api.openai.com/v1/realtime?intent=transcription";
    CHECK([bd_voice_key() isEqual:@"synthetic-voice"]);
    voiceKey = @"invalid token";
    CHECK(!bd_voice_key());
    bd_disconnect();
    CHECK(!bd_voice_key() && !bd_voice_model() && !bd_voice_endpoint());
    puts("PASS  Voice never inherits a planner key and exposes keys only on pinned transcription routes");
}

static void checkEndpointScope(void) {
    int32_t before = bd_provider_epoch();
    CHECK(before > 0);
    apiKey = @"synthetic-fixture";
    endpoint = fixedEndpoint(BDOpenAI);
    for (NSNumber *other in @[@(BDOffline), @(BDCodex), @(BDClaude), @(BDAnthropic), @99]) {
        provider = other.intValue;
        CHECK(!bd_endpoint() && !bd_api_key() && !bd_voice_key());
    }
    provider = BDCustom;
    for (NSString *bad in @[@"", @"http://fixture.invalid/x", @"wss://fixture.invalid/v1/realtime",
                             @"https://user@fixture.invalid/x", @"https://fixture.invalid/x?query",
                             @"https://fixture.invalid/x#part", @"https://fixture.invalid:65536/x"]) {
        endpoint = bad;
        CHECK(!bd_endpoint() && !bd_api_key() && !bd_voice_key());
    }
    endpoint = @"https://fixture.invalid:8443/v1/chat/completions";
    CHECK([bd_endpoint() isEqual:endpoint] && bd_api_key() && !bd_voice_key());
    CHECK([bd_planner_label() containsString:@"fixture.invalid"] && ![bd_planner_label() containsString:apiKey]);
    apiKey = @"invalid token";
    CHECK(!bd_api_key());
    bd_disconnect();
    CHECK(!bd_api_key() && !bd_endpoint() && bd_provider_epoch() == before + 1);
    puts("PASS  Only the selected HTTPS route can expose a valid synthetic session key");
}

static void checkEpochExhaustion(void) {
    providerEpoch = INT32_MAX - 1;
    bd_disconnect();
    CHECK(bd_provider_epoch() == INT32_MAX);
    bd_disconnect();
    bd_disconnect();
    CHECK(!bd_provider_epoch() && bd_provider() == BDOffline);
    CHECK(bd_prefer_codex() == BDOffline && !bd_provider_epoch());
    puts("PASS  Disconnect advances generation and exhaustion cannot reuse an old identity");
}

static void checkClients(void) {
    CHECK(!bd_client_binary(BDOpenAI) && !bd_client_binary(BDCustom));
    installed = [home stringByAppendingPathComponent:@".local/bin/codex"];
    CHECK(bd_prefer_codex() == BDCustom);
    installed = nil;
    checkPanel(NSModalResponseAbort, ^(BDConnections *panel) {
        choose([panel valueForKey:@"choices"],BDCodex);
        CHECK(![[panel valueForKey:@"apply"] isEnabled]);
        [panel save:nil];
        CHECK(!result && bd_provider() == BDCustom);
        [panel cancelOperation:nil];
    });
    CHECK([bd_api_key() isEqual:@"session-fixture"]);
    for (int32_t choice = BDCodex; choice <= BDClaude; ++choice) {
        NSString *name = choice == BDCodex ? @"codex" : @"claude";
        installed = [@"/Users/BloodDriveFixture/.local/bin" stringByAppendingPathComponent:name];
        writableByOthers = YES;
        CHECK(!bd_client_binary(choice));
        writableByOthers = NO;
        CHECK([bd_client_binary(choice) isEqual:installed]);
        checkPanel(NSModalResponseOK, ^(BDConnections *panel) {
            NSPopUpButton *menu = [panel valueForKey:@"choices"];
            choose(menu,BDOpenAI);
            NSSecureTextField *key = [panel valueForKey:@"keyField"];
            key.stringValue = @"discard-on-switch";
            choose(menu,choice);
            CHECK(!key.stringValue.length && key.isHiddenOrHasHiddenAncestor);
            CHECK([[panel valueForKey:@"modelField"] isHiddenOrHasHiddenAncestor]);
            CHECK([[panel valueForKey:@"apply"] isEnabled]);
            CHECK([[[panel valueForKey:@"clientPath"] stringValue] isEqual:installed]);
            writableByOthers = YES;
            [panel save:nil]; // A changed installation cannot be silently accepted.
            CHECK(!result && ![[panel valueForKey:@"apply"] isEnabled]);
            writableByOthers = NO;
            choose(menu,choice);
            [panel save:nil];
        });
        CHECK(bd_provider() == choice && !bd_endpoint() && !bd_api_key() && !bd_model_length());
        checkPanel(NSModalResponseAbort, ^(BDConnections *panel) {
            CHECK(![[panel valueForKey:@"client"] isHidden]);
            choose([panel valueForKey:@"choices"],BDOffline);
            [panel cancelOperation:nil];
        });
        CHECK(bd_provider() == choice);
    }
    puts("PASS  Codex and Claude detection, disappearance, cancellation and client defaults without API keys");
}

static void popupValue(NSPopUpButton *menu, NSString *value) {
    CHECK([menu itemWithTitle:value]);
    [menu selectItemWithTitle:value];
    CHECK([menu sendAction:menu.action to:menu.target]);
}

static void editResource(BDConnections *panel, NSString *value) {
    NSTextField *resource = [panel valueForKey:@"resourceField"];
    resource.stringValue = value;
    [panel controlTextDidChange:[NSNotification notificationWithName:NSControlTextDidChangeNotification object:resource]];
}

static void checkPair(void) {
    installed = [home stringByAppendingPathComponent:@".local/bin/codex"];
    saved = nil;
    CHECK(!keychainReads);
    restoreAndWait();
    CHECK(bd_provider() == BDOffline && bd_voice_provider() == BDVoiceOpenAI && keychainReads == 1);
    checkPanel(NSModalResponseOK, ^(BDConnections *panel) {
        NSPopUpButton *voices = [panel valueForKey:@"voiceChoices"];
        NSPopUpButton *regions = [panel valueForKey:@"region"];
        NSPopUpButton *profiles = [panel valueForKey:@"profile"];
        NSSecureTextField *plannerKey = [panel valueForKey:@"keyField"];
        NSSecureTextField *audioKey = [panel valueForKey:@"voiceKeyField"];
        NSTextField *url = [panel valueForKey:@"urlField"];
        CHECK(voices.selectedTag == BDVoiceOpenAI && !audioKey.isHiddenOrHasHiddenAncestor);
        CHECK([(NSPopUpButton *)[panel valueForKey:@"choices"] selectedTag] == BDOpenAI);
        NSMutableDictionary *blank = [NSMutableDictionary dictionary];
        CHECK([panel collectPlanner:blank] && [panel collectVoice:blank]);
        CHECK([blank[@"planner"] intValue] == BDOffline && [blank[@"voice"] intValue] == BDVoiceUnset);
        CHECK(validSettings(blank) && !bd_voice_endpoint() && !bd_api_key() && !bd_voice_key());
        CHECK(!bd_search_consent_enabled() && !blank[@"webSearchConsent"]);
        NSButton *allow = [panel valueForKey:@"allowWebSearch"];
        CHECK(!allow.hidden && !allow.state);
        choose([panel valueForKey:@"choices"], BDBedrock);
        CHECK(allow.hidden && !allow.state);
        CHECK(!url.editable && [url.stringValue isEqual:BDBedrockEndpoint(@"us-east-1",BDBedrockTerraUS)]);
        CHECK(![regions itemWithTitle:@"eu-west-1"]);
        popupValue(profiles, BDBedrockTerraGlobal);
        CHECK([regions itemWithTitle:@"eu-west-1"]);
        plannerKey.stringValue = @"discard-with-region-change";
        popupValue(regions, @"eu-west-1");
        CHECK(!plannerKey.stringValue.length);
        CHECK([url.stringValue isEqual:BDBedrockEndpoint(@"eu-west-1",BDBedrockTerraGlobal)]);
        plannerKey.stringValue = @"bedrock-test-token";
        choose(voices, BDVoiceAzure);
        CHECK(!audioKey.isHiddenOrHasHiddenAncestor && !audioKey.stringValue.length);
        CHECK([plannerKey.stringValue isEqual:@"bedrock-test-token"]);
        for (NSString *bad in @[@"", @"https://example.org", @"other.azure.com", @"-leading", @"trailing-", @"a:b"]) {
            editResource(panel, bad);
            audioKey.stringValue = @"fixture";
            [panel save:nil];
            CHECK(!result && bd_provider() == BDOffline && !bd_voice_key());
        }
        editResource(panel, @"voice-test");
        CHECK(!audioKey.stringValue.length);
        NSTextField *deployment = [panel valueForKey:@"deploymentField"];
        CHECK([deployment.stringValue isEqual:@"gpt-realtime-whisper"]);
        deployment.stringValue = @"bad/deployment";
        audioKey.stringValue = @"azure-test-token";
        [panel save:nil];
        CHECK(!result && !bd_api_key() && !bd_voice_key());
        deployment.stringValue = @"transcribe-qa";
        [panel save:nil];
    });
    CHECK(bd_provider() == BDBedrock && [bd_bedrock_model() isEqual:BDBedrockTerraGlobal]);
    CHECK([bd_planner_label() containsString:BDBedrockTerraGlobal] && [bd_planner_label() containsString:@"eu-west-1"]);
    CHECK([bd_api_key() isEqual:@"bedrock-test-token"] && [bd_voice_key() isEqual:@"azure-test-token"]);
    CHECK(bd_voice_provider() == BDVoiceAzure && [bd_voice_model() isEqual:@"transcribe-qa"]);
    CHECK([bd_voice_endpoint() isEqual:@"wss://voice-test.openai.azure.com/openai/v1/realtime?intent=transcription"]);
    NSData *previous = saved;
    bd_disconnect();
    CHECK(!bd_voice_key() && !bd_api_key() && [saved isEqual:previous]);
    unsigned reads = keychainReads;
    checkPanel(NSModalResponseAbort, ^(BDConnections *panel) {
        CHECK(![[panel valueForKey:@"restore"] isHidden]);
        CHECK(!bd_voice_key() && !bd_api_key() && keychainReads == reads);
        [panel cancelOperation:nil];
    });
    checkPanelEffects(NSModalResponseOK, YES, NO, ^(BDConnections *panel) {
        restoreFromPanel(panel);
    });
    CHECK(keychainReads == reads + 1);
    CHECK([bd_endpoint() isEqual:BDBedrockEndpoint(@"eu-west-1", BDBedrockTerraGlobal)]);
    CHECK([bd_api_key() isEqual:@"bedrock-test-token"] && [bd_voice_key() isEqual:@"azure-test-token"]);
    checkPanel(NSModalResponseAbort, ^(BDConnections *panel) {
        CHECK([[[panel valueForKey:@"region"] titleOfSelectedItem] isEqual:@"eu-west-1"]);
        CHECK([[[panel valueForKey:@"resourceField"] stringValue] isEqual:@"voice-test"]);
        editResource(panel, @"other-resource");
        [panel save:nil];
        CHECK(!result && [bd_voice_key() isEqual:@"azure-test-token"]);
        editResource(panel, @"voice-test");
        [panel save:nil];
        CHECK(!result); // Switching back cannot resurrect a prior key.
        [panel cancelOperation:nil];
    });
    denied = YES;
    checkPanelEffects(NSModalResponseAbort, YES, NO, ^(BDConnections *panel) {
        choose([panel valueForKey:@"voiceChoices"], BDVoiceApple);
        [panel save:nil];
        CHECK(!result && [saved isEqual:previous] && bd_voice_provider() == BDVoiceAzure);
        [panel disconnect:nil];
        CHECK(!result && [saved isEqual:previous] && !bd_provider() && !bd_voice_key() && !bd_api_key());
        CHECK([[[panel valueForKey:@"error"] stringValue] containsString:@"Disconnected for now"]);
        [panel cancelOperation:nil];
    });
    bd_disconnect();
    restoreAndWait();
    CHECK(bd_provider_pending() == -1 && restoreWarning && !bd_provider() && !bd_api_key() && !bd_voice_key());
    checkPanelEffects(NSModalResponseOK, YES, NO, ^(BDConnections *panel) {
        CHECK(![(NSButton *)[panel valueForKey:@"remember"] state]);
        choose([panel valueForKey:@"choices"], BDOpenAI);
        [[panel valueForKey:@"keyField"] setStringValue:@"temporary-planner"];
        [panel save:nil];
    });
    CHECK([bd_api_key() isEqual:@"temporary-planner"] && [saved isEqual:previous]);
    bd_disconnect();
    CHECK(!bd_api_key());
    denied = NO;
    checkPanelEffects(NSModalResponseOK, YES, NO, ^(BDConnections *panel) { restoreFromPanel(panel); });
    CHECK(!restoreWarning && bd_provider() == BDBedrock && bd_voice_provider() == BDVoiceAzure);
    checkPanel(NSModalResponseOK, ^(BDConnections *panel) {
        choose([panel valueForKey:@"choices"], BDCodex);
        [panel save:nil];
    });
    CHECK(bd_provider() == BDCodex && !bd_api_key() && [bd_voice_key() isEqual:@"azure-test-token"]);
    bd_disconnect();
    ++fileID;
    restoreAndWait();
    CHECK(!bd_provider() && restoreWarning && [bd_voice_key() isEqual:@"azure-test-token"]);
    bd_disconnect();
    checkPanelEffects(NSModalResponseAbort, YES, NO, ^(BDConnections *panel) {
        restoreFromPanel(panel);
        CHECK(!result && !bd_provider() && restoreWarning);
        CHECK([[panel valueForKey:@"choices"] selectedTag] == BDOffline);
        CHECK([[panel valueForKey:@"voiceChoices"] selectedTag] == BDVoiceAzure);
        CHECK([[panel valueForKey:@"restore"] isHidden]);
        CHECK([[[panel valueForKey:@"resourceField"] stringValue] isEqual:@"voice-test"]);
        [panel cancelOperation:nil];
    });
    checkPanel(NSModalResponseOK, ^(BDConnections *panel) {
        choose([panel valueForKey:@"voiceChoices"], BDVoiceOpenAI);
        CHECK(![[panel valueForKey:@"resourceField"] isEditable]);
        CHECK(![[panel valueForKey:@"deploymentField"] isEditable]);
        [panel save:nil];
        CHECK(!result); // Neither Azure nor a planner key can become an OpenAI voice key.
        [[panel valueForKey:@"voiceKeyField"] setStringValue:@"direct-voice-test"];
        [panel save:nil];
    });
    CHECK(!bd_api_key() && [bd_voice_key() isEqual:@"direct-voice-test"]);
    checkPanel(NSModalResponseOK, ^(BDConnections *panel) {
        choose([panel valueForKey:@"choices"], BDOpenAI);
        [[panel valueForKey:@"keyField"] setStringValue:@"direct-planner-test"];
        NSButton *allow = [panel valueForKey:@"allowWebSearch"];
        CHECK(!allow.hidden && !allow.state && !bd_search_consent_enabled());
        allow.state = NSControlStateValueOn;
        CHECK([allow sendAction:allow.action to:allow.target] && !bd_search_consent_enabled());
        [panel save:nil];
    });
    CHECK(bd_search_consent_enabled());
    checkPanel(NSModalResponseAbort, ^(BDConnections *panel) {
        NSButton *allow = [panel valueForKey:@"allowWebSearch"];
        CHECK(!allow.hidden && allow.state == NSControlStateValueOn);
        [panel controlTextDidChange:[NSNotification notificationWithName:NSControlTextDidChangeNotification
            object:[panel valueForKey:@"modelField"]]];
        CHECK(!allow.state);
        [panel cancelOperation:nil];
    });
    CHECK(bd_search_consent_enabled());
    CHECK([bd_api_key() isEqual:@"direct-planner-test"] && [bd_voice_key() isEqual:@"direct-voice-test"]);
    checkPanelEffects(NSModalResponseOK, YES, NO, ^(BDConnections *panel) {
        NSButton *toggle = [panel valueForKey:@"remember"];
        CHECK(toggle.state == NSControlStateValueOn);
        toggle.state = NSControlStateValueOff;
        [panel changeRetention:toggle];
        [[panel valueForKey:@"voiceKeyField"] setStringValue:@"temporary-voice"];
        [panel save:nil];
    });
    CHECK([bd_api_key() isEqual:@"direct-planner-test"] && [bd_voice_key() isEqual:@"temporary-voice"]);
    CHECK(!bd_search_consent_enabled());
    bd_disconnect();
    CHECK(!bd_api_key() && !bd_voice_key() && !bd_search_consent_enabled());
    checkPanelEffects(NSModalResponseOK, YES, NO, ^(BDConnections *panel) { restoreFromPanel(panel); });
    CHECK([bd_voice_key() isEqual:@"direct-voice-test"] && bd_search_consent_enabled());
    checkPanel(NSModalResponseOK, ^(BDConnections *panel) {
        choose([panel valueForKey:@"voiceChoices"], BDVoiceApple);
        [panel save:nil];
    });
    CHECK([bd_api_key() isEqual:@"direct-planner-test"] && !bd_voice_key() && !bd_search_consent_enabled());
    checkPanel(NSModalResponseOK, ^(BDConnections *panel) { [panel disconnect:nil]; });
    checkPanel(NSModalResponseAbort, ^(BDConnections *panel) {
        CHECK([[panel valueForKey:@"restore"] isHidden]);
        [panel restoreSaved:nil];
        CHECK(!result && !bd_provider());
        [panel cancelOperation:nil];
    });
    restoreAndWait();
    CHECK(!bd_provider() && bd_voice_provider() == BDVoiceOpenAI && !bd_api_key() && !bd_voice_key());
    NSDictionary *inactive = [NSPropertyListSerialization propertyListWithData:saved options:0 format:NULL error:nil];
    CHECK(inactive.count == 2 && !inactive[@"key"] && !inactive[@"voiceKey"]);
    for (NSDictionary *bad in @[@{@"voice":@0,@"planner":@99},
                                 @{@"voice":@0,@"planner":@0,@"voiceKey":@"stale"},
                                 @{@"voice":@1,@"planner":@0,@"voiceEndpoint":@[]},
                                 @{@"voice":@0,@"planner":@(BDBedrock),@"endpoint":@"https://example.org/",
                                   @"model":BDBedrockTerraUS,@"key":@"stale"}]) {
        saved = [NSPropertyListSerialization dataWithPropertyList:bad format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
        restoreAndWait();
        CHECK(restoreWarning && !bd_provider() && !bd_api_key() && !bd_voice_key());
    }
    installed = nil;
    puts("PASS  Azure + Bedrock, independent planner and voice changes, atomic fake Keychain, client replacement and restore");
}

void bd_verify(void) {
    @autoreleasepool {
        checkEndpointScope();
        checkRealtimeScope();
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];
        fixture = [ModalFixture new];
        CHECK(!bd_provider() && !bd_api_key() && !bd_endpoint() && !bd_model_length());
        checkSettings();
        checkPreference();
        checkPanel(NSModalResponseAbort, ^(BDConnections *panel) { checkAgents(panel); });
        puts("PASS  Four setup formats from the running binary, copy into memory only");

        checkPanel(NSModalResponseOK, ^(BDConnections *panel) {
            choose([panel valueForKey:@"choices"], BDOpenAI);
            NSSecureTextField *key = [panel valueForKey:@"keyField"];
            CHECK([[[panel valueForKey:@"apiNote"] stringValue] containsString:@"recent chat"]);
            CHECK([[[panel valueForKey:@"approval"] stringValue] containsString:@"full-display images with OpenAI"]);
            CHECK(![(NSButton *)[panel valueForKey:@"allowWebSearch"] state]);
            key.stringValue = @"synthetic-openai";
            CHECK(!bd_voice_key());
            [panel save:nil];
        });
        CHECK([bd_api_key() isEqual:@"synthetic-openai"] && !bd_voice_key() && !bd_search_consent_enabled());
        bd_disconnect();
        CHECK(!bd_voice_key());

        NSString *server = @"https://fixture.invalid/v1/chat/completions";
        checkPanel(NSModalResponseOK, ^(BDConnections *panel) {
            NSPopUpButton *choices = [panel valueForKey:@"choices"];
            NSTextField *url = [panel valueForKey:@"urlField"];
            NSTextField *model = [panel valueForKey:@"modelField"];
            NSSecureTextField *key = [panel valueForKey:@"keyField"];
            choose(choices,BDOpenAI);
            CHECK(!url.editable && [url.stringValue isEqual:@"https://api.openai.com/v1/responses"]);
            CHECK([model.stringValue isEqual:@"gpt-6.1-terra"]);
            key.stringValue = @"test-only";
            choose(choices,BDAnthropic);
            CHECK(!key.stringValue.length && !url.editable && [url.stringValue isEqual:@"https://api.anthropic.com/v1/messages"]);
            choose(choices,BDCustom);
            CHECK(url.editable);
            model.stringValue = @"demo";
            editEndpoint(panel,@"https://fixture.invalid/?blocked");
            key.stringValue = @"test-only";
            [panel save:nil];
            CHECK(!result && !bd_provider());
            editEndpoint(panel,server);
            CHECK(!key.stringValue.length);
            key.stringValue = @"session-fixture";
            [panel save:nil];
        });
        CHECK(bd_provider() == BDCustom && [bd_endpoint() isEqual:server] && [bd_api_key() isEqual:@"session-fixture"]);
        CHECK(!bd_voice_key());
        checkPanel(NSModalResponseOK, ^(BDConnections *panel) {
            NSTextField *model = [panel valueForKey:@"modelField"];
            model.stringValue = @"β";
            [panel save:nil]; // Model-only edit keeps the existing key.
        });
        CHECK(bd_model_length() == 2 && bd_model_byte(0) == 0xce && bd_model_byte(1) == 0xb2 && bd_model_byte(2) == -1);
        checkPanel(NSModalResponseAbort, ^(BDConnections *panel) {
            NSSecureTextField *key = [panel valueForKey:@"keyField"];
            key.stringValue = @"uncommitted";
            editEndpoint(panel,@"https://other.invalid/chat");
            CHECK(!key.stringValue.length);
            [panel save:nil];
            CHECK(!result && [bd_endpoint() isEqual:server]);
            editEndpoint(panel,server);
            [panel save:nil];
            CHECK(!result); // Changing back must not restore automatic key reuse.
            key.stringValue = @"cancelled";
            [panel cancelOperation:nil];
        });
        CHECK([bd_endpoint() isEqual:server] && [bd_api_key() isEqual:@"session-fixture"]);
        checkClients();
        checkPanel(NSModalResponseOK, ^(BDConnections *panel) { [panel disconnect:nil]; });
        CHECK(!bd_provider() && !bd_api_key() && !bd_endpoint() && !bd_model_length() && writes == 4);
        puts("PASS  Planner endpoint and provider changes, model edits, cancel and disconnect");
        checkPair();
        checkEpochExhaustion();
    }
}
