// Native integration check for an unlocked Mac desktop. Import the input adapter
// in this test target to inspect its registration and send its own hotkey ID.
// No event taps, global event posting, clipboard access or screen capture.
#import "../mac/Input.m"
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
    double width = flags & 1024 ? 278 : 244;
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

static void selectMenuCommand(int32_t tag) {
    NSInteger index = [item.menu indexOfItemWithTag:tag];
    check(index >= 0, "menu command exists");
    [item.menu performActionForItemAtIndex:index];
    expect(tag);
}

static void checkQuestionDraft(int32_t tag, NSString *prefix, double x, double y) {
    selectMenuCommand(tag);
    check(!field.superview, "menu stages a draft until Blood requests focus");
    frame(x,y,1|2|16);
    expect(BD_TICK);
    NSText *editor = field.currentEditor;
    check([editor.string isEqualToString:prefix] &&
          NSEqualRanges(editor.selectedRange,NSMakeRange(prefix.length,0)), "question prefix and caret");
    [editor insertText:@"Local draft"];
    check([editor.string isEqualToString:[prefix stringByAppendingString:@"Local draft"]],
          "typing preserves the question prefix");
    // Cancel locally. No prompt is submitted to a provider.
    [editor doCommandBySelector:@selector(cancelOperation:)];
    expect(BD_ESCAPE);
    check(!bd_input_length() && !pendingPrompt, "Escape clears the question draft");
    previous = nil;
    frame(x,y,0);
}

static void checkScreenDraft(NSWindow *bar, double x, double y) {
    int32_t flags = 1 | 2 | 16 | 1024;
    selectMenuCommand(BD_ASK);
    frame(x,y,flags);
    expect(BD_TICK);
    NSString *body = @"  Où est le café ? 👋🏽  ";
    [field.currentEditor insertText:body];
    double button = NSWidth(bar.contentView.bounds) - 4 - 80;
    check(NSMaxX(field.frame) < button, "screen button sits outside the native editor");
    mouse(bar,NSEventTypeLeftMouseDown,button,24); expect(BD_DOWN);
    mouse(bar,NSEventTypeLeftMouseUp,button,24); expect(BD_UP);
    // Reproduce Blood's edit transition. BD_SCREEN_DRAFT is an internal bar
    // action, and these native bindings never start a capture on their own.
    bd_screen_draft();
    frame(x,y,flags);
    expect(BD_TICK);
    NSString *expected = [@"/see " stringByAppendingString:body];
    NSText *editor = field.currentEditor;
    check([editor.string isEqual:expected] && bar.firstResponder == editor &&
          NSEqualRanges(editor.selectedRange,NSMakeRange(expected.length,0)),
          "switching to a screen question preserves draft and caret");
    bd_screen_draft();
    frame(x,y,flags);
    check([field.currentEditor.string isEqual:expected], "a second click keeps one screen prefix");
    editor = field.currentEditor;
    editor.string = @"/follow Café";
    bd_screen_draft();
    frame(x,y,flags);
    check([editor.string isEqual:@"/see Café"], "follow draft becomes a one-shot draft");
    editor.string = @"/asking";
    bd_screen_draft();
    frame(x,y,flags);
    check([editor.string isEqual:@"/see /asking"], "prefix matching requires a whole token");
    NSString *large = [@"" stringByPaddingToLength:2046 withString:@"é" startingAtIndex:0];
    editor.string = large; // 4092 UTF-8 bytes, too long once prefixed.
    bd_screen_draft();
    frame(x,y,flags);
    check(!pendingPrompt && [editor.string isEqual:large], "oversize conversion leaves the original intact");
    [editor doCommandBySelector:@selector(cancelOperation:)];
    expect(BD_ESCAPE);
    previous = nil;
    frame(x,y,0);
    puts("PASS  Screen button preserves editable questions without submitting or capturing");
}

static void smoke(void) {
    check(bd_open(), "open AppKit host on an unlocked display");
    double x = floor(bd_width()/2), y = ceil(bd_safe_top()) + 16;
    check(x > 170 && bd_safe_bottom() > y+140, "usable display bounds");
    frame(x,y,1|4|8);
    expect(BD_TICK);
    NSWindow *bar = panel(@"BloodDrive"), *ink = panel(@"BloodDrive Overlay");
    NSWindow *status = panel(@"BloodDrive Task"), *close = panel(@"Dismiss note");
    check(bar && ink && status && close, "four visible native panels");
    check(ink.ignoresMouseEvents && !ink.canBecomeKeyWindow && !bar.ignoresMouseEvents &&
          bar.canBecomeKeyWindow && !status.canBecomeKeyWindow, "panel input routing");
    check(NSEqualSizes(ink.frame.size,NSMakeSize(bd_width(),bd_height())), "overlay size");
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

    frame(x,y,1|2|16);
    expect(BD_TICK);
    check(!status.visible && !close.visible && field.window == bar && field.currentEditor,
          "inline field focus and optional panel removal");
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
    editor.string = @"cancel";
    [editor doCommandBySelector:@selector(cancelOperation:)];
    expect(BD_ESCAPE);
    check(!bd_input_length(), "editor clears on escape");
    previous = nil; // Keep this test entirely inside the test process.
    frame(x,y,0);
    check(!bar.visible && !ink.visible && !field.superview, "hide releases panels and field");
    puts("PASS  Inline focus, Return, UTF-8, Escape and hide");

    frame(x,y,32|64);
    NSMenu *menu = item.menu;
    check([[menu itemWithTag:BD_TOGGLE].title isEqual:@"Show BloodDrive"] && !bar.visible,
          "hidden preference update leaves bar hidden");
    check([menu itemWithTag:BD_INVERT].state == NSControlStateValueOn &&
          [menu itemWithTag:BD_REDUCE].state == NSControlStateValueOn, "checked display preferences");
    selectMenuCommand(BD_PLACE_LABEL);
    frame(x,y,1|2|16);
    expect(BD_TICK);
    check([[menu itemWithTag:BD_TOGGLE].title isEqual:@"Hide BloodDrive"] &&
          [menu itemWithTag:BD_INVERT].state == NSControlStateValueOff &&
          [menu itemWithTag:BD_REDUCE].state == NSControlStateValueOff, "visible menu state");
    editor = field.currentEditor;
    check([editor.string isEqualToString:@"label here "] &&
          NSEqualRanges(editor.selectedRange,NSMakeRange(editor.string.length,0)), "label insertion point");
    [editor insertText:@"Export"];
    check([editor.string isEqualToString:@"label here Export"], "label prefill retains command");
    [editor doCommandBySelector:@selector(insertNewline:)];
    expect(BD_RETURN);
    bd_input_accepted();
    previous = nil;
    frame(x,y,0);
    puts("PASS  Menu checkmarks, show and hide, label prefill and insertion");

    check([[menu itemWithTag:BD_SAMPLE].title isEqualToString:@"Try Sample Report"],
          "offline sample is directly accessible in the menu");
    bd_prepare_prompt(BD_SEE);
    selectMenuCommand(BD_SAMPLE);
    expect(BD_TICK);
    check(!pendingPrompt && !field.superview && !bd_input_length(),
          "sample clears the pending prompt without a question or submission");
    puts("PASS  Offline sample dispatch without question submission");

    checkQuestionDraft(BD_ASK, @"/ask ", x, y);
    checkQuestionDraft(BD_SEE, @"/see ", x, y);
    checkQuestionDraft(BD_FOLLOW, @"/follow ", x, y);
    checkScreenDraft(bar,x,y);
    // Consume the event here. The dialog and capture code are not linked.
    selectMenuCommand(BD_CONNECTIONS);
    expect(BD_TICK);
    check(!pendingPrompt && !field.superview && !bar.visible && !NSApp.modalWindow,
          "Connections dispatch leaves the editor and dialog closed");
    puts("PASS  Ask, Ask About Screen, Follow My Screen drafts, cancellation and Connections event");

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
    uint8_t transcript[] = "/ask Où est le café ?";
    bd_set_draft(transcript, sizeof(transcript)-1);
    memset(transcript, 0, sizeof(transcript));
    check(!field.superview && pendingPrompt, "draft waits for explicit editor focus");
    frame(x,y,1|2|16);
    expect(BD_TICK);
    editor = field.currentEditor;
    check([editor.string isEqual:@"/ask Où est le café ?"] && !pendingPrompt &&
          NSEqualRanges(editor.selectedRange, NSMakeRange(editor.string.length, 0)),
          "dictation copies UTF-8 and leaves insertion at the end");
    [editor insertText:@" ☕"];
    frame(x,y,1|2|16);
    check([field.currentEditor.string hasSuffix:@" ☕"], "refocusing preserves transcript edits");
    NSEvent *dictateKey = [NSEvent keyEventWithType:NSEventTypeKeyDown
        location:NSZeroPoint modifierFlags:NSEventModifierFlagCommand
        timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:bar.windowNumber
        context:nil characters:@"d" charactersIgnoringModifiers:@"d" isARepeat:NO keyCode:kVK_ANSI_D];
    check(!handleKey(dictateKey), "local dictation key consumed while typing");
    expect(BD_DICTATE);
    [field.currentEditor doCommandBySelector:@selector(cancelOperation:)];
    expect(BD_ESCAPE);
    previous = nil;
    frame(x,y,1);
    expect(BD_TICK);
    check(bar.visible && !bar.keyWindow && !field.superview, "release keyboard focus while keeping bar visible");
    for (int i = 0; i < 3; i++) {
        frame(x,y,0);
        frame(x,y,1|2|16);
        expect(BD_TICK);
        check(field.currentEditor && bar.firstResponder == field.currentEditor,
              "rapid hide and show restores a single field editor");
        previous = nil;
    }
    frame(x,y,0);
    puts("PASS  Preview, conversation reset, editable transcript, Command-D and rapid focus changes");

    // A simulated privacy boundary wins over a queued Return, even before
    // the Blood loop consumes the event. Never lock or hide the real desktop.
    selectMenuCommand(BD_ASK);
    frame(x,y,1|2|16);
    editor = field.currentEditor;
    [editor insertText:@"draft to discard"];
    check(bd_input_length() > 0, "draft before suspension");
    previous = nil;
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
    check([[menu itemWithTag:BD_TOGGLE].title isEqual:@"Stop Session"] &&
          [menu itemWithTag:BD_STOP].hidden, "active task exposes a single stop shortcut");
    shortcutEvent(kEventHotKeyPressed); expect(BD_STOP);
    shortcutEvent(kEventHotKeyPressed); expect(BD_TICK);
    shortcutEvent(kEventHotKeyReleased);
    [menu performActionForItemAtIndex:[menu indexOfItemWithTag:BD_TOGGLE]];
    expect(BD_STOP);
    frame(x,y,0);
    check(![menu itemWithTag:BD_STOP].hidden, "normal stop command is restored");
    shortcutEvent(kEventHotKeyPressed); expect(BD_TOGGLE);
    shortcutEvent(kEventHotKeyPressed); expect(BD_TICK);
    shortcutEvent(kEventHotKeyReleased);
    shortcutEvent(kEventHotKeyPressed); expect(BD_TOGGLE);
    shortcutEvent(kEventHotKeyReleased);
    selectMenuCommand(BD_TOUR);
    bd_shutdown();
    check(!shortcut && !handler && !item && !field, "native cleanup");
    puts("PASS  Carbon registration, in-process press/repeat/release, tour menu and shutdown");
}

int main(void) {
    setbuf(stdout,NULL);
    signal(SIGALRM, timeout);
    alarm(12);
    @autoreleasepool { smoke(); }
    alarm(0);
    return 0;
}
