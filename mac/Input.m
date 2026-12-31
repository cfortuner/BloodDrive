#import "Drive.h"
#import <Carbon/Carbon.h>

// Only this app's field editor receives typing. Carbon supplies one named
// shortcut, including when the overlay has no key window.
@interface BDCommandField : NSTextField
@end

@implementation BDCommandField
- (BOOL)acceptsFirstMouse:(NSEvent *)event { return YES; }
- (BOOL)needsPanelToBecomeKey { return YES; }
@end

@interface BDInput : NSObject <NSTextFieldDelegate>
@end

static BDInput *actions;
static BDCommandField *field;
static NSStatusItem *item;
static id keyboard;
static NSRunningApplication *previous;
static EventHandlerRef handler;
static EventHotKeyRef shortcut;
static const EventHotKeyID hotKeyID = { 0x42447665, 1 }; // BDve
static bool keyHeld;
static NSString *pendingPrompt;
static NSString *shortcutName;
static int32_t menuFlags = -1;
static uint8_t command[4096];
static NSUInteger commandSize;

static NSColor *inputColor(uint32_t rgb) {
    return [NSColor colorWithSRGBRed:(rgb >> 16) / 255.0
                              green:((rgb >> 8) & 255) / 255.0
                               blue:(rgb & 255) / 255.0 alpha:1.0];
}

// The field editor is supplied by AppKit each time the panel becomes key.
// Set its colors before the first keystroke, then again on text composition.
static void styleEditor(NSText *editor) {
    if (![editor isKindOfClass:NSTextView.class]) return;
    NSTextView *view = (NSTextView *)editor;
    NSColor *accent = inputColor(0xFF657A);
    view.insertionPointColor = accent;
    view.selectedTextAttributes = @{
        NSBackgroundColorAttributeName: accent,
        NSForegroundColorAttributeName: inputColor(0x210C12)
    };
    view.automaticQuoteSubstitutionEnabled = NO;
    view.automaticDashSubstitutionEnabled = NO;
    view.automaticSpellingCorrectionEnabled = NO;
}

// Read the live editor, including its most recent uncommitted field value.
// A size query starts one stable snapshot for the subsequent byte reads.
int32_t bd_input_length(void) {
    if (field.superview) {
        NSString *value = field.currentEditor.string ?: field.stringValue;
        // Bound FFI work on a large paste and never split a UTF-8 sequence.
        commandSize = 0;
        [value getBytes:command maxLength:sizeof(command) usedLength:&commandSize
               encoding:NSUTF8StringEncoding options:0 range:NSMakeRange(0, value.length)
               remainingRange:NULL];
    }
    return (int32_t)commandSize;
}

int32_t bd_input_byte(int32_t index) {
    if (index < 0 || (NSUInteger)index >= commandSize) return -1;
    return command[index];
}

void bd_input_accepted(void) {
    memset(command, 0, sizeof(command));
    commandSize = 0;
    pendingPrompt = nil;
    field.currentEditor.string = @"";
    [field.currentEditor.undoManager removeAllActions];
    field.stringValue = @"";
}

// Main-thread only. Stage the editable prefix without opening the bar,
// submitting a command or changing the editor that was active under a menu.
void bd_prepare_prompt(int32_t kind) {
    switch (kind) {
        case BD_PLACE_LABEL: pendingPrompt = @"label here "; break;
        case BD_ASK:         pendingPrompt = @"/ask "; break;
        case BD_SEE:         pendingPrompt = @"/see "; break;
        case BD_FOLLOW:      pendingPrompt = @"/follow "; break;
        default:             pendingPrompt = nil; break;
    }
}

// Re-target an unsubmitted question. A click beside the editor can end native
// editing before Blood handles mouse-up, so also read the committed field.
void bd_screen_draft(void) {
    @autoreleasepool {
        NSString *draft = field.currentEditor.string ?: pendingPrompt ?: field.stringValue ?: @"";
        pendingPrompt = nil;
        // Avoid copying a large paste just to reject it. Even the longest
        // command and one delimiter can remove at most eight UTF-16 units.
        if (draft.length > sizeof(command) + 8) return;
        NSUInteger start = 0;
        while (start < draft.length && [draft characterAtIndex:start] <= 32) ++start;
        for (NSString *verb in @[@"/ask", @"/see", @"/follow"]) {
            NSUInteger end = start + verb.length;
            if (end > draft.length) continue;
            if (end < draft.length) {
                unichar c = [draft characterAtIndex:end];
                if (c > 32 && c != ':') continue;
            }
            NSRange token = NSMakeRange(start, verb.length);
            if ([draft compare:verb options:NSCaseInsensitiveSearch range:token] != NSOrderedSame) continue;
            // Remove only the verb and its first separator. Preserve all
            // remaining spaces, punctuation, accents and emoji verbatim.
            if (end < draft.length) ++token.length;
            draft = [draft stringByReplacingCharactersInRange:token withString:@""];
            break;
        }
        NSString *next = [@"/see " stringByAppendingString:draft];
        NSUInteger bytes = [next lengthOfBytesUsingEncoding:NSUTF8StringEncoding];
        if (bytes && bytes <= sizeof(command)) pendingPrompt = next;
    }
}

// Copy the reviewed transcript while Blood still owns the byte buffer. This
// only stages text. The user gets the ordinary editor and decides what to send.
void bd_set_draft(const uint8_t *p, uint64_t n) {
    pendingPrompt = @"";
    if (!p || !n) return;
    NSUInteger length = MIN(n, sizeof(command));
    while (length && length < n && (p[length] & 0xc0) == 0x80) --length;
    pendingPrompt = [[NSString alloc] initWithBytes:p length:length
                                         encoding:NSUTF8StringEncoding] ?: @"";
}

// Do not reserve bare Escape system-wide. Other apps need it for their own
// dialogs. The same registered shortcut always provides a route to Stop.
static int32_t shortcutEventKind(void) {
    return menuFlags >= 0 && (menuFlags & 512) ? BD_STOP : BD_TOGGLE;
}

@implementation BDInput
// Only a deliberate menu action opens these windows. The user controls
// macOS grants. No permission request or screen capture occurs here.
- (void)reviewScreenAccess:(NSMenuItem *)sender {
    (void)sender;
    bd_send(BD_STOP, 0, 0);
    NSURL *app = NSBundle.mainBundle.bundleURL;
    if (app && [app.pathExtension isEqualToString:@"app"])
        [NSWorkspace.sharedWorkspace activateFileViewerSelectingURLs:@[app]];
    NSURL *pane = [NSURL URLWithString:@"x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"];
    [NSWorkspace.sharedWorkspace openURL:pane];
}

- (void)choose:(NSMenuItem *)sender {
    // Wait for Blood to focus the field. Opening a menu may have ended the
    // previous editing session, and its resignation event can still be queued.
    int32_t kind = sender.tag == BD_TOGGLE ? shortcutEventKind() : (int32_t)sender.tag;
    bd_prepare_prompt(kind);
    bd_send(kind, 0, 0);
}

- (BOOL)control:(NSControl *)control textView:(NSTextView *)view
        doCommandBySelector:(SEL)selector {
    if (view.hasMarkedText) return NO;
    if (selector == @selector(insertNewline:) ||
        selector == @selector(insertNewlineIgnoringFieldEditor:)) {
        bd_input_length();
        bd_send(BD_RETURN, 0, 0);
        return YES;
    }
    if (selector == @selector(cancelOperation:)) {
        bd_input_accepted();
        bd_send(BD_ESCAPE, 0, 0);
        return YES;
    }
    return NO;
}

- (void)controlTextDidBeginEditing:(NSNotification *)notification {
    styleEditor(field.currentEditor);
}
@end

static OSStatus onShortcut(EventHandlerCallRef __unused next, EventRef event, void *__unused context) {
    EventHotKeyID key;
    OSStatus status = GetEventParameter(event, kEventParamDirectObject, typeEventHotKeyID,
                                        NULL, sizeof(key), NULL, &key);
    if (status != noErr || key.signature != hotKeyID.signature || key.id != hotKeyID.id)
        return eventNotHandledErr;
    bool pressed = GetEventKind(event) == kEventHotKeyPressed;
    if (pressed && !keyHeld) bd_send(shortcutEventKind(), 0, 0);
    keyHeld = pressed;
    return noErr;
}

static NSString *registerShortcut(NSEventModifierFlags *mask) {
    EventTypeSpec types[] = {
        { kEventClassKeyboard, kEventHotKeyPressed },
        { kEventClassKeyboard, kEventHotKeyReleased }
    };
    if (InstallApplicationEventHandler(onShortcut, 2, types, NULL, &handler) != noErr)
        return nil;
    static const struct { UInt32 modifiers; __unsafe_unretained NSString *title; } choices[] = {
        {controlKey | optionKey, @"⌃⌥B"},
        {controlKey | optionKey | shiftKey, @"⌃⌥⇧B"},
        {controlKey | optionKey | cmdKey, @"⌃⌥⌘B"}
    };
    for (NSUInteger i = 0; i < sizeof(choices) / sizeof(*choices); ++i) {
        if (RegisterEventHotKey(kVK_ANSI_B, choices[i].modifiers, hotKeyID,
                                GetApplicationEventTarget(), kEventHotKeyExclusive, &shortcut) == noErr) {
            *mask = NSEventModifierFlagControl | NSEventModifierFlagOption;
            if (choices[i].modifiers & shiftKey) *mask |= NSEventModifierFlagShift;
            if (choices[i].modifiers & cmdKey) *mask |= NSEventModifierFlagCommand;
            return choices[i].title;
        }
    }
    return nil;
}

// The app icon's two silhouettes, with a slightly larger pointer aperture so
// it stays legible at menu bar size. macOS chooses the foreground color.
static void drawDrop(CGContextRef c) {
    CGContextSaveGState(c);
    CGContextBeginPath(c);
    CGContextMoveToPoint(c, 7.95, 16.15);
    CGContextAddQuadCurveToPoint(c, 8.5, 16.85, 9.05, 16.15);
    CGContextAddCurveToPoint(c, 10.3, 14.5, 14.5, 9.8, 14.5, 6.4);
    CGContextAddCurveToPoint(c, 14.5, 3.1, 11.8, 0.5, 8.5, 0.5);
    CGContextAddCurveToPoint(c, 5.2, 0.5, 2.5, 3.1, 2.5, 6.4);
    CGContextAddCurveToPoint(c, 2.5, 9.8, 6.7, 14.5, 7.95, 16.15);
    CGContextClosePath(c);
    CGContextMoveToPoint(c, 5.3, 9.35);
    CGContextAddCurveToPoint(c, 5.05, 10.12, 5.7, 10.75, 6.51, 10.49);
    CGContextAddLineToPoint(c, 11.38, 8.77);
    CGContextAddCurveToPoint(c, 12.48, 8.38, 12.42, 7.03, 11.32, 6.7);
    CGContextAddLineToPoint(c, 10.09, 6.34);
    CGContextAddQuadCurveToPoint(c, 9.67, 6.22, 9.55, 5.8);
    CGContextAddLineToPoint(c, 9.19, 4.57);
    CGContextAddCurveToPoint(c, 8.86, 3.46, 7.45, 3.46, 7.09, 4.6);
    CGContextClosePath(c);
    CGContextSetGrayFillColor(c, 0, 1);
    CGContextEOFillPath(c);
    CGContextRestoreGState(c);
}

static NSImage *droplet(void) {
    NSImage *drop = [NSImage imageWithSize:NSMakeSize(17, 17) flipped:NO
        drawingHandler:^BOOL(NSRect __unused bounds) {
            drawDrop(NSGraphicsContext.currentContext.CGContext);
            return YES;
        }];
    drop.template = YES;
    return drop;
}

static NSMenuItem *addEventItem(NSMenu *menu, NSString *name, int32_t event, NSString *key) {
    NSMenuItem *entry = [menu addItemWithTitle:name action:@selector(choose:) keyEquivalent:key];
    entry.target = actions;
    entry.tag = event;
    return entry;
}

static NSMenu *menuForShortcut(NSEventModifierFlags modifiers) {
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"BloodDrive"];
    NSMenuItem *toggle = addEventItem(menu, @"Show BloodDrive", BD_TOGGLE, modifiers ? @"b" : @"");
    toggle.keyEquivalentModifierMask = modifiers;
    addEventItem(menu, @"Type a Command", BD_FOCUS, @"");
    NSMenuItem *sample = addEventItem(menu, @"Try Sample Report", BD_SAMPLE, @"");
    sample.image = [NSImage imageWithSystemSymbolName:@"chart.bar" accessibilityDescription:nil];
    sample.toolTip = @"See a pointer and label on a built-in report. Works offline without a key or screen access.";
    [menu addItem:NSMenuItem.separatorItem];
    NSMenuItem *ask = addEventItem(menu, @"Ask…", BD_ASK, @"");
    ask.image = [NSImage imageWithSystemSymbolName:@"bubble.left" accessibilityDescription:nil];
    ask.toolTip = @"Type a question and press Return. In offline mode, try “Where is Export?” on the sample report.";
    NSMenuItem *dictate = addEventItem(menu, @"Dictate Question…", BD_DICTATE, @"d");
    dictate.image = [NSImage imageWithSystemSymbolName:@"mic" accessibilityDescription:nil];
    dictate.toolTip = @"Dictate a question, then review and edit the transcript before pressing Return.";
    NSMenuItem *see = addEventItem(menu, @"Ask About Screen…", BD_SEE, @"");
    see.image = [NSImage imageWithSystemSymbolName:@"display" accessibilityDescription:nil];
    see.toolTip = @"Choose a vision model in Connections first. Each question asks for approval to share one screenshot.";
    NSMenuItem *follow = addEventItem(menu, @"Follow My Screen…", BD_FOLLOW, @"");
    follow.image = [NSImage imageWithSystemSymbolName:@"rectangle.on.rectangle" accessibilityDescription:nil];
    follow.toolTip = @"Type a question and approve sharing updated screenshots. Use the bar shortcut to stop.";
    NSMenuItem *preview = addEventItem(menu, @"Preview Screen Locally…", BD_PREVIEW, @"");
    preview.image = [NSImage imageWithSystemSymbolName:@"eye" accessibilityDescription:nil];
    preview.toolTip = @"Review a screen image on this Mac without sending it to a model.";
    NSMenuItem *reset = addEventItem(menu, @"New Conversation", BD_NEW_CHAT, @"");
    reset.image = [NSImage imageWithSystemSymbolName:@"square.and.pencil" accessibilityDescription:nil];
    reset.toolTip = @"Start fresh without the previous conversation’s context.";
    NSMenuItem *access = [menu addItemWithTitle:@"Screen Access…" action:@selector(reviewScreenAccess:) keyEquivalent:@""];
    access.target = actions;
    access.toolTip = @"Reveal this app in Finder and open Screen Recording settings. You choose whether to grant access.";
    NSMenuItem *connections = addEventItem(menu, @"Connections…", BD_CONNECTIONS, @"");
    connections.image = [NSImage imageWithSystemSymbolName:@"network" accessibilityDescription:nil];
    connections.toolTip = @"Choose offline mode, set up a model with your API key, or connect an existing agent.";
    [menu addItem:NSMenuItem.separatorItem];
    NSMenuItem *point = addEventItem(menu, @"Point Here in 3 Seconds", BD_HERE, @"");
    point.image = [NSImage imageWithSystemSymbolName:@"cursorarrow.rays" accessibilityDescription:nil];
    point.toolTip = @"Move your pointer to the target before the countdown ends.";
    NSMenuItem *label = addEventItem(menu, @"Place a Label…", BD_PLACE_LABEL, @"");
    label.image = [NSImage imageWithSystemSymbolName:@"text.bubble" accessibilityDescription:nil];
    label.toolTip = @"Type the label, press Return, then move your pointer to the target.";
    addEventItem(menu, @"Clear Drawings", BD_CLEAR, @"");
    [menu addItem:NSMenuItem.separatorItem];
    addEventItem(menu, @"Play Tour", BD_TOUR, @"");
    NSMenu *demos = [[NSMenu alloc] initWithTitle:@"Demos"];
    addEventItem(demos, @"Cursor", BD_POINTER, @"");
    addEventItem(demos, @"Arrow", BD_ARROW, @"");
    addEventItem(demos, @"Ring", BD_RING, @"");
    addEventItem(demos, @"Highlight", BD_HIGHLIGHT, @"");
    addEventItem(demos, @"Box", BD_BOX, @"");
    addEventItem(demos, @"Animated Text", BD_NOTE, @"");
    addEventItem(demos, @"Drag a Window", BD_WINDOW, @"");
    [menu addItemWithTitle:demos.title action:nil keyEquivalent:@""].submenu = demos;
    addEventItem(menu, @"Pause or Resume", BD_PAUSE, @"");
    addEventItem(menu, @"Next", BD_NEXT, @"");
    addEventItem(menu, @"Replay", BD_REPEAT, @"");
    addEventItem(menu, @"Stop", BD_STOP, @"");
    [menu addItem:NSMenuItem.separatorItem];
    addEventItem(menu, @"Light Captions", BD_INVERT, @"");
    addEventItem(menu, @"Reduce Motion", BD_REDUCE, @"").toolTip =
        @"BloodDrive also respects the Reduce Motion setting on your Mac.";
    [menu addItem:NSMenuItem.separatorItem];
    addEventItem(menu, @"BloodDrive Help", BD_HELP, @"");
    addEventItem(menu, @"Quit BloodDrive", BD_QUIT, @"q");
    return menu;
}

// Blood is the source of truth. A single light label or a system animation
// override must not change the two persistent session preferences.
void bd_input_preferences(int32_t flags) {
    int32_t next = flags & (1 | 32 | 64 | 512);
    if (menuFlags == next) return;
    menuFlags = next;
    @autoreleasepool {
        NSMenu *menu = item.menu;
        BOOL stopping = shortcutEventKind() == BD_STOP;
        NSString *title = stopping ? @"Stop Session" : ((flags & 1) ? @"Hide BloodDrive" : @"Show BloodDrive");
        [menu itemWithTag:BD_TOGGLE].title = title;
        [menu itemWithTag:BD_STOP].hidden = stopping;
        item.button.toolTip = shortcutName ? [NSString stringWithFormat:@"%@ · %@", title, shortcutName] : title;
        [menu itemWithTag:BD_INVERT].state = (flags & 32) ? NSControlStateValueOn : NSControlStateValueOff;
        [menu itemWithTag:BD_REDUCE].state = (flags & 64) ? NSControlStateValueOn : NSControlStateValueOff;
    }
}

// A nonactivating panel has no conventional Edit menu. Forward standard
// shortcuts to the native field editor, preserving selection, undo and IME.
static NSEvent *handleKey(NSEvent *event) {
    if (!field.window || field.window != event.window) return event;
    NSEventModifierFlags flags = event.modifierFlags &
        (NSEventModifierFlagCommand | NSEventModifierFlagShift |
         NSEventModifierFlagControl | NSEventModifierFlagOption);
    if (!(flags & NSEventModifierFlagCommand)) return event;
    NSString *key = event.charactersIgnoringModifiers.lowercaseString;
    if (flags == NSEventModifierFlagCommand) {
        if ([key isEqualToString:@"d"] || [key isEqualToString:@"q"]) {
            if (!event.isARepeat) bd_send([key isEqualToString:@"d"] ? BD_DICTATE : BD_QUIT, 0, 0);
            return nil;
        }
        NSText *editor = field.currentEditor;
        if (!editor) return event;
        if ([key isEqualToString:@"a"]) [editor selectAll:nil];
        else if ([key isEqualToString:@"x"]) [editor cut:nil];
        else if ([key isEqualToString:@"c"]) [editor copy:nil];
        else if ([key isEqualToString:@"v"]) [editor paste:nil];
        else if ([key isEqualToString:@"z"]) [editor.undoManager undo];
        else return event;
        return nil;
    }
    if (flags == (NSEventModifierFlagCommand | NSEventModifierFlagShift) &&
        [key isEqualToString:@"z"] && field.currentEditor) {
        [field.currentEditor.undoManager redo];
        return nil;
    }
    return event;
}

void bd_input_init(void) {
    if (actions) return;
    actions = [[BDInput alloc] init];
    field = [[BDCommandField alloc] initWithFrame:NSZeroRect];
    field.delegate = actions;
    field.bordered = NO;
    field.bezeled = NO;
    field.drawsBackground = NO;
    field.focusRingType = NSFocusRingTypeNone;
    field.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    field.font = [NSFont systemFontOfSize:13 weight:NSFontWeightMedium];
    field.textColor = NSColor.whiteColor;
    field.editable = YES;
    field.selectable = YES;
    field.maximumNumberOfLines = 1;
    field.lineBreakMode = NSLineBreakByClipping;
    field.cell.usesSingleLineMode = YES;
    field.cell.scrollable = YES;
    field.placeholderAttributedString = [[NSAttributedString alloc] initWithString:@"Talk or type"
        attributes:@{ NSFontAttributeName:field.font, NSForegroundColorAttributeName:inputColor(0xC9B7BA) }];
    field.accessibilityLabel = @"BloodDrive command";
    field.accessibilityHelp = @"Type a command and press Return. Press Escape to cancel. "
                                "Screen sharing requires a connection and your approval.";
    keyboard = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown
        handler:^NSEvent *(NSEvent *event) { return handleKey(event); }];
    NSEventModifierFlags modifiers = 0;
    shortcutName = registerShortcut(&modifiers);
    item = [NSStatusBar.systemStatusBar statusItemWithLength:NSSquareStatusItemLength];
    item.button.image = droplet();
    item.button.accessibilityLabel = @"BloodDrive";
    item.button.toolTip = shortcutName ? [@"BloodDrive · " stringByAppendingString:shortcutName]
                                       : @"BloodDrive · Shortcut unavailable";
    item.menu = menuForShortcut(modifiers);
    menuFlags = -1;
}

void bd_input_focus(void) {
    NSWindow *window = field.window;
    if (!window || !window.visible) return;
    if (!window.keyWindow) {
        NSRunningApplication *front = NSWorkspace.sharedWorkspace.frontmostApplication;
        if (front.processIdentifier != NSRunningApplication.currentApplication.processIdentifier)
            previous = front;
        [window makeKeyAndOrderFront:nil];
    }
    BOOL fresh = !field.currentEditor || window.firstResponder != field.currentEditor;
    if (fresh) {
        [window makeFirstResponder:field];
        if (!field.currentEditor) [field selectText:nil];
    }
    NSText *editor = field.currentEditor;
    if (editor && (fresh || pendingPrompt)) {
        if (pendingPrompt) {
            commandSize = 0;
            editor.string = pendingPrompt;
            pendingPrompt = nil;
        }
        editor.selectedRange = NSMakeRange(editor.string.length, 0);
        [editor scrollRangeToVisible:editor.selectedRange];
    }
    styleEditor(editor);
}

void bd_input_update(NSPanel *panel, bool active, NSRect frame) {
    if (active) {
        // Compensate for AppKit's leading inset without stealing two points
        // from the waveform button at the opposite edge of the editor.
        NSRect rect = frame;
        rect.origin.x -= 2;
        rect.size.width += 2;
        CGFloat height = MIN(frame.size.height, ceil(field.intrinsicContentSize.height));
        rect.origin.y += floor((rect.size.height - height) / 2);
        rect.size.height = height;
        if (!NSEqualRects(field.frame, rect)) field.frame = rect;
        if (field.superview != panel.contentView) {
            commandSize = 0;
            [panel.contentView addSubview:field];
            bd_input_focus();
        }
    } else if (field.superview) {
        NSWindow *window = field.window;
        BOOL hadKey = window.keyWindow;
        [window makeFirstResponder:nil];
        [field removeFromSuperview];
        if (hadKey) {
            // AppKit owns key-window transitions. Order out to release the
            // nonactivating panel's keyboard grab. Restore only a visible bar,
            // without making it key again when returning to the other app.
            [window orderOut:nil];
            if (!NSIsEmptyRect(frame)) [window orderFrontRegardless];
        }
        // A nonactivating panel usually leaves the front application active.
        // Restore it only if we actually became active and the user stayed.
        if (hadKey && NSApp.active && previous && !previous.terminated) {
            [NSApp yieldActivationToApplication:previous];
            [previous activateFromApplication:NSRunningApplication.currentApplication options:0];
        }
        previous = nil;
    }
}

void bd_input_dispose(void) {
    bd_input_update(nil, false, NSZeroRect);
    if (keyboard) [NSEvent removeMonitor:keyboard];
    if (shortcut) UnregisterEventHotKey(shortcut);
    if (handler) RemoveEventHandler(handler);
    if (item) [NSStatusBar.systemStatusBar removeStatusItem:item];
    keyHeld = false;
    pendingPrompt = nil;
    shortcutName = nil;
    menuFlags = -1;
    keyboard = nil;
    shortcut = NULL;
    handler = NULL;
    item = nil;
    bd_input_accepted();
    field = nil;
    actions = nil;
}
