#import "Connections.h"
#import "Drive.h"
#include <unistd.h>

// Session state is never written to preferences, Keychain or window restoration.
static int32_t provider;
static int32_t providerEpoch = 1;
static NSData *modelBytes;
static NSString *endpoint;
static NSString *apiKey;
static NSDictionary *selectedClient;

int32_t bd_provider(void) { return provider; }
int32_t bd_provider_epoch(void) { return NSThread.isMainThread ? providerEpoch : 0; }

// Never let old callbacks match a new session, even after disconnect and
// reselecting the same account. Exhaustion stays latched until relaunch.
static void advanceProviderEpoch(void) {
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
    if (!value.length) return NO;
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

// Recheck the selected route before making a credential available to native
// transport. An unknown provider must never become an implicit custom route.
NSString *bd_endpoint(void) {
    if (!bd_provider_epoch()) return nil;
    if (provider == BDCustom) return validEndpoint(endpoint) ? endpoint : nil;
    NSString *fixed = fixedEndpoint(provider);
    return fixed && [fixed isEqualToString:endpoint] ? fixed : nil;
}

NSString *bd_api_key(void) {
    return bd_endpoint() && validToken(apiKey) ? apiKey : nil;
}

// A custom gateway can point at the same URL. Realtime is built-in only.
NSString *bd_realtime_key(void) {
    return bd_provider_epoch() && provider == BDOpenAI ? bd_api_key() : nil;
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

@interface BDConnections : NSPanel <NSWindowDelegate, NSTextFieldDelegate>
@end

@implementation BDConnections {
    NSPopUpButton *choices;
    NSPopUpButton *agent;
    NSButton *copySetup;
    NSTextField *heading, *current, *agentHint, *approval;
    NSView *form, *offline, *client;
    NSTextField *clientStatus, *clientPath;
    NSDictionary *pendingClient;
    NSTextField *urlField, *modelField, *apiNote, *error;
    NSSecureTextField *keyField;
    NSButton *apply, *clear;
    NSArray<NSButton *> *preferences, *permissions;
    int32_t initialFlags;
    BOOL mayKeepKey;
}

- (void)addField:(NSTextField *)field name:(NSString *)name y:(CGFloat)y {
    label(form, name, NSMakeRect(24,y+2,96,20), [NSFont systemFontOfSize:13], NSColor.labelColor);
    field.frame = NSMakeRect(122,y,370,24);
    field.editable = YES;
    field.selectable = YES;
    field.cell.usesSingleLineMode = YES;
    field.cell.scrollable = YES;
    field.accessibilityLabel = name;
    field.delegate = self;
    [form addSubview:field];
}

- (void)addPreferencesAndPermissions:(NSView *)root accent:(NSColor *)rose {
    NSFont *section = [NSFont systemFontOfSize:14 weight:NSFontWeightSemibold];
    for (NSNumber *y in @[@245, @174]) {
        NSBox *divider = [[NSBox alloc] initWithFrame:NSMakeRect(24,y.doubleValue,468,1)];
        divider.boxType = NSBoxSeparator;
        [root addSubview:divider];
    }
    label(root, @"Voice & appearance", NSMakeRect(24,213,300,21), section, rose);
    initialFlags = bd_preference_flags();
    if (initialFlags < 0) initialFlags = 0;
    NSArray *names = @[@"Read Answers Aloud", @"Light Captions", @"Reduce Motion"];
    CGFloat edges[] = {22, 199, 346, 494};
    NSMutableArray *boxes = [NSMutableArray array];
    for (NSUInteger i = 0; i < names.count; ++i) {
        NSButton *box = [NSButton checkboxWithTitle:names[i] target:nil action:NULL];
        box.frame = NSMakeRect(edges[i],184,edges[i+1]-edges[i],23);
        box.state = (initialFlags & preferenceBits[i]) ? NSControlStateValueOn : NSControlStateValueOff;
        box.accessibilityLabel = names[i];
        [root addSubview:box];
        [boxes addObject:box];
    }
    preferences = boxes;
    preferences.lastObject.toolTip = @"BloodDrive also respects the Reduce Motion setting on your Mac.";

    label(root, @"Permissions", NSMakeRect(24,143,164,21), section, rose);
    label(root, @"Review in System Settings", NSMakeRect(190,145,302,17),
          [NSFont systemFontOfSize:12], NSColor.secondaryLabelColor).alignment = NSTextAlignmentRight;
    NSArray *titles = @[@"Screen Recording", @"Accessibility", @"Microphone", @"Speech Recognition"];
    NSArray *details = @[@"Share a display", @"Control other apps", @"Use voice input", @"Recognize speech on this Mac"];
    NSMutableArray *links = [NSMutableArray array];
    for (NSUInteger i = 0; i < titles.count; ++i) {
        NSRect frame = NSMakeRect(18 + (i % 2) * 240, 110 - (i / 2) * 34, 240, 32);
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

// A link only opens the matching pane. Leave this modal behind System Settings
// so the user can return to pending edits without approving or discarding them.
- (void)reviewAccess:(NSButton *)sender {
    NSUInteger index = [permissions indexOfObjectIdenticalTo:sender];
    NSArray *panes = @[@"ScreenCapture", @"Accessibility", @"Microphone", @"SpeechRecognition"];
    if (index >= panes.count) return;
    NSString *prefix = @"x-apple.systempreferences:com.apple.preference.security?Privacy_";
    NSURL *pane = [NSURL URLWithString:[prefix stringByAppendingString:panes[index]]];
    NSWorkspace *workspace = NSWorkspace.sharedWorkspace;
    self.level = NSNormalWindowLevel;
    NSURL *app = NSBundle.mainBundle.bundleURL;
    if ([app.pathExtension isEqual:@"app"]) [workspace activateFileViewerSelectingURLs:@[app]];
    if (![workspace openURL:pane]) {
        self.level = NSStatusWindowLevel + 4;
        error.stringValue = @"Open Privacy & Security in System Settings to review access.";
    }
}

- (void)windowDidBecomeKey:(NSNotification *)note { self.level = NSStatusWindowLevel + 4; }

- (void)finishSaving {
    for (NSUInteger i = 0; i < preferences.count; ++i) {
        BOOL wasEnabled = (initialFlags & preferenceBits[i]) != 0;
        if ((preferences[i].state == NSControlStateValueOn) != wasEnabled)
            bd_send(preferenceEvents[i], 0, 0);
    }
    [NSApp stopModal];
}

- (instancetype)init {
    self = [super initWithContentRect:NSMakeRect(0,0,516,560)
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
    NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0,246,516,314)];
    [root addSubview:content];
    NSColor *rose = [NSColor colorWithSRGBRed:1 green:0.4 blue:0.48 alpha:1];
    NSFont *body = [NSFont systemFontOfSize:13];
    NSFont *note = [NSFont systemFontOfSize:12];
    NSArray *names = @[@"Disconnected", @"OpenAI Responses", @"Anthropic Messages",
                       @"Custom gateway (Chat Completions)", @"Codex (ChatGPT)", @"Claude Code (Claude)"];
    NSImageView *icon = [NSImageView imageViewWithImage:NSApp.applicationIconImage];
    icon.frame = NSMakeRect(19,251,50,50);
    icon.imageScaling = NSImageScaleProportionallyUpOrDown;
    [content addSubview:icon];
    heading = label(content, @"", NSMakeRect(80,276,410,24),
                    [NSFont systemFontOfSize:19 weight:NSFontWeightSemibold], NSColor.labelColor);
    current = label(content, @"", NSMakeRect(80,255,410,18), body, provider ? rose : NSColor.secondaryLabelColor);

    label(content, @"Provider", NSMakeRect(24,207,96,20), body, NSColor.labelColor);
    choices = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(119,203,376,28) pullsDown:NO];
    choices.accessibilityLabel = @"Provider";
    for (NSNumber *tag in @[@(BDCodex), @(BDClaude), @(BDOpenAI), @(BDAnthropic), @(BDCustom), @(BDOffline)]) {
        if (tag.intValue == BDOpenAI || tag.intValue == BDOffline) {
            NSMenuItem *separator = NSMenuItem.separatorItem;
            separator.tag = -1;
            [choices.menu addItem:separator];
        }
        [choices addItemWithTitle:names[tag.integerValue]];
        choices.lastItem.tag = tag.integerValue;
    }
    [choices selectItemWithTag:provider];
    choices.target = self;
    choices.action = @selector(changeProvider:);
    [content addSubview:choices];
    self.initialFirstResponder = choices;

    form = [[NSView alloc] initWithFrame:NSMakeRect(0,36,516,158)];
    [content addSubview:form];
    urlField = [NSTextField new];
    urlField.placeholderString = @"https://gateway.example/v1/chat/completions";
    modelField = [NSTextField new];
    modelField.placeholderString = @"Model ID from your provider";
    keyField = [NSSecureTextField new];
    [self addField:urlField name:@"Endpoint" y:128];
    [self addField:modelField name:@"Model" y:91];
    [self addField:keyField name:@"API key" y:54];
    apiNote = label(form, @"", NSMakeRect(24,5,468,35), note, NSColor.secondaryLabelColor);

    offline = [[NSView alloc] initWithFrame:form.frame];
    [content addSubview:offline];
    label(offline, @"For Realtime voice, select OpenAI Responses and enter an API key.",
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
    label(client, @"For Realtime voice, select OpenAI Responses and enter an API key.",
          NSMakeRect(24,5,468,27), body, NSColor.labelColor);
    approval = label(content, @"", NSMakeRect(24,9,468,26), note, NSColor.secondaryLabelColor);
    [self addPreferencesAndPermissions:root accent:rose];
    error = label(root, @"", NSMakeRect(24,49,468,25), note, rose);

    clear = button(root, @"Disconnect", NSMakeRect(17,12,112,32), self, @selector(disconnect:));
    clear.hasDestructiveAction = YES;
    NSButton *cancel = button(root, @"Cancel", NSMakeRect(276,12,92,32), self, @selector(cancelOperation:));
    cancel.keyEquivalent = @"\e";
    apply = button(root, @"", NSMakeRect(366,12,133,32), self, @selector(save:));
    apply.keyEquivalent = @"\r";
    apply.bezelColor = [NSColor colorWithSRGBRed:0.75 green:0.067 blue:0.2 alpha:1];
    [self changeProvider:nil];
    [self changeAgent:nil];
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

- (void)changeProvider:(id)sender {
    [self clearKey];
    NSInteger choice = choices.selectedTag;
    error.stringValue = @"";
    BOOL viaClient = choice == BDCodex || choice == BDClaude;
    heading.stringValue = choice == BDCustom ? @"Custom gateway" : choices.titleOfSelectedItem;
    if (choice == provider) {
        current.stringValue = viaClient ? @"Selected for this session"
            : provider ? @"Active now  ·  API charges may apply" : @"No provider selected";
    } else if (provider == BDOffline) {
        current.stringValue = @"Available for this session";
    } else {
        current.stringValue = [NSString stringWithFormat:@"Current provider  ·  %@", [choices.menu itemWithTag:provider].title];
    }
    offline.hidden = choice != BDOffline;
    clear.hidden = provider == BDOffline || choice == BDOffline;
    form.hidden = choice == BDOffline || viaClient;
    client.hidden = !viaClient;
    pendingClient = clientInstallation((int32_t)choice);
    apply.enabled = !viaClient || pendingClient != nil;
    if (viaClient) {
        NSString *name = choice == BDCodex ? @"Codex" : @"Claude Code";
        clientStatus.stringValue = [name stringByAppendingString:pendingClient ? @" found on this Mac" : @" not found"];
        if (!pendingClient) current.stringValue = @"Unavailable on this Mac";
        else if (choice == provider && ![selectedClient isEqual:pendingClient]) {
            current.stringValue = @"Installation changed. Confirm the location to reconnect.";
        }
        clientPath.stringValue = pendingClient[@"path"] ?: @"Check the installation, then reopen Settings.";
        clientPath.toolTip = pendingClient[@"path"];
    }
    approval.stringValue = choice == BDOffline
        ? @"Your agent handles sign-in and usage. You approve each screenshot."
        : @"Requests can act or send text and recent chat. You approve screen sharing.";
    apiNote.stringValue = choice == BDOpenAI
        ? @"Your OpenAI API key stays in memory for this session. Realtime voice requires separate approval. API charges may apply."
        : @"Your key stays in memory for this session. API charges may apply. For Realtime voice, select OpenAI Responses.";
    urlField.editable = choice == BDCustom;
    urlField.selectable = YES;
    urlField.textColor = urlField.editable ? NSColor.labelColor : NSColor.secondaryLabelColor;
    urlField.stringValue = fixedEndpoint(choice) ?: @"";
    modelField.stringValue = choice == BDOpenAI ? @"gpt-5.4-mini" : @"";
    if (!sender && provider != BDOffline && !viaClient) {
        urlField.stringValue = endpoint;
        modelField.stringValue = [[NSString alloc] initWithData:modelBytes encoding:NSUTF8StringEncoding];
        keyField.placeholderString = @"Leave blank to keep the current key";
        mayKeepKey = YES;
    }
    apply.title = choice == BDOffline && provider ? @"Disconnect" : @"Save";
}

- (void)controlTextDidChange:(NSNotification *)note {
    if (note.object == urlField) [self clearKey];
    error.stringValue = @"";
}

- (void)invalid:(NSString *)message field:(NSTextField *)field {
    error.stringValue = message;
    [self makeFirstResponder:field];
}

- (void)save:(id)sender {
    NSInteger choice = choices.selectedTag;
    if (choice == BDOffline) { bd_disconnect(); [self finishSaving]; return; }
    [self makeFirstResponder:nil];
    if (!providerEpoch || providerEpoch == INT32_MAX) {
        bd_disconnect();
        error.stringValue = @"Restart BloodDrive before reconnecting.";
        return;
    }
    if (choice == BDCodex || choice == BDClaude) {
        if (![pendingClient isEqual:clientInstallation((int32_t)choice)]) {
            [self changeProvider:choices];
            error.stringValue = @"Check the client location before continuing.";
            return;
        }
        bd_disconnect();
        selectedClient = pendingClient;
        provider = (int32_t)choice;
        [self finishSaving];
        return;
    }
    NSString *address = choice == BDCustom ? urlField.stringValue : fixedEndpoint(choice);
    if (!validEndpoint(address)) {
        [self invalid:@"Use a full HTTPS endpoint without credentials, a query or a fragment." field:urlField];
        return;
    }
    NSString *name = [modelField.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSData *bytes = [name dataUsingEncoding:NSUTF8StringEncoding];
    if (!bytes.length || bytes.length > 256 || [name rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].length) {
        [self invalid:@"Enter a model ID of up to 256 UTF-8 bytes on one line." field:modelField];
        return;
    }
    NSString *key = keyField.stringValue;
    if (!key.length && mayKeepKey && choice == provider && [address isEqualToString:endpoint]) key = apiKey;
    if (!validToken(key)) {
        [self invalid:@"Use 1–8192 printable ASCII characters without spaces for the API key." field:keyField];
        return;
    }
    advanceProviderEpoch();
    selectedClient = nil;
    provider = (int32_t)choice;
    endpoint = [address copy];
    modelBytes = bytes;
    apiKey = [key copy];
    [self finishSaving];
}

- (void)disconnect:(id)sender {
    bd_disconnect();
    [NSApp stopModal];
}
- (void)cancelOperation:(id)sender { [NSApp abortModal]; }
- (BOOL)windowShouldClose:(NSWindow *)sender { [NSApp abortModal]; return NO; }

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
            if (editor == keyField.currentEditor) return YES;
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
        BDConnections *panel = [BDConnections new];
        [panel center];
        [NSApp activate];
        [NSApp runModalForWindow:panel];
        [panel clearKey];
        [panel close];
    }
}
