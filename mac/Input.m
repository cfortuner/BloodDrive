#import "Drive.h"
#import <Carbon/Carbon.h>

static NSMenu *editorMenu(NSMenu *standard);

// Only this app's field editor receives typing. Carbon supplies one named
// shortcut, including when the overlay has no key window.
@interface BDCommandField : NSTextField
@end

@implementation BDCommandField
- (BOOL)acceptsFirstMouse:(NSEvent *)event { return YES; }
- (BOOL)needsPanelToBecomeKey { return YES; }
- (NSMenu *)menuForEvent:(NSEvent *)event {
    return editorMenu([super menuForEvent:event]);
}
// AppKit uses an NSTextView as the active field editor. Extend its native
// context menu so spelling, selection and edit actions remain available.
- (NSMenu *)textView:(NSTextView *)view menu:(NSMenu *)menu
             forEvent:(NSEvent *)event atIndex:(NSUInteger)index {
    (void)view; (void)event; (void)index;
    return editorMenu(menu);
}
@end

// A partial transcript is display-only. Keep the bar draggable through it.
@interface BDTranscript : NSTextField
@end
@implementation BDTranscript
- (NSView *)hitTest:(NSPoint)point { return nil; }
@end

@interface BDInput : NSObject <NSTextFieldDelegate>
@end

static BDInput *actions;
static BDCommandField *field;
static NSTextField *transcript;
static NSStatusItem *item;
static id keyboard;
static NSRunningApplication *previous;
static EventHandlerRef handler;
static EventHotKeyRef shortcut;
static const EventHotKeyID hotKeyID = { 0x42447665, 1 }; // BDve
static bool keyHeld;
static NSString *pendingPrompt;
static NSString *shortcutName;
static NSEventModifierFlags shortcutModifiers;
static NSMenu *applicationMenu;
static int32_t menuFlags = -1;
static uint8_t command[4096];
static NSUInteger commandSize;
static bool commandTooLong;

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
    if (view.menu && ![view.menu itemWithTag:BD_CONNECTIONS]) view.menu = editorMenu(view.menu);
}

// Width changes only on empty/nonempty transitions. Do not take a
// submission snapshot or interfere with marked text while composing.
int32_t bd_has_draft(void) {
    @autoreleasepool {
        NSString *text = pendingPrompt ?: field.currentEditor.string ?: field.stringValue;
        return text.length > 0;
    }
}

// Read the live editor, including its most recent uncommitted field value.
// A size query starts one stable snapshot for the subsequent byte reads.
int32_t bd_input_length(void) {
    if (field.superview) {
        NSString *value = field.currentEditor.string ?: field.stringValue;
        // Reject an oversized question as a whole and keep it editable.
        // A clipped request could discard an important user constraint.
        commandSize = 0;
        commandTooLong = value.length > sizeof(command) ||
            [value lengthOfBytesUsingEncoding:NSUTF8StringEncoding] > sizeof(command);
        if (!commandTooLong && value.length) {
            [value getBytes:command maxLength:sizeof(command) usedLength:&commandSize
                   encoding:NSUTF8StringEncoding options:0 range:NSMakeRange(0, value.length)
                   remainingRange:NULL];
        }
    }
    return commandTooLong ? -1 : (int32_t)commandSize;
}

int32_t bd_input_byte(int32_t index) {
    if (index < 0 || (NSUInteger)index >= commandSize) return -1;
    return command[index];
}

void bd_input_accepted(void) {
    memset(command, 0, sizeof(command));
    commandSize = 0;
    commandTooLong = false;
    pendingPrompt = nil;
    field.currentEditor.string = @"";
    [field.currentEditor.undoManager removeAllActions];
    field.stringValue = @"";
    transcript.stringValue = @"";
}

// The mode belongs to Blood. Keep the entire native draft, even if AppKit
// ended editing while the status menu was open. Only speech can replace
// the read-only live transcript.
static void preserveDraft(void) {
    if (transcript.superview) return;
    @autoreleasepool {
        pendingPrompt = [field.currentEditor.string ?: pendingPrompt ?: field.stringValue ?: @"" copy];
    }
}

void bd_prepare_prompt(int32_t kind) {
    if (!kind) pendingPrompt = nil;
    if (kind == BD_ASK || kind == BD_SEE || kind == BD_FOLLOW || kind == BD_LIVE_VISION ||
        kind == BD_CONTROL || kind == BD_CROSS_APP) {
        bd_target_pid();
        preserveDraft();
    }
}

// The bytes belong to Blood. Copy each partial or final transcript before
// returning and wait for layout to decide whether it can be edited.
void bd_set_draft(const uint8_t *p, uint64_t n) {
    pendingPrompt = p && n ? [[NSString alloc] initWithBytes:p length:n
                                                   encoding:NSUTF8StringEncoding] : @"";
    if (!pendingPrompt) pendingPrompt = @"";
}

// Keep the application object, not just a reusable PID. A modal consent
// sheet can activate this app before the action target is checked.
pid_t bd_target_pid(void) {
    @autoreleasepool {
        NSRunningApplication *front = NSWorkspace.sharedWorkspace.frontmostApplication;
        pid_t own = NSRunningApplication.currentApplication.processIdentifier;
        if (front.processIdentifier > 0 && front.processIdentifier != own)
            previous = front;
        if (!previous || previous.terminated || previous.processIdentifier == own) return -1;
        return previous.processIdentifier;
    }
}

// Bare Escape remains local. The registered shortcut also works during
// a modal consent loop, before Blood has had a chance to render Stop.
#ifndef BD_INPUT_MODAL
#define BD_INPUT_MODAL() (NSApp.modalWindow != nil)
#endif
static int32_t shortcutEventKind(void) {
    return (menuFlags >= 0 && (menuFlags & (512 | 2048))) || BD_INPUT_MODAL() ? BD_STOP : BD_TOGGLE;
}

@implementation BDInput
- (void)choose:(NSMenuItem *)sender {
    int32_t kind = sender.tag == BD_TOGGLE ? shortcutEventKind() : (int32_t)sender.tag;
    if (kind == BD_CONNECTIONS && NSApp.modalWindow) {
        [NSApp.modalWindow makeKeyAndOrderFront:nil];
        return;
    }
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
    bool firstPress = pressed && !keyHeld;
    keyHeld = pressed;
    if (firstPress) {
        int32_t kind = shortcutEventKind();
        if (kind == BD_TOGGLE) bd_target_pid();
        bd_send(kind, 0, 0);
    }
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

// A white rim keeps the red droplet visible on dark and light menu bars.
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
    CGContextSetRGBFillColor(c, 0.93, 0.10, 0.23, 1);
    CGContextSetGrayStrokeColor(c, 1, 0.96);
    CGContextSetLineWidth(c, 0.8);
    CGContextSetLineJoin(c, kCGLineJoinRound);
    CGContextDrawPath(c, kCGPathFillStroke);
    CGContextMoveToPoint(c, 5.3, 9.35);
    CGContextAddCurveToPoint(c, 5.05, 10.12, 5.7, 10.75, 6.51, 10.49);
    CGContextAddLineToPoint(c, 11.38, 8.77);
    CGContextAddCurveToPoint(c, 12.48, 8.38, 12.42, 7.03, 11.32, 6.7);
    CGContextAddLineToPoint(c, 10.09, 6.34);
    CGContextAddQuadCurveToPoint(c, 9.67, 6.22, 9.55, 5.8);
    CGContextAddLineToPoint(c, 9.19, 4.57);
    CGContextAddCurveToPoint(c, 8.86, 3.46, 7.45, 3.46, 7.09, 4.6);
    CGContextClosePath(c);
    CGContextSetGrayFillColor(c, 1, 1);
    CGContextFillPath(c);
    CGContextRestoreGState(c);
}

static NSImage *droplet(void) {
    NSImage *drop = [NSImage imageWithSize:NSMakeSize(17, 17) flipped:NO
        drawingHandler:^BOOL(NSRect __unused bounds) {
            drawDrop(NSGraphicsContext.currentContext.CGContext);
            return YES;
        }];
    drop.template = NO;
    return drop;
}

static NSMenuItem *addEventItem(NSMenu *menu, NSString *name, int32_t event, NSString *key) {
    NSMenuItem *entry = [menu addItemWithTitle:name action:@selector(choose:) keyEquivalent:key];
    entry.target = actions;
    entry.tag = event;
    return entry;
}

static void addModeItem(NSMenu *menu, NSString *name, int32_t event, NSString *symbol, NSString *hint) {
    NSMenuItem *entry = addEventItem(menu, name, event, event == BD_DICTATE ? @"d" : @"");
    entry.image = [NSImage imageWithSystemSymbolName:symbol accessibilityDescription:nil];
    entry.toolTip = hint;
    entry.accessibilityHelp = hint;
}

static NSMenuItem *addSettings(NSMenu *menu) {
    NSMenuItem *entry = addEventItem(menu, @"Settings…", BD_CONNECTIONS, @",");
    entry.keyEquivalentModifierMask = NSEventModifierFlagCommand;
    return entry;
}

static NSMenu *editorMenu(NSMenu *standard) {
    if ([standard itemWithTag:BD_CONNECTIONS]) return standard;
    NSMenu *menu = [standard copy] ?: [NSMenu new];
    if (menu.numberOfItems) [menu addItem:NSMenuItem.separatorItem];
    addSettings(menu);
    return menu;
}

static void addSessionCommands(NSMenu *menu) {
    addModeItem(menu, @"Text Only…", BD_ASK, @"bubble.left",
                @"Send text without sharing your screen.");
    addModeItem(menu, @"Share Screen Once…", BD_SEE, @"display",
                @"Approve sharing one screenshot with your provider.");
    addModeItem(menu, @"Follow My Screen…", BD_FOLLOW, @"rectangle.on.rectangle",
                @"Approve sharing a short series of screenshots.");
    addModeItem(menu, @"Continuous Vision…", BD_LIVE_VISION, @"viewfinder",
                @"Approve ongoing screen updates. Use the bar shortcut to stop.");
    addModeItem(menu, @"Control My Mac…", BD_CONTROL, @"cursorarrow",
                @"Review proposed actions in one app before they run.");
    addModeItem(menu, @"Cross-App Task…", BD_CROSS_APP, @"square.on.square",
                @"Allow switching and navigation in chosen apps. Review typing and other actions.");
    [menu addItem:NSMenuItem.separatorItem];
    addModeItem(menu, @"Dictate Question…", BD_DICTATE, @"mic",
                @"Send one spoken question as text. Audio stays on this Mac.");
    addModeItem(menu, @"Voice Conversation…", BD_CONVERSATION, @"waveform",
                @"After approval, your Mac transcribes speech and automatically sends text to your chosen provider.");
    addModeItem(menu, @"OpenAI Realtime…", BD_REALTIME, @"waveform.circle",
                @"Stream microphone audio to OpenAI with separate approval. Requires an OpenAI API key.");
    addEventItem(menu, @"New Conversation", BD_NEW_CHAT, @"").image =
        [NSImage imageWithSystemSymbolName:@"square.and.pencil" accessibilityDescription:nil];
    [menu addItem:NSMenuItem.separatorItem];
    addEventItem(menu, @"Preview Screen Locally…", BD_PREVIEW, @"").toolTip =
        @"Review a screenshot on this Mac without sending it to a model.";
}

static NSString *toggleTitle(void) {
    if (menuFlags < 0) return @"Show BloodDrive";
    if (menuFlags & (512 | 2048)) return @"Stop Session";
    return (menuFlags & 1) ? @"Hide BloodDrive" : @"Show BloodDrive";
}

// Dock and contextual menus are independent snapshots. Never attach an
// existing status menu to another owner while AppKit may be tracking it.
NSMenu *bd_overlay_menu(bool dock) {
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"BloodDrive"];
    NSMenuItem *toggle = addEventItem(menu, toggleTitle(), BD_TOGGLE, shortcutModifiers ? @"b" : @"");
    toggle.keyEquivalentModifierMask = shortcutModifiers;
    addSettings(menu).image = [NSImage imageWithSystemSymbolName:@"gearshape" accessibilityDescription:nil];
    if (dock) {
        addEventItem(menu, @"New Conversation", BD_NEW_CHAT, @"");
        return menu; // Dock provides its own Quit item.
    }
    [menu addItem:NSMenuItem.separatorItem];
    addSessionCommands(menu);
    [menu addItem:NSMenuItem.separatorItem];
    addEventItem(menu, @"Next", BD_NEXT, @"");
    addEventItem(menu, @"Stop", BD_STOP, @"").hidden = menuFlags >= 0 && (menuFlags & (512 | 2048));
    [menu addItem:NSMenuItem.separatorItem];
    addEventItem(menu, @"Quit BloodDrive", BD_QUIT, @"q");
    return menu;
}

static NSMenu *addSubmenu(NSMenu *bar, NSString *title) {
    NSMenu *menu = [[NSMenu alloc] initWithTitle:title];
    [bar addItemWithTitle:title action:nil keyEquivalent:@""].submenu = menu;
    return menu;
}

static NSMenu *makeApplicationMenu(void) {
    NSMenu *bar = [NSMenu new];
    NSMenu *app = addSubmenu(bar, @"BloodDrive Studio");
    [app addItemWithTitle:@"About BloodDrive Studio" action:@selector(orderFrontStandardAboutPanel:) keyEquivalent:@""];
    [app addItem:NSMenuItem.separatorItem];
    addSettings(app);
    [app addItem:NSMenuItem.separatorItem];
    [app addItemWithTitle:@"Hide BloodDrive Studio" action:@selector(hide:) keyEquivalent:@"h"];
    [app addItemWithTitle:@"Hide Others" action:@selector(hideOtherApplications:) keyEquivalent:@"h"]
        .keyEquivalentModifierMask = NSEventModifierFlagCommand | NSEventModifierFlagOption;
    [app addItemWithTitle:@"Show All" action:@selector(unhideAllApplications:) keyEquivalent:@""];
    [app addItem:NSMenuItem.separatorItem];
    addEventItem(app, @"Quit BloodDrive Studio", BD_QUIT, @"q");

    addSessionCommands(addSubmenu(bar, @"Session"));
    NSMenu *edit = addSubmenu(bar, @"Edit");
    [edit addItemWithTitle:@"Undo" action:@selector(undo:) keyEquivalent:@"z"];
    [edit addItemWithTitle:@"Redo" action:@selector(redo:) keyEquivalent:@"Z"];
    [edit addItem:NSMenuItem.separatorItem];
    [edit addItemWithTitle:@"Cut" action:@selector(cut:) keyEquivalent:@"x"];
    [edit addItemWithTitle:@"Copy" action:@selector(copy:) keyEquivalent:@"c"];
    [edit addItemWithTitle:@"Paste" action:@selector(paste:) keyEquivalent:@"v"];
    [edit addItemWithTitle:@"Select All" action:@selector(selectAll:) keyEquivalent:@"a"];
    return bar;
}

int32_t bd_preference_flags(void) {
    return menuFlags < 0 ? 0 : menuFlags & (32 | 64 | 4096);
}

// Blood owns the session settings.
void bd_input_preferences(int32_t flags) {
    int32_t next = flags & (1 | 32 | 64 | 512 | 2048 | 4096);
    if (menuFlags == next) return;
    menuFlags = next;
    @autoreleasepool {
        NSMenu *menu = item.menu;
        NSString *title = toggleTitle();
        [menu itemWithTag:BD_TOGGLE].title = title;
        [menu itemWithTag:BD_STOP].hidden = (flags & (512 | 2048)) != 0;
        item.button.toolTip = shortcutName ? [NSString stringWithFormat:@"%@ · %@", title, shortcutName] : title;
    }
}

// A nonactivating panel has no conventional Edit menu. Forward standard
// shortcuts to the native field editor, preserving selection, undo and IME.
static NSEvent *handleKey(NSEvent *event) {
    if (event.keyCode == kVK_Escape && menuFlags >= 0 && (menuFlags & 512) && !BD_INPUT_MODAL()) {
        if (!event.isARepeat) bd_send(BD_STOP, 0, 0);
        return nil;
    }
    if (!field.window || field.window != event.window) return event;
    NSEventModifierFlags flags = event.modifierFlags &
        (NSEventModifierFlagCommand | NSEventModifierFlagShift |
         NSEventModifierFlagControl | NSEventModifierFlagOption);
    if (!(flags & NSEventModifierFlagCommand)) return event;
    NSString *key = event.charactersIgnoringModifiers.lowercaseString;
    if (flags == NSEventModifierFlagCommand) {
        if ([key isEqualToString:@","]) {
            if (!event.isARepeat) [actions choose:[item.menu itemWithTag:BD_CONNECTIONS]];
            return nil;
        }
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
        attributes:@{ NSFontAttributeName:field.font, NSForegroundColorAttributeName:inputColor(0xAFAFAF) }];
    field.accessibilityLabel = @"BloodDrive question";
    field.accessibilityHelp = @"Press Return to send text. The mic sends a spoken question automatically. "
                                "Screen sharing requires a connection and your approval.";
    transcript = [[BDTranscript alloc] initWithFrame:NSZeroRect];
    transcript.editable = NO;
    transcript.selectable = NO;
    transcript.bordered = NO;
    transcript.bezeled = NO;
    transcript.drawsBackground = NO;
    transcript.font = field.font;
    transcript.textColor = field.textColor;
    transcript.appearance = field.appearance;
    transcript.maximumNumberOfLines = 1;
    transcript.cell.usesSingleLineMode = YES;
    transcript.lineBreakMode = NSLineBreakByTruncatingHead;
    transcript.accessibilityLabel = @"Live dictation";
    transcript.placeholderAttributedString = [[NSAttributedString alloc] initWithString:@"Listening…"
        attributes:@{ NSFontAttributeName:field.font, NSForegroundColorAttributeName:inputColor(0xC9B7BA) }];
    bd_target_pid();
    keyboard = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown
        handler:^NSEvent *(NSEvent *event) { return handleKey(event); }];
    shortcutModifiers = 0;
    shortcutName = registerShortcut(&shortcutModifiers);
    if (NSApp.activationPolicy == NSApplicationActivationPolicyRegular) {
        applicationMenu = makeApplicationMenu();
        NSApp.mainMenu = applicationMenu;
    }
    item = [NSStatusBar.systemStatusBar statusItemWithLength:NSSquareStatusItemLength];
    item.visible = YES;
    item.button.image = droplet();
    item.button.imagePosition = NSImageOnly;
    item.button.accessibilityLabel = @"BloodDrive";
    item.button.toolTip = shortcutName ? [@"BloodDrive · " stringByAppendingString:shortcutName]
                                       : @"BloodDrive · Shortcut unavailable";
    item.menu = bd_overlay_menu(false);
    menuFlags = -1;
}

void bd_input_focus(void) {
    NSWindow *window = field.window;
    if (!window || !window.visible) return;
    if (!window.keyWindow) {
        bd_target_pid();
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
            commandTooLong = false;
            if (![editor.string isEqualToString:pendingPrompt]) editor.string = pendingPrompt;
            pendingPrompt = nil;
        }
        editor.selectedRange = NSMakeRange(editor.string.length, 0);
        [editor scrollRangeToVisible:editor.selectedRange];
    }
    styleEditor(editor);
}

void bd_input_update(NSPanel *panel, bool active, NSRect frame) {
    BOOL live = menuFlags >= 0 && (menuFlags & 2048) && !NSIsEmptyRect(frame);
    if (!live && transcript.superview) {
        if (!active) bd_input_accepted();
        else if (!pendingPrompt) pendingPrompt = [transcript.stringValue copy];
        [transcript removeFromSuperview];
        transcript.stringValue = @"";
    }
    if ((!active || live) && field.superview) {
        NSWindow *window = field.window;
        BOOL hadKey = window.keyWindow;
        NSString *draft = [field.currentEditor.string ?: field.stringValue copy];
        [window makeFirstResponder:nil];
        [field removeFromSuperview];
        field.stringValue = live ? @"" : draft;
        if (hadKey) {
            // Release the panel's keyboard grab without activating another app.
            [window orderOut:nil];
            if (!NSIsEmptyRect(frame)) [window orderFrontRegardless];
        }
    }
    if (!active && !live) return;
    NSTextField *view = live ? transcript : field;
    // Compensate for AppKit's leading inset without taking space from buttons.
    NSRect rect = frame;
    rect.origin.x -= 2;
    rect.size.width += 2;
    CGFloat height = MIN(frame.size.height, ceil(view.intrinsicContentSize.height));
    rect.origin.y += floor((rect.size.height - height) / 2);
    rect.size.height = height;
    if (!NSEqualRects(view.frame, rect)) view.frame = rect;
    if (live && pendingPrompt) {
        if (![transcript.stringValue isEqualToString:pendingPrompt]) transcript.stringValue = pendingPrompt;
        pendingPrompt = nil;
    }
    if (view.superview != panel.contentView) {
        commandSize = 0;
        commandTooLong = false;
        [panel.contentView addSubview:view];
        if (!live) bd_input_focus();
    }
}

void bd_input_dispose(void) {
    bd_input_update(nil, false, NSZeroRect);
    if (keyboard) [NSEvent removeMonitor:keyboard];
    if (shortcut) UnregisterEventHotKey(shortcut);
    if (handler) RemoveEventHandler(handler);
    if (item) [NSStatusBar.systemStatusBar removeStatusItem:item];
    if (applicationMenu && NSApp.mainMenu == applicationMenu) NSApp.mainMenu = nil;
    applicationMenu = nil;
    keyHeld = false;
    pendingPrompt = nil;
    shortcutName = nil;
    menuFlags = -1;
    keyboard = nil;
    shortcut = NULL;
    handler = NULL;
    item = nil;
    bd_input_accepted();
    previous = nil;
    transcript = nil;
    field = nil;
    actions = nil;
}
