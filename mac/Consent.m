// A decision authorizes just this call. No saved grants or network activity.
#import "Drive.h"
#import "Connections.h"

static NSString *excerpt(NSString *value, NSUInteger limit) {
    // Keep the preview on one line of plain text. Remove control characters
    // so the prompt cannot insert its own destination or override text order.
    NSMutableCharacterSet *controls = [NSCharacterSet.controlCharacterSet mutableCopy];
    [controls formUnionWithCharacterSet:NSCharacterSet.newlineCharacterSet];
    NSString *text = [[value componentsSeparatedByCharactersInSet:controls]
        componentsJoinedByString:@" "];
    text = [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (text.length <= limit) return text;
    NSRange end = [text rangeOfComposedCharacterSequenceAtIndex:limit];
    return [[text substringToIndex:end.location] stringByAppendingString:@"…"];
}

static NSString *recipient(int32_t provider, NSString *endpoint) {
    if (provider == BDCodex) return @"Codex (ChatGPT)";
    if (provider == BDClaude) return @"Claude Code";
    if (!endpoint.length) return nil;
    NSURL *url = [NSURL URLWithString:endpoint encodingInvalidCharacters:NO];
    if (![url.scheme.lowercaseString isEqual:@"https"] || !url.host.length ||
        url.user || url.password || url.query || url.fragment ||
        (url.port && (url.port.integerValue < 1 || url.port.integerValue > 65535))) return nil;
    switch (provider) {
        case BDOpenAI: return [endpoint isEqual:@"https://api.openai.com/v1/responses"] ? @"OpenAI" : nil;
        case BDAnthropic: return [endpoint isEqual:@"https://api.anthropic.com/v1/messages"] ? @"Anthropic" : nil;
        case BDCustom: return @"your custom gateway";
        default: return nil;
    }
}

static NSString *displayName(uint32_t display) {
    for (NSScreen *screen in NSScreen.screens) {
        if ([screen.deviceDescription[@"NSScreenNumber"] unsignedIntValue] == display)
            return excerpt(screen.localizedName, 48);
    }
    return nil;
}

// Match the use codes in the Blood session. The session enforces the time and
// image limits. Only a new prompt can authorize another guidance interval.
enum { Ask = 1, See, ShareWithMCP, Follow, Preview };

static NSString *scopeFor(int32_t use, NSString *screen) {
    if (use == Ask) return @"The screen stays private.";
    if (use == See) return [NSString stringWithFormat:
        @"One screenshot of the entire display “%@” includes other windows and notifications.", screen];
    return [NSString stringWithFormat:
        @"For up to 60 seconds, BloodDrive checks “%@” locally and sends up to 5 screenshots of the entire display, "
         "including other windows and notifications. Click Stop or use the BloodDrive shortcut to end sharing.", screen];
}

int32_t bd_confirm(int32_t use, const uint8_t *prompt, uint64_t n) {
    @autoreleasepool {
        if (![NSThread isMainThread] || !NSApp || NSApp.modalWindow || use < Ask || use > Preview)
            return 0;
        BOOL usesProvider = use == Ask || use == See || use == Follow;
        if (!usesProvider && n) return 0;
        BOOL capture = use != Ask;
        uint32_t display = capture ? bd_display_id() : 0;
        NSString *screen = display ? displayName(display) : nil;
        if (capture && !screen.length) return 0;
        int32_t provider = usesProvider ? bd_provider() : BDOffline;
        BOOL cli = provider == BDCodex || provider == BDClaude;
        NSString *endpoint = usesProvider && !cli ? [bd_endpoint() copy] : nil;
        NSAlert *alert = [NSAlert new];
        if (use == Preview) {
            alert.messageText = @"Preview this display on your Mac?";
            alert.informativeText = [NSString stringWithFormat:
                @"BloodDrive will show one screenshot of the entire display “%@”, including other windows and notifications. "
                 "The image stays on this Mac. Nothing is sent to an agent or provider.", screen];
        } else if (use == ShareWithMCP) {
            alert.messageText = @"Share one screenshot with a local agent?";
            alert.informativeText = [NSString stringWithFormat:
                @"The connected MCP client will receive the entire display “%@”, including other windows and notifications. "
                 "BloodDrive can’t verify the client’s identity. It could save or forward this image.", screen];
        } else {
            NSString *name = recipient(provider, endpoint);
            if (!name || !prompt || !n || n > 4096) return 0;
            NSString *raw = [[NSString alloc] initWithBytes:prompt length:n encoding:NSUTF8StringEncoding];
            NSString *preview = excerpt(raw, 150);
            if (!preview.length) return 0;
            alert.messageText = use == Follow
                ? [NSString stringWithFormat:@"Let %@ follow your screen?", name]
                : [NSString stringWithFormat:@"Send %@ to %@?", capture ? @"a question and screenshot" : @"a question", name];
            NSString *destination = cli
                ? @"The local command-line client may sync this request with its service. It may count against your plan or incur charges."
                : [NSString stringWithFormat:@"%@\nThis may incur API charges.", endpoint];
            alert.informativeText = [NSString stringWithFormat:
                @"%@\n\n%@\n\nBloodDrive shares this question and recent conversation, if any. "
                 "It never resends earlier images.\n\n“%@”", destination, scopeFor(use,screen), preview];
        }

        // The installed app icon is the ruby droplet. Keep this dialog above
        // the floating overlays, even when the app has no active key window.
        NSButton *cancel = [alert addButtonWithTitle:@"Cancel"];
        NSButton *allow = [alert addButtonWithTitle:use == Follow ? @"Allow Guidance" : @"Allow Once"];
        allow.keyEquivalent = @"";
        allow.bezelColor = [NSColor colorWithSRGBRed:0.75 green:0.067 blue:0.20 alpha:1];
        cancel.keyEquivalent = @"\033";
        NSWindow *window = alert.window;
        window.defaultButtonCell = cancel.cell;
        window.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
        window.level = NSStatusWindowLevel + 4;
        window.collectionBehavior = NSWindowCollectionBehaviorMoveToActiveSpace |
                                    NSWindowCollectionBehaviorFullScreenAuxiliary;
        [NSApp activate];
        NSModalResponse response = [alert runModal];
        [window orderOut:nil];
        if (response != NSAlertSecondButtonReturn) return 0;
        // AppKit can dispatch display changes during a modal run loop.
        if (capture && (bd_display_id() != display || !displayName(display))) return 0;
        if (usesProvider && bd_provider() != provider) return 0;
        if (endpoint && ![endpoint isEqual:bd_endpoint()]) return 0;
        return 1;
    }
}
