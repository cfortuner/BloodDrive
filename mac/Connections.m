#import "ProviderSettings.h"
#import "Bedrock.h"
#import "Drive.h"
#import <Security/Security.h>
#import <LocalAuthentication/LocalAuthentication.h>
#import <Carbon/Carbon.h>
#include <unistd.h>

// Main-thread session state. Only the explicit Settings actions write Keychain.
static int32_t provider;
static int32_t providerEpoch = 1;
static NSData *modelBytes;
static NSString *endpoint;
static NSString *apiKey;
static NSDictionary *selectedClient;
static int32_t voiceProvider = BDVoiceUnset;
static NSString *voiceEndpoint, *voiceModel, *voiceKey;
static NSString *restoreWarning;
static BOOL sessionOnly, hasSavedPair, offerOpenAI;
static BOOL searchConsent;

// A timed-out Keychain request may still be waiting in macOS. Don't queue
// another one on every launch. This flag never selects a provider, grants
// screen access or stores any part of the saved connection.
static NSString *const manualRestoreKey = @"BloodDrive.RestoreAfterTimeout";
static void requireManualRestore(BOOL required) {
    if (![NSBundle.mainBundle.bundleIdentifier isEqual:@"app.blooddrive.studio"]) return;
    if (required) [NSUserDefaults.standardUserDefaults setBool:YES forKey:manualRestoreKey];
    else [NSUserDefaults.standardUserDefaults removeObjectForKey:manualRestoreKey];
}

// Only the request's cancellation flag and authentication context cross
// threads. The active request and its deadline belong to the main run loop.
@interface BDProviderRead : NSObject
@property (atomic) BOOL cancelled;
@property (atomic, strong) LAContext *context;
@property (nonatomic, strong) NSTimer *deadline;
@end
@implementation BDProviderRead
@end
static BDProviderRead *pendingRestore;

int32_t bd_provider_pending(void) {
    if (!NSThread.isMainThread) return 0;
    if (pendingRestore) return 1;
    return providerEpoch && hasSavedPair && restoreWarning && !provider && voiceProvider == BDVoiceUnset ? -1 : 0;
}

// SecItemCopyMatching can outlive the deadline. Invalidate the request first,
// then ask LocalAuthentication to dismiss any prompt off the main thread.
static void cancelRestore(void) {
    BDProviderRead *request = pendingRestore;
    if (!request) return;
    pendingRestore = nil;
    [request.deadline invalidate];
    request.cancelled = YES;
    LAContext *context = request.context;
    if (context) dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        [context invalidate];
    });
    hasSavedPair = YES;
    sessionOnly = YES;
    restoreWarning = @"Choose Restore Saved to check Keychain for your connections.";
}

static NSArray<NSString *> *plannerNames(void) {
    return @[@"Disconnected", @"OpenAI Responses", @"Anthropic Messages",
             @"Custom gateway (Chat Completions)", @"Codex (ChatGPT)", @"Claude Code (Claude)",
             @"Amazon Bedrock · GPT-6.1 Terra"];
}

int32_t bd_provider(void) { return provider; }
NSString *bd_planner_label(void) {
    if (provider <= BDOffline || provider > BDBedrock) return @"No planner";
    NSString *name = plannerNames()[provider];
    if (provider == BDCustom || provider == BDBedrock) {
        NSString *address = bd_endpoint();
        if (!address) return @"No planner";
        NSString *host = [NSURL URLWithString:address].host;
        if (provider == BDBedrock)
            return [NSString stringWithFormat:@"Amazon Bedrock · %@ · %@",bd_bedrock_model(),host];
        return [NSString stringWithFormat:@"Custom gateway · %@",host];
    }
    return name;
}
int32_t bd_provider_epoch(void) { return NSThread.isMainThread ? providerEpoch : 0; }

// Never let old callbacks match a new session, even after disconnect and
// reselecting the same account. Exhaustion stays latched until relaunch.
static void advanceProviderEpoch(void) {
    cancelRestore();
    searchConsent = NO;
    if (providerEpoch) providerEpoch = providerEpoch == INT32_MAX ? 0 : providerEpoch + 1;
}
int32_t bd_model_length(void) { return (int32_t)modelBytes.length; }
int32_t bd_model_byte(int32_t i) {
    if (i < 0 || (NSUInteger)i >= modelBytes.length) return -1;
    return ((const uint8_t *)modelBytes.bytes)[i];
}

void bd_disconnect(void) {
    advanceProviderEpoch();
    apiKey = nil;
    endpoint = nil;
    modelBytes = nil;
    selectedClient = nil;
    provider = BDOffline;
    offerOpenAI = NO;
    voiceProvider = BDVoiceUnset;
    voiceKey = nil;
    voiceEndpoint = nil;
    voiceModel = nil;
}

// Never search the current directory or an inherited PATH. A launcher symlink
// must resolve into an installation root and name an executable regular file.
static NSDictionary *clientInstallation(int32_t choice) {
    if (choice != BDCodex && choice != BDClaude) return nil;
    NSString *name = choice == BDCodex ? @"codex" : @"claude";
    NSString *local = [[NSHomeDirectory() stringByAppendingPathComponent:@".local"] stringByAppendingString:@"/"];
    NSArray *roots = @[@"/Applications/", @"/opt/homebrew/", @"/usr/local/", local];
    NSMutableArray *paths = [NSMutableArray array];
    if (choice == BDCodex) {
        [paths addObject:@"/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex"];
        [paths addObject:@"/Applications/Codex.app/Contents/Resources/codex"];
    }
    for (NSString *base in @[local, @"/opt/homebrew/", @"/usr/local/"]) {
        [paths addObject:[[base stringByAppendingPathComponent:@"bin"] stringByAppendingPathComponent:name]];
    }
    NSFileManager *files = NSFileManager.defaultManager;
    for (NSString *candidate in paths) {
        if (!candidate.isAbsolutePath || ![files isExecutableFileAtPath:candidate]) continue;
        NSString *path = candidate.stringByResolvingSymlinksInPath;
        BOOL allowed = NO;
        for (NSString *root in roots) {
            if ([path hasPrefix:root]) { allowed = YES; break; }
        }
        if (!allowed) continue;
        NSDictionary *info = [files attributesOfItemAtPath:path error:nil];
        NSNumber *owner = info[NSFileOwnerAccountID];
        if (![info[NSFileType] isEqual:NSFileTypeRegular] || !owner ||
            (owner.unsignedIntValue != 0 && owner.unsignedIntValue != geteuid()) ||
            !info[NSFilePosixPermissions] || ([info[NSFilePosixPermissions] unsignedIntValue] & 0022) ||
            !info[NSFileSystemNumber] || !info[NSFileSystemFileNumber] ||
            !info[NSFileSize] || !info[NSFileModificationDate]) continue;
        return @{ @"path":path, @"owner":owner, @"device":info[NSFileSystemNumber],
                  @"file":info[NSFileSystemFileNumber], @"size":info[NSFileSize],
                  @"modified":info[NSFileModificationDate] };
    }
    return nil;
}

// A changed file or another installation requires an explicit selection.
// This checks file identity, not a code-signing identity.
NSString *bd_client_binary(int32_t choice) {
    NSDictionary *found = clientInstallation(choice);
    if (choice == provider && selectedClient && ![selectedClient isEqual:found]) return nil;
    return found[@"path"];
}

int32_t bd_prefer_codex(void) {
    @autoreleasepool {
        if (provider == BDOffline && bd_provider_epoch()) {
            NSDictionary *candidate = clientInstallation(BDCodex);
            if (candidate) {
                advanceProviderEpoch();
                if (!providerEpoch) return BDOffline;
                selectedClient = candidate;
                provider = BDCodex;
            }
        }
        return provider;
    }
}

// Blood formats the current binary's path before opening this panel. The
// AppKit adapter only holds the resulting strings for the Copy buttons.
enum { AgentCount = 4 };
static NSData *executable;
static NSString *snippets[AgentCount];

int32_t bd_path_length(void) {
    @autoreleasepool {
        for (int i = 0; i < AgentCount; ++i) snippets[i] = nil;
        executable = [NSBundle.mainBundle.executablePath dataUsingEncoding:NSUTF8StringEncoding];
        return executable.length <= 4096 ? (int32_t)executable.length : 0;
    }
}
int32_t bd_path_byte(int32_t i) {
    if (i < 0 || (NSUInteger)i >= executable.length) return -1;
    return ((const uint8_t *)executable.bytes)[i];
}
void bd_snippet(int32_t choice, const uint8_t *b, uint64_t n) {
    if (choice < 0 || choice >= AgentCount) return;
    snippets[choice] = b && n && n <= 32768
        ? [[NSString alloc] initWithBytes:b length:n encoding:NSUTF8StringEncoding] : nil;
}

static NSString *fixedEndpoint(NSInteger choice) {
    if (choice == BDOpenAI) return @"https://api.openai.com/v1/responses";
    if (choice == BDAnthropic) return @"https://api.anthropic.com/v1/messages";
    return nil;
}

static BOOL validEndpoint(NSString *value) {
    if (!value.length || value.length > 4096) return NO;
    NSURL *url = [NSURL URLWithString:value encodingInvalidCharacters:NO];
    return [url.scheme.lowercaseString isEqualToString:@"https"] && url.host.length
        && !url.user && !url.password && !url.query && !url.fragment
        && (!url.port || (url.port.integerValue > 0 && url.port.integerValue <= 65535));
}

static BOOL validToken(NSString *value) {
    if (!value.length || value.length > 8192) return NO;
    for (NSUInteger i = 0; i < value.length; ++i) {
        unichar c = [value characterAtIndex:i];
        if (c < 0x21 || c > 0x7e) return NO;
    }
    return YES;
}

static BOOL validModel(NSString *name) {
    NSUInteger size = [name lengthOfBytesUsingEncoding:NSUTF8StringEncoding];
    return size && size <= 256 && ![name rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].length;
}

static BOOL validPlannerEndpoint(NSInteger choice, NSString *address, NSString *model) {
    if (choice == BDCustom) return validEndpoint(address);
    if (choice == BDBedrock) return BDBedrockValidEndpoint(address, model);
    return [fixedEndpoint(choice) isEqual:address];
}

NSString *bd_bedrock_model(void) {
    if (provider != BDBedrock || !bd_provider_epoch() || !modelBytes.length) return nil;
    NSString *model = [[NSString alloc] initWithData:modelBytes encoding:NSUTF8StringEncoding];
    return BDBedrockValidEndpoint(endpoint, model) ? model : nil;
}

// Recheck the selected route before making a credential available to native
// transport. An unknown provider must never become an implicit custom route.
NSString *bd_endpoint(void) {
    if (!bd_provider_epoch()) return nil;
    if (provider == BDBedrock) return bd_bedrock_model() ? endpoint : nil;
    return validPlannerEndpoint(provider, endpoint, nil) ? endpoint : nil;
}

NSString *bd_api_key(void) {
    return bd_endpoint() && validToken(apiKey) ? apiKey : nil;
}

BOOL bd_search_consent_enabled(void) {
    return NSThread.isMainThread && searchConsent && provider == BDOpenAI &&
        !bd_provider_pending() && modelBytes.length && bd_api_key() != nil;
}

int32_t bd_voice_provider(void) {
    // Realtime rejects an unconfigured route before requesting mic access.
    return voiceProvider == BDVoiceUnset ? BDVoiceOpenAI : voiceProvider;
}

NSString *bd_voice_endpoint(void) {
    if (!bd_provider_epoch() || !BDVoiceValidModel(voiceProvider, voiceModel)) return nil;
    return BDVoiceValidEndpoint(voiceProvider, voiceEndpoint) ? voiceEndpoint : nil;
}

NSString *bd_voice_model(void) { return bd_voice_endpoint() ? voiceModel : nil; }

NSString *bd_voice_key(void) {
    return bd_voice_endpoint() && validToken(voiceKey) ? voiceKey : nil;
}

// Keep both keys and their exact routes in one local generic password item.
// This makes a replacement atomic. No fallback to defaults, files or another
// provider's credentials when the Keychain is locked or access is denied.
static NSMutableDictionary *keychainQuery(void) {
    return [@{(__bridge id)kSecClass:(__bridge id)kSecClassGenericPassword,
              (__bridge id)kSecAttrService:@"app.blooddrive.studio",
              (__bridge id)kSecAttrAccount:@"selected-providers-v1",
              (__bridge id)kSecAttrSynchronizable:@NO} mutableCopy];
}

static BOOL writeSettings(NSDictionary *pair) {
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:pair
                   format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
    if (!data.length) return NO;
    NSMutableDictionary *query = keychainQuery();
    NSDictionary *change = @{(__bridge id)kSecValueData:data};
    OSStatus status = SecItemUpdate((__bridge CFDictionaryRef)query, (__bridge CFDictionaryRef)change);
    if (status == errSecItemNotFound) {
        [query addEntriesFromDictionary:change];
        query[(__bridge id)kSecAttrLabel] = @"BloodDrive providers";
        status = SecItemAdd((__bridge CFDictionaryRef)query, NULL);
    }
    if (status == errSecSuccess) requireManualRestore(NO);
    return status == errSecSuccess;
}

static BOOL validSettings(NSDictionary *pair) {
    if (![pair isKindOfClass:NSDictionary.class]) return NO;
    NSNumber *plan = pair[@"planner"], *voice = pair[@"voice"];
    if (![plan isKindOfClass:NSNumber.class] || ![voice isKindOfClass:NSNumber.class] ||
        ![plan isEqual:@(plan.intValue)] || ![voice isEqual:@(voice.intValue)]) return NO;
    for (NSString *field in @[@"endpoint",@"model",@"key",@"voiceEndpoint",@"voiceModel",@"voiceKey"])
        if (pair[field] && ![pair[field] isKindOfClass:NSString.class]) return NO;
    BOOL client = plan.intValue == BDCodex || plan.intValue == BDClaude;
    if (!client && pair[@"client"]) return NO;
    if (client || plan.intValue == BDOffline) {
        if (pair[@"endpoint"] || pair[@"key"] || pair[@"model"]) return NO;
        if (client && ![pair[@"client"] isKindOfClass:NSDictionary.class]) return NO;
    } else if (!validPlannerEndpoint(plan.intValue, pair[@"endpoint"], pair[@"model"]) ||
               !validModel(pair[@"model"]) || !validToken(pair[@"key"])) return NO;
    if (voice.intValue == BDVoiceApple || voice.intValue == BDVoiceUnset)
        return !pair[@"voiceEndpoint"] && !pair[@"voiceModel"] && !pair[@"voiceKey"];
    return BDVoiceValidEndpoint(voice.intValue, pair[@"voiceEndpoint"]) &&
        BDVoiceValidModel(voice.intValue, pair[@"voiceModel"]) && validToken(pair[@"voiceKey"]);
}

static void selectSettings(NSDictionary *pair) {
    bd_disconnect();
    if (!providerEpoch) return;
    restoreWarning = nil;
    voiceProvider = [pair[@"voice"] intValue];
    voiceEndpoint = pair[@"voiceEndpoint"];
    voiceModel = pair[@"voiceModel"];
    voiceKey = pair[@"voiceKey"];
    int32_t choice = [pair[@"planner"] intValue];
    if (choice == BDCodex || choice == BDClaude) {
        NSDictionary *found = clientInstallation(choice);
        if (![found isEqual:pair[@"client"]]) {
            restoreWarning = @"The saved client changed or is unavailable. Choose a planner to reconnect.";
            return;
        }
        selectedClient = found;
    }
    provider = choice;
    endpoint = pair[@"endpoint"];
    apiKey = pair[@"key"];
    modelBytes = [pair[@"model"] dataUsingEncoding:NSUTF8StringEncoding];
    // The opt-in lives in the same atomic record as the selected routes.
    // Old records and non-boolean values leave screen sharing off.
    searchConsent = choice == BDOpenAI && pair[@"webSearchConsent"] == (__bridge id)kCFBooleanTrue;
}

// The worker accesses no provider or UI state. Only an explicit
// Restore Saved allows Keychain interaction.
static NSData *readSettings(BDProviderRead *request, BOOL startup, OSStatus *status) {
    NSMutableDictionary *query = keychainQuery();
    LAContext *context = [LAContext new];
    context.interactionNotAllowed = startup;
    request.context = context;
    if (request.cancelled) return nil;
    query[(__bridge id)kSecUseAuthenticationContext] = context;
    query[(__bridge id)kSecReturnData] = @YES;
    query[(__bridge id)kSecMatchLimit] = (__bridge id)kSecMatchLimitOne;
    CFTypeRef value = NULL;
    *status = SecItemCopyMatching((__bridge CFDictionaryRef)query, &value);
    return CFBridgingRelease(value);
}

static void applySettings(BOOL startup, int32_t epoch, OSStatus status, NSData *data) {
    @autoreleasepool {
        if (!epoch || epoch != bd_provider_epoch() || provider || voiceProvider != BDVoiceUnset) return;
        if (status == errSecItemNotFound) {
            requireManualRestore(NO);
            hasSavedPair = NO;
            restoreWarning = startup ? nil : @"No saved providers found.";
            offerOpenAI = startup; // No automatic client selection on a fresh Mac.
            return;
        }
        NSDictionary *pair = status == errSecSuccess && [data isKindOfClass:NSData.class] &&
            data.length && data.length <= 65536
            ? [NSPropertyListSerialization propertyListWithData:data options:NSPropertyListImmutable
               format:NULL error:nil] : nil;
        if (validSettings(pair)) {
            requireManualRestore(NO);
            sessionOnly = NO;
            hasSavedPair = [pair[@"planner"] intValue] || [pair[@"voice"] intValue] != BDVoiceUnset;
            selectSettings(pair);
        } else {
            hasSavedPair = YES;
            sessionOnly = YES;
            restoreWarning = status == errSecSuccess
                ? @"The saved providers are invalid. Check both connections before saving."
                : @"Couldn’t access Keychain. Choose Restore Saved to retry.";
        }
    }
}

// A modal Settings panel runs a nested event loop. Deliver both the result
// and the timeout there as well as in the normal desktop event loop.
static void beginRestore(BOOL startup, void (^completion)(int32_t, OSStatus, NSData *)) {
    int32_t epoch = bd_provider_epoch();
    if (!epoch || pendingRestore || provider || voiceProvider != BDVoiceUnset) return;
    BDProviderRead *request = [BDProviderRead new];
    pendingRestore = request;
    NSArray *modes = @[NSDefaultRunLoopMode, NSModalPanelRunLoopMode];
    request.deadline = [NSTimer timerWithTimeInterval:startup ? 6.0 : 60.0 repeats:NO block:^(NSTimer *timer) {
        if (pendingRestore.deadline != timer) return;
        cancelRestore();
        requireManualRestore(YES);
        restoreWarning = @"Keychain timed out. Choose Restore Saved or use a session-only planner.";
        if (!startup) completion(epoch, errSecUserCanceled, nil);
    }];
    for (NSRunLoopMode mode in modes) [NSRunLoop.mainRunLoop addTimer:request.deadline forMode:mode];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        @autoreleasepool {
            if (request.cancelled) return;
            OSStatus status = errSecUserCanceled;
            NSData *data = readSettings(request, startup, &status);
            if (request.cancelled) return;
            CFRunLoopPerformBlock(CFRunLoopGetMain(), (__bridge CFArrayRef)modes, ^{
                if (pendingRestore != request) return;
                pendingRestore = nil;
                [request.deadline invalidate];
                if (epoch != bd_provider_epoch()) return;
                if (!startup && status == errSecUserCanceled)
                    restoreWarning = @"Keychain access cancelled. Choose Restore Saved to retry.";
                completion(epoch, status, data);
            });
            CFRunLoopWakeUp(CFRunLoopGetMain());
        }
    });
}

void bd_restore_connections(void) {
    if (provider || voiceProvider != BDVoiceUnset || pendingRestore || !bd_provider_epoch()) return;
    if ([NSBundle.mainBundle.bundleIdentifier isEqual:@"app.blooddrive.studio"] &&
        ([NSUserDefaults.standardUserDefaults boolForKey:manualRestoreKey] || IsSecureEventInputEnabled())) {
        hasSavedPair = YES;
        sessionOnly = YES;
        offerOpenAI = NO;
        restoreWarning = @"Choose Restore Saved or use a planner for this session.";
        return;
    }
    beginRestore(YES, ^(int32_t epoch, OSStatus status, NSData *data) {
        applySettings(YES, epoch, status, data);
    });
}

static NSTextField *label(NSView *parent, NSString *text, NSRect frame, NSFont *font, NSColor *color) {
    NSTextField *v = [NSTextField wrappingLabelWithString:text];
    v.frame = frame;
    v.font = font;
    v.textColor = color;
    [parent addSubview:v];
    return v;
}

static NSButton *button(NSView *parent, NSString *title, NSRect frame, id target, SEL action) {
    NSButton *b = [NSButton buttonWithTitle:title target:target action:action];
    b.frame = frame;
    [parent addSubview:b];
    return b;
}

static const int32_t preferenceBits[] = { 4096, 32, 64 };
static const int32_t preferenceEvents[] = { BD_READ_ALOUD, BD_INVERT, BD_REDUCE };
enum { PreferenceCount = sizeof preferenceBits / sizeof preferenceBits[0] };

@interface BDConnections : NSPanel <NSWindowDelegate, NSTextFieldDelegate>
@end

@implementation BDConnections {
    NSPopUpButton *choices;
    NSPopUpButton *profile, *region, *voiceChoices;
    NSPopUpButton *agent;
    NSButton *copySetup;
    NSTextField *current, *agentHint, *approval;
    NSScrollView *scroll;
    NSView *page, *content, *form, *offline, *client, *voicePane, *voiceForm;
    NSTextField *clientStatus, *clientPath;
    NSDictionary *pendingClient;
    NSTextField *urlField, *modelField, *regionLabel, *apiNote, *error;
    NSTextField *resourceField, *resourceLabel, *resourceSuffix, *deploymentField, *deploymentLabel, *voiceNote;
    NSSecureTextField *keyField, *voiceKeyField;
    NSButton *apply, *clear, *remember, *restore, *allowWebSearch;
    NSArray<NSButton *> *preferences, *permissions;
    NSArray<NSControl *> *disabledDuringRestore;
    int32_t initialFlags;
    BOOL mayKeepKey, mayKeepVoiceKey, optedInHere;
}

- (NSTextField *)addField:(NSTextField *)field to:(NSView *)parent name:(NSString *)name y:(CGFloat)y {
    field.frame = NSMakeRect(122,y,406,24);
    field.editable = YES;
    field.selectable = YES;
    field.cell.usesSingleLineMode = YES;
    field.cell.scrollable = YES;
    field.accessibilityLabel = name;
    field.delegate = self;
    [parent addSubview:field];
    return label(parent, name, NSMakeRect(24,y+2,96,20), [NSFont systemFontOfSize:13], NSColor.labelColor);
}

- (void)addPreferencesAndPermissions:(NSView *)root accent:(NSColor *)rose {
    NSFont *section = [NSFont systemFontOfSize:14 weight:NSFontWeightSemibold];
    for (NSNumber *y in @[@171, @100]) {
        NSBox *divider = [[NSBox alloc] initWithFrame:NSMakeRect(24,y.doubleValue,504,1)];
        divider.boxType = NSBoxSeparator;
        [root addSubview:divider];
    }
    label(root, @"Playback & appearance", NSMakeRect(24,139,300,21), section, rose);
    initialFlags = bd_preference_flags();
    if (initialFlags < 0) initialFlags = 0;
    NSString *names[PreferenceCount] = {@"Read Answers Aloud", @"Light Captions", @"Reduce Motion"};
    CGFloat edges[PreferenceCount + 1] = {22, 217, 382, 530};
    NSMutableArray *boxes = [NSMutableArray array];
    for (NSUInteger i = 0; i < PreferenceCount; ++i) {
        NSButton *box = [NSButton checkboxWithTitle:names[i] target:nil action:NULL];
        box.frame = NSMakeRect(edges[i],110,edges[i+1]-edges[i],23);
        box.state = (initialFlags & preferenceBits[i]) ? NSControlStateValueOn : NSControlStateValueOff;
        box.accessibilityLabel = names[i];
        [root addSubview:box];
        [boxes addObject:box];
    }
    preferences = boxes;
    preferences.lastObject.toolTip = @"BloodDrive also respects the Reduce Motion setting on your Mac.";

    label(root, @"Permissions", NSMakeRect(24,69,164,21), section, rose);
    label(root, @"Review in System Settings", NSMakeRect(200,71,328,17),
          [NSFont systemFontOfSize:12], NSColor.secondaryLabelColor).alignment = NSTextAlignmentRight;
    NSArray *titles = @[@"Accessibility", @"Screen Recording"];
    NSArray *details = @[@"Control other apps", @"Share a display"];
    NSMutableArray *links = [NSMutableArray array];
    for (NSUInteger i = 0; i < titles.count; ++i) {
        NSRect frame = NSMakeRect(18 + (i % 2) * 258, 36 - (i / 2) * 34, 258, 32);
        NSButton *link = button(root, titles[i], frame, self, @selector(reviewAccess:));
        link.image = [NSImage imageWithSystemSymbolName:@"arrow.up.right" accessibilityDescription:nil];
        link.imagePosition = NSImageTrailing;
        link.accessibilityLabel = titles[i];
        link.toolTip = [details[i] stringByAppendingString:@". Opens System Settings without changing access."];
        link.accessibilityHelp = link.toolTip;
        [links addObject:link];
    }
    permissions = links;
}

- (void)addVoice:(NSColor *)rose {
    NSFont *body = [NSFont systemFontOfSize:13];
    voicePane = [[NSView alloc] initWithFrame:NSMakeRect(0,172,552,174)];
    [page addSubview:voicePane];
    NSBox *divider = [[NSBox alloc] initWithFrame:NSMakeRect(24,173,504,1)];
    divider.boxType = NSBoxSeparator;
    divider.autoresizingMask = NSViewMinYMargin;
    [voicePane addSubview:divider];
    NSTextField *title = label(voicePane, @"Voice", NSMakeRect(24,140,96,20),
        [NSFont systemFontOfSize:14 weight:NSFontWeightSemibold], rose);
    title.autoresizingMask = NSViewMinYMargin;
    voiceChoices = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(119,136,412,28) pullsDown:NO];
    voiceChoices.autoresizingMask = NSViewMinYMargin;
    voiceChoices.accessibilityLabel = @"Voice";
    [voiceChoices addItemsWithTitles:@[@"Apple (on device)", @"Azure OpenAI Realtime", @"OpenAI Realtime"]];
    for (NSInteger i = 0; i < voiceChoices.numberOfItems; ++i) [voiceChoices itemAtIndex:i].tag = i;
    [voiceChoices selectItemWithTag:bd_voice_provider()];
    voiceChoices.target = self;
    voiceChoices.action = @selector(changeVoice:);
    [voicePane addSubview:voiceChoices];
    voiceForm = [[NSView alloc] initWithFrame:NSMakeRect(0,38,552,94)];
    [voicePane addSubview:voiceForm];
    resourceField = [NSTextField new];
    resourceLabel = [self addField:resourceField to:voiceForm name:@"Resource" y:65];
    resourceField.placeholderString = @"Azure resource name";
    resourceSuffix = label(voiceForm, @".openai.azure.com", NSMakeRect(394,67,134,20), body, NSColor.secondaryLabelColor);
    deploymentField = [NSTextField new];
    deploymentLabel = [self addField:deploymentField to:voiceForm name:@"Deployment" y:34];
    voiceKeyField = [NSSecureTextField new];
    [self addField:voiceKeyField to:voiceForm name:@"API key" y:3];
    voiceKeyField.accessibilityLabel = @"Voice API key";
    voiceNote = label(voicePane, @"", NSMakeRect(24,3,504,33), [NSFont systemFontOfSize:12], NSColor.secondaryLabelColor);
}

// A link only opens the matching pane. Leave this modal behind System Settings
// so the user can return to pending edits without approving or discarding them.
- (void)reviewAccess:(NSButton *)sender {
    NSUInteger index = [permissions indexOfObjectIdenticalTo:sender];
    NSArray *panes = @[@"Accessibility", @"ScreenCapture"];
    if (index >= panes.count) return;
    NSString *prefix = @"x-apple.systempreferences:com.apple.preference.security?Privacy_";
    NSURL *pane = [NSURL URLWithString:[prefix stringByAppendingString:panes[index]]];
    NSWorkspace *workspace = NSWorkspace.sharedWorkspace;
    self.level = NSNormalWindowLevel;
    if (![workspace openURL:pane]) {
        self.level = NSStatusWindowLevel + 4;
        error.stringValue = @"Open Privacy & Security in System Settings to review access.";
    }
}

- (void)windowDidBecomeKey:(NSNotification *)note {
    if (!disabledDuringRestore) self.level = NSStatusWindowLevel + 4;
}

- (void)finishSaving {
    for (NSUInteger i = 0; i < PreferenceCount; ++i) {
        BOOL wasEnabled = (initialFlags & preferenceBits[i]) != 0;
        if ((preferences[i].state == NSControlStateValueOn) != wasEnabled)
            bd_send(preferenceEvents[i], 0, 0);
    }
    [NSApp stopModal];
}

- (void)changeRetention:(id)sender {
    current.stringValue = remember.state == NSControlStateValueOn
        ? @"Save replaces both providers and keys in Keychain. Nothing is sent."
        : hasSavedPair ? @"Until sleep or quit. Your saved connections stay in Keychain."
                       : @"Until sleep or quit. Both keys stay in memory on this Mac.";
}

- (instancetype)init {
    self = [super initWithContentRect:NSMakeRect(0,0,568,732)
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable backing:NSBackingStoreBuffered defer:NO];
    if (!self) return nil;
    self.title = @"Settings";
    self.delegate = self;
    self.releasedWhenClosed = NO;
    self.restorable = NO;
    self.hidesOnDeactivate = NO;
    self.level = NSStatusWindowLevel + 4;
    self.collectionBehavior = NSWindowCollectionBehaviorMoveToActiveSpace |
                              NSWindowCollectionBehaviorFullScreenAuxiliary;
    self.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    self.backgroundColor = [NSColor colorWithSRGBRed:0.12 green:0.10 blue:0.11 alpha:1];
    self.titlebarAppearsTransparent = YES;
    NSView *root = self.contentView;
    scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0,72,568,660)];
    scroll.drawsBackground = NO;
    scroll.hasVerticalScroller = YES;
    scroll.autohidesScrollers = YES;
    scroll.autoresizingMask = NSViewHeightSizable;
    [root addSubview:scroll];
    page = [[NSView alloc] initWithFrame:NSMakeRect(0,0,552,660)];
    scroll.documentView = page;
    content = [[NSView alloc] initWithFrame:NSMakeRect(0,346,552,314)];
    [page addSubview:content];
    NSColor *rose = [NSColor colorWithSRGBRed:1 green:0.4 blue:0.48 alpha:1];
    NSFont *body = [NSFont systemFontOfSize:13];
    NSFont *note = [NSFont systemFontOfSize:12];
    NSArray *names = plannerNames();
    NSImageView *icon = [NSImageView imageViewWithImage:NSApp.applicationIconImage];
    icon.frame = NSMakeRect(19,251,50,50);
    icon.imageScaling = NSImageScaleProportionallyUpOrDown;
    [content addSubview:icon];
    label(content, @"Voice & planning", NSMakeRect(80,276,218,24),
          [NSFont systemFontOfSize:19 weight:NSFontWeightSemibold], NSColor.labelColor);
    current = label(content, @"", NSMakeRect(80,255,448,18), note, NSColor.secondaryLabelColor);
    remember = [NSButton checkboxWithTitle:@"Remember in Keychain" target:self action:@selector(changeRetention:)];
    remember.frame = NSMakeRect(346,276,184,24);
    remember.state = sessionOnly ? NSControlStateValueOff : NSControlStateValueOn;
    [content addSubview:remember];
    [self changeRetention:nil];

    label(content, @"Planner", NSMakeRect(24,207,96,20),
          [NSFont systemFontOfSize:14 weight:NSFontWeightSemibold], rose);
    choices = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(119,203,412,28) pullsDown:NO];
    choices.accessibilityLabel = @"Planner";
    for (NSNumber *tag in @[@(BDCodex), @(BDClaude), @(BDBedrock), @(BDOpenAI), @(BDAnthropic), @(BDCustom), @(BDOffline)]) {
        if (tag.intValue == BDBedrock || tag.intValue == BDOffline) {
            NSMenuItem *separator = NSMenuItem.separatorItem;
            separator.tag = -1;
            [choices.menu addItem:separator];
        }
        [choices addItemWithTitle:names[tag.integerValue]];
        choices.lastItem.tag = tag.integerValue;
    }
    [choices selectItemWithTag:offerOpenAI ? BDOpenAI : provider];
    choices.target = self;
    choices.action = @selector(changeProvider:);
    [content addSubview:choices];
    self.initialFirstResponder = choices;

    form = [[NSView alloc] initWithFrame:NSMakeRect(0,36,552,158)];
    [content addSubview:form];
    urlField = [NSTextField new];
    urlField.placeholderString = @"https://gateway.example/v1/chat/completions";
    modelField = [NSTextField new];
    modelField.placeholderString = @"Model ID from your provider";
    keyField = [NSSecureTextField new];
    [self addField:urlField to:form name:@"Endpoint" y:128];
    [self addField:modelField to:form name:@"Model" y:91];
    [self addField:keyField to:form name:@"API key" y:54];
    keyField.accessibilityLabel = @"Planner API key";
    profile = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(119,89,224,28) pullsDown:NO];
    [profile addItemsWithTitles:@[BDBedrockTerraUS,BDBedrockTerraGlobal]];
    profile.accessibilityLabel = @"Bedrock model";
    profile.target = self;
    profile.action = @selector(changeBedrock:);
    [form addSubview:profile];
    regionLabel = label(form, @"Region", NSMakeRect(350,93,48,20), body, NSColor.labelColor);
    region = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(399,89,132,28) pullsDown:NO];
    region.accessibilityLabel = @"Bedrock region";
    region.target = self;
    region.action = @selector(changeBedrock:);
    [form addSubview:region];
    apiNote = label(form, @"", NSMakeRect(24,5,504,35), note, NSColor.secondaryLabelColor);

    offline = [[NSView alloc] initWithFrame:form.frame];
    [content addSubview:offline];
    label(offline, @"Choose a planner to answer questions and perform tasks.",
          NSMakeRect(24,130,468,21), body, NSColor.secondaryLabelColor);
    label(offline, @"Connect from another app", NSMakeRect(24,94,468,21),
          [NSFont systemFontOfSize:14 weight:NSFontWeightSemibold], rose);
    label(offline, @"Add BloodDrive’s tools to a compatible agent using MCP.",
          NSMakeRect(24,71,468,22), body, NSColor.labelColor);
    label(offline, @"Agent", NSMakeRect(24,38,90,20), body, NSColor.labelColor);
    agent = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(119,34,224,28) pullsDown:NO];
    agent.accessibilityLabel = @"Agent";
    [agent addItemsWithTitles:@[@"Claude Code", @"Codex CLI", @"OpenCode v2", @"Other MCP client"]];
    agent.target = self;
    agent.action = @selector(changeAgent:);
    [offline addSubview:agent];
    copySetup = button(offline, @"", NSMakeRect(347,32,152,32), self, @selector(copySetup:));
    copySetup.image = [NSImage imageWithSystemSymbolName:@"doc.on.doc" accessibilityDescription:nil];
    copySetup.imagePosition = NSImageLeading;
    agentHint = label(offline, @"", NSMakeRect(24,3,468,24), note, NSColor.secondaryLabelColor);

    client = [[NSView alloc] initWithFrame:form.frame];
    [content addSubview:client];
    clientStatus = label(client, @"", NSMakeRect(24,128,468,20),
                         [NSFont systemFontOfSize:14 weight:NSFontWeightSemibold], rose);
    clientPath = label(client, @"", NSMakeRect(24,105,468,20),
                       [NSFont monospacedSystemFontOfSize:11 weight:NSFontWeightRegular], NSColor.secondaryLabelColor);
    clientPath.maximumNumberOfLines = 1;
    clientPath.lineBreakMode = NSLineBreakByTruncatingMiddle;
    label(client, @"Your app handles sign-in and chooses the model. Access, usage limits and any extra charges depend on your plan.",
          NSMakeRect(24,49,468,43), body, NSColor.labelColor);
    label(client, @"Choose a voice provider below to use the microphone.",
          NSMakeRect(24,5,504,27), body, NSColor.labelColor);
    approval = label(content, @"", NSMakeRect(24,9,504,26), note, NSColor.secondaryLabelColor);
    allowWebSearch = [NSButton checkboxWithTitle:@"Allow screen sharing for web searches"
        target:self action:@selector(changeSearchConsent:)];
    allowWebSearch.frame = NSMakeRect(22,39,508,22);
    [content addSubview:allowWebSearch];
    [self addVoice:rose];
    [self addPreferencesAndPermissions:page accent:rose];
    error = label(root, @"", NSMakeRect(24,46,520,23), note, rose);

    clear = button(root, @"Disconnect Both", NSMakeRect(17,12,156,32), self, @selector(disconnect:));
    clear.toolTip = @"Remove both saved keys, disconnect the planner and stop voice.";
    clear.accessibilityHelp = clear.toolTip;
    clear.hasDestructiveAction = YES;
    restore = button(root, @"Restore Saved", NSMakeRect(174,12,141,32), self, @selector(restoreSaved:));
    restore.hidden = !hasSavedPair || provider || voiceProvider != BDVoiceUnset;
    restore.toolTip = @"Reload the saved providers from Keychain. Discard unsaved changes.";
    NSButton *cancel = button(root, @"Cancel", NSMakeRect(320,12,92,32), self, @selector(cancelOperation:));
    cancel.keyEquivalent = @"\e";
    apply = button(root, @"Save", NSMakeRect(410,12,133,32), self, @selector(save:));
    apply.keyEquivalent = @"\r";
    apply.bezelColor = [NSColor colorWithSRGBRed:0.75 green:0.067 blue:0.2 alpha:1];
    [self changeProvider:nil];
    [self changeVoice:nil];
    [self changeAgent:nil];
    error.stringValue = restoreWarning ?: @"";
    return self;
}

- (void)changeAgent:(id)sender {
    NSInteger choice = agent.indexOfSelectedItem;
    if (choice < 0 || choice >= AgentCount) { copySetup.enabled = NO; return; }
    NSArray *hints = @[@"Claude Code setup applies to the current project.",
                       @"Codex setup applies to your account on this Mac.",
                       @"OpenCode v2 uses the local server settings in opencode.jsonc.",
                       @"For apps that use the mcpServers format."];
    copySetup.title = choice < 2 ? @"Copy Command" : @"Copy JSON";
    copySetup.enabled = snippets[choice].length > 0;
    copySetup.toolTip = copySetup.enabled ? NSBundle.mainBundle.executablePath : nil;
    agentHint.stringValue = copySetup.enabled ? hints[choice] : @"Couldn’t generate setup text for this app path.";
    error.stringValue = @"";
}

- (void)copySetup:(NSButton *)sender {
    if (sender != copySetup || !sender.enabled || offline.hidden) return;
    NSInteger choice = agent.indexOfSelectedItem;
    if (choice < 0 || choice >= AgentCount) return;
    NSString *text = snippets[choice];
    if (!text.length) return;
    NSPasteboard *clipboard = NSPasteboard.generalPasteboard;
    [clipboard clearContents];
    error.stringValue = [clipboard setString:text forType:NSPasteboardTypeString]
        ? @"Copied. Review the setup text before using it." : @"Couldn’t copy the setup text.";
}

// No stored key is put back in a control. Once the destination changes, even
// changing it back requires fresh input. Cancel leaves the session untouched.
- (void)clearKey {
    mayKeepKey = NO;
    [keyField abortEditing];
    keyField.stringValue = @"";
    keyField.placeholderString = @"Enter a key for this endpoint";
    [self.undoManager removeAllActions];
}

- (void)clearVoiceKey {
    mayKeepVoiceKey = NO;
    [voiceKeyField abortEditing];
    voiceKeyField.stringValue = @"";
    voiceKeyField.placeholderString = @"Enter a separate key for voice";
    [self.undoManager removeAllActions];
}

- (void)changeVoice:(id)sender {
    if (sender) [self resetSearchConsent];
    [self clearVoiceKey];
    error.stringValue = @"";
    NSInteger choice = voiceChoices.selectedTag;
    BOOL local = choice == BDVoiceApple, azure = choice == BDVoiceAzure;
    voiceForm.hidden = local;
    if (choice == BDVoiceOpenAI && voiceProvider == BDVoiceUnset)
        voiceKeyField.placeholderString = @"Optional · OpenAI key for voice";
    resourceLabel.stringValue = azure ? @"Resource" : @"Endpoint";
    resourceField.accessibilityLabel = azure ? @"Azure resource name" : @"Voice endpoint";
    resourceField.editable = azure;
    resourceField.textColor = azure ? NSColor.labelColor : NSColor.secondaryLabelColor;
    resourceField.frame = NSMakeRect(122,65,azure ? 270 : 406,24);
    resourceField.font = [NSFont systemFontOfSize:azure ? 13 : 11];
    resourceField.stringValue = BDVoiceEndpoint((int32_t)choice, nil) ?: @"";
    resourceSuffix.hidden = !azure;
    deploymentLabel.stringValue = azure ? @"Deployment" : @"Model";
    deploymentField.accessibilityLabel = azure ? @"Azure transcription deployment" : @"Voice model";
    deploymentField.editable = azure;
    deploymentField.textColor = azure ? NSColor.labelColor : NSColor.secondaryLabelColor;
    deploymentField.stringValue = azure ? @"gpt-realtime-whisper" : @"gpt-live-transcribe";
    if (!sender && !local && voiceProvider != BDVoiceUnset) {
        if (azure) resourceField.stringValue = [[NSURL URLWithString:voiceEndpoint].host componentsSeparatedByString:@"."].firstObject;
        deploymentField.stringValue = voiceModel;
        voiceKeyField.placeholderString = @"Leave blank to keep the current voice key";
        mayKeepVoiceKey = YES;
    }
    voiceNote.stringValue = local
        ? @"Requires existing Apple Speech access. Your Mac transcribes locally. The planner can receive the text of your request."
        : @"Starting voice sends nearby audio to the selected service. Transcripts can go to your planner. Stop ends listening. API charges may apply.";

    // Keep Save and Cancel visible on smaller displays and preserve the top
    // edge when revealing or hiding the cloud transcription fields.
    CGFloat voiceHeight = local ? 80 : 174;
    CGFloat pageHeight = 172 + voiceHeight + NSHeight(content.frame);
    [voicePane setFrameSize:NSMakeSize(552,voiceHeight)];
    [content setFrameOrigin:NSMakePoint(0,172 + voiceHeight)];
    [page setFrameSize:NSMakeSize(552,pageHeight)];
    NSScreen *screen = self.screen ?: NSScreen.mainScreen;
    NSRect frame = [self frameRectForContentRect:NSMakeRect(0,0,568,pageHeight + 72)];
    if (screen) frame.size.height = MIN(NSHeight(frame),NSHeight(screen.visibleFrame) - 8);
    frame.origin = NSMakePoint(NSMinX(self.frame),NSMaxY(self.frame) - NSHeight(frame));
    if (screen) frame = [self constrainFrameRect:frame toScreen:screen];
    [self setFrame:frame display:self.visible];
    [page scrollPoint:NSMakePoint(0,MAX(0,pageHeight - scroll.contentSize.height))];
}

- (void)changeBedrock:(id)sender {
    if (sender) [self clearKey];
    error.stringValue = @"";
    NSString *model = profile.titleOfSelectedItem;
    if (sender != region) {
        NSString *previous = region.titleOfSelectedItem;
        [region removeAllItems];
        [region addItemsWithTitles:BDBedrockRegions(model)];
        if (previous && [region itemWithTitle:previous]) [region selectItemWithTitle:previous];
    }
    urlField.stringValue = BDBedrockEndpoint(region.titleOfSelectedItem, model) ?: @"";
    urlField.toolTip = urlField.stringValue;
    NSString *scope = [model isEqual:BDBedrockTerraGlobal] ? @"globally" :
        [region.titleOfSelectedItem hasPrefix:@"ca-"] ? @"across Canada and the US" : @"across US regions";
    apiNote.stringValue = [NSString stringWithFormat:
        @"Use a Bedrock API key for this region. Requests may be routed %@. API charges may apply.", scope];
}

- (void)changeProvider:(id)sender {
    [self clearKey];
    NSInteger choice = choices.selectedTag;
    error.stringValue = @"";
    BOOL viaClient = choice == BDCodex || choice == BDClaude;
    BOOL bedrock = choice == BDBedrock;
    [self resetSearchConsent];
    allowWebSearch.hidden = choice != BDOpenAI;
    if (!sender && !allowWebSearch.hidden && bd_search_consent_enabled())
        allowWebSearch.state = NSControlStateValueOn;
    offline.hidden = choice != BDOffline;
    clear.hidden = !provider && voiceProvider == BDVoiceUnset && !hasSavedPair;
    form.hidden = choice == BDOffline || viaClient;
    client.hidden = !viaClient;
    pendingClient = clientInstallation((int32_t)choice);
    apply.enabled = !viaClient || pendingClient != nil;
    if (viaClient) {
        NSString *name = choice == BDCodex ? @"Codex" : @"Claude Code";
        clientStatus.stringValue = [name stringByAppendingString:pendingClient ? @" found on this Mac" : @" not found"];
        if (pendingClient && choice == provider && ![selectedClient isEqual:pendingClient])
            clientStatus.stringValue = @"Installation changed. Confirm the location to reconnect.";
        clientPath.stringValue = pendingClient[@"path"] ?: @"Check the installation, then reopen Settings.";
        clientPath.toolTip = pendingClient[@"path"];
    }
    approval.frame = choice == BDOpenAI ? NSMakeRect(24,4,504,33) : NSMakeRect(24,9,504,26);
    approval.stringValue = choice == BDOpenAI
        ? @"For spoken or typed searches, share full-display images with OpenAI and let BloodDrive search the active browser without asking each time."
        : choice == BDOffline
        ? @"Your agent handles sign-in and usage. You approve each screenshot."
        : choice == BDCustom ? @"Requests can act or send text and recent chat. This gateway receives no images."
        : @"Requests can act or send text and recent chat. You approve screen sharing.";
    allowWebSearch.accessibilityHelp = allowWebSearch.hidden ? nil : approval.stringValue;
    apiNote.frame = choice == BDOpenAI ? NSMakeRect(24,29,504,18) : NSMakeRect(24,5,504,35);
    apiNote.stringValue = choice == BDOpenAI
        ? @"Requests can send text and recent chat to OpenAI. API charges may apply."
        : choice == BDCustom
        ? @"Enter the full Chat Completions endpoint. API charges may apply."
        : @"Enter a planner API key. Voice has its own connection below. API charges may apply.";
    urlField.editable = choice == BDCustom;
    urlField.selectable = YES;
    urlField.textColor = urlField.editable ? NSColor.labelColor : NSColor.secondaryLabelColor;
    urlField.font = [NSFont systemFontOfSize:bedrock ? 10 : 13];
    urlField.stringValue = fixedEndpoint(choice) ?: @"";
    urlField.toolTip = nil;
    modelField.hidden = bedrock;
    modelField.stringValue = choice == BDOpenAI ? @"gpt-6.1-terra" : @"";
    profile.hidden = region.hidden = regionLabel.hidden = !bedrock;
    if (bedrock) {
        [profile selectItemWithTitle:sender ? BDBedrockTerraUS : bd_bedrock_model()];
        [region removeAllItems];
        [self changeBedrock:nil];
        if (!sender) {
            [region selectItemWithTitle:[endpoint componentsSeparatedByString:@"."][1]];
            [self changeBedrock:region];
        }
    }
    if (offerOpenAI && choice == BDOpenAI)
        keyField.placeholderString = @"Optional · OpenAI key for planning";
    if (!sender && provider != BDOffline && !viaClient) {
        urlField.stringValue = endpoint;
        modelField.stringValue = [[NSString alloc] initWithData:modelBytes encoding:NSUTF8StringEncoding];
        keyField.placeholderString = @"Leave blank to keep the current planner key";
        mayKeepKey = YES;
    }
}

- (void)changeSearchConsent:(NSButton *)sender {
    optedInHere = sender == allowWebSearch && !sender.hidden && sender.state == NSControlStateValueOn;
}

- (void)resetSearchConsent {
    optedInHere = NO;
    allowWebSearch.state = NSControlStateValueOff;
}

- (void)controlTextDidChange:(NSNotification *)note {
    [self resetSearchConsent];
    if (note.object == urlField) [self clearKey];
    if (note.object == resourceField) [self clearVoiceKey];
    error.stringValue = @"";
}

- (void)invalid:(NSString *)message field:(NSTextField *)field {
    error.stringValue = message;
    [field scrollRectToVisible:field.bounds];
    [self makeFirstResponder:field];
}

- (BOOL)collectPlanner:(NSMutableDictionary *)pair {
    NSInteger choice = choices.selectedTag;
    pair[@"planner"] = @(choice);
    if (choice == BDOffline) return YES;
    if (offerOpenAI && choice == BDOpenAI && !keyField.stringValue.length) {
        if (allowWebSearch.state == NSControlStateValueOn) {
            [self invalid:@"Enter an OpenAI planner key to allow web searches." field:keyField];
            return NO;
        }
        pair[@"planner"] = @(BDOffline);
        return YES;
    }
    if (choice == BDCodex || choice == BDClaude) {
        if (![pendingClient isEqual:clientInstallation((int32_t)choice)]) {
            [self changeProvider:choices];
            error.stringValue = @"Check the client location before continuing.";
            return NO;
        }
        pair[@"client"] = pendingClient;
        return YES;
    }
    NSString *name = choice == BDBedrock ? profile.titleOfSelectedItem :
        [modelField.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSString *address = urlField.stringValue;
    if (!validPlannerEndpoint(choice, address, name) ||
        (choice == BDBedrock && ![address isEqual:BDBedrockEndpoint(region.titleOfSelectedItem,name)])) {
        [self invalid:@"Use a full HTTPS endpoint without credentials, a query or a fragment." field:urlField];
        return NO;
    }
    if (!validModel(name)) {
        [self invalid:@"Enter a model ID of up to 256 UTF-8 bytes on one line." field:modelField];
        return NO;
    }
    NSString *key = keyField.stringValue;
    if (!key.length && mayKeepKey && choice == provider && [address isEqual:endpoint]) key = apiKey;
    if (!validToken(key)) {
        [self invalid:@"Enter a planner API key with 1–8192 printable ASCII characters and no spaces." field:keyField];
        return NO;
    }
    pair[@"endpoint"] = [address copy];
    pair[@"model"] = [name copy];
    pair[@"key"] = [key copy];
    return YES;
}

- (BOOL)collectVoice:(NSMutableDictionary *)pair {
    int32_t choice = (int32_t)voiceChoices.selectedTag;
    pair[@"voice"] = @(choice);
    if (choice == BDVoiceApple) return YES;
    NSString *address = BDVoiceEndpoint(choice, resourceField.stringValue);
    if (!address) {
        [self invalid:@"Use just the Azure resource name with lowercase letters, digits and hyphens." field:resourceField];
        return NO;
    }
    NSString *model = deploymentField.stringValue;
    if (!BDVoiceValidModel(choice, model)) {
        [self invalid:@"Enter a transcription deployment name of up to 64 characters." field:deploymentField];
        return NO;
    }
    NSString *key = voiceKeyField.stringValue;
    if (!key.length && mayKeepVoiceKey && choice == voiceProvider && [address isEqual:voiceEndpoint]) key = voiceKey;
    if (choice == BDVoiceOpenAI && !key.length && voiceProvider == BDVoiceUnset) {
        pair[@"voice"] = @(BDVoiceUnset); // Saving display preferences never requires a key.
        return YES;
    }
    if (!validToken(key)) {
        [self invalid:@"Enter a voice API key with 1–8192 printable ASCII characters and no spaces." field:voiceKeyField];
        return NO;
    }
    pair[@"voiceEndpoint"] = [address copy];
    pair[@"voiceModel"] = [model copy];
    pair[@"voiceKey"] = [key copy];
    return YES;
}

- (BOOL)commitSettings:(NSDictionary *)pair {
    if (!providerEpoch || providerEpoch == INT32_MAX) {
        error.stringValue = @"Restart BloodDrive before reconnecting.";
        return NO;
    }
    if (!validSettings(pair)) {
        error.stringValue = @"Check the selected providers and try again.";
        return NO;
    }
    BOOL persist = remember.state == NSControlStateValueOn;
    int32_t epoch = bd_provider_epoch();
    if (persist && !writeSettings(pair)) {
        error.stringValue = @"Couldn’t save to Keychain. Uncheck Remember to use this session only.";
        return NO;
    }
    if (epoch != bd_provider_epoch()) return NO;
    if (persist) hasSavedPair = [pair[@"planner"] intValue] || [pair[@"voice"] intValue] != BDVoiceUnset;
    sessionOnly = !persist;
    selectSettings(pair);
    return YES;
}

- (void)save:(id)sender {
    if (disabledDuringRestore) return;
    [self makeFirstResponder:nil];
    NSMutableDictionary *pair = [NSMutableDictionary dictionary];
    if (![self collectPlanner:pair] || ![self collectVoice:pair]) return;
    if (!allowWebSearch.hidden && allowWebSearch.state == NSControlStateValueOn &&
        [pair[@"planner"] intValue] == BDOpenAI) {
        // Never carry a previous grant across an edit, even if a field
        // changed without a delegate notification.
        BOOL unchanged = bd_search_consent_enabled() && [pair[@"endpoint"] isEqual:endpoint] &&
            [[pair[@"model"] dataUsingEncoding:NSUTF8StringEncoding] isEqual:modelBytes] &&
            [pair[@"key"] isEqual:apiKey] && [pair[@"voice"] intValue] == voiceProvider &&
            (voiceProvider == BDVoiceApple || voiceProvider == BDVoiceUnset ||
             ([pair[@"voiceEndpoint"] isEqual:voiceEndpoint] && [pair[@"voiceModel"] isEqual:voiceModel] &&
              [pair[@"voiceKey"] isEqual:voiceKey]));
        if (optedInHere || unchanged) pair[@"webSearchConsent"] = @YES;
    }
    if ([self commitSettings:pair]) [self finishSaving];
}

- (void)disconnect:(id)sender {
    if (disabledDuringRestore) return;
    // Keep the explicit disconnected choice across launches.
    bd_disconnect();
    if (!writeSettings(@{@"planner":@(BDOffline), @"voice":@(BDVoiceUnset)})) {
        [choices selectItemWithTag:BDOffline];
        [voiceChoices selectItemWithTag:BDVoiceOpenAI];
        [self changeProvider:nil];
        [self changeVoice:nil];
        error.stringValue = restoreWarning = @"Disconnected for now. Couldn’t remove the saved providers from Keychain.";
        return;
    }
    hasSavedPair = NO;
    restoreWarning = nil;
    [NSApp stopModal];
}

- (void)finishRestore:(int32_t)epoch status:(OSStatus)status data:(NSData *)data {
    if (NSApp.modalWindow != self || epoch != bd_provider_epoch() || !disabledDuringRestore) return;
    for (NSControl *control in disabledDuringRestore) control.enabled = YES;
    disabledDuringRestore = nil;
    if (self.isKeyWindow) self.level = NSStatusWindowLevel + 4;
    if (status != errSecUserCanceled) applySettings(NO, epoch, status, data);
    if (epoch != bd_provider_epoch()) {
        if (!restoreWarning) { [NSApp stopModal]; return; }
        // A replaced client cannot be silently selected. Reflect the restored
        // voice route while the user checks the installation in Settings.
        [choices selectItemWithTag:offerOpenAI ? BDOpenAI : provider];
        [voiceChoices selectItemWithTag:bd_voice_provider()];
        [self changeProvider:nil];
        [self changeVoice:nil];
    }
    remember.state = sessionOnly ? NSControlStateValueOff : NSControlStateValueOn;
    [self changeRetention:nil];
    restore.hidden = !hasSavedPair || provider || voiceProvider != BDVoiceUnset;
    error.stringValue = restoreWarning ?: @"Couldn’t restore the saved providers.";
}

- (void)restoreSaved:(id)sender {
    if (!hasSavedPair || provider || voiceProvider != BDVoiceUnset || !bd_provider_epoch() ||
        pendingRestore || NSApp.modalWindow != self || ![self makeFirstResponder:nil]) return;
    // Keep Cancel and the title-bar close button active. Only re-enable
    // controls that were enabled before the user chose Restore Saved.
    NSMutableArray *disabled = [NSMutableArray array];
    NSArray *controls = @[choices, profile, region, voiceChoices, urlField, modelField,
        resourceField, deploymentField, keyField, voiceKeyField, apply, clear, remember, restore,
        agent, copySetup, allowWebSearch];
    for (NSControl *control in [[controls arrayByAddingObjectsFromArray:preferences] arrayByAddingObjectsFromArray:permissions]) {
        if (!control.enabled) continue;
        [disabled addObject:control];
        control.enabled = NO;
    }
    disabledDuringRestore = disabled;
    // Leave an authentication window visible while macOS handles access.
    self.level = NSNormalWindowLevel;
    error.stringValue = @"Checking Keychain… Respond to any BloodDrive prompt on your Mac.";
    __weak BDConnections *panel = self;
    beginRestore(NO, ^(int32_t epoch, OSStatus status, NSData *data) {
        [panel finishRestore:epoch status:status data:data];
    });
}
- (void)cancelOperation:(id)sender { cancelRestore(); [NSApp abortModal]; }
- (BOOL)windowShouldClose:(NSWindow *)sender { [self cancelOperation:sender]; return NO; }

// The menu bar app has no Edit menu. Keep paste local to the focused field
// editor and never forward cut or copy from the secure key control.
- (BOOL)performKeyEquivalent:(NSEvent *)event {
    NSEventModifierFlags flags = event.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask;
    if (flags == NSEventModifierFlagCommand && [self.firstResponder isKindOfClass:NSText.class]) {
        NSText *editor = (NSText *)self.firstResponder;
        NSString *key = event.charactersIgnoringModifiers.lowercaseString;
        if ([key isEqualToString:@"v"]) { [editor paste:nil]; return YES; }
        if ([key isEqualToString:@"a"]) { [editor selectAll:nil]; return YES; }
        if ([key isEqualToString:@"c"] || [key isEqualToString:@"x"]) {
            if (editor == keyField.currentEditor || editor == voiceKeyField.currentEditor) return YES;
            if ([key isEqualToString:@"c"]) [editor copy:nil]; else [editor cut:nil];
            return YES;
        }
    }
    return [super performKeyEquivalent:event];
}
@end

void bd_connections_show(void) {
    @autoreleasepool {
        if (!NSThread.isMainThread || NSApp.modalWindow) return;
        cancelRestore();
        BDConnections *panel = [BDConnections new];
        [panel center];
        bd_target_pid(); // remember the real foreground before Settings activates Studio
        [NSApp activate];
        [NSApp runModalForWindow:panel];
        cancelRestore(); // Host can also abort the modal on Hide, sleep or quit.
        [panel clearKey];
        [panel clearVoiceKey];
        [panel close];
    }
}
