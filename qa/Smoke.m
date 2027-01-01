// Native integration check for an unlocked Mac desktop. Import the input adapter
// in this test target to inspect its registration and send its own hotkey ID.
// No event taps, global event posting, clipboard access or screen capture.
#import "Drive.h"
// Limit focus restoration to this process for the duration of the test.
#import <Carbon/Carbon.h>
@interface TestWorkspace : NSObject
+ (instancetype)sharedWorkspace;
- (NSRunningApplication *)frontmostApplication;
@end
@implementation TestWorkspace
+ (instancetype)sharedWorkspace { return [self new]; }
- (NSRunningApplication *)frontmostApplication { return NSRunningApplication.currentApplication; }
@end
#define NSWorkspace TestWorkspace
static bool testModal;
#define BD_INPUT_MODAL() testModal
#import "../mac/Input.m"
#undef BD_INPUT_MODAL
#undef NSWorkspace
#include <signal.h>
#include <unistd.h>
#include <stdio.h>
#include <math.h>

static void timeout(int sig) {
    (void)sig;
    static const char msg[] = "FAIL: native test timed out\n";
    (void)write(STDERR_FILENO, msg, sizeof(msg)-1);
    _exit(124);
}

static void check(BOOL ok, const char *message) {
    if (!ok) { fprintf(stderr, "FAIL: %s\n", message); exit(1); }
}

static void expect(int32_t expected) {
    double end = bd_now() + 800;
    do {
        int32_t received = bd_poll(5);
        if (received == expected) return;
        if (received != BD_SCREEN && received != BD_TICK) {
            fprintf(stderr, "Unexpected event %d while waiting for %d\n", received, expected);
            break;
        }
    } while (bd_now() < end);
    fprintf(stderr, "FAIL: event %d missing\n", expected);
    exit(1);
}

static NSWindow *panel(NSString *title) {
    for (NSWindow *w in NSApp.windows)
        if (w.visible && [w.title isEqual:title] && [w isKindOfClass:NSPanel.class]) return w;
    return nil;
}

static void frame(double x, double y, int32_t flags) {
    BOOL wide = (flags & 2) && bd_has_draft() == 2;
    double width = wide ? 462 : (flags & 512) && !(flags & 2) ? 88 : 240;
    bd_layout(x,y,width,120,x-60,y+100,flags);
    bd_paint_begin();
    bd_box(x-width/2,y,width,40,20,0x241518ff,0xc01132ff,2);
    bd_box(x-60,y+44,120,28,14,0x201b1dff,0,0);
    bd_label((const uint8_t *)"Native test",11,x-30,y+51,11,6,0xffffffff);
    bd_oval(x-70,y+90,20,20,0x241518ff,0xff657aff,1);
    bd_paint_end();
    bd_present();
}

static void mouse(NSWindow *w, NSEventType type, double x, double y) {
    NSPoint p = [w.contentView convertPoint:NSMakePoint(x,y) toView:nil];
    NSEvent *event = [NSEvent mouseEventWithType:type location:p modifierFlags:0
        timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:w.windowNumber
        context:nil eventNumber:1 clickCount:1 pressure:1];
    // WindowServer did not originate these events. Dispatch to the actual
    // panel for hit-testing and tracking even when our accessory app is idle.
    // bd_poll then reads the resulting host event. This is not a physical click.
    check(event.window == w, "synthetic event stays inside its target panel");
    [w sendEvent:event];
}

static void shortcutEvent(UInt32 kind) {
    EventRef e = NULL;
    check(CreateEvent(NULL, kEventClassKeyboard, kind, GetCurrentEventTime(),
                      kEventAttributeNone, &e) == noErr, "create Carbon event");
    check(SetEventParameter(e,kEventParamDirectObject,typeEventHotKeyID,
                            sizeof(hotKeyID),&hotKeyID) == noErr, "set Carbon ID");
    OSStatus handled = SendEventToEventTarget(e, GetApplicationEventTarget());
    ReleaseEvent(e);
    check(handled == noErr, "dispatch Carbon event inside this process");
}

static void performMenuCommand(int32_t tag) {
    NSMenu *menu = item.menu;
    if (![menu itemWithTag:tag]) menu = [menu itemWithTitle:@"Advanced"].submenu;
    NSInteger index = [menu indexOfItemWithTag:tag];
    check(menu && index >= 0, "menu command exists");
    [menu performActionForItemAtIndex:index];
}

static void selectMenuCommand(int32_t tag) {
    performMenuCommand(tag);
    expect(tag);
}

// Invoke only our own menu items. No popup, Settings window or Dock UI.
static void checkSettings(NSMenu *menu) {
    NSMenuItem *entry = [menu itemWithTag:BD_CONNECTIONS];
    check([entry.title isEqual:@"Settings…"] && [entry.keyEquivalent isEqual:@","] &&
          entry.keyEquivalentModifierMask == NSEventModifierFlagCommand, "Settings and Command-comma");
    [menu performActionForItemAtIndex:[menu indexOfItem:entry]];
    expect(BD_CONNECTIONS);
}

static void checkLaunchers(NSWindow *bar) {
    check(NSApp.activationPolicy == NSApplicationActivationPolicyAccessory && !applicationMenu,
          "test host remains accessory");
    check(item.visible && item.button.image && !item.button.image.template, "color status item");
    NSEvent *click = [NSEvent mouseEventWithType:NSEventTypeRightMouseDown location:NSMakePoint(80,20)
        modifierFlags:0 timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:bar.windowNumber
        context:nil eventNumber:1 clickCount:1 pressure:1];
    NSMenu *context = [bar.contentView menuForEvent:click];
    NSMenu *dock = [NSApp.delegate applicationDockMenu:NSApp];
    NSMenu *app = makeApplicationMenu();
    check([context itemWithTag:BD_DICTATE] && [context itemWithTag:BD_QUIT] &&
          ![dock itemWithTag:BD_QUIT] && [dock itemWithTag:BD_TOGGLE], "context and Dock commands");
    checkSettings(context);
    checkSettings(dock);
    checkSettings([app itemAtIndex:0].submenu);
    NSMenu *standard = [NSMenu new];
    [standard addItemWithTitle:@"Copy" action:@selector(copy:) keyEquivalent:@"c"];
    NSMenu *text = [field textView:(NSTextView *)field.currentEditor menu:standard forEvent:click atIndex:0];
    check([text itemWithTitle:@"Copy"] && text.numberOfItems > 1, "editor retains native actions");
    checkSettings(text);
    NSEvent *comma = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint
        modifierFlags:NSEventModifierFlagCommand timestamp:NSProcessInfo.processInfo.systemUptime
        windowNumber:bar.windowNumber context:nil characters:@"," charactersIgnoringModifiers:@","
        isARepeat:NO keyCode:kVK_ANSI_Comma];
    check(!handleKey(comma), "Command-comma handled while editing");
    expect(BD_CONNECTIONS);
    check(!NSApp.modalWindow && field.currentEditor, "launcher checks leave the editor active");
    puts("PASS  Settings from the Dock, app menu, bar, editor and keyboard");
}

// The frame includes a 4pt inset per edge, rounded out to integral points.
// Usable text must extend to the waveform without leaving a third control gap.
static void checkTextRoom(NSWindow *bar, NSTextField *view, BOOL expanded) {
    CGFloat width = NSWidth(bar.contentView.bounds);
    CGFloat right = width - 4;
    CGFloat expected = (expanded ? 462 : 240) + 8;
    check(view.window == bar && bar.keyWindow, "inline editor has key focus");
    check(view.accessibilityLabel.length && [view.accessibilityIdentifier isEqual:@"BloodDrive.Request"],
          "request editor has an accessible name");
    check(width >= expected && width <= expected + 1,
          expanded ? "long draft expands to 462 points" : "compact editor fits 240 points");
    check(NSMaxX(view.frame) > right - 80 && NSMaxX(view.frame) <= right - 60,
          "editor leaves room for both controls");
}

static void checkListeningBar(NSWindow *bar, int32_t flags) {
    CGFloat width = NSWidth(bar.contentView.bounds);
    check(stopButton.window == bar && stopButton.enabled && !stopButton.hidden &&
          [stopButton.accessibilityLabel isEqual:@"Stop"] &&
          NSContainsRect(bar.contentView.bounds, stopButton.frame) &&
          !NSIsEmptyRect(stopButton.frame), "accessible Stop fits in the compact bar");
    check(width >= 96 && width <= 97 && (flags & 512) && !(flags & (2 | 2048)) &&
          !field.superview,
          "88-point listening bar has no editor before speech");
}

static void checkSteering(NSWindow *bar, double x, double y) {
    int32_t flags = 1 | 2 | 16;
    check(!field.superview, "menu waits for Blood to request focus");
    frame(x,y,flags);
    expect(BD_TICK);
    NSString *body = @"  Où est le café ? 👋🏽  ";
    check(field.currentEditor && !field.currentEditor.string.length &&
          [field.placeholderAttributedString.string isEqual:@"Talk or type"], "plain editor placeholder");
    checkTextRoom(bar,field,NO);
    [field.currentEditor insertText:body];
    // Consume these requests at the input boundary. No live services run.
    for (NSNumber *tool in @[@(BD_FOLLOW), @(BD_LIVE_VISION)]) {
        selectMenuCommand(tool.intValue);
        check([pendingPrompt isEqual:body], "screen tool preserves the draft before refocus");
        frame(x,y,flags);
        expect(BD_TICK);
        check([field.currentEditor.string isEqual:body], "screen tool preserves the entire plain draft");
    }
    selectMenuCommand(BD_DICTATE);
    expect(BD_TICK);
    check(!pendingPrompt && [field.currentEditor.string isEqual:body] &&
          !NSApp.modalWindow, "voice activation does not replace the typed draft");
    checkTextRoom(bar,field,NO);
    NSText *editor = field.currentEditor;
    check([editor.string isEqual:body] && bar.firstResponder == editor &&
          NSEqualRanges(editor.selectedRange,NSMakeRange(body.length,0)),
          "droplet menu preserves draft, focus and caret");
    frame(x,y,1|512); // A focus change while the mic is armed.
    check(!field.superview && [field.stringValue isEqual:body], "blur preserves unsent steering");
    frame(x,y,flags|512);
    expect(BD_TICK);
    editor = field.currentEditor;
    check(editor && [editor.string isEqual:body] && bar.firstResponder == editor,
          "the same draft is editable while listening");
    editor.string = @"open chrome";
    check(bd_has_draft() == 1, "short app requests fit the compact bar");
    frame(x,y,flags);
    checkTextRoom(bar,field,NO);
    editor.string = @"WWWWWWWWWWWWWWWW";
    check(bd_has_draft() == 2, "wide glyphs require more room");
    frame(x,y,flags);
    checkTextRoom(bar,field,YES);
    editor.string = @"iiiiiiiiiiiiiiii";
    check(bd_has_draft() == 1, "equally long narrow glyphs restore compact layout");
    frame(x,y,flags);
    checkTextRoom(bar,field,NO);
    editor.string = @"";
    frame(x,y,flags);
    checkTextRoom(bar,field,NO);
    editor = field.currentEditor;
    check(editor && !bd_has_draft(), "clearing text restores the compact editor without losing focus");
    NSString *limit = [@"" stringByPaddingToLength:2048 withString:@"é" startingAtIndex:0];
    editor.string = limit;
    check(bd_input_length() == 4096, "UTF-8 question at the byte limit");
    NSString *large = [limit stringByAppendingString:@"!"];
    editor.string = large;
    selectMenuCommand(BD_FOLLOW);
    frame(x,y,flags);
    editor = field.currentEditor;
    check([editor.string isEqual:large] && bd_input_length() == -1 && bd_input_byte(0) == -1,
          "oversized question stays editable and offers no partial bytes");
    [editor doCommandBySelector:@selector(cancelOperation:)];
    expect(BD_ESCAPE);
    check(!bd_input_length() && !pendingPrompt, "Escape clears draft");
    frame(x,y,0);
    puts("PASS  Draft survives voice activation, screen tools, blur and refocus");
}

static void smoke(void) {
    check(bd_open(), "open AppKit host on an unlocked display");
    check(bd_target_pid() < 0, "test workspace offers no external control target");
    double x = floor(bd_width()/2), y = ceil(bd_safe_top()) + 16;
    check(x > 170 && bd_safe_bottom() > y+140, "usable display bounds");
    frame(x,y,1|4|8);
    expect(BD_TICK);
    NSWindow *bar = panel(@"BloodDrive"), *ink = panel(@"BloodDrive Overlay");
    NSWindow *status = panel(@"BloodDrive Task"), *close = panel(@"Dismiss note");
    check(bar && ink && status && close, "four visible native panels");
    check(ink.ignoresMouseEvents && !ink.canBecomeKeyWindow && !bar.ignoresMouseEvents &&
          !bar.canBecomeKeyWindow && !bar.canBecomeMainWindow && !status.canBecomeKeyWindow, "panel input routing");
    check(NSEqualSizes(ink.frame.size,NSMakeSize(bd_width(),bd_height())), "overlay size");
    check(focusButton.window == bar && [focusButton.accessibilityLabel isEqual:@"Focus Bar"] &&
          !stopButton.window && ![stopButton accessibilityPerformPress],
          "idle bar exposes named focus without a stale Stop");
    NSView *v = bar.contentView;
    NSBitmapImageRep *rep = [v bitmapImageRepForCachingDisplayInRect:v.bounds];
    [v cacheDisplayInRect:v.bounds toBitmapImageRep:rep];
    check([rep colorAtX:rep.pixelsWide/2 y:rep.pixelsHigh/2].alphaComponent > .9,
          "bar content draws at its translated position");
    puts("PASS  Visible panels, click-through configuration and local bar rendering");

    NSPoint before = bar.frame.origin;
    mouse(bar,NSEventTypeLeftMouseDown,90,20); expect(BD_DOWN);
    double sx = bd_x(), sy = bd_y();
    mouse(bar,NSEventTypeLeftMouseDragged,110,44); expect(BD_DRAG);
    double dx = bd_x()-sx, dy = bd_y()-sy;
    check(fabs(dx-20)<.01 && fabs(dy-24)<.01, "drag coordinates");
    // Supply the next layout as the Blood caller would.
    x += dx; y += dy;
    frame(x,y,1|4|8);
    mouse(bar,NSEventTypeLeftMouseUp,90,20); expect(BD_UP);
    check(NSEqualPoints(bar.frame.origin,NSMakePoint(before.x+dx,before.y-dy)), "bar repositioning");
    mouse(status,NSEventTypeLeftMouseDown,60,14); expect(BD_DOWN);
    mouse(status,NSEventTypeLeftMouseUp,60,14); expect(BD_UP);
    mouse(close,NSEventTypeLeftMouseDown,10,10);
    mouse(close,NSEventTypeLeftMouseUp,10,10); expect(BD_CLOSE_NOTE);
    puts("PASS  Drag, layout, release, task clicks and annotation dismissal");

    frame(x,y,1|2);
    check(!bar.keyWindow && !field.currentEditor, "mounting the editor cannot take focus");
    frame(x,y,1|2|16);
    expect(BD_TICK);
    check(!status.visible && !close.visible && field.window == bar && field.currentEditor,
          "inline field focus and optional panel removal");
    checkLaunchers(bar);
    NSText *editor = field.currentEditor;
    editor.string = @"note → café";
    [editor doCommandBySelector:@selector(insertNewline:)];
    expect(BD_RETURN);
    NSData *utf8 = [@"note → café" dataUsingEncoding:NSUTF8StringEncoding];
    check(bd_input_length() == (int32_t)utf8.length, "input length");
    for (NSUInteger i=0; i<utf8.length; ++i)
        check(bd_input_byte((int32_t)i) == ((const uint8_t *)utf8.bytes)[i], "UTF-8 command bytes");
    bd_input_accepted();
    check(!bd_input_length(), "editor clears on accept");
    frame(x,y,1|512);
    check(!bar.keyWindow && !field.superview && !bar.canBecomeKeyWindow,
          "Return releases the keyboard while the request runs");
    check(![actions control:field textView:(NSTextView *)editor doCommandBySelector:@selector(insertNewline:)],
          "a late field editor cannot submit again");
    expect(BD_TICK);
    frame(x,y,1|2|16);
    [bar orderOut:nil];
    expect(BD_FOCUS_LOST);
    bd_present();
    check(bar.visible && !bar.keyWindow && !bar.canBecomeKeyWindow,
          "a replay of the focus frame cannot take the keyboard back");
    frame(x,y,1|2|16);
    editor = field.currentEditor;
    check(editor && bar.keyWindow, "explicit focus still works after blur");
    editor.string = @"cancel";
    [editor doCommandBySelector:@selector(cancelOperation:)];
    expect(BD_ESCAPE);
    check(!bd_input_length(), "editor clears on escape");
    frame(x,y,0);
    check(!bar.visible && !ink.visible && !field.superview, "hide releases panels and field");
    puts("PASS  Inline focus, Return, UTF-8, Escape and hide");

    frame(x,y,32|64|4096);
    NSMenu *menu = item.menu;
    check([[menu itemWithTag:BD_TOGGLE].title isEqual:@"Show BloodDrive"] && !bar.visible,
          "hidden preference update leaves bar hidden");
    check(bd_preference_flags() == (32|64|4096), "Settings reads the three session preferences");
    check(![menu itemWithTag:BD_INVERT] && ![menu itemWithTag:BD_REDUCE] &&
          ![menu itemWithTag:BD_READ_ALOUD] && ![menu itemWithTitle:@"Connections…"] &&
          ![menu itemWithTitle:@"Screen Access…"] && ![menu itemWithTitle:@"Control Access…"],
          "preferences and permission links live in Settings only");
    frame(x,y,1);
    expect(BD_TICK);
    check([[menu itemWithTag:BD_TOGGLE].title isEqual:@"Hide BloodDrive"] &&
          !bd_preference_flags(), "visible menu state excludes layout flags");
    for (NSMenuItem *entry in menu.itemArray) {
        if (entry.separatorItem) continue;
        NSRange word = [entry.title rangeOfString:@"\\bAsk\\b" options:NSRegularExpressionSearch | NSCaseInsensitiveSearch];
        check(word.location == NSNotFound, "plain menu labels");
    }
    NSMenu *advanced = [menu itemWithTitle:@"Advanced"].submenu;
    check(advanced && ![menu itemWithTag:BD_NEW_CHAT] && ![bd_overlay_menu(true) itemWithTag:BD_NEW_CHAT] &&
          [[menu itemWithTag:BD_DICTATE].title isEqual:@"Start Listening"], "direct session actions");
    check([[menu itemWithTag:BD_DICTATE].toolTip containsString:@"Settings"] &&
          [micButton.accessibilityHelp containsString:@"Stop ends listening"], "voice source and stop are explained");
    for (NSNumber *tag in @[@(BD_ASK), @(BD_SEE), @(BD_CONTROL), @(BD_CROSS_APP),
                            @(BD_SAMPLE), @(BD_TOUR), @(BD_PLACE_LABEL), @(BD_NEXT)]) {
        check(![menu itemWithTag:tag.intValue] && ![advanced itemWithTag:tag.intValue],
              "no mode picker or demo commands");
    }
    NSDictionary<NSNumber *, NSString *> *tools = @{
        @(BD_NEW_CHAT): @"Clear Recent Context", @(BD_LIVE_VISION): @"Continuous Vision…", @(BD_PREVIEW): @"Preview Screen Locally…",
        @(BD_FOLLOW): @"Follow My Screen…"
    };
    check(advanced.numberOfItems == (NSInteger)tools.count, "advanced menu contains only context and screen tools");
    for (NSNumber *tag in tools) {
        NSMenuItem *entry = [advanced itemWithTag:tag.intValue];
        check([entry.title isEqual:tools[tag]] && entry.toolTip.length && !entry.keyEquivalent.length,
              "advanced tool has scope hint and no automatic keyboard trigger");
    }
    puts("PASS  Show and hide, direct requests, advanced tools and Settings preferences");

    checkSteering(bar,x,y);
    // Consume the event here. The dialog and capture code are not linked.
    checkSettings(item.menu);
    expect(BD_TICK);
    check(!pendingPrompt && !field.superview && !bar.visible && !NSApp.modalWindow,
          "Settings dispatch leaves the editor and dialog closed");
    puts("PASS  Status item Settings event without opening a dialog");

    // Exercise only the event boundary. These menu entries must never launch
    // capture, dictation, or network work from an AppKit action callback.
    selectMenuCommand(BD_PREVIEW);
    selectMenuCommand(BD_NEW_CHAT);
    selectMenuCommand(BD_DICTATE);
    expect(BD_TICK);
    check(!field.superview && !pendingPrompt && !NSApp.modalWindow,
          "preview, new conversation and dictation only enqueue events");
    check([[menu itemWithTag:BD_DICTATE].keyEquivalent isEqual:@"d"] &&
          ![menu itemWithTag:BD_VOICE], "Command-D belongs only to dictation");
    frame(x,y,1|512);
    expect(BD_TICK);
    check(!field.superview && !bd_has_draft() && !pendingPrompt, "listening keeps the editor closed");
    checkListeningBar(bar,1|512);
    mouse(bar,NSEventTypeLeftMouseDown,50,24); expect(BD_DOWN);
    mouse(bar,NSEventTypeLeftMouseDragged,60,30); expect(BD_DRAG);
    mouse(bar,NSEventTypeLeftMouseUp,60,30); expect(BD_UP);
    frame(x,y,1|2|16|512);
    expect(BD_TICK);
    editor = field.currentEditor;
    checkTextRoom(bar,field,NO);
    check(editor && !editor.string.length && !pendingPrompt, "empty typing field while listening");
    [editor insertText:@"Actually, running shoes"];
    frame(x,y,1|2|512);
    checkTextRoom(bar,field,NO);
    check(editor == field.currentEditor && [editor.string isEqual:@"Actually, running shoes"],
          "listening preserves edits and focus");
    [editor doCommandBySelector:@selector(insertNewline:)];
    expect(BD_RETURN);
    check(bd_input_length() == 23, "correction submitted during listening");
    bd_input_accepted();
    frame(x,y,1|2|16);
    NSEvent *dictateKey = [NSEvent keyEventWithType:NSEventTypeKeyDown
        location:NSZeroPoint modifierFlags:NSEventModifierFlagCommand
        timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:bar.windowNumber
        context:nil characters:@"d" charactersIgnoringModifiers:@"d" isARepeat:NO keyCode:kVK_ANSI_D];
    check(!handleKey(dictateKey), "local dictation key consumed while typing");
    expect(BD_DICTATE);
    [field.currentEditor doCommandBySelector:@selector(cancelOperation:)];
    expect(BD_ESCAPE);
    frame(x,y,1);
    expect(BD_TICK);
    check(bar.visible && !bar.keyWindow && !field.superview, "release keyboard focus while keeping bar visible");
    for (int i = 0; i < 3; i++) {
        frame(x,y,0);
        frame(x,y,1|2|16);
        expect(BD_TICK);
        check(field.currentEditor && bar.firstResponder == field.currentEditor,
              "rapid hide and show restores a single field editor");
    }
    frame(x,y,0);
    puts("PASS  Preview, conversation reset, voice activation, live typing, Command-D and rapid focus changes");

    // A simulated privacy boundary wins over a queued Return, even before
    // the Blood loop consumes the event. Never lock or hide the real desktop.
    frame(x,y,1|2|16);
    editor = field.currentEditor;
    [editor insertText:@"draft to discard"];
    check(bd_input_length() > 0, "draft before suspension");
    bd_send(BD_RETURN, 0, 0);
    bd_send(BD_SUSPEND, 0, 0);
    frame(x,y,1|2|16);
    check(!bar.visible && !ink.visible && !field.superview, "suspend blocks queued render");
    expect(BD_SUSPEND);
    expect(BD_TICK);
    check(!bd_input_length() && !pendingPrompt, "suspension drops draft and queued submission");
    frame(x,y,1);
    check(bar.visible, "bar can be shown after suspension");
    frame(x,y,0);
    puts("PASS  Simulated suspend clears the draft and queued submission");

    check(shortcut && handler, "register one of the configured Carbon shortcuts");
    frame(x,y,1|512);
    check([stopButton accessibilityPerformPress], "Stop is operable through accessibility");
    expect(BD_STOP);
    frame(x,y,1|512);
    check([[menu itemWithTag:BD_TOGGLE].title isEqual:@"Stop Session"] &&
          ![menu itemWithTag:BD_STOP], "active task exposes a single stop shortcut");
    check(![NSApp.delegate applicationShouldHandleReopen:NSApp hasVisibleWindows:YES] &&
          bar.visible && !field.superview && !bar.keyWindow, "Dock reopen does not focus the editor");
    expect(BD_TICK);
    bd_send(BD_RETURN,0,0);
    shortcutEvent(kEventHotKeyPressed);
    bd_send(BD_DICTATE,0,0);
    expect(BD_STOP);
    expect(BD_TICK); // Neither queued submission nor late activation survives Stop.
    shortcutEvent(kEventHotKeyPressed); expect(BD_TICK);
    shortcutEvent(kEventHotKeyReleased);
    [menu performActionForItemAtIndex:[menu indexOfItemWithTag:BD_TOGGLE]];
    expect(BD_STOP);
    frame(x,y,0);
    check([[menu itemWithTag:BD_TOGGLE].title isEqual:@"Show BloodDrive"], "show shortcut restored");
    // The consent fixture only marks a modal as visible to shortcut routing.
    // It never opens a sheet or grants access.
    testModal = true;
    shortcutEvent(kEventHotKeyPressed); expect(BD_STOP);
    shortcutEvent(kEventHotKeyReleased);
    testModal = false;
    shortcutEvent(kEventHotKeyPressed); expect(BD_TOGGLE);
    shortcutEvent(kEventHotKeyPressed); expect(BD_TICK);
    shortcutEvent(kEventHotKeyReleased);
    shortcutEvent(kEventHotKeyPressed); expect(BD_TOGGLE);
    shortcutEvent(kEventHotKeyReleased);

    // Ask only the delegate. AppKit can block the Blood event pump while
    // waiting for this reply, so all revocation checks precede any polling.
    int32_t showing = 1 | 2 | 4 | 8 | 16;
    frame(x,y,showing);
    check(bar.visible && ink.visible && status.visible && close.visible &&
          field.currentEditor && bd_display_id(), "visible panels and active input before OS Quit");
    [field.currentEditor insertText:@"discard on quit"];
    check(bd_input_length() > 0, "pending input before OS Quit");
    bd_send(BD_RETURN,0,0);
    id<NSApplicationDelegate> delegate = NSApp.delegate;
    check([delegate respondsToSelector:@selector(applicationShouldTerminate:)], "termination delegate");
    check([delegate applicationShouldTerminate:NSApp] == NSTerminateNow,
          "OS Quit must return synchronously without waiting for the event pump");
    check(!bd_display_id() && !bd_has_draft() && !bd_input_length() && !pendingPrompt,
          "OS Quit immediately revokes display access and discards the draft");
    check(!bar.visible && !ink.visible && !status.visible && !close.visible &&
          !field.superview, "OS Quit hides every panel and editor");
    bd_send(BD_TOGGLE,0,0);
    frame(x,y,showing);
    check(!bar.visible && !ink.visible && !status.visible && !close.visible && !field.superview,
          "a late show request and render cannot reopen panels during OS Quit");
    check(bd_poll(0) == BD_QUIT, "OS Quit takes priority over queued input");
    puts("PASS  Synchronous OS Quit reply, immediate revocation and late render suppression");
    bd_shutdown();
    check(!shortcut && !handler && !item && !field, "native cleanup");
    puts("PASS  Carbon registration, modal Stop, in-process press/repeat/release, queued Stop and shutdown");
}

int main(void) {
    setbuf(stdout,NULL);
    signal(SIGALRM, timeout);
    alarm(12);
    @autoreleasepool { smoke(); }
    alarm(0);
    return 0;
}
