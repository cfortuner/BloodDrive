// A decision authorizes just this call. Search opt-in lives with the active
// connection. Display, browser, provider and task limits are checked afresh.
#import "Drive.h"
#import "Applications.h"
#import "Connections.h"
#import "ProviderSettings.h"
#import "Bedrock.h"
#import "VisibleReview.h"
#import "ControlKeys.h"
#include <string.h>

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

static NSString *recipient(int32_t provider, NSString *endpoint, NSString *model) {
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
        case BDBedrock: return BDBedrockValidEndpoint(endpoint, model) ? @"Amazon Bedrock" : nil;
        case BDCustom: return @"Custom gateway";
        default: return nil;
    }
}

static NSString *bedrockScope(NSString *endpoint, NSString *model) {
    if ([model isEqual:BDBedrockTerraGlobal]) return @"globally";
    return [endpoint hasPrefix:@"https://bedrock-runtime.ca-"] ? @"across Canada and the US" : @"across US regions";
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
enum { See = 2, ShareWithMCP, Follow, Preview, Control = 7, Vision = 9, CrossApp = 11, CarryGoal = 12,
       WebSearch = 16 };
// Share Once distinguishes Cancel from a failed review. Only 1 is consent.
enum { ShareUnavailable = -1, ShareInterrupted = -2, ShareFocusChanged = -3,
       ShareDisplayChanged = -4, ShareDestinationChanged = -5, ShareBrowserChanged = -6 };

static NSString *const controlReview =
    @"BloodDrive can move its cursor, scroll, focus text fields and select tabs automatically. "
     "You review other clicks, drags, typing and key presses.\n\n"
     "Drags run from the circle to the arrow tip within one slider, scroll bar or splitter. "
     "Tab approves the marked click or drag once. Escape cancels. Use Stop or the bar shortcut to end the task.";

static NSString *scopeFor(int32_t use, NSString *screen) {
    if (use == See) return [NSString stringWithFormat:
        @"One screenshot of the entire display “%@” includes other windows and notifications.", screen];
    if (use == Control || use == WebSearch) return [NSString stringWithFormat:
        @"Share up to 32 screenshots in 5 minutes. Each covers the entire display “%@”, including other windows and notifications. "
         "Your Mac checks for screen changes locally.\n\n%@", screen, use == WebSearch ?
        @"BloodDrive can open a new tab, focus the address bar and submit the model’s search terms below "
         "to your browser’s search engine. Screen contents can’t change these terms. "
         "It can move its cursor, scroll, focus fields and select tabs. "
         "Other clicks, drags, typing and keys need review. Stop ends the task." : controlReview];
    if (use == Vision) return [NSString stringWithFormat:
        @"Your Mac continuously watches the entire display “%@”, including other windows and notifications. "
         "It sends the first screenshot, then only changes, up to 6 images in any rolling minute. No audio or computer control."
         "\n\nUse Stop or the shortcut. Interruptions and display or provider changes end sharing.", screen];
    if (use == CrossApp) return [NSString stringWithFormat:
        @"Share your request, task progress and up to 64 screenshots in 10 minutes. "
         "Each covers the entire display “%@”, including other windows and notifications.\n\n"
         "Your Mac checks for screen changes locally. The model receives the names of selected apps. "
         "You review each switch between them. Switching apps yourself stops control. "
         "%@", screen,controlReview];
    return [NSString stringWithFormat:
        @"For up to 60 seconds, your Mac checks the entire display “%@” locally and sends up to 5 screenshots, "
         "including other windows and notifications. Use Stop or the shortcut.", screen];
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

static BOOL browserTarget(NSRunningApplication *target) {
    return target && !target.terminated && !target.hidden &&
        bd_visible_is_browser(target.bundleURL) && [controlTarget() isEqual:target];
}

// macOS access alone never authorizes sending images. This shortcut only
// applies to a new user search in the browser that already owns the screen.
static BOOL searchOptIn(int32_t provider, NSRunningApplication *target) {
    return provider == BDOpenAI && bd_search_consent_enabled() &&
        [NSWorkspace.sharedWorkspace.frontmostApplication isEqual:target];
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

static int32_t present(NSAlert *alert, NSString *action, NSRunningApplication *target,
                       NSScreen *markerScreen, NSPoint marker, BOOL shareOnce) {
    // The installed app icon is the ruby droplet. Keep this dialog above the
    // floating overlays. Neither Return nor Escape can grant approval.
    NSButton *cancel = [alert addButtonWithTitle:@"Cancel"];
    NSButton *allow = [alert addButtonWithTitle:action];
    allow.keyEquivalent = @"";
    allow.bezelColor = [NSColor colorWithSRGBRed:0.75 green:0.067 blue:0.20 alpha:1];
    cancel.keyEquivalent = @"\033";
    NSWindow *window = alert.window;
    window.defaultButtonCell = cancel.cell;
    window.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    window.level = NSStatusWindowLevel + 4;
    window.collectionBehavior = NSWindowCollectionBehaviorMoveToActiveSpace |
                                NSWindowCollectionBehaviorFullScreenAuxiliary;
    // Refresh the external app while it still owns focus, including for
    // prompts without an input target. Never save Studio as the target.
    pid_t remembered = bd_target_pid();
    if (target && (target.terminated || target.hidden || target.processIdentifier != remembered)) return 0;
    // A nonactivating bar can return focus to its original app as soon
    // as the one-shot alert closes. Pin the running instance before the
    // alert, without activating it or granting any input authority.
    NSRunningApplication *origin = shareOnce && remembered > 0 ? controlTarget() : nil;
    if (origin && (origin.processIdentifier != remembered || origin.hidden)) return ShareFocusChanged;
    id observer = nil;
    if (markerScreen) {
        observer = [NSNotificationCenter.defaultCenter addObserverForName:NSWindowDidBecomeKeyNotification
            object:window queue:nil usingBlock:^(NSNotification *note) {
                avoidMarker(note.object,markerScreen,marker);
            }];
    }
    // A switch to another app invalidates the review even if the user returns
    // to the dialog. Never take focus back after such a switch.
    __block BOOL switched = NO;
    NSRunningApplication *current = NSRunningApplication.currentApplication;
    id activation = [NSWorkspace.sharedWorkspace.notificationCenter
        addObserverForName:NSWorkspaceDidActivateApplicationNotification object:nil queue:NSOperationQueue.mainQueue
        usingBlock:^(NSNotification *note) {
            NSRunningApplication *active = note.userInfo[NSWorkspaceApplicationKey];
            if (![active isEqual:current] && !(target && [active isEqual:target])) {
                if (origin && [active isEqual:origin] && NSApp.modalWindow != window) return;
                switched = YES;
                if (NSApp.modalWindow == window) [NSApp abortModal];
            }
        }];
    [NSApp activate];
    NSModalResponse response = [alert runModal];
    if (observer) [NSNotificationCenter.defaultCenter removeObserver:observer];
    if (activation) [NSWorkspace.sharedWorkspace.notificationCenter removeObserver:activation];
    [window orderOut:nil];
    if (switched) return shareOnce ? ShareFocusChanged : 0;
    if (shareOnce && response == NSAlertFirstButtonReturn) return 0;
    if (shareOnce && response != NSAlertSecondButtonReturn) return ShareInterrupted;
    NSRunningApplication *front = NSWorkspace.sharedWorkspace.frontmostApplication;
    if (!target && (![front isEqual:current] || !NSApp.active)) {
        if (!origin || ![front isEqual:origin] || origin.terminated || origin.hidden ||
            bd_target_pid() != remembered) return shareOnce ? ShareFocusChanged : 0;
    }
    if (target) {
        // Never steal focus back from an app the user switched to. Control.m
        // checks actual frontmost identity and focus again before dispatch.
        // A global Stop, lock or quit aborts the dialog. Do not activate
        // another application on the way out of that cancellation.
        if ((response != NSAlertFirstButtonReturn && response != NSAlertSecondButtonReturn) ||
            target.terminated || target.hidden || bd_target_pid() != target.processIdentifier) return 0;
        if ([front isEqual:current] && NSApp.active) {
            [NSApp yieldActivationToApplication:target];
            if (![target activateFromApplication:current options:0]) return 0;
        } else if (![front isEqual:target]) return 0;
    }
    return response == NSAlertSecondButtonReturn;
}

static int32_t confirmCarryGoal(const uint8_t *prompt, uint64_t n);
static NSTextField *literalField(NSString *value);
static NSString *reviewText(const uint8_t *bytes, NSUInteger count);

int32_t bd_confirm(int32_t use, const uint8_t *prompt, uint64_t n) {
    @autoreleasepool {
        if (![NSThread isMainThread] || !NSApp || NSApp.modalWindow) return use == See ? ShareUnavailable : 0;
        // This is a local, text-only decision. It neither requires nor grants
        // a display, permission to capture, or an input target.
        if (use == CarryGoal) return confirmCarryGoal(prompt, n);
        NSString *action;
        switch (use) {
            case See:
            case ShareWithMCP: action = @"Share Once"; break;
            case Follow: action = @"Follow"; break;
            case Preview: action = @"Preview"; break;
            case WebSearch:
            case Control: action = @"Start Task"; break;
            case Vision: action = @"Start Vision"; break;
            case CrossApp: action = @"Start Task"; break;
            default: return 0;
        }
        BOOL usesProvider = use != ShareWithMCP && use != Preview;
        if (!usesProvider && n) return 0;
        int32_t provider = usesProvider ? bd_provider() : BDOffline;
        int32_t epoch = usesProvider ? bd_provider_epoch() : 0;
        // The custom gateway is text-only. No dormant voice modes can grant
        // microphone or screenshot access through this approval path.
        if (usesProvider && (provider == BDCustom || !epoch)) return use == See ? ShareDestinationChanged : 0;
        uint32_t display = bd_display_id();
        NSScreen *monitor = display ? selectedScreen(display) : nil;
        NSString *screen = monitor ? excerpt(monitor.localizedName,48) : nil;
        NSRect frame = monitor ? monitor.frame : NSZeroRect;
        BOOL hasScreen = screen.length && !NSIsEmptyRect(frame);
        if (!hasScreen) return use == See ? ShareDisplayChanged : 0;
        BOOL singleApp = use == Control || use == WebSearch;
        BOOL requiresTarget = singleApp || use == CrossApp;
        NSRunningApplication *target = requiresTarget ? controlTarget() : nil;
        if (use == WebSearch && !browserTarget(target)) return ShareBrowserChanged;
        if (requiresTarget && !target) return 0;
        BOOL cli = provider == BDCodex || provider == BDClaude;
        NSString *endpoint = usesProvider && !cli ? [bd_endpoint() copy] : nil;
        NSString *model = provider == BDBedrock ? [bd_bedrock_model() copy] : nil;
        NSString *name = nil, *preview = nil, *query = nil;
        if (usesProvider) {
            name = recipient(provider, endpoint, model);
            if (!name) return use == See ? ShareDestinationChanged : 0;
            if (!prompt || !n) return 0;
            if (use == WebSearch) {
                // The planner chose these bytes before screen capture. Keep
                // the search verbatim and abbreviate only the user's request.
                if (n > 300 + 1 + 4096) return 0;
                const uint8_t *separator = memchr(prompt, '\n', n);
                if (!separator) return 0;
                query = reviewText(prompt,separator - prompt);
                if (!query) return 0;
                n -= separator - prompt + 1;
                prompt = separator + 1;
            }
            if (!n || n > 4096) return 0;
            NSString *raw = [[NSString alloc] initWithBytes:prompt length:n encoding:NSUTF8StringEncoding];
            if (!raw || (use == WebSearch && [raw rangeOfCharacterFromSet:NSCharacterSet.newlineCharacterSet].length))
                return 0;
            preview = excerpt(raw, use == CrossApp ? 90 : 150);
            if (!preview.length) return 0;
        }
        // Do not create a window, activate BloodDrive or restore another app
        // on the opted-in path. The same grant checks run below in both cases.
        BOOL optedIn = use == WebSearch && searchOptIn(provider,target);
        NSAlert *alert = optedIn ? nil : [NSAlert new];
        BDAppChecklist *checklist = nil;
        if (use == Preview) {
            alert.messageText = @"Preview this display?";
            alert.informativeText = [NSString stringWithFormat:
                @"One screenshot covers the entire display “%@”, including other windows and notifications. "
                 "It stays on this Mac. Nothing is sent.", screen];
        } else if (use == ShareWithMCP) {
            alert.messageText = @"Share one screenshot with a local agent?";
            alert.informativeText = [NSString stringWithFormat:
                @"The MCP client receives the entire display “%@”, including other windows and notifications. "
                 "This unverified client could save or forward it.", screen];
        } else if (!optedIn) {
            if (singleApp)
                alert.messageText = [NSString stringWithFormat:@"Start a task in %@ with %@?", appName(target), name];
            else if (use == Follow)
                alert.messageText = [NSString stringWithFormat:@"Let %@ follow your screen?", name];
            else if (use == Vision)
                alert.messageText = [NSString stringWithFormat:@"Start continuous vision with %@?", name];
            else if (use == CrossApp)
                alert.messageText = [NSString stringWithFormat:@"Start a cross-app task with %@?", name];
            else alert.messageText = [NSString stringWithFormat:@"Share one screenshot with %@?", name];
            NSString *destination = cli
                ? @"The local client may sync with its service, use your plan or incur charges."
                : [NSString stringWithFormat:@"%@\nAPI charges may apply.", endpoint];
            if (provider == BDBedrock) {
                destination = [NSString stringWithFormat:@"%@\n%@ can route requests %@.",
                    destination, model, bedrockScope(endpoint,model)];
            }
            NSString *context = singleApp ? @"this question and approved steps in this task"
                                               : @"this question and recent conversation, if any";
            if (use == CrossApp) {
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
            } else if (use == WebSearch) {
                NSTextField *field = literalField(query);
                if (!field) return 0;
                alert.accessoryView = field;
                alert.informativeText = [NSString stringWithFormat:
                    @"%@\n\n%@\n\nIncludes this request and task progress. No earlier images.\n\n“%@”\n\nSearch terms",
                    destination, scopeFor(use,screen), preview];
            } else alert.informativeText = [NSString stringWithFormat:
                    @"%@\n\n%@\n\nIncludes %@. No earlier images.\n\n“%@”",
                    destination, scopeFor(use,screen), context, preview];
        }

        int32_t result = optedIn ? 1 : present(alert,action,target,nil,NSZeroPoint,use == See);
        if (result != 1) return result;
        // AppKit can dispatch display or provider changes during a modal run loop.
        if (use == WebSearch && !browserTarget(target)) return ShareBrowserChanged;
        if (optedIn && !searchOptIn(provider,target)) return 0;
        NSScreen *current = selectedScreen(display);
        if (!current || bd_display_id() != display || !NSEqualRects(current.frame,frame) ||
            ![screen isEqual:excerpt(current.localizedName,48)]) return use == See ? ShareDisplayChanged : 0;
        if ((usesProvider && (bd_provider() != provider || bd_provider_epoch() != epoch)) ||
            (endpoint && ![endpoint isEqual:bd_endpoint()]) ||
            (model && ![model isEqual:bd_bedrock_model()])) return use == See ? ShareDestinationChanged : 0;
        if (use == CrossApp && ![checklist authorizeSelection]) return 0;
        return result;
    }
}

// The model never gets to write the title, destination, explanation or buttons.
// Use a separate, read-only plain-text field for the complete proposed input.
static NSTextField *literalField(NSString *value) {
    if (!bd_reviewable_literal(value,300)) return nil;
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

// Decode without silently accepting a stripped BOM or invisible Unicode
// formatting. A request that cannot be displayed verbatim must be re-entered.
static NSString *reviewText(const uint8_t *bytes, NSUInteger count) {
    if (!bytes || !count || count > 300) return nil;
    NSData *data = [NSData dataWithBytes:bytes length:count];
    NSString *text = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    if (!bd_reviewable_literal(text,300) || ![[text dataUsingEncoding:NSUTF8StringEncoding] isEqual:data] ||
        ![text isEqual:[text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet]] ||
        [text rangeOfString:@"[\\p{Default_Ignorable_Code_Point}\\p{Co}\\p{Cn}\u2800]" options:NSRegularExpressionSearch].length)
        return nil;
    return text;
}

// Bind the exact route, including any path not displayed in the host label.
// No credential or prior conversation is read to prepare this prompt.
static NSDictionary *carryDestination(int32_t provider) {
    if (provider == BDCodex || provider == BDClaude) {
        NSString *path = [bd_client_binary(provider) copy];
        if (!path.length) return nil;
        return @{@"name":recipient(provider,nil,nil), @"path":path,
                 @"detail":@"The selected local client may sync with its service or use your plan."};
    }
    if (provider != BDOpenAI && provider != BDAnthropic && provider != BDCustom && provider != BDBedrock)
        return nil;
    NSString *endpoint = [bd_endpoint() copy];
    NSString *model;
    if (provider == BDBedrock) {
        model = [bd_bedrock_model() copy];
    } else {
        int32_t count = bd_model_length();
        uint8_t bytes[256];
        if (count <= 0 || count > (int32_t)sizeof bytes) return nil;
        for (int32_t i = 0; i < count; ++i) {
            int32_t byte = bd_model_byte(i);
            if (byte < 0 || byte > UINT8_MAX) return nil;
            bytes[i] = (uint8_t)byte;
        }
        model = reviewText(bytes, (NSUInteger)count);
    }
    NSString *name = recipient(provider, endpoint, model);
    if (!name || !model.length) return nil;
    NSURL *url = [NSURL URLWithString:endpoint encodingInvalidCharacters:NO];
    NSString *host = url.port ? [NSString stringWithFormat:@"%@:%@",url.host,url.port] : url.host;
    if (!bd_reviewable_literal(host,260)) return nil;
    NSString *detail = [NSString stringWithFormat:@"Model “%@” on %@. API charges may apply.",model,host];
    if (provider == BDBedrock)
        detail = [detail stringByAppendingFormat:@" Requests may be routed %@.",bedrockScope(endpoint,model)];
    return @{@"name":name, @"endpoint":endpoint, @"model":model, @"detail":detail};
}

static int32_t confirmCarryGoal(const uint8_t *prompt, uint64_t n) {
    NSString *goal = reviewText(prompt, n);
    if (!goal) return 0;
    int32_t epoch = bd_provider_epoch(), provider = bd_provider();
    if (epoch <= 0) return 0;
    NSDictionary *route = carryDestination(provider);
    if (!route) return 0;
    NSAlert *alert = [NSAlert new];
    alert.messageText = [NSString stringWithFormat:@"Keep this request paused for %@?",route[@"name"]];
    alert.informativeText = [NSString stringWithFormat:
        @"%@\n\nKeep Paused holds this request on your Mac for up to two minutes. Nothing is sent now. "
         "Only after you say or type “Continue” in the bar can this request go to the new planner. "
         "No prior chat history, audio or images carry over. Previous approvals cannot be reused.",route[@"detail"]];
    alert.accessoryView = literalField(goal);
    if (!alert.accessoryView || present(alert,@"Keep Paused",nil,nil,NSZeroPoint,NO) != 1) return 0;
    return bd_provider_epoch() == epoch && bd_provider() == provider && [route isEqual:carryDestination(provider)];
}

// ClickReview owns the nonactivating panel, one-shot pin and cancellation.
// The controller polls with the same action until this returns 1 or fails.
extern int32_t BDReviewKeyboard(int32_t kind, double x, double y, NSString *input,
                                NSString *title, NSString *details, NSString *literal,
                                pid_t pid, uint32_t display);

int32_t bd_review(int32_t kind, double x, double y, const uint8_t *text, uint64_t n,
                  const uint8_t *reason, uint64_t rn) {
    @autoreleasepool {
        (void)reason;
        (void)rn;
        BOOL switching = kind == 15;
        BOOL hasText = kind == 3 || kind == 4 || switching;
        if (![NSThread isMainThread] || !NSApp || NSApp.modalWindow || kind < 1 || (kind > 7 && !switching) ||
            !isfinite(x) || !isfinite(y) || x < 0 || y < 0 || x > 1 || y > 1 ||
            (switching && (x != 0 || y != 0 || n != 1)) ||
            (hasText ? (!text || !n || n > 300) : n != 0)) return 0;
        NSString *input = hasText ? [[NSString alloc] initWithBytes:text length:n encoding:NSUTF8StringEncoding] : nil;
        if (hasText && (!input.length || [input lengthOfBytesUsingEncoding:NSUTF8StringEncoding] != n)) return 0;
        NSRunningApplication *target = controlTarget();
        uint32_t display = bd_display_id();
        NSScreen *screen = selectedScreen(display);
        if (!target || !screen || !display || NSIsEmptyRect(screen.frame)) return 0;
        NSRect frame = screen.frame;
        NSString *name = excerpt(screen.localizedName,48);
        NSString *destination = [NSString stringWithFormat:@"%@ on “%@”", appName(target), name];
        NSAlert *alert = [NSAlert new];
        NSPoint marker = NSZeroPoint;
        if (switching) {
            NSRunningApplication *next = bd_control_pin_switch(input);
            if (!next) return -3;
            alert.messageText = [NSString stringWithFormat:@"Switch to %@?",appName(next)];
            alert.informativeText = [NSString stringWithFormat:
                @"Leave %@. BloodDrive will check the selected app and take a fresh screenshot before continuing.",
                destination];
        } else if (kind == 3 || kind == 4) {
            const BDControlKey *key = kind == 4 ? bd_control_key(input) : NULL;
            if ((kind == 4 && !key) || !bd_reviewable_literal(input,300)) return 0;
            NSString *title = key ? [NSString stringWithFormat:@"Press %@ once?",key->title] : @"Type this text once?";
            NSString *detail = key ? @"Check what has focus. A key press may submit a form or change data."
                : [NSString stringWithFormat:@"Check the focused field before allowing this exact text (%lu UTF-8 bytes).",
                                             (unsigned long)n];
            NSString *details = [NSString stringWithFormat:@"%@\n%@",destination,detail];
            return BDReviewKeyboard(kind,x,y,input,title,details,key ? nil : input,target.processIdentifier,display);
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
        int32_t pinned = switching ? 1 : bd_control_pin(kind,x,y);
        if (pinned != 1) return pinned;
        int32_t result = present(alert,@"Allow Once",target,hasText ? nil : screen,marker,NO);
        return result == 1 && bd_display_id() == display && NSEqualRects(selectedScreen(display).frame,frame);
    }
}
