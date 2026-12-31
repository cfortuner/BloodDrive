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

// Share the process-local mouse, Carbon, assertion and alarm helpers. The
// smoke driver's standalone entry point is unused in this Blood executable.
#define main standalone_smoke
#import "Smoke.m"
#undef main

typedef enum {
    Startup, Pointer, Caption, Hover, Dismissed, Drag, Release, Moved,
    Hidden, Restored, Place, Countdown, Placement,
    StartVoice, MicUp, Compact, Listening, VoiceFinal, VoiceDismissed,
    FinishDown, FinishUp, Silent, ListeningAgain, Stopped,
    ClickUp, EmptyEditor, MicStill, Filled, DirectFailure, TextOnly, Review, Escaped, Declined,
    QuitAway, QuitHover, QuitRelease, Done
} Step;
static Step step;
static double started, since;
static NSPoint center, home, firstTarget, lastTarget;
static BOOL idleHint, activeHint, focusLost, notice, quitDelivered;
static unsigned countdown;
static NSUInteger longest, prefixes;
static NSString *const question = @"What is highlighted?";

// These are the only provider and consent paths in the fixture. A genuine
// capture, review, control action or HTTP request would abort in Offline.m.
static BOOL mockConnected, retryDraft, returned, missingClient;
static unsigned directTurns, confirmations, voiceLookups;
int32_t offline_provider(void);
int32_t bd_provider(void) {
    if (step >= Compact && step <= Stopped) ++voiceLookups;
    return mockConnected ? 4 : offline_provider();
}

int32_t bd_confirm(int32_t use, const uint8_t *prompt, uint64_t n) {
    check(use != 1 && use != 8, "plain text must not open a confirmation or mode chooser");
    check(mockConnected && returned && step == Declined && directTurns == 2 &&
          !confirmations && use == 2, "only explicit screen sharing requests confirmation");
    check(n == [question lengthOfBytesUsingEncoding:NSUTF8StringEncoding] &&
          prompt && !memcmp(prompt, question.UTF8String, n), "plain question at consent boundary");
    ++confirmations;
    returned = notice = NO;
    return 0;
}

// Script partial and final on-device results. No speech or audio framework
// is linked, and no bytes from a microphone are ever read.
static int32_t voice;
static unsigned recordings, voiceBytes;
static const char *voiceText(void) {
    if (recordings == 2) return "";
    if (voice == 2) return "Où est le café ?";
    return voice == 1 && step != Compact ? "Où est" : "";
}
int32_t bd_voice_start(void) {
    check(!voice && (step == Compact || step == FinishDown || step == ListeningAgain), "explicit dictation start");
    // Pinning a provider at startup is separate from answering a question.
    voiceLookups = voiceBytes = 0;
    ++recordings;
    return voice = 1;
}
int32_t bd_voice_state(void) { return voice; }
int32_t bd_voice_level(void) { return voice == 1 ? 500 : -1; }
int32_t bd_voice_length(void) {
    check(voice == 2, "only completed speech leaves the recognizer");
    return (int32_t)strlen(voiceText());
}
int32_t bd_voice_byte(int32_t i) {
    ++voiceBytes;
    return i >= 0 && i < bd_voice_length() ? (uint8_t)voiceText()[i] : -1;
}
void bd_voice_finish(void) {
    check(voice == 1 && step == Silent, "finish a silent recording from the waveform");
    voice = 2;
}
void bd_voice_cancel(void) { voice = 0; }

void paint_label(const uint8_t *,uint64_t,double,double,double,int32_t,uint64_t);
void bd_label(const uint8_t *text, uint64_t n, double x, double y,
              double size, int32_t weight, uint64_t color) {
    @autoreleasepool {
        NSString *s = [[NSString alloc] initWithBytes:text length:n encoding:NSUTF8StringEncoding];
        if (step == Startup && [s isEqual:@"Control computer"]) idleHint = YES;
        if (step == Pointer && [s isEqual:@"Talk or type"]) activeHint = YES;
        if (step == Caption && size > 17 && s.length > longest) {
            longest = s.length;
            ++prefixes;
        }
        if ([s hasPrefix:@"Point to a spot"]) {
            if ([s hasSuffix:@"3"]) countdown |= 1;
            if ([s hasSuffix:@"2"]) countdown |= 2;
            if ([s hasSuffix:@"1"]) countdown |= 4;
        }
        if (step >= StartVoice && step <= Stopped)
            check(![s containsString:@"Où"] && ![s containsString:@"café"], "no spoken words in painted labels");
        if (((step == DirectFailure && returned) || step == VoiceFinal) && size > 17 &&
            [s hasPrefix:@"Couldn’t start Codex."]) missingClient = YES;
        if (step == Declined && size > 17 && [s isEqual:@"Cancelled. Nothing was sent."]) notice = YES;
        paint_label(text,n,x,y,size,weight,color);
    }
}

static void savePNG(NSBitmapImageRep *image, NSString *name) {
    NSData *data = [image representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    check([data writeToFile:[name stringByAppendingString:@".png"] atomically:YES], "save view PNG");
}

// The lens and listening pill span two panels. Replay only the app's own
// draw commands into a transparent crop so the export includes both.
static void exportVoice(NSRect bar) {
    if (!getenv("BD_INTEGRATION_EXPORT")) return;
    NSRect area = NSMakeRect(NSMidX(bar)-80,NSMinY(bar)-56,160,128);
    NSBitmapImageRep *image = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
        pixelsWide:320 pixelsHigh:256 bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES
        isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithBitmapImageRep:image];
    CGContextRef context = NSGraphicsContext.currentContext.CGContext;
    check(context != NULL, "listening export context");
    CGContextTranslateCTM(context,0,image.pixelsHigh);
    CGContextScaleCTM(context,2,-2);
    CGContextTranslateCTM(context,-NSMinX(area),-NSMinY(area));
    CGContextClearRect(context,area);
    bd_paint_replay(2);
    [NSGraphicsContext restoreGraphicsState];
    savePNG(image,@"voice");
}

// Check the horizontal edges away from rounded corners and the caret.
static void checkFocusRing(NSBitmapImageRep *image, double scale, BOOL focused) {
    for (int edge=0; edge<2; ++edge) {
        unsigned crimson = 0;
        for (int i=0; i<12; ++i) {
            NSInteger x = image.pixelsWide * (i+6) / 24;
            for (NSInteger dy=0; dy<10*scale; ++dy) {
                NSInteger y = edge ? image.pixelsHigh-1-dy : dy;
                NSColor *p = [[image colorAtX:x y:y] colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
                if (p.alphaComponent > .65 && p.redComponent > .65 &&
                    p.redComponent - p.greenComponent > .40 && p.redComponent - p.blueComponent > .32) {
                    ++crimson;
                    break;
                }
            }
        }
        check(focused ? crimson >= 9 : !crimson, "crimson outline follows editor focus");
    }
}

// Cache only the test view's own drawing into an AppKit bitmap.
static NSUInteger samples(NSView *view, NSRect area, NSString *name) {
    check(view.window.visible, "test panel visible");
    NSBitmapImageRep *image = [view bitmapImageRepForCachingDisplayInRect:area];
    [view cacheDisplayInRect:area toBitmapImageRep:image];
    check(image.pixelsWide > 0, "test panel rendered");
    // The compact listening pill has a different radius and a red lens
    // crossing its top edge. Its own geometry is checked by checkListeningBar.
    if (view == panels[Bar].contentView && step != Compact) {
        BOOL focused = step == EmptyEditor || step == MicStill || step == Filled;
        checkFocusRing(image,image.pixelsWide / NSWidth(area),focused);
    }
    if ((step == Startup || step == EmptyEditor || step == MicStill || step == Filled) &&
        view == panels[Bar].contentView) {
        static NSData *mic;
        double scale = image.pixelsWide / NSWidth(area);
        NSInteger cy = image.pixelsHigh / 2, radius = lround(9 * scale);
        for (NSNumber *offset in @[@80,@50,@18]) {
            NSInteger cx = image.pixelsWide - lround((4 + offset.doubleValue) * scale);
            BOOL lit = NO;
            NSMutableData *mask = [NSMutableData data];
            for (NSInteger y = cy-radius; y <= cy+radius; ++y)
                for (NSInteger x = cx-radius; x <= cx+radius; ++x) {
                    NSColor *pixel = [[image colorAtX:x y:y] colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
                    uint8_t bright = pixel.redComponent > .5;
                    if (bright) lit = YES;
                    [mask appendBytes:&bright length:1];
                }
            BOOL control = offset.intValue == 18 || (step != Startup && offset.intValue == 50);
            check(lit == control, "idle and active bar control positions");
            if (offset.intValue == 50) {
                if (step == EmptyEditor) mic = mask;
                if (step == MicStill) check([mic isEqualToData:mask], "microphone stays still before recording");
            }
        }
    }
    if (getenv("BD_INTEGRATION_EXPORT") && name) savePNG(image,name);
    NSUInteger n = 0;
    for (NSInteger y=0; y<image.pixelsHigh; y+=3)
        for (NSInteger x=0; x<image.pixelsWide; x+=3)
            if ([image colorAtX:x y:y].alphaComponent > .6) ++n;
    return n;
}

static NSRect around(NSPoint p, double w, double h) {
    return NSIntegralRect(NSMakeRect(p.x-w/2,p.y-h/2,w,h));
}

// The click target is relative to the painted bar, inside a 4-point margin.
static NSPoint quitCenter(void) {
    return NSMakePoint(NSMinX(desired[Bar])+4+6, NSMinY(desired[Bar])+4+7);
}

static BOOL quitMarkVisible(NSView *view, NSPoint local) {
    NSRect area = around(local,10,10);
    NSBitmapImageRep *image = [view bitmapImageRepForCachingDisplayInRect:area];
    [view cacheDisplayInRect:area toBitmapImageRep:image];
    NSUInteger strokes = 0;
    for (NSInteger y=0; y<image.pixelsHigh; ++y)
        for (NSInteger x=0; x<image.pixelsWide; ++x) {
            NSColor *p = [[image colorAtX:x y:y] colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
            if (p.alphaComponent > .6 && p.greenComponent > .65) ++strokes;
        }
    return strokes >= 4;
}

static void typeDraft(NSString *command) {
    NSTextView *editor = (NSTextView *)field.currentEditor;
    check(editing && editor && editor == panels[Bar].firstResponder, "inline field focus");
    check(!editor.string.length, "editor already contains a draft before synthetic insertion");
    check(!editor.hasMarkedText, "composition active before synthetic insertion");
    [editor insertText:command replacementRange:NSMakeRange(0,0)];
    check([editor.string isEqual:command], "native editor insertion");
}

static void pressReturn(void) {
    [field.currentEditor doCommandBySelector:@selector(insertNewline:)];
    since = bd_now();
}

static void checkDecline(unsigned total) {
    check(confirmations == total && notice && panels[Ink].visible && !editing &&
          !field.superview && !bd_input_length() && !(layoutFlags & 512),
          "decline clears editor, renders cancellation and leaves no active job");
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
    // Inset-aware coordinates for the text area and voice controls.
    NSRect region = panels[Bar].region;
    double right = NSMaxX(desired[Bar]) - NSMinX(region) - 4;
    double barY = NSMinY(desired[Bar]) - NSMinY(region) + 4 + 20;
    NSPoint quit = NSMakePoint(quitCenter().x-NSMinX(region),quitCenter().y-NSMinY(region));
    double elapsed = bd_now() - since;
    if (step >= StartVoice && step <= Stopped) {
        check(!editing && !field.superview && !transcript.superview && !pendingPrompt &&
              !field.stringValue.length && !transcript.stringValue.length && !(layoutFlags & (2 | 2048)),
              "speech never appears in the editor or transcript");
        if (voice == 1) checkListeningBar(bar,layoutFlags);
    }
    switch (step) {
        case Startup:
            if (elapsed < 450) return;
            check(NSWidth(desired[Bar]) - 8 == 240, "compact idle bar");
            check(idleHint && !editing && !panels[Status].visible && !close.visible &&
                  !samples(canvas,around(center,420,220),nil), "quiet launch without a tour or active task");
            check(ink.ignoresMouseEvents && !ink.canBecomeKeyWindow, "click-through configuration");
            check((bar.styleMask & NSWindowStyleMaskNonactivatingPanel) != 0, "nonactivating bar");
            check(samples(bar.contentView,bar.contentView.bounds,mockConnected ? @"connected" : @"bar") > 500,
                  "command bar");
            puts("PASS  Quiet launch, idle hint, nonactivating bar and click-through overlay");
            if (mockConnected) {
                mouse(bar,NSEventTypeLeftMouseDown,right-80,barY);
                step = ClickUp;
                return;
            }
            // Exercise drawing via test-only host events. No public command
            // parser, demonstration menu or agent is needed.
            home = bar.frame.origin;
            bd_send(BD_POINTER,0,0);
            since = bd_now();
            break;
        case Pointer: {
            if (elapsed < 730) return;
            double cy = bd_safe_top()+.43*(bd_safe_bottom()-bd_safe_top());
            NSPoint cursor = bd_reduce() ? NSMakePoint(center.x,cy+22)
                : NSMakePoint(center.x-fmin(bd_width()*.18,250),cy-55);
            check(activeHint && samples(canvas,around(cursor,80,80),@"cursor") > 5, "active hint and scripted pointer");
            bd_send(BD_HELP,0,0); // A nonempty two-line caption without a provider.
            since = bd_now();
            break;
        }
        case Caption:
            if (elapsed < 1660) return;
            check(longest > 6 && (bd_reduce() || prefixes > 1), "animated caption reveal");
            check(samples(canvas,around(center,380,64),@"caption") > 300, "caption pixels");
            puts("PASS  Scripted pointer and animated caption");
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
            // Check both immediate typing and a sustained focus period.
            if (elapsed < 265 && (!getenv("BD_QA_IMMEDIATE") || !editing || !field.currentEditor)) return;
            check(bar.visible && ink.visible, "Carbon restores panels");
            check(!focusLost, "bar lost key focus before test input");
            check(editing, "Carbon restores editor");
            puts("PASS  In-process Carbon hide and show");
            typeDraft(@"Où est le café ?");
            [field.currentEditor doCommandBySelector:@selector(cancelOperation:)];
            break;
        case Place:
            check(!editing && !field.superview && !bd_input_length(), "Escape cancels typed draft");
            bd_send(BD_HERE,0,0);
            since = bd_now();
            break;
        case Countdown:
            if (elapsed < 700) return;
            check(samples(canvas,around(firstTarget,58,58),@"countdown") > 5, "countdown ring");
            break;
        case Placement:
            if (elapsed < 4600) return;
            check(countdown == 7, "placement countdown 3, 2, 1");
            check(samples(canvas,around(lastTarget,36,36),@"target") > 1, "arrow anchored at deadline");
            check(!samples(canvas,around(firstTarget,58,58),nil), "arrow stays put after pointer moves");
            puts("PASS  Scripted placement countdown and anchored arrow");
            bd_send(BD_STOP,0,0);
            since = bd_now();
            step = QuitAway;
            return;
        case StartVoice:
            check(NSWidth(desired[Bar])-8 == 240 && !editing, "back to idle before dictation");
            mouse(bar,NSEventTypeLeftMouseDown,right-18,barY);
            break;
        case MicUp:
            mouse(bar,NSEventTypeLeftMouseUp,right-18,barY);
            since = bd_now();
            break;
        case Compact:
            if (elapsed < 420) return;
            check(voice == 1, "idle microphone starts scripted speech");
            checkListeningBar(bar,layoutFlags);
            check(samples(bar.contentView,bar.contentView.bounds,nil) > 150, "compact listening controls");
            check(samples(canvas,NSMakeRect(NSMidX(region)-24,NSMinY(region)-34,48,30),nil) > 5,
                  "listening lens above the bar");
            exportVoice(region);
            break; // Next poll supplies the first partial transcript.
        case Listening:
        case ListeningAgain:
            check(voice == 1 && *voiceText() && !voiceLookups && !voiceBytes, "partial speech stays local");
            if (step == Listening) {
                missingClient = NO;
                voice = 2; // Recognition completes without Return or a second click.
                since = bd_now();
            } else toggle(); // The shortcut stops dictation instead of hiding.
            break;
        case VoiceFinal:
            if (elapsed < 1660) return;
            check(!voice && voiceBytes == strlen("Où est le café ?") && voiceLookups &&
                  missingClient && !returned && confirmations == 1 &&
                  !(layoutFlags & 512), "final speech routes directly to the absent text client");
            voiceLookups = 0;
            bd_send(BD_STOP,0,0);
            break;
        case VoiceDismissed:
            bd_send(BD_DICTATE,0,0);
            break;
        case FinishDown:
            checkListeningBar(bar,layoutFlags);
            mouse(bar,NSEventTypeLeftMouseDown,right-14,barY);
            break;
        case FinishUp:
            mouse(bar,NSEventTypeLeftMouseUp,right-14,barY);
            break;
        case Silent:
            check(!voice && !voiceLookups && !(layoutFlags & 512), "silence returns to idle without a request");
            bd_send(BD_DICTATE,0,0);
            break;
        case Stopped:
            check(bar.visible && !voice && !voiceLookups && !(layoutFlags & 512),
                  "shortcut stops dictation without a request");
            puts("PASS  Compact private dictation, automatic final text, silence and shortcut stop");
            quitTest();
            return;
        case ClickUp:
            mouse(bar,NSEventTypeLeftMouseUp,right-80,barY);
            since = bd_now();
            break;
        case EmptyEditor:
            if (elapsed < 230) return;
            checkTextRoom(bar,field,NO);
            check([field.placeholderAttributedString.string isEqual:@"Talk or type"], "Talk or type editor");
            if (!directTurns)
                check(samples(bar.contentView,bar.contentView.bounds,@"editor") > 500, "empty editor controls");
            since = bd_now();
            break;
        case MicStill:
            if (!directTurns) {
                if (elapsed < 190) return;
                samples(bar.contentView,bar.contentView.bounds,nil);
            }
            typeDraft(question);
            since = bd_now();
            break; // Allow the next Blood frame to observe the nonempty field.
        case Filled:
            if (elapsed < 230) return;
            checkTextRoom(bar,field,YES);
            check([field.currentEditor.string isEqual:question], "expanded editor preserves draft");
            if (directTurns < 2) {
                if (!directTurns)
                    check(samples(bar.contentView,bar.contentView.bounds,@"filled") > 500, "expanded draft");
                // Offline.m exposes no executable, HOME or working directory.
                // ClientRun.start must fail before spawning a child process.
                check(!bd_client_info_length(4) && !bd_client_info_length(0) &&
                      !bd_client_info_length(1), "no real client paths in the test fixture");
                missingClient = NO;
                pressReturn();
                break;
            }
            // Menu tracking can commit the field before the action fires.
            check([bar makeFirstResponder:nil], "commit current draft before switching mode");
            performMenuCommand(BD_SEE);
            step = Review;
            return;
        case DirectFailure:
            if (elapsed < 1660) return;
            check(returned && missingClient && !confirmations && !editing && !field.superview &&
                  !bd_input_length() && !(layoutFlags & 512),
                  "Return reaches selected client directly and renders the offline failure");
            returned = NO;
            if (++directTurns == 1) {
                performMenuCommand(BD_ASK);
                since = bd_now();
                step = TextOnly;
                return;
            }
            puts("PASS  Bar Return and Text Only route directly to the absent Codex fixture without prompts");
            mouse(bar,NSEventTypeLeftMouseDown,right-80,barY);
            step = ClickUp;
            return;
        case TextOnly:
            check(editing && field.currentEditor, "Text Only opens the native editor");
            step = EmptyEditor;
            return;
        case Review: {
            checkTextRoom(bar,field,YES);
            NSText *editor = field.currentEditor;
            check(editing && editor == bar.firstResponder &&
                  [editor.string isEqual:question] &&
                  NSEqualRanges(editor.selectedRange, NSMakeRange(question.length,0)),
                  "screen mode preserves the plain question and trailing caret");
            if (retryDraft) {
                pressReturn();
                step = Declined;
            } else {
                [editor doCommandBySelector:@selector(cancelOperation:)];
                step = Escaped;
            }
            return;
        }
        case Escaped:
            check(!editing && !field.superview && !pendingPrompt && !bd_input_length() &&
                  !(layoutFlags & 512) && !confirmations, "Escape clears unsubmitted screen draft");
            puts("PASS  Droplet menu restores the draft and Escape cancels without submission");
            retryDraft = YES;
            mouse(bar,NSEventTypeLeftMouseDown,right-80,barY);
            step = ClickUp;
            return;
        case Declined:
            if (elapsed < 1660) return;
            checkDecline(1);
            puts("PASS  Screen once, explicit Return, mock Codex decline and cancellation notice");
            bd_send(BD_STOP,0,0);
            step = StartVoice;
            return;
        case QuitAway:
            if (elapsed < 120) return;
            check(!quitMarkVisible(bar.contentView,quit), "close mark is hidden off the bar");
            since = bd_now();
            break;
        case QuitHover:
            if (elapsed < 120) return;
            check(quitMarkVisible(bar.contentView,quit), "hover reveals the bar close mark");
            check(samples(bar.contentView,bar.contentView.bounds,@"hover") > 500, "hover bar pixels");
            mouse(bar,NSEventTypeLeftMouseDown,quit.x,quit.y);
            break;
        case QuitRelease:
            mouse(bar,NSEventTypeLeftMouseUp,quit.x,quit.y);
            break;
        case Done: check(NO, "Quit delivered"); break;
    }
    ++step;
}

int32_t bd_poll(int32_t delay) {
    @autoreleasepool {
        advance();
        int32_t event = native_poll(delay);
        if (step == QuitAway) pointer = center;
        if (step == QuitHover) pointer = quitCenter();
        if (step == QuitRelease || (step == Done && !mockConnected)) {
            check(event == (step == QuitRelease ? BD_DOWN : BD_UP) &&
                  hypot(pointer.x-quitCenter().x, pointer.y-quitCenter().y) <= 1,
                  "bar receives press and release at the close mark");
        }
        if (step == Done) {
            if (mockConnected) check(event == BD_QUIT, "menu Quit delivered");
            quitDelivered = YES;
        }
        if (step == TextOnly) check(event == BD_ASK, "droplet menu dispatches Text Only");
        if (step == Review) check(event == BD_SEE, "droplet menu dispatches screen mode");
        if (event == BD_RETURN) {
            check(mockConnected && (step == DirectFailure || step == Declined) && !returned, "only explicit Return submits a draft");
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
        check(step == Done && quitDelivered, "full scenario reached Quit");
        native_shutdown();
        check(!item && !field && !transcript && !shortcut && !panels[Bar] && !panels[Ink], "resources released");
        if (!mockConnected) puts("PASS  Hover reveals × and a native panel click quits the Blood loop");
        alarm(0);
        printf("PASS  Quit and cleanup in %.2f seconds overall\n",(bd_now()-started)/1000);
    }
}
