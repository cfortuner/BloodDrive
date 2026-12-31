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

static NSScreen *selectedScreen(uint32_t display) {
    for (NSScreen *screen in NSScreen.screens) {
        if ([screen.deviceDescription[@"NSScreenNumber"] unsignedIntValue] == display)
            return screen;
    }
    return nil;
}

// Match the use codes in the Blood session. The session enforces the time and
// image limits. Only a new prompt can authorize another guidance interval.
enum { Ask = 1, See, ShareWithMCP, Follow, Preview, Control = 7, Choose, Vision, HandsFree, CrossApp };

static NSString *scopeFor(int32_t use, NSString *screen) {
    if (use == Ask) return @"The screen stays private.";
    if (use == See) return [NSString stringWithFormat:
        @"One screenshot of the entire display “%@” includes other windows and notifications.", screen];
    if (use == Choose) return [NSString stringWithFormat:
        @"Text Only sends this question and recent conversation without earlier images. "
         "Share Screen Once adds one screenshot of the entire display “%@”, including other windows and notifications."
         "\n\nControl My Mac… asks again before sharing or acting.", screen];
    if (use == Control) return [NSString stringWithFormat:
        @"For up to 120 seconds, BloodDrive sends up to 8 screenshots of the entire display “%@”, "
         "including other windows and notifications. You review every click, double-click, pointer move, scroll, "
         "keystroke and text entry before it happens. Press Escape during review or use the BloodDrive shortcut to stop.", screen];
    if (use == Vision) return [NSString stringWithFormat:
        @"BloodDrive continuously watches the entire display “%@” on this Mac, including other windows and notifications. "
         "It sends the first screenshot, then only changes, up to 6 images in any rolling minute. "
         "No audio or computer control.\n\nUse Stop or the BloodDrive shortcut to end sharing. "
         "A display or provider change or an interruption also ends sharing.", screen];
    if (use == HandsFree) {
        NSString *pictures = screen.length ? [NSString stringWithFormat:
            @"\n\nStart with Screen adds one fresh screenshot per final transcript. It covers the entire display “%@”, "
             "including other windows and notifications. Sharing stops after 20 questions or 10 minutes, whichever comes first.",
            screen] : @"";
        return [NSString stringWithFormat:
            @"Your Mac uses on-device speech recognition and speaks replies aloud. No audio is sent. No computer control."
             "\n\nStart Voice automatically sends each final transcript and recent turns from this chat as text only "
             "for up to 10 minutes.%@\n\nUse Stop or the BloodDrive shortcut to end. "
             "macOS may ask for Microphone and Speech Recognition access.", pictures];
    }
    if (use == CrossApp) return [NSString stringWithFormat:
        @"For up to 5 minutes, BloodDrive sends your request, task progress, selected app names and up to 24 screenshots "
         "of the entire display “%@”, including other windows and notifications.\n\n"
         "BloodDrive can switch among selected apps, move the pointer, scroll, focus plain text fields and select tabs "
         "automatically. You review other clicks, typing and key presses. Use Stop or the BloodDrive shortcut to end.", screen];
    return [NSString stringWithFormat:
        @"For up to 60 seconds, BloodDrive checks “%@” locally and sends up to 5 screenshots of the entire display, "
         "including other windows and notifications. Click Stop or use the BloodDrive shortcut to end sharing.", screen];
}

static NSRunningApplication *controlTarget(void) {
    pid_t pid = bd_target_pid();
    if (pid <= 0 || pid == NSRunningApplication.currentApplication.processIdentifier) return nil;
    NSRunningApplication *target = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
    NSRunningApplication *front = NSWorkspace.sharedWorkspace.frontmostApplication;
    if (target.terminated || (![front isEqual:target] && ![front isEqual:NSRunningApplication.currentApplication]))
        return nil;
    return target;
}

static NSString *appName(NSRunningApplication *target) {
    NSString *name = excerpt(target.localizedName, 48);
    return [NSString stringWithFormat:@"%@ (PID %d)", name.length ? name : @"App", target.processIdentifier];
}

// These checkboxes refer to an immutable snapshot of running applications,
// never to a lookup by display name. App 1 is always identified above the list.
@interface BDAppChecklist : NSView
- (instancetype)initWithApplications:(NSArray<NSRunningApplication *> *)apps;
- (BOOL)authorizeSelection;
@end

@implementation BDAppChecklist {
    NSArray<NSRunningApplication *> *_apps;
    NSMutableArray<NSButton *> *_checks;
}
- (BOOL)isFlipped { return YES; }
- (instancetype)initWithApplications:(NSArray<NSRunningApplication *> *)apps {
    if ((self = [super initWithFrame:NSMakeRect(0,0,342,26 * apps.count)])) {
        _apps = [apps copy];
        _checks = [NSMutableArray array];
        for (NSRunningApplication *candidate in _apps) {
            NSString *label = appName(candidate);
            NSButton *check = [NSButton checkboxWithTitle:label target:self action:@selector(selectionChanged:)];
            check.toolTip = label;
            check.frame = NSMakeRect(4,26 * _checks.count,334,26);
            check.state = NSControlStateValueOff;
            check.lineBreakMode = NSLineBreakByTruncatingMiddle;
            [_checks addObject:check];
            [self addSubview:check];
        }
    }
    return self;
}
- (void)selectionChanged:(id)sender {
    (void)sender;
    NSUInteger count = 0;
    for (NSButton *check in _checks) count += check.state == NSControlStateValueOn;
    for (NSButton *check in _checks) check.enabled = count < 4 || check.state == NSControlStateValueOn;
}
- (BOOL)authorizeSelection {
    NSMutableArray<NSRunningApplication *> *selected = [NSMutableArray array];
    for (NSUInteger i = 0; i < _checks.count; ++i) {
        if (_checks[i].state == NSControlStateValueOff) continue;
        if (_checks[i].state != NSControlStateValueOn || selected.count == 4 || _apps[i].terminated) return NO;
        [selected addObject:_apps[i]];
    }
    // Control.m rechecks each application's identity and eligibility. Even
    // an empty selection explicitly limits this task to the original app.
    return bd_control_authorize([selected copy]) == 1;
}
@end

// AppKit centers an alert during presentation. Move it after placement if the
// marker would be obscured, respecting the menu bar and Dock on this display.
static void avoidMarker(NSWindow *window, NSScreen *screen, NSPoint marker) {
    NSRect visible = screen.visibleFrame, rect = window.frame;
    if (NSContainsRect(visible, rect) && !NSPointInRect(marker, NSInsetRect(rect,-40,-40))) return;
    if (NSWidth(rect) > NSWidth(visible) || NSHeight(rect) > NSHeight(visible)) return;
    CGFloat x = marker.x < NSMidX(visible) ? NSMaxX(visible) - NSWidth(rect) : NSMinX(visible);
    CGFloat y = marker.y < NSMidY(visible) ? NSMaxY(visible) - NSHeight(rect) : NSMinY(visible);
    [window setFrameOrigin:NSMakePoint(x,y)];
}

static int32_t present(NSAlert *alert, NSString *action, int32_t options, NSRunningApplication *target,
                       NSScreen *markerScreen, NSPoint marker) {
    // The installed app icon is the ruby droplet. Keep this dialog above the
    // floating overlays. Neither Return nor Escape can grant approval.
    NSButton *cancel = [alert addButtonWithTitle:@"Cancel"];
    NSButton *allow = [alert addButtonWithTitle:action];
    allow.keyEquivalent = @"";
    allow.bezelColor = [NSColor colorWithSRGBRed:0.75 green:0.067 blue:0.20 alpha:1];
    BOOL choice = options == Choose;
    NSButton *control = nil;
    if (choice) {
        [alert addButtonWithTitle:@"Share Screen Once"].keyEquivalent = @"";
        control = [alert addButtonWithTitle:@"Control My Mac…"];
        control.keyEquivalent = @"";
        control.enabled = target != nil;
        control.toolTip = target ? [NSString stringWithFormat:@"Review control of %@",appName(target)]
                                 : @"Activate the app you want to control and ask again.";
    } else if (options == HandsFree)
        [alert addButtonWithTitle:@"Start with Screen"].keyEquivalent = @"";
    cancel.keyEquivalent = @"\033";
    NSWindow *window = alert.window;
    window.defaultButtonCell = cancel.cell;
    window.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    window.level = NSStatusWindowLevel + 4;
    window.collectionBehavior = NSWindowCollectionBehaviorMoveToActiveSpace |
                                NSWindowCollectionBehaviorFullScreenAuxiliary;
    id observer = nil, activation = nil;
    if (markerScreen) {
        observer = [NSNotificationCenter.defaultCenter addObserverForName:NSWindowDidBecomeKeyNotification
            object:window queue:nil usingBlock:^(NSNotification *note) {
                avoidMarker(note.object,markerScreen,marker);
            }];
    }
    // A switch to another app invalidates the review even if the user returns
    // to the dialog. Never take focus back after such a switch.
    __block BOOL switched = NO;
    NSRunningApplication *current = target ? NSRunningApplication.currentApplication : nil;
    if (target) {
        activation = [NSWorkspace.sharedWorkspace.notificationCenter
            addObserverForName:NSWorkspaceDidActivateApplicationNotification object:nil queue:NSOperationQueue.mainQueue
            usingBlock:^(NSNotification *note) {
                NSRunningApplication *active = note.userInfo[NSWorkspaceApplicationKey];
                if (![active isEqual:current] && ![active isEqual:target]) {
                    switched = YES;
                    if (choice) {
                        control.enabled = NO;
                        control.toolTip = @"The active app changed. Ask again to review control.";
                    } else if (NSApp.modalWindow == window) [NSApp abortModal];
                }
            }];
    }
    [NSApp activate];
    NSModalResponse response = [alert runModal];
    if (observer) [NSNotificationCenter.defaultCenter removeObserver:observer];
    if (activation) [NSWorkspace.sharedWorkspace.notificationCenter removeObserver:activation];
    [window orderOut:nil];
    // AppKit numbers the fourth button one above NSAlertThirdButtonReturn.
    // This only requests the separate, app-specific control review in Blood.
    BOOL reviewControl = choice && response == NSAlertThirdButtonReturn + 1;
    if (reviewControl && !target) return 0;
    if (target && (!choice || reviewControl)) {
        // Never steal focus back from an app the user switched to. Control.m
        // checks actual frontmost identity and focus again before dispatch.
        NSRunningApplication *front = NSWorkspace.sharedWorkspace.frontmostApplication;
        if (switched || target.terminated || bd_target_pid() != target.processIdentifier) return 0;
        if ([front isEqual:current] && NSApp.active) {
            [NSApp yieldActivationToApplication:target];
            if (![target activateFromApplication:current options:0]) return 0;
        } else if (![front isEqual:target]) return 0;
    }
    if (reviewControl) return Control;
    if (response == NSAlertSecondButtonReturn) return 1;
    return (choice || options == HandsFree) && response == NSAlertThirdButtonReturn ? 2 : 0;
}

int32_t bd_confirm(int32_t use, const uint8_t *prompt, uint64_t n) {
    @autoreleasepool {
        if (![NSThread isMainThread] || !NSApp || NSApp.modalWindow || use < Ask || use > CrossApp || use == 6)
            return 0;
        BOOL usesProvider = use != ShareWithMCP && use != Preview;
        if ((!usesProvider || use == HandsFree) && n) return 0;
        // Voice can always start in text-only mode. Display metadata names
        // the optional screen choice without starting capture or prompting.
        uint32_t display = use == Ask ? 0 : bd_display_id();
        NSScreen *monitor = display ? selectedScreen(display) : nil;
        NSString *screen = monitor ? excerpt(monitor.localizedName,48) : nil;
        NSRect frame = monitor ? monitor.frame : NSZeroRect;
        BOOL hasScreen = screen.length && !NSIsEmptyRect(frame);
        if (use != Ask && use != HandsFree && !hasScreen) return 0;
        BOOL requiresTarget = use == Control || use == CrossApp;
        NSRunningApplication *target = (requiresTarget || use == Choose) ? controlTarget() : nil;
        if (requiresTarget && !target) return 0;
        int32_t provider = usesProvider ? bd_provider() : BDOffline;
        BOOL cli = provider == BDCodex || provider == BDClaude;
        NSString *endpoint = usesProvider && !cli ? [bd_endpoint() copy] : nil;
        NSAlert *alert = [NSAlert new];
        BDAppChecklist *checklist = nil;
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
            if (!name) return 0;
            NSString *preview = nil;
            if (use != HandsFree) {
                if (!prompt || !n || n > 4096) return 0;
                NSString *raw = [[NSString alloc] initWithBytes:prompt length:n encoding:NSUTF8StringEncoding];
                preview = excerpt(raw, use == CrossApp ? 90 : 150);
                if (!preview.length) return 0;
            }
            if (use == Control)
                alert.messageText = [NSString stringWithFormat:@"Start guided control of %@ with %@?", appName(target), name];
            else if (use == Choose)
                alert.messageText = [NSString stringWithFormat:@"How should %@ help?", name];
            else if (use == Follow)
                alert.messageText = [NSString stringWithFormat:@"Let %@ follow your screen?", name];
            else if (use == Vision)
                alert.messageText = [NSString stringWithFormat:@"Start continuous vision with %@?", name];
            else if (use == HandsFree)
                alert.messageText = [NSString stringWithFormat:@"Start hands-free voice with %@?", name];
            else if (use == CrossApp)
                alert.messageText = [NSString stringWithFormat:@"Start a cross-app task with %@?", name];
            else alert.messageText = [NSString stringWithFormat:@"Send %@ to %@?", use == See ? @"a question and screenshot" : @"a question", name];
            NSString *destination = cli
                ? @"The local command-line client may sync this request with its service. It may count against your plan or incur charges."
                : [NSString stringWithFormat:@"%@\nThis may incur API charges.", endpoint];
            NSString *context = use == Control ? @"this question and approved steps in this task"
                                               : @"this question and recent conversation, if any";
            if (use == HandsFree)
                alert.informativeText = [NSString stringWithFormat:@"%@\n\n%@", destination, scopeFor(use,hasScreen ? screen : nil)];
            else if (use == CrossApp) {
                NSArray<NSRunningApplication *> *apps = bd_control_candidates();
                if (!apps) return 0;
                checklist = [[BDAppChecklist alloc] initWithApplications:apps];
                NSString *options = apps.count ? @"Choose up to 4 more running apps." : @"No other eligible apps are open.";
                alert.informativeText = [NSString stringWithFormat:@"%@\n\n%@\n\n“%@”\n\n1. %@ is included. %@",
                    destination,scopeFor(use,screen),preview,appName(target),options];
                if (apps.count) {
                    NSScrollView *list = [[NSScrollView alloc] initWithFrame:NSMakeRect(0,0,362,MIN(104,NSHeight(checklist.frame)))];
                    list.hasVerticalScroller = YES;
                    list.autohidesScrollers = YES;
                    list.drawsBackground = NO;
                    list.documentView = checklist;
                    alert.accessoryView = list;
                }
            } else if (use == Choose)
                alert.informativeText = [NSString stringWithFormat:@"%@\n\n%@\n\n“%@”",
                    destination, scopeFor(use,screen), preview];
            else alert.informativeText = [NSString stringWithFormat:
                    @"%@\n\n%@\n\nBloodDrive shares %@. It never resends earlier images.\n\n“%@”",
                    destination, scopeFor(use,screen), context, preview];
        }

        NSString *action;
        switch (use) {
            case Follow: action = @"Allow Guidance"; break;
            case Control: action = @"Start Review"; break;
            case Choose: action = @"Text Only"; break;
            case Vision: action = @"Start Vision"; break;
            case HandsFree: action = @"Start Voice"; break;
            case CrossApp: action = @"Start Task"; break;
            default: action = @"Allow Once";
        }
        int32_t result = present(alert,action,hasScreen ? use : 0,target,nil,NSZeroPoint);
        if (!result) return 0;
        // AppKit can dispatch display changes during a modal run loop.
        BOOL needsScreen = (use == Choose || use == HandsFree) ? result != Ask : use != Ask;
        if (needsScreen) {
            NSScreen *current = selectedScreen(display);
            if (!current || bd_display_id() != display || !NSEqualRects(current.frame,frame) ||
                ![screen isEqual:excerpt(current.localizedName,48)]) return 0;
        }
        if (usesProvider && bd_provider() != provider) return 0;
        if (endpoint && ![endpoint isEqual:bd_endpoint()]) return 0;
        if (use == CrossApp && ![checklist authorizeSelection]) return 0;
        return result;
    }
}

// The model never gets to write the title, destination, explanation or buttons.
// Use a separate, read-only plain-text field for the complete proposed input.
static NSTextField *literalField(NSString *value) {
    NSMutableCharacterSet *unsafe = [NSCharacterSet.controlCharacterSet mutableCopy];
    [unsafe formUnionWithCharacterSet:NSCharacterSet.newlineCharacterSet];
    [unsafe addCharactersInRange:NSMakeRange(0xf700,0x200)];
    if ([value rangeOfCharacterFromSet:unsafe].location != NSNotFound ||
        ![value stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet].length) return nil;
    NSTextField *field = [NSTextField wrappingLabelWithString:value];
    field.font = [NSFont monospacedSystemFontOfSize:13 weight:NSFontWeightMedium];
    field.editable = NO;
    field.selectable = NO;
    field.lineBreakMode = NSLineBreakByCharWrapping;
    field.maximumNumberOfLines = 0;
    field.preferredMaxLayoutWidth = 360;
    NSSize size = [field sizeThatFits:NSMakeSize(360,CGFLOAT_MAX)];
    field.frame = NSMakeRect(0,0,360,ceil(size.height) + 4);
    return field;
}

int32_t bd_review(int32_t kind, double x, double y, const uint8_t *text, uint64_t n,
                  const uint8_t *reason, uint64_t rn) {
    @autoreleasepool {
        (void)reason;
        (void)rn;
        BOOL keyboard = kind == 3 || kind == 4;
        if (![NSThread isMainThread] || !NSApp || NSApp.modalWindow || kind < 1 || kind > 7 ||
            !isfinite(x) || !isfinite(y) || x < 0 || y < 0 || x > 1 || y > 1 ||
            (keyboard ? (!text || !n || n > 300) : n != 0)) return 0;
        NSString *input = keyboard ? [[NSString alloc] initWithBytes:text length:n encoding:NSUTF8StringEncoding] : nil;
        if (keyboard && !input.length) return 0;
        NSRunningApplication *target = controlTarget();
        uint32_t display = bd_display_id();
        NSScreen *screen = selectedScreen(display);
        if (!target || !screen || !display || NSIsEmptyRect(screen.frame)) return 0;
        NSRect frame = screen.frame;
        NSString *name = excerpt(screen.localizedName,48);
        NSString *destination = [NSString stringWithFormat:@"%@ on “%@”", appName(target), name];
        NSAlert *alert = [NSAlert new];
        NSPoint marker = NSZeroPoint;
        if (kind == 3) {
            NSTextField *field = literalField(input);
            if (!field) return 0;
            alert.messageText = @"Type this text once?";
            alert.informativeText = [NSString stringWithFormat:
                @"%@\n\nCheck the focused field before allowing this exact text (%lu UTF-8 bytes).",
                destination,(unsigned long)n];
            alert.accessoryView = field;
        } else if (kind == 4) {
            NSDictionary *keys = @{ @"return": @"Return", @"tab": @"Tab", @"escape": @"Escape",
                @"space": @"Space", @"left": @"Left Arrow", @"right": @"Right Arrow", @"up": @"Up Arrow",
                @"down": @"Down Arrow", @"backspace": @"Backspace" };
            if (!keys[input]) return 0;
            alert.messageText = [NSString stringWithFormat:@"Press %@ once?", keys[input]];
            alert.informativeText = [NSString stringWithFormat:
                @"%@\n\nCheck what has focus. A key press may submit a form or change data.", destination];
        } else {
            NSDictionary *actions = @{ @1: @"Click once at the marker?", @2: @"Double-click at the marker?",
                @5: @"Scroll up three lines at the marker?", @6: @"Scroll down three lines at the marker?",
                @7: @"Move the pointer to the marker?" };
            alert.messageText = actions[@(kind)];
            CGFloat dx = MIN(x * NSWidth(frame), NSWidth(frame) - 1);
            CGFloat dy = MIN(y * NSHeight(frame), NSHeight(frame) - 1);
            marker = NSMakePoint(NSMinX(frame) + dx, NSMaxY(frame) - dy);
            alert.informativeText = [NSString stringWithFormat:
                @"%@\n\nThe marker is %.1f points from the left and %.1f points from the top.", destination,dx,dy];
        }
        // Pin the actual element while the app still has keyboard focus.
        int32_t pinned = bd_control_pin(kind,x,y);
        if (pinned != 1) return pinned;
        int32_t result = present(alert,@"Allow Once",0,target,keyboard ? nil : screen,marker);
        return result && bd_display_id() == display && NSEqualRects(selectedScreen(display).frame,frame);
    }
}
