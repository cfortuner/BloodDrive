// Test the real Blood entry point, graphics, panels and event loop. Only this
// test target wraps the host. It never posts system input or reads screen pixels.
#import "Drive.h"
#define bd_open native_open
#define bd_poll native_poll
#define bd_shutdown native_shutdown
#import "Host.m"
#undef bd_open
#undef bd_poll
#undef bd_shutdown

// Limit focus restoration to this process for the duration of the test.
#import <Carbon/Carbon.h>
@interface TestWorkspace : NSObject
+ (instancetype)sharedWorkspace;
- (NSRunningApplication *)frontmostApplication;
- (void)activateFileViewerSelectingURLs:(NSArray<NSURL *> *)files;
- (BOOL)openURL:(NSURL *)url;
@end
@implementation TestWorkspace
- (void)activateFileViewerSelectingURLs:(NSArray<NSURL *> *)files { (void)files; abort(); }
- (BOOL)openURL:(NSURL *)url { (void)url; abort(); }
+ (instancetype)sharedWorkspace { return [self new]; }
- (NSRunningApplication *)frontmostApplication { return NSRunningApplication.currentApplication; }
@end
#define NSWorkspace TestWorkspace
#import "Input.m"
#undef NSWorkspace

// Share the process-local mouse, Carbon, assertion and alarm helpers. The
// smoke driver's standalone entry point is unused in this Blood executable.
#define main standalone_smoke
#import "Smoke.m"
#undef main

typedef enum {
    Startup, ClickUp, Type, Caption, Hover, Dismissed, Drag, Release, Moved,
    Hidden, Restored, Countdown, Placement, Report,
    Draft, ScreenUp, Review, Escaped, Declined, Done
} Step;
static Step step;
static double started, since;
static NSPoint center, home, firstTarget, lastTarget;
static BOOL tour, textDone, placed, report, answer, focusLost;
static unsigned prefixes, countdown;
static NSString *const sample = @"BloodDrive → café";
static NSString *const question = @"What is highlighted?";

// Mock Codex discovery and decline the one expected screen request.
// Offline.m still aborts on any attempt to capture or send.
static BOOL mockConnected, retryDraft, returned, declined, notice;
int32_t offline_provider(void);
int32_t bd_provider(void) { return mockConnected ? 4 : offline_provider(); }

int32_t bd_confirm(int32_t use, const uint8_t *prompt, uint64_t n) {
    check(mockConnected && step == Declined && returned && !declined,
          "one confirmation only after explicit Return");
    check(use == 2 && n == [question lengthOfBytesUsingEncoding:NSUTF8StringEncoding] &&
          prompt && !memcmp(prompt, question.UTF8String, n), "screen question at consent boundary");
    declined = YES;
    return 0;
}

void paint_label(const uint8_t *,uint64_t,double,double,double,int32_t,uint64_t);
void bd_label(const uint8_t *text, uint64_t n, double x, double y,
              double size, int32_t weight, uint64_t color) {
    @autoreleasepool {
        NSString *s = [[NSString alloc] initWithBytes:text length:n encoding:NSUTF8StringEncoding];
        if ([s isEqual:@"Offline tour"]) tour = YES;
        if (step == Caption && size > 17 && !textDone && s.length && [sample hasPrefix:s]) {
            if ([s isEqual:sample]) {
                textDone = YES;
                printf("PASS  Complete caption after %.1f ms, %u intermediate prefixes\n", bd_now()-since, prefixes);
            } else ++prefixes;
        }
        if ([s hasPrefix:@"Point to a spot"]) {
            if ([s hasSuffix:@"3"]) countdown |= 1;
            if ([s hasSuffix:@"2"]) countdown |= 2;
            if ([s hasSuffix:@"1"]) countdown |= 4;
        }
        if ([s isEqual:@"Export"]) placed = YES;
        if (step == Report && [s isEqual:@"Sample report"]) report = YES;
        if (step == Report && [s isEqual:@"Export the report here."]) answer = YES;
        if (step == Declined && size > 17 && [s isEqual:@"Cancelled. Nothing was sent."]) notice = YES;
        paint_label(text,n,x,y,size,weight,color);
    }
}

// Cache only the test view's own drawing into an AppKit bitmap.
static NSUInteger samples(NSView *view, NSRect area, NSString *name) {
    check(view.window.visible, "test panel visible");
    NSBitmapImageRep *image = [view bitmapImageRepForCachingDisplayInRect:area];
    [view cacheDisplayInRect:area toBitmapImageRep:image];
    check(image.pixelsWide > 0, "test panel rendered");
    if (getenv("BD_INTEGRATION_EXPORT") && name) {
        NSData *data = [image representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
        check([data writeToFile:[name stringByAppendingString:@".png"] atomically:YES], "save view PNG");
    }
    NSUInteger n = 0;
    for (NSInteger y=0; y<image.pixelsHigh; y+=3)
        for (NSInteger x=0; x<image.pixelsWide; x+=3)
            if ([image colorAtX:x y:y].alphaComponent > .6) ++n;
    return n;
}

static NSRect around(NSPoint p, double w, double h) {
    return NSIntegralRect(NSMakeRect(p.x-w/2,p.y-h/2,w,h));
}

static void typeDraft(NSString *command) {
    NSTextView *editor = (NSTextView *)field.currentEditor;
    check(editing && editor && editor == panels[Bar].firstResponder, "inline field focus");
    check(!editor.string.length, "editor already contains a draft before synthetic insertion");
    check(!editor.hasMarkedText, "composition active before synthetic insertion");
    [editor insertText:command replacementRange:NSMakeRange(0,0)];
    check([editor.string isEqual:command], "native editor insertion");
}

static void submit(NSString *command) {
    typeDraft(command);
    [field.currentEditor doCommandBySelector:@selector(insertNewline:)];
    since = bd_now();
}

static void quitTest(void) {
    NSInteger quit = [item.menu indexOfItemWithTag:BD_QUIT];
    check(quit >= 0, "Quit menu item");
    [item.menu performActionForItemAtIndex:quit];
    step = Done;
}

static void toggle(void) {
    check(shortcut && handler, "Carbon registration");
    shortcutEvent(kEventHotKeyPressed);
    shortcutEvent(kEventHotKeyReleased);
}

int32_t bd_open(void) {
    @autoreleasepool {
        setbuf(stdout,NULL);
        signal(SIGALRM,timeout);
        alarm(16);
        started = bd_now();
        mockConnected = getenv("BD_QA_CONNECTED") != NULL;
        check(native_open(), "open Mac host");
        double w = bd_width(), h = bd_safe_bottom() - bd_safe_top();
        check(w >= 640 && h >= 420, "display has at least 640x420 usable points");
        center = NSMakePoint(w*.5,bd_safe_top()+h*.51);
        firstTarget = NSMakePoint(w*.23,bd_safe_top()+h*.68);
        lastTarget = NSMakePoint(w*.72,firstTarget.y);
        since = bd_now();
        return 1;
    }
}

static void advance(void) {
    NSWindow *bar = panels[Bar], *close = panels[NoteClose], *ink = panels[Ink];
    NSView *canvas = ink.contentView;
    // Convert the monitor center to view coordinates, including the 4pt inset.
    NSRect region = panels[Bar].region;
    double monitorX = NSMaxX(desired[Bar]) - NSMinX(region) - 4 - 80;
    double monitorY = NSMinY(desired[Bar]) - NSMinY(region) + 4 + 20;
    double elapsed = bd_now() - since;
    switch (step) {
        case Startup: {
            if (elapsed < 730) return;
            check(NSWidth(desired[Bar]) - 8 == (mockConnected ? 278 : 244) &&
                  !!(layoutFlags & 1024) == mockConnected, "provider-specific bar width and controls");
            if (mockConnected) {
                check(samples(bar.contentView,bar.contentView.bounds,@"connected") > 500, "connected bar");
                mouse(bar,NSEventTypeLeftMouseDown,90,20);
                break;
            }
            check(tour && ink.ignoresMouseEvents && !ink.canBecomeKeyWindow, "tour and click-through configuration");
            check((bar.styleMask & NSWindowStyleMaskNonactivatingPanel) != 0, "nonactivating bar");
            check(samples(bar.contentView,bar.contentView.bounds,@"bar") > 500, "command bar");
            double cy = bd_safe_top()+.43*(bd_safe_bottom()-bd_safe_top());
            NSPoint cursor = bd_reduce() ? NSMakePoint(center.x,cy+22)
                : NSMakePoint(center.x-fmin(bd_width()*.18,250),cy-55);
            check(samples(canvas,around(cursor,80,80),@"cursor") > 5, "tour pointer");
            puts("PASS  Native panels, command bar and pointer");
            home = bar.frame.origin;
            mouse(bar,NSEventTypeLeftMouseDown,90,20);
            break;
        }
        case ClickUp:
            mouse(bar,NSEventTypeLeftMouseUp,90,20);
            step = mockConnected ? Draft : Type;
            return;
        case Type: submit([@"text " stringByAppendingString:sample]); break;
        case Caption:
            if (elapsed < 1660) return;
            check(!editing && !field.superview && !bd_input_length(), "Return clears editor");
            check(textDone && (bd_reduce() || prefixes), "UTF-8 caption reveal");
            check(samples(canvas,around(center,380,64),@"caption") > 300, "caption pixels");
            break;
        case Hover:
            check(close.visible, "close affordance on hover");
            mouse(close,NSEventTypeLeftMouseDown,10,10);
            mouse(close,NSEventTypeLeftMouseUp,10,10);
            break;
        case Dismissed:
            check(!close.visible && !samples(canvas,around(center,380,64),nil), "caption dismissed");
            mouse(bar,NSEventTypeLeftMouseDown,90,20);
            break;
        case Drag: mouse(bar,NSEventTypeLeftMouseDragged,141,52); break;
        case Release:
            check(NSEqualPoints(bar.frame.origin,NSMakePoint(home.x+51,home.y-32)), "bar follows drag");
            mouse(bar,NSEventTypeLeftMouseUp,90,20);
            break;
        case Moved:
            check(!editing, "release after drag keeps editor closed");
            puts("PASS  Hover, dismissal and drag by 51 × 32 points");
            toggle();
            break;
        case Hidden:
            check(!bar.visible && !ink.visible && !panels[Status].visible, "Carbon hides panels");
            toggle();
            since = bd_now();
            break;
        case Restored:
            // Check both an immediate submission and a sustained focus period.
            if (elapsed < 265 && (!getenv("BD_QA_IMMEDIATE") || !editing || !field.currentEditor)) return;
            check(bar.visible && ink.visible, "Carbon restores panels");
            check(!focusLost, "bar lost key focus before test input");
            check(editing, "Carbon restores editor");
            puts("PASS  In-process Carbon hide and show");
            submit(@"label here Export");
            break;
        case Countdown:
            if (elapsed < 700) return;
            check(!placed && samples(canvas,around(firstTarget,58,58),@"countdown") > 5, "countdown ring");
            break;
        case Placement: {
            if (elapsed < 4600) return;
            check(countdown == 7 && placed, "3, 2, 1 followed by label");
            check(samples(canvas,around(lastTarget,36,36),@"target") > 1, "arrow anchored at deadline");
            check(!samples(canvas,around(firstTarget,58,58),nil), "arrow stays put after pointer moves");
            puts("PASS  Placement countdown, anchored label and arrow");
            NSInteger demo = [item.menu indexOfItemWithTag:BD_SAMPLE];
            check(demo >= 0, "sample report menu item");
            [item.menu performActionForItemAtIndex:demo];
            since = bd_now();
            break;
        }
        case Report: {
            if (elapsed < 1600) return;
            check(report && answer && !editing, "sample report and Export guide");
            check(samples(canvas,around(center,504,340),@"report") > 1000, "sample report pixels");
            puts("PASS  Sample report menu draws the report and guides to Export");
            quitTest();
            return;
        }
        case Draft:
            typeDraft(question);
            check(NSMaxX(field.frame) <= monitorX - 16, "editor leaves room for monitor button");
            mouse(bar,NSEventTypeLeftMouseDown,monitorX,monitorY);
            break;
        case ScreenUp:
            mouse(bar,NSEventTypeLeftMouseUp,monitorX,monitorY);
            break;
        case Review: {
            NSText *editor = field.currentEditor;
            NSString *expected = [@"/see " stringByAppendingString:question];
            check(editing && editor == bar.firstResponder && [editor.string isEqual:expected] &&
                  NSEqualRanges(editor.selectedRange, NSMakeRange(expected.length,0)),
                  "monitor click preserves question with editable /see prefix and trailing caret");
            if (retryDraft) {
                [editor doCommandBySelector:@selector(insertNewline:)];
                since = bd_now();
                step = Declined;
            } else {
                [editor doCommandBySelector:@selector(cancelOperation:)];
                step = Escaped;
            }
            return;
        }
        case Escaped:
            check(!editing && !field.superview && !pendingPrompt && !bd_input_length() &&
                  !(layoutFlags & 512), "Escape clears unsubmitted screen draft");
            puts("PASS  Mock connection, monitor click, editable /see draft and Escape without submission");
            retryDraft = YES;
            mouse(bar,NSEventTypeLeftMouseDown,90,20);
            step = ClickUp;
            return;
        case Declined:
            if (elapsed < 1660) return;
            check(declined && notice && ink.visible && !editing && !field.superview &&
                  !bd_input_length() && !(layoutFlags & 512), "declined screen question shows cancellation");
            puts("PASS  Return, mock Codex consent declined and cancellation notice drawn");
            quitTest();
            return;
        case Done: check(NO, "Quit delivered"); break;
    }
    ++step;
}

int32_t bd_poll(int32_t delay) {
    @autoreleasepool {
        advance();
        int32_t event = native_poll(delay);
        if (mockConnected && event == BD_RETURN) {
            check(step == Declined && !returned, "only explicit Return submits a draft");
            returned = YES;
        }
        if (step == Restored && event == BD_FOCUS_LOST) focusLost = YES;
        // Simulate hover in the app's local sample only. Move the test pointer
        // before the 3-second deadline and move back after it, without OS input.
        if (step == Hover) pointer = center;
        if (step == Countdown || step == Placement) {
            double elapsed = bd_now()-since;
            pointer = elapsed >= 1300 && elapsed < 3400 ? lastTarget : firstTarget;
        }
        return event;
    }
}

void bd_shutdown(void) {
    @autoreleasepool {
        check(step == Done, "full scenario reached Quit");
        native_shutdown();
        check(!item && !field && !shortcut && !panels[Bar] && !panels[Ink], "resources released");
        alarm(0);
        printf("PASS  Quit and cleanup in %.2f seconds overall\n",(bd_now()-started)/1000);
    }
}
