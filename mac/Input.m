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

// The Blood renderer supplies the pixels and pointer gestures. Native
// buttons give VoiceOver a press action without intercepting clicks or drags.
@interface BDBarButton : NSButton
@end
@implementation BDBarButton
- (void)drawRect:(NSRect)dirty { (void)dirty; }
- (NSView *)hitTest:(NSPoint)point { (void)point; return nil; }
- (BOOL)acceptsFirstResponder { return NO; }
- (BOOL)accessibilityPerformPress {
    if (self.hidden || !self.window.visible || !self.enabled) return NO;
    return [self sendAction:self.action to:self.target];
}
@end

@interface BDInput : NSObject <NSTextFieldDelegate>
@end

static BDInput *actions;
static BDCommandField *field;
static BDBarButton *focusButton, *micButton, *stopButton;
enum { BDBarStatus = 8, BDBarStop = 512, BDBarMicArmed = 8192, BDBarMicLive = 16384 };
static NSStatusItem *item;
static id keyboard;
static NSRunningApplication *previous;
static EventHandlerRef handler;
static EventHotKeyRef shortcut;
static const EventHotKeyID hotKeyID = { 0x42447665, 1 }; // BDve
static bool keyHeld;
static NSString *pendingPrompt;
static NSString *shortcutName, *shortcutKey;
NSString *bd_shortcut_name(void) { return shortcutName; }
static NSEventModifierFlags shortcutModifiers;
static NSMenu *applicationMenu;
static int32_t menuFlags = -1;
static uint8_t command[4096];
static NSUInteger commandSize;
static bool commandTooLong;
static NSString *const listeningHelp =
    @"Start audio with the voice provider selected in Settings. Stop ends listening and work.";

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

// Report empty (0), compact (1) or wide (2) without taking a
// submission snapshot or interfere with marked text while composing.
int32_t bd_has_draft(void) {
    @autoreleasepool {
        NSString *text = pendingPrompt ?: field.currentEditor.string ?: field.stringValue;
        if (!text.length) return 0;
        // Host.m reserves 88pt from the 248pt panel for padding and controls.
        // Leave 6pt inside the 160pt text area for the caret and cell insets.
        // Measure the compact target, never the current (possibly wide) frame.
        if (text.length > 256) return 2;
        CGFloat width = [text sizeWithAttributes:@{NSFontAttributeName:field.font}].width;
        return width <= 154 ? 1 : 2;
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
}

// AppKit can commit the editor during menu tracking. The optional screen
// tools should reopen that draft exactly as typed. Speech never writes here.
void bd_prepare_prompt(int32_t kind) {
    if (!kind) pendingPrompt = nil;
    if (kind == BD_FOLLOW || kind == BD_LIVE_VISION) {
        bd_target_pid();
        pendingPrompt = [field.currentEditor.string ?: pendingPrompt ?: field.stringValue ?: @"" copy];
    }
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
    return (menuFlags >= 0 && (menuFlags & 512)) || BD_INPUT_MODAL() ? BD_STOP : BD_TOGGLE;
}

static BOOL reviewingClick(NSWindow *window) {
    return [window.identifier isEqual:@"BloodDrive.ClickReview"];
}

static void cancelClickBeforeEditing(void) {
    NSWindow *window = NSApp.keyWindow;
    if (reviewingClick(window)) [window cancelOperation:nil];
}

@implementation BDInput
- (void)pressBarButton:(BDBarButton *)sender {
    if (sender.hidden || !sender.window.visible) return;
    if (sender == stopButton && (menuFlags & 512)) bd_send(BD_STOP,0,0);
    else if (sender == focusButton && !BD_INPUT_MODAL()) {
        cancelClickBeforeEditing();
        bd_send(BD_FOCUS,0,0);
    } else if (sender == micButton && !(menuFlags & BDBarMicArmed) && !BD_INPUT_MODAL()) {
        cancelClickBeforeEditing();
        bd_send(BD_DICTATE,0,0);
    }
}

- (void)choose:(NSMenuItem *)sender {
    int32_t kind = sender.tag == BD_TOGGLE ? shortcutEventKind() : (int32_t)sender.tag;
    if ((kind == BD_CONNECTIONS || kind == BD_FOCUS) && NSApp.modalWindow) {
        [NSApp.modalWindow makeKeyAndOrderFront:nil];
        return;
    }
    if (kind == BD_FOCUS) cancelClickBeforeEditing();
    bd_prepare_prompt(kind);
    bd_send(kind, 0, 0);
}

- (BOOL)control:(NSControl *)control textView:(NSTextView *)view
        doCommandBySelector:(SEL)selector {
    // AppKit may still have a reference to a previous field editor after a
    // submit or a switch to another window. Only the active draft can commit.
    if (control != field || !field.window.keyWindow ||
        view != field.currentEditor || view != field.window.firstResponder) return NO;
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
        NSString *ident = NSApp.modalWindow.identifier;
        if ([ident hasPrefix:@"BloodDrive.Setup."]) {
            if ([ident isEqual:@"BloodDrive.Setup.Shortcut"]) [NSApp stopModalWithCode:1];
            return noErr;
        }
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
    static const struct { UInt32 key, modifiers; __unsafe_unretained NSString *title; } choices[] = {
        {kVK_Space, controlKey, @"⌃ Space"},
        {kVK_Space, controlKey | optionKey, @"⌃⌥ Space"},
        {kVK_ANSI_B, controlKey | optionKey, @"⌃⌥B"},
        {kVK_ANSI_B, controlKey | optionKey | shiftKey, @"⌃⌥⇧B"},
        {kVK_ANSI_B, controlKey | optionKey | cmdKey, @"⌃⌥⌘B"}
    };
    for (NSUInteger i = 0; i < sizeof(choices) / sizeof(*choices); ++i) {
        if (RegisterEventHotKey(choices[i].key, choices[i].modifiers, hotKeyID,
                                GetApplicationEventTarget(), kEventHotKeyExclusive, &shortcut) == noErr) {
            shortcutKey = choices[i].key == kVK_Space ? @" " : @"b";
            *mask = NSEventModifierFlagControl;
            if (choices[i].modifiers & optionKey) *mask |= NSEventModifierFlagOption;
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

static void addCommand(NSMenu *menu, NSString *name, int32_t event, NSString *symbol, NSString *hint) {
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

static void addFocus(NSMenu *menu) {
    NSMenuItem *entry = addEventItem(menu, @"Focus Bar", BD_FOCUS, @"l");
    entry.keyEquivalentModifierMask = NSEventModifierFlagCommand;
    entry.toolTip = @"Type a request or edit your draft without starting the microphone.";
    entry.accessibilityHelp = entry.toolTip;
}

static NSMenu *editorMenu(NSMenu *standard) {
    if ([standard itemWithTag:BD_CONNECTIONS]) return standard;
    NSMenu *menu = [standard copy] ?: [NSMenu new];
    if (menu.numberOfItems) [menu addItem:NSMenuItem.separatorItem];
    addSettings(menu);
    return menu;
}

static NSMenu *addSubmenu(NSMenu *bar, NSString *title) {
    NSMenu *menu = [[NSMenu alloc] initWithTitle:title];
    [bar addItemWithTitle:title action:nil keyEquivalent:@""].submenu = menu;
    return menu;
}

static void addSessionCommands(NSMenu *menu) {
    addCommand(menu, @"Start Listening", BD_DICTATE, @"mic", listeningHelp);
    NSMenu *advanced = addSubmenu(menu, @"Advanced");
    addCommand(advanced, @"Clear Recent Context", BD_NEW_CHAT, @"eraser",
               @"Stop this session and clear the current draft and recent exchanges.");
    addCommand(advanced, @"Preview Screen Locally…", BD_PREVIEW, @"display",
               @"Review a screenshot on this Mac without sending it to a model.");
    addCommand(advanced, @"Follow My Screen…", BD_FOLLOW, @"rectangle.on.rectangle",
               @"Approve sharing a short series of screenshots.");
    addCommand(advanced, @"Continuous Vision…", BD_LIVE_VISION, @"viewfinder",
               @"Approve ongoing screen updates. Use the bar shortcut to stop.");
}

static NSString *toggleTitle(void) {
    if (menuFlags < 0) return @"Show BloodDrive";
    if (menuFlags & 512) return @"Stop Session";
    return (menuFlags & 1) ? @"Hide BloodDrive" : @"Show BloodDrive";
}

// Dock and contextual menus are independent snapshots. Never attach an
// existing status menu to another owner while AppKit may be tracking it.
NSMenu *bd_overlay_menu(bool dock) {
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"BloodDrive"];
    NSMenuItem *toggle = addEventItem(menu, toggleTitle(), BD_TOGGLE, shortcutKey ?: @"");
    toggle.keyEquivalentModifierMask = shortcutModifiers;
    addFocus(menu);
    addSettings(menu).image = [NSImage imageWithSystemSymbolName:@"gearshape" accessibilityDescription:nil];
    if (dock) return menu; // Dock provides its own Quit item.
    [menu addItem:NSMenuItem.separatorItem];
    addSessionCommands(menu);
    [menu addItem:NSMenuItem.separatorItem];
    addEventItem(menu, @"Quit BloodDrive", BD_QUIT, @"q");
    return menu;
}

static NSMenu *makeApplicationMenu(void) {
    NSMenu *bar = [NSMenu new];
    NSMenu *app = addSubmenu(bar, @"BloodDrive");
    [app addItemWithTitle:@"About BloodDrive" action:@selector(orderFrontStandardAboutPanel:) keyEquivalent:@""];
    [app addItem:NSMenuItem.separatorItem];
    addSettings(app);
    [app addItem:NSMenuItem.separatorItem];
    [app addItemWithTitle:@"Hide BloodDrive" action:@selector(hide:) keyEquivalent:@"h"];
    [app addItemWithTitle:@"Hide Others" action:@selector(hideOtherApplications:) keyEquivalent:@"h"]
        .keyEquivalentModifierMask = NSEventModifierFlagCommand | NSEventModifierFlagOption;
    [app addItemWithTitle:@"Show All" action:@selector(unhideAllApplications:) keyEquivalent:@""];
    [app addItem:NSMenuItem.separatorItem];
    addEventItem(app, @"Quit BloodDrive", BD_QUIT, @"q");

    NSMenu *session = addSubmenu(bar, @"Session");
    addFocus(session);
    addEventItem(session, @"Stop", BD_STOP, @"").hidden = menuFlags < 0 || !(menuFlags & 512);
    addSessionCommands(session);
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
    int32_t next = flags & (1 | BDBarStatus | 32 | 64 | BDBarStop | 4096 | BDBarMicArmed | BDBarMicLive);
    if (menuFlags == next) return;
    menuFlags = next;
    @autoreleasepool {
        NSMenu *menu = item.menu;
        NSString *title = toggleTitle();
        // The compact pill and the editor can each replace the painted mic.
        // Keep its actual capture state available alongside Stop in both.
        NSString *micState = (flags & BDBarMicLive) ? @"Microphone on." :
            (flags & BDBarMicArmed) ? @"Microphone session open. No live audio." : @"Microphone off.";
        stopButton.accessibilityHelp = [micState stringByAppendingString:@" Cancel work and end listening."];
        focusButton.accessibilityHelp = [micState stringByAppendingString:@" Type a request or steer the current task."];
        field.accessibilityHelp = [micState stringByAppendingString:
            @" Press Return to submit or change the task. Command-D starts listening. Stop cancels work and listening."];
        [menu itemWithTag:BD_TOGGLE].title = title;
        [[applicationMenu itemWithTitle:@"Session"].submenu itemWithTag:BD_STOP].hidden = !(flags & 512);
        item.button.toolTip = shortcutName ? [NSString stringWithFormat:@"%@ · %@", title, shortcutName] : title;
    }
}

// A nonactivating panel has no conventional Edit menu. Forward standard
// shortcuts to the native field editor, preserving selection, undo and IME.
static NSEvent *handleKey(NSEvent *event) {
    // A pending click has its own local Tab/Escape handling. Command-L
    // hands focus to the editor and irrevocably dismisses that proposal.
    if (reviewingClick(event.window)) {
        if ((event.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask) == NSEventModifierFlagCommand &&
            [event.charactersIgnoringModifiers.lowercaseString isEqual:@"l"]) {
            if (!event.isARepeat) [actions choose:[item.menu itemWithTag:BD_FOCUS]];
            return nil;
        }
        return event;
    }
    if (event.keyCode == kVK_Escape && menuFlags >= 0 && (menuFlags & 512) && !BD_INPUT_MODAL()) {
        if (!event.isARepeat) bd_send(BD_STOP, 0, 0);
        return nil;
    }
    if (!field.window || field.window != event.window || !field.window.keyWindow) return event;
    NSEventModifierFlags flags = event.modifierFlags &
        (NSEventModifierFlagCommand | NSEventModifierFlagShift |
         NSEventModifierFlagControl | NSEventModifierFlagOption);
    if (!(flags & NSEventModifierFlagCommand)) return event;
    NSString *key = event.charactersIgnoringModifiers.lowercaseString;
    if (flags == NSEventModifierFlagCommand) {
        if ([key isEqualToString:@"l"] && !BD_INPUT_MODAL()) {
            if (!event.isARepeat) bd_send(BD_FOCUS,0,0);
            return nil;
        }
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

static BDBarButton *barButton(NSString *label, NSString *identifier) {
    BDBarButton *button = [[BDBarButton alloc] initWithFrame:NSZeroRect];
    button.title = label;
    button.accessibilityElement = YES;
    button.accessibilityLabel = label;
    button.accessibilityIdentifier = identifier;
    button.target = actions;
    button.action = @selector(pressBarButton:);
    button.bordered = NO;
    button.focusRingType = NSFocusRingTypeNone;
    return button;
}

void bd_input_init(void) {
    if (actions) return;
    actions = [[BDInput alloc] init];
    focusButton = barButton(@"Focus Bar", @"BloodDrive.Focus");
    focusButton.accessibilityHelp = @"Type a request or steer the current task.";
    micButton = barButton(@"Start Listening", @"BloodDrive.Microphone");
    micButton.accessibilityHelp = [@"Microphone off. " stringByAppendingString:listeningHelp];
    stopButton = barButton(@"Stop", @"BloodDrive.Stop");
    stopButton.accessibilityHelp = @"Cancel work and end microphone capture.";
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
    field.accessibilityElement = YES;
    field.accessibilityIdentifier = @"BloodDrive.Request";
    field.accessibilityLabel = @"BloodDrive request";
    field.accessibilityHelp = @"Press Return to submit a request or change what BloodDrive is doing. "
                                "Command-D starts listening. Stop cancels work and listening.";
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
    if (!window || !window.visible || BD_INPUT_MODAL()) {
        bd_send(BD_FOCUS_LOST,0,0);
        return;
    }
    cancelClickBeforeEditing();
    if (!window.keyWindow) {
        bd_target_pid();
        [window makeKeyAndOrderFront:nil];
        // If AppKit declined the request, never ask selectText: to retry it.
        if (!window.keyWindow) { bd_send(BD_FOCUS_LOST,0,0); return; }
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

static void placeButton(BDBarButton *button, NSPanel *panel, BOOL shown, NSRect rect) {
    if (!shown || !panel) {
        if (button.superview) [button removeFromSuperview];
        return;
    }
    if (!NSEqualRects(button.frame,rect)) button.frame = rect;
    if (button.superview != panel.contentView) [panel.contentView addSubview:button];
}

void bd_input_update(NSPanel *panel, bool active, NSRect frame) {
    BOOL shown = panel && !NSIsEmptyRect(frame) && (menuFlags & 1);
    BOOL showStop = shown && (menuFlags & 512);
    CGFloat right = NSWidth(panel.contentView.bounds)-4;
    BOOL compact = right < 110;
    BOOL showMic = shown && !compact && !(menuFlags & BDBarMicArmed);
    CGFloat inset = compact ? 32 : (showStop || active || (menuFlags & BDBarStatus)) ? 64 : 34;
    placeButton(focusButton,panel,shown && !active,NSMakeRect(16,9,MAX(1,right-inset-16),30));
    placeButton(micButton,panel,showMic,NSMakeRect(right-inset,9,28,30));
    placeButton(stopButton,panel,showStop,NSMakeRect(right-(compact ? 29 : 33),9,compact ? 29 : 30,30));
    if (!active && field.superview) {
        NSWindow *window = field.window;
        BOOL hadKey = window.keyWindow;
        NSString *draft = [field.currentEditor.string ?: field.stringValue copy];
        [window makeFirstResponder:nil];
        [field removeFromSuperview];
        field.stringValue = draft;
        if (hadKey) {
            // Release the panel's keyboard grab without activating another app.
            [window orderOut:nil];
            if (!NSIsEmptyRect(frame)) [window orderFrontRegardless];
        }
    }
    if (!active) return;
    // Compensate for AppKit's leading inset without taking space from buttons.
    NSRect rect = frame;
    rect.origin.x -= 2;
    rect.size.width += 2;
    CGFloat height = MIN(frame.size.height, ceil(field.intrinsicContentSize.height));
    rect.origin.y += floor((rect.size.height - height) / 2);
    rect.size.height = height;
    if (!NSEqualRects(field.frame, rect)) field.frame = rect;
    if (field.superview != panel.contentView) {
        commandSize = 0;
        commandTooLong = false;
        [panel.contentView addSubview:field];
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
    shortcutName = shortcutKey = nil;
    menuFlags = -1;
    keyboard = nil;
    shortcut = NULL;
    handler = NULL;
    item = nil;
    bd_input_accepted();
    previous = nil;
    focusButton = micButton = stopButton = nil;
    field = nil;
    actions = nil;
}
