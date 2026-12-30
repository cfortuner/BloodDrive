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
    bd_layout(x,y,244,120,x-60,y+100,flags);
    bd_paint_begin();
    bd_box(x-122,y,244,40,20,0x241518ff,0xc01132ff,2);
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
    NSInteger place = [menu indexOfItemWithTag:BD_PLACE_LABEL];
    check(place >= 0, "place label menu item");
    [menu performActionForItemAtIndex:place];
    expect(BD_PLACE_LABEL);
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

    check(shortcut && handler, "register one of the configured Carbon shortcuts");
    shortcutEvent(kEventHotKeyPressed); expect(BD_TOGGLE);
    shortcutEvent(kEventHotKeyPressed); expect(BD_TICK);
    shortcutEvent(kEventHotKeyReleased);
    shortcutEvent(kEventHotKeyPressed); expect(BD_TOGGLE);
    shortcutEvent(kEventHotKeyReleased);
    NSInteger index = [item.menu indexOfItemWithTag:BD_TOUR];
    check(index >= 0, "tour menu item");
    [item.menu performActionForItemAtIndex:index];
    expect(BD_TOUR);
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
