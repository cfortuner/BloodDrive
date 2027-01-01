#import "Drive.h"
#ifndef BD_TEST_HOST
#import "Connections.h"
#import <AVFoundation/AVFoundation.h>
#import <Speech/Speech.h>
#endif
#include <math.h>
#include <time.h>

// Native caption and status labels from the committed drawing only.

// AppKit owns windows and events. The Blood loop owns the scene and interaction policy.
// One main-thread queue covers menu actions, the Carbon shortcut and raw panel gestures.
typedef struct { int32_t kind; NSPoint point; } BDMessage;
enum { QueueSize = 128 };
static BDMessage queue[QueueSize];
static unsigned first, count;
static NSPoint pointer;
static NSScreen *screen;
static NSRect desktop;
static int32_t layoutFlags;
static BOOL visible, editing, stopVisible, requestingEditorFocus, revealAfterUnhide;
static NSRunningApplication *editorOrigin;
static NSRect stopRegion;
static int32_t urgentEvent;
static void hidePanels(void);

static BOOL isPointer(int32_t kind) {
    return kind == BD_DOWN || kind == BD_DRAG || kind == BD_UP;
}

static NSPoint localPoint(NSPoint global) {
    return NSMakePoint(global.x - NSMinX(desktop), NSMaxY(desktop) - global.y);
}
static NSPoint globalPoint(NSPoint local) {
    return NSMakePoint(NSMinX(desktop) + local.x, NSMaxY(desktop) - local.y);
}

// A sheet may continue pumping AppKit after Blood has decided to ask for
// approval. Fence the queue and revoke all producers before unwinding it.
// Once fenced, only a stronger revocation can replace the pending event.
static int urgency(int32_t kind) {
    switch (kind) {
        case BD_QUIT: return 5;
        case BD_SUSPEND: return 4;
        case BD_HIDE: return 3;
        case BD_STOP: return 2;
        case BD_CLEAR: case BD_SCREEN: case BD_TOGGLE: return 1;
        default: return 0;
    }
}

static void revokeNative(void) {
#ifndef BD_TEST_HOST
    bd_visible(BD_VISIBLE_RESET,0,0,NULL,0,0.0);
    bd_silence();
    bd_observe(0);
    bd_stream_screen_stop();
    bd_click_review(0,0.0,0.0);
    bd_control_clear();
    bd_intervention(0);
    bd_transfer_reset();
    bd_app_reset();
    bd_client_quit();
#endif
    bd_voice_cancel();
    bd_still_forget();
    bd_still_cancel();
    bd_http_cancel();
}

void bd_send(int32_t kind, double x, double y) {
    // Never replay a queued mic/menu action after setup closes.
    if ([NSApp.modalWindow.identifier hasPrefix:@"BloodDrive.Setup."] &&
        kind != BD_QUIT && kind != BD_SUSPEND && kind != BD_HIDE && kind != BD_STOP && kind != BD_SCREEN) return;
    if (kind == BD_DOWN && stopVisible && NSPointInRect(NSMakePoint(x,y),stopRegion))
        kind = BD_STOP;
    // A rapid Show All can arrive before Blood consumes Hide. Let a single
    // focus-free reveal wait behind Hide. A lock or quit still drops both.
    BOOL deferredReveal = urgentEvent == BD_HIDE && kind == BD_REVEAL && !count;
    if (urgentEvent && !deferredReveal && urgency(kind) <= urgency(urgentEvent)) return;
    if (count == QueueSize && !urgency(kind)) kind = BD_STOP;
    if (urgency(kind)) {
        urgentEvent = kind;
        first = count = 0;
        revokeNative();
        if (NSApp.modalWindow) [NSApp abortModal];
        if (kind == BD_QUIT || kind == BD_SUSPEND || kind == BD_HIDE) {
            // Hide Others must revoke work and clear the draft. Only a real
            // session boundary should discard the chosen planner and voice.
            revealAfterUnhide = kind == BD_HIDE && visible;
            if (kind != BD_HIDE) bd_disconnect();
            hidePanels();
        }
        return;
    }
    // Use screen coordinates internally. A queued drag can cross a display boundary.
    NSPoint pt = isPointer(kind) ? globalPoint(NSMakePoint(x,y)) : NSEvent.mouseLocation;
    if (count && kind == BD_DRAG) {
        BDMessage *last = &queue[(first + count - 1) % QueueSize];
        if (last->kind == kind) { last->point = pt; return; }
    }
    queue[(first + count++) % QueueSize] = (BDMessage){ kind, pt };
}

static NSScreen *atPoint(NSPoint point) {
    for (NSScreen *s in NSScreen.screens) {
        if (NSPointInRect(point,s.frame)) return s;
    }
    return nil;
}

static BOOL useScreen(NSScreen *next) {
    if (!next) return NO;
    // AppKit may refresh its NSScreen instances without moving the display.
    // Never defer a queued input twice just because the wrapper changed.
    BOOL changed = !screen || !NSEqualRects(desktop,next.frame);
    screen = next;
    desktop = next.frame;
    return changed;
}

double bd_now(void)     { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1000000.0; }
double bd_x(void)       { return pointer.x; }
double bd_y(void)       { return pointer.y; }
double bd_width(void)   { return NSWidth(desktop); }
double bd_height(void)  { return NSHeight(desktop); }
uint32_t bd_display_id(void) {
    if (urgentEvent) return 0;
    @autoreleasepool { return [screen.deviceDescription[@"NSScreenNumber"] unsignedIntValue]; }
}

// WindowServer reports both windows and display bounds in global top-left
// points. NSScreen.frame uses a different Y axis, so match by display ID.
CGWindowID bd_select_target_screen(pid_t pid) {
    if (![NSThread isMainThread] || pid <= 0 || !bd_display_id()) return kCGNullWindowID;
    NSArray *windows = CFBridgingRelease(CGWindowListCopyWindowInfo(
        kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements, kCGNullWindowID));
    for (NSDictionary *info in windows) {
        if ([info[(__bridge NSString *)kCGWindowOwnerPID] intValue] != pid ||
            ![info[(__bridge NSString *)kCGWindowLayer] isEqual:@0] ||
            !([info[(__bridge NSString *)kCGWindowAlpha] doubleValue] > 0)) continue;
        CGRect rect;
        NSDictionary *box = info[(__bridge NSString *)kCGWindowBounds];
        CGWindowID number = [info[(__bridge NSString *)kCGWindowNumber] unsignedIntValue];
        if (!number || ![box isKindOfClass:NSDictionary.class] ||
            !CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)box, &rect) ||
            !isfinite(rect.origin.x) || !isfinite(rect.origin.y) ||
            !isfinite(rect.size.width) || !isfinite(rect.size.height) || CGRectIsInfinite(rect))
            return kCGNullWindowID;
        if (CGRectIsEmpty(rect)) continue;
        // A straddling window belongs to the screen showing the largest area.
        // Never fall through to a different window if this one disappeared.
        NSScreen *chosen = nil;
        CGFloat best = 0;
        uint32_t current = bd_display_id();
        for (NSScreen *candidate in NSScreen.screens) {
            CGDirectDisplayID display = [candidate.deviceDescription[@"NSScreenNumber"] unsignedIntValue];
            if (!display || !CGDisplayIsActive(display)) continue;
            CGRect overlap = CGRectIntersection(rect, CGDisplayBounds(display));
            if (CGRectIsEmpty(overlap)) continue;
            CGFloat area = overlap.size.width * overlap.size.height;
            if (area > best || (area == best && display == current)) {
                chosen = candidate;
                best = area;
            }
        }
        if (!chosen || urgentEvent) return kCGNullWindowID;
        uint32_t next = [chosen.deviceDescription[@"NSScreenNumber"] unsignedIntValue];
        if (next != current) {
#ifndef BD_TEST_HOST
            if (!bd_app_rebind_display(pid, next)) return kCGNullWindowID;
#endif
            // This is an intentional move before consent. A BD_SCREEN event
            // denotes an external display change and revokes pending work.
            useScreen(chosen);
            pointer = localPoint(NSEvent.mouseLocation);
        }
        return number;
    }
    return kCGNullWindowID;
}

double bd_safe_top(void) {
    @autoreleasepool {
        return MAX(screen.safeAreaInsets.top, NSMaxY(desktop) - NSMaxY(screen.visibleFrame));
    }
}
double bd_safe_bottom(void) {
    @autoreleasepool { return NSMaxY(desktop) - NSMinY(screen.visibleFrame); }
}
int32_t bd_reduce(void) {
    @autoreleasepool { return NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion; }
}

// The full display panel never takes a click. The interactive panels replay
// just their portion of the same drawing, so decorations and shadows can cross
// the edges of the hit targets without extending their clickable area.
enum { Ink, NoteClose, Status, Lens, Bar, PanelCount };
@interface BDPanel : NSPanel
@property NSUInteger part;
@property NSRect region;
@end
static BDPanel *panels[PanelCount];

// Borderless nonactivating panels need not appear in AppKit's default AX
// window list. Keep the real bar reachable without activating the app or
// making its display-sized drawing surface the target of window navigation.
static NSArray *barElements(NSArray *elements, NSWindow *front) {
    BDPanel *bar = panels[Bar];
    if (!bar) return elements;
    NSMutableArray *result = [elements mutableCopy] ?: [NSMutableArray array];
    if (panels[Ink]) [result removeObjectIdenticalTo:panels[Ink]];
    if (panels[Lens]) [result removeObjectIdenticalTo:panels[Lens]];
    [result removeObjectIdenticalTo:bar];
    if (bar.visible) {
        NSUInteger index = front ? [result indexOfObjectIdenticalTo:front] : NSNotFound;
        [result insertObject:bar atIndex:index == NSNotFound ? 0 : index + 1];
    }
    return result;
}

@interface BDApplication : NSApplication
@end
@implementation BDApplication
- (NSArray *)accessibilityWindows {
    return barElements(super.accessibilityWindows, self.modalWindow ?: self.keyWindow);
}
- (NSArray *)accessibilityChildren {
    return barElements(super.accessibilityChildren, self.modalWindow ?: self.keyWindow);
}
- (id)accessibilityMainWindow {
    if (self.modalWindow) return self.modalWindow;
    id main = super.accessibilityMainWindow;
    if (main && ![main isKindOfClass:BDPanel.class]) return main;
    return panels[Bar].visible ? panels[Bar] : nil;
}
@end

@implementation BDPanel
- (BOOL)canBecomeKeyWindow {
    return self.part == Bar && editing && (requestingEditorFocus || self.isKeyWindow);
}
- (BOOL)canBecomeMainWindow { return NO; }
- (NSRect)constrainFrameRect:(NSRect)frameRect toScreen:(NSScreen *)target {
    (void)target;
    return frameRect; // Match display coordinates, including menu bar and Dock.
}
@end

@interface BDSurface : NSView
@end
@implementation BDSurface
- (BOOL)needsPanelToBecomeKey { return NO; }
- (BOOL)isFlipped { return YES; }
- (BOOL)acceptsFirstMouse:(NSEvent *)event { (void)event; return YES; }
- (void)resetCursorRects {
    [super resetCursorRects];
    BDPanel *panel = (BDPanel *)self.window;
    if (panel.part == Lens || panel.part == NoteClose) {
        [self addCursorRect:self.bounds cursor:NSCursor.pointingHandCursor];
        return;
    }
    if (panel.part != Bar) return;
    // The editor is added only after a click. Advertise the same text
    // target before it gets focus, without activating the floating panel.
    CGFloat right = NSMaxX(self.bounds) - 4;
    BOOL compact = right < 110;
    BOOL twoControls = (layoutFlags & (2 | 8 | 512)) != 0;
    CGFloat action = compact ? 29 : 35;
    CGFloat inset = compact ? 29 : twoControls ? 64 : 35;
    if (!editing && !compact && right - inset > 18)
        [self addCursorRect:NSMakeRect(18,9,right-inset-18,30) cursor:NSCursor.IBeamCursor];
    if (!(layoutFlags & 8192)) action = inset;
    [self addCursorRect:NSMakeRect(right-action,9,action,30) cursor:NSCursor.pointingHandCursor];
    if (!compact) [self addCursorRect:NSMakeRect(0,1,20,20) cursor:NSCursor.pointingHandCursor];
}
- (id)accessibilityHitTest:(NSPoint)point {
    // The painted buttons pass physical mouse events through for dragging.
    // Accessibility hit tests use screen points and should find the buttons.
    if (self.window == panels[Bar]) {
        for (NSView *view in self.subviews) {
            if ([view isKindOfClass:NSButton.class] && !view.hidden &&
                NSPointInRect(point,view.accessibilityFrame)) return view;
        }
    }
    return [super accessibilityHitTest:point];
}
- (NSMenu *)menuForEvent:(NSEvent *)event {
    if (self.window == panels[Bar] || self.window == panels[Lens]) return bd_overlay_menu(false);
    return [super menuForEvent:event];
}
- (void)send:(int32_t)kind event:(NSEvent *)event {
    BDPanel *p = (BDPanel *)self.window;
    if (p.part == NoteClose) {
        if (kind == BD_UP && NSPointInRect([self convertPoint:event.locationInWindow fromView:nil], self.bounds))
            bd_send(BD_CLOSE_NOTE, 0, 0);
        return;
    }
    NSPoint here = localPoint([p convertPointToScreen:event.locationInWindow]);
    bd_send(kind, here.x, here.y);
}
- (void)mouseDown:(NSEvent *)event    { [self send:BD_DOWN event:event]; }
- (void)mouseDragged:(NSEvent *)event { [self send:BD_DRAG event:event]; }
- (void)mouseUp:(NSEvent *)event      { [self send:BD_UP event:event]; }
- (void)drawRect:(NSRect)dirty {
    BDPanel *panel = (BDPanel *)self.window;
    CGContextRef c = NSGraphicsContext.currentContext.CGContext;
    if (!panel || !c) return;
    CGContextSaveGState(c);
    CGContextClearRect(c, dirty);
    NSRect area = panel.region;
    CGContextTranslateCTM(c, -area.origin.x, -area.origin.y);
    for (NSUInteger i = panel.part + 1; i < PanelCount; ++i) {
        NSRect hole = panels[i].region;
        if (!NSIntersectsRect(area,hole)) continue;
        CGContextBeginPath(c);
        CGContextAddRect(c, area);
        CGContextAddRect(c, hole);
        CGContextEOClip(c);
    }
    bd_paint_replay(panel.backingScaleFactor);
    CGContextRestoreGState(c);
}
@end

@interface BDDelegate : NSObject<NSApplicationDelegate, NSWindowDelegate>
@end
static BDDelegate *appDelegate;
@implementation BDDelegate
- (void)suspendSession:(NSNotification *)note {
    (void)note;
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (appDelegate == self) bd_send(BD_SUSPEND, 0, 0);
        });
        return;
    }
    bd_send(BD_SUSPEND, 0, 0);
}
- (void)applicationWillHide:(NSNotification *)note {
    (void)note;
    bd_send(BD_HIDE, 0, 0);
}
- (void)applicationDidUnhide:(NSNotification *)note {
    (void)note;
    if (revealAfterUnhide) {
        revealAfterUnhide = NO;
        bd_send(BD_REVEAL, 0, 0);
    }
}
- (void)applicationDidChangeScreenParameters:(NSNotification *)note {
    (void)note;
    NSNumber *old = [screen.deviceDescription objectForKey:@"NSScreenNumber"];
    NSScreen *replacement = nil;
    for (NSScreen *s in NSScreen.screens) {
        if ([old isEqual:[s.deviceDescription objectForKey:@"NSScreenNumber"]]) { replacement = s; break; }
    }
    useScreen(replacement ?: atPoint(NSEvent.mouseLocation) ?: NSScreen.screens.firstObject);
    bd_send(BD_SCREEN, 0, 0);
}
- (NSMenu *)applicationDockMenu:(NSApplication *)sender {
    (void)sender;
    return bd_overlay_menu(true);
}
- (BOOL)applicationShouldHandleReopen:(NSApplication *)sender hasVisibleWindows:(BOOL)hasWindows {
    (void)hasWindows;
    if (!panels[Bar]) return NO;
    if (urgentEvent) {
        if (urgentEvent == BD_HIDE) bd_send(BD_REVEAL, 0, 0);
        return NO;
    }
    if (sender.modalWindow) {
        [sender.modalWindow makeKeyAndOrderFront:nil];
        return NO;
    }
    // Launch Services can reopen us without a user choosing to type.
    if (!visible) bd_send(BD_REVEAL, 0, 0);
    else [panels[Bar] orderFrontRegardless];
    return NO;
}
- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication *)sender {
    (void)sender;
    // AppKit waits inside nextEventMatchingMask: for a deferred answer.
    // Blood cannot resume bd_poll() there. Revoke native work synchronously,
    // including the dedicated process group for the current client turn.
    bd_send(BD_QUIT, 0, 0);
    return NSTerminateNow;
}
- (void)windowDidResignKey:(NSNotification *)note {
    if (editing && note.object == panels[Bar]) bd_send(BD_FOCUS_LOST, 0, 0);
}
@end

static BDPanel *makePanel(NSUInteger part) {
    BDPanel *panel = [[BDPanel alloc] initWithContentRect:NSMakeRect(0,0,1,1)
        styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
        backing:NSBackingStoreBuffered defer:YES];
    panel.part = part;
    panel.opaque = NO;
    panel.backgroundColor = NSColor.clearColor;
    panel.hasShadow = NO;
    panel.releasedWhenClosed = NO;
    panel.hidesOnDeactivate = NO;
    panel.becomesKeyOnlyIfNeeded = YES;
    panel.ignoresMouseEvents = part == Ink;
    panel.animationBehavior = NSWindowAnimationBehaviorNone;
    panel.level = NSStatusWindowLevel + (NSInteger)part;
    panel.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces |
        NSWindowCollectionBehaviorFullScreenAuxiliary | NSWindowCollectionBehaviorStationary |
        NSWindowCollectionBehaviorIgnoresCycle;
    panel.delegate = appDelegate;
    panel.contentView = [[BDSurface alloc] initWithFrame:NSMakeRect(0,0,1,1)];
    panel.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    panel.title = @[@"BloodDrive Overlay", @"Dismiss note", @"BloodDrive Task", @"BloodDrive Lens", @"BloodDrive"][part];
    // The draggable lens has no independent keyboard action.
    panel.accessibilityElement = part != Ink && part != Lens;
    if (part == Bar) {
        panel.accessibilityIdentifier = @"BloodDrive.Bar";
        panel.accessibilityRole = NSAccessibilityWindowRole;
        panel.accessibilitySubrole = NSAccessibilityStandardWindowSubrole;
        panel.accessibilityTitle = panel.title;
        panel.contentView.accessibilityElement = YES;
        panel.contentView.accessibilityRole = NSAccessibilityGroupRole;
        panel.contentView.accessibilityIdentifier = @"BloodDrive.Controls";
        panel.contentView.accessibilityLabel = @"BloodDrive bar";
    }
    return panel;
}

static CGRect previousBounds;
int32_t bd_open(void) {
    @autoreleasepool {
#ifndef BD_TEST_HOST
        // Launch with open -n -W --stdout ... --args --check-access to
        // inspect the bundle's own existing grants. No capture, user
        // prompts, prefs, credential access or provider initialization.
        NSArray<NSString *> *args = NSProcessInfo.processInfo.arguments;
        if (args.count == 2 && [args[1] isEqual:@"--check-access"]) {
            AVAuthorizationStatus mic = [AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeAudio];
            SFSpeechRecognizerAuthorizationStatus speech = [SFSpeechRecognizer authorizationStatus];
            printf("Accessibility %s\nInput posting %s\nScreen Recording %s\nMicrophone %s\nSpeech Recognition %s\n",
                   AXIsProcessTrusted() ? "available" : "unavailable",
                   CGPreflightPostEventAccess() ? "available" : "unavailable",
                   CGPreflightScreenCaptureAccess() ? "available" : "unavailable",
                   mic == AVAuthorizationStatusAuthorized ? "available" :
                   mic == AVAuthorizationStatusNotDetermined ? "not requested" : "unavailable",
                   speech == SFSpeechRecognizerAuthorizationStatusAuthorized ? "available" :
                   speech == SFSpeechRecognizerAuthorizationStatusNotDetermined ? "not requested" : "unavailable");
            fflush(stdout);
            return 0;
        }
#endif
        if (appDelegate) return 1;
        [BDApplication sharedApplication];
#ifdef BD_TEST_HOST
        BOOL accessory = YES;
#else
        BOOL accessory = [NSProcessInfo.processInfo.arguments containsObject:@"--mcp"];
#endif
        [NSApp setActivationPolicy:accessory ? NSApplicationActivationPolicyAccessory
                                           : NSApplicationActivationPolicyRegular];
        if (!useScreen(atPoint(NSEvent.mouseLocation) ?: NSScreen.mainScreen)) return 0;
        pointer = localPoint(NSEvent.mouseLocation);
        previousBounds = CGRectNull;
        appDelegate = [BDDelegate new];
        NSApp.delegate = appDelegate;
        [NSApp finishLaunching];
        for (NSUInteger i = 0; i < PanelCount; ++i) panels[i] = makePanel(i);
#ifndef BD_TEST_HOST
        if (!accessory) bd_restore_connections();
#endif
        bd_input_init();
        NSNotificationCenter *workspace = NSWorkspace.sharedWorkspace.notificationCenter;
        for (NSString *name in @[NSWorkspaceWillSleepNotification, NSWorkspaceScreensDidSleepNotification,
                                 NSWorkspaceSessionDidResignActiveNotification]) {
            [workspace addObserver:appDelegate selector:@selector(suspendSession:) name:name object:nil];
        }
        [NSDistributedNotificationCenter.defaultCenter addObserver:appDelegate
            selector:@selector(suspendSession:) name:@"com.apple.screenIsLocked" object:nil
            suspensionBehavior:NSNotificationSuspensionBehaviorDeliverImmediately];
#ifndef BD_TEST_HOST
        if (!accessory && ![args containsObject:@"--preview"]) return bd_setup_start();
#endif
        return 1;
    }
}

// A nonactivating field editor can still be marked key across an app
// switch. Release its keyboard grab, keeping the user's unsubmitted draft.
// Only an explicit edit has an origin. Listening and task activation don't.
static BOOL editorAppChanged(void) {
    if (!editing || !editorOrigin) return NO;
    NSRunningApplication *front = NSWorkspace.sharedWorkspace.frontmostApplication;
    return front && ![front isEqual:editorOrigin] &&
        ![front isEqual:NSRunningApplication.currentApplication];
}

int32_t bd_poll(int32_t delay_ms) {
    @autoreleasepool {
        // Yield to AppKit while waiting for the next frame. Drain queued events
        // without another wait, bounding work so animation cannot be starved.
        NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:MAX(0, delay_ms) / 1000.0];
        for (unsigned i = 0; !urgentEvent && !count && i < 64; ++i) {
            NSEvent *event = [NSApp nextEventMatchingMask:NSEventMaskAny
                untilDate:i ? NSDate.distantPast : deadline inMode:NSDefaultRunLoopMode dequeue:YES];
            if (!event) break;
            [NSApp sendEvent:event];
        }
        [NSApp updateWindows];
        if (urgentEvent) {
            int32_t event = urgentEvent;
            urgentEvent = 0;
            return event;
        }
        NSPoint mouse = NSEvent.mouseLocation;
        // While aiming, let the countdown follow the pointer across displays.
        // Ordinary hovering never moves a bar the user placed elsewhere.
        if (!count && (layoutFlags & 128) && !NSPointInRect(mouse, desktop)
            && useScreen(atPoint(mouse))) {
            pointer = localPoint(mouse);
            return BD_SCREEN;
        }
        pointer = localPoint(mouse);
        if (!count) return editorAppChanged() ? BD_FOCUS_LOST : BD_TICK;
        BDMessage msg = queue[first];
        if ((!visible && msg.kind != BD_SCREEN && msg.kind != BD_QUIT) ||
            msg.kind == BD_DRAG || msg.kind == BD_UP) {
            if (useScreen(atPoint(msg.point))) {
                // Keep the message, then deliver it in the new display's coordinates.
                pointer = localPoint(msg.point);
                return BD_SCREEN;
            }
        }
        first = (first + 1) % QueueSize;
        --count;
        if (msg.kind == BD_RETURN && !editing) return BD_TICK;
        if ((msg.kind == BD_RETURN || msg.kind == BD_FOCUS_LOST) && editorAppChanged())
            return BD_FOCUS_LOST;
        // The menu can resign and restore the editor in the same menu
        // loop. Discard its queued resignation if the editor already has focus.
        if (msg.kind == BD_FOCUS_LOST && panels[Bar].keyWindow && editing &&
            [panels[Bar].firstResponder isKindOfClass:NSTextView.class]) return BD_TICK;
        if (isPointer(msg.kind)) pointer = localPoint(msg.point);
        return msg.kind;
    }
}

static NSRect desired[PanelCount];
void bd_layout(double cx, double top, double width, double status_width,
               double close_x, double close_y, int32_t flags) {
    layoutFlags = flags;
    bd_input_preferences(flags);
    desired[Ink] = NSMakeRect(0, 0, bd_width(), bd_height());
    desired[Bar] = NSMakeRect(cx - width * .5 - 4, top - 4, width + 8, 44);
    // Give a fast click on the live lens a real target before the hover
    // delay expires. Keep the adjacent desktop and the pill's AX geometry
    // untouched. The bottom of the lens is already inside the bar panel.
    BOOL lens = (flags & 8192) && !(flags & 2) && width == 88;
    desired[Lens] = lens ? NSMakeRect(cx - 30, top - 45, 60, 41) : NSZeroRect;
    desired[Status] = (flags & 8) && status_width > 0
        ? NSMakeRect(cx - status_width * .5, top + 44, status_width, 28) : NSZeroRect;
    desired[NoteClose] = flags & 4
        ? NSMakeRect(close_x - 10, close_y - 10, 20, 20) : NSZeroRect;
}

static void hidePanels(void) {
    visible = editing = stopVisible = NO;
    editorOrigin = nil;
    bd_prepare_prompt(0);
    bd_input_accepted();
    [panels[Bar].firstResponder.undoManager removeAllActions];
    [panels[Bar].undoManager removeAllActions];
    bd_input_update(panels[Bar], false, NSZeroRect);
    panels[Bar].contentView.accessibilityValue = nil;
    for (NSUInteger i = 0; i < PanelCount; ++i) {
        if (panels[i].visible) [panels[i] orderOut:nil];
        panels[i].region = NSZeroRect;
    }
    previousBounds = CGRectNull;
}

void bd_present(void) {
    @autoreleasepool {
        // A cancelled modal may unwind into a render before the next poll.
        if (urgentEvent) return;
        if (!(layoutFlags & 1)) {
            if (visible) hidePanels();
            return;
        }
        BOOL reuseInk = visible && (layoutFlags & 256);
        BOOL controlsChanged = !visible || editing != ((layoutFlags & 2) != 0)
            || stopVisible != ((layoutFlags & 512) != 0);
        visible = YES;
        editing = (layoutFlags & 2) != 0;
        if (!editing) editorOrigin = nil;
        stopVisible = (layoutFlags & 512) != 0;
        // Match the interior of Session.hit even if the next render moves
        // the bar. The Blood hit test also handles the outer edge on poll.
        stopRegion = NSMakeRect(NSMaxX(desired[Bar])-33, NSMinY(desired[Bar])+9, 29, 30);
        CGRect current = bd_paint_bounds();
        CGRect dirty = CGRectUnion(previousBounds, current);
        previousBounds = current;
        for (NSUInteger i = 0; i < PanelCount; ++i) {
            BDPanel *p = panels[i];
            NSRect r = desired[i];
            if (NSIsEmptyRect(r)) {
                if (p.visible) {
                    reuseInk = NO;
                    [p orderOut:nil];
                }
                p.region = NSZeroRect;
                continue;
            }
            // Borderless AppKit frames are integral. Keep any rounding in the
            // translation as well so the split does not clip a fractional pixel.
            r = NSIntegralRect(r);
            NSPoint origin = globalPoint(NSMakePoint(NSMinX(r), NSMaxY(r)));
            NSRect frame = {origin, r.size};
            if (!p.visible || !NSEqualRects(p.region, r)) reuseInk = NO;
            p.region = r;
            if (!NSEqualRects(p.frame,frame)) {
                reuseInk = NO;
                [p setFrame:frame display:NO];
            }
        }
        for (NSUInteger i = 0; i < PanelCount; ++i) {
            BDPanel *p = panels[i];
            if (NSIsEmptyRect(p.region)) continue;
            if (i == Ink && reuseInk) continue;
            NSView *v = p.contentView;
            if (!p.visible) [p orderFrontRegardless];
            if (i == Ink && !CGRectIsNull(dirty)) {
                [v setNeedsDisplayInRect:NSIntersectionRect(v.bounds, NSInsetRect(dirty,-1,-1))];
            } else {
                [v setNeedsDisplay:YES];
            }
        }
        NSRect bar = panels[Bar].region;
        NSRect input = NSMakeRect(NSMinX(desired[Bar]) - NSMinX(bar) + 20,
                                 NSMinY(desired[Bar]) - NSMinY(bar) + 14,
                                 MAX(1, NSWidth(desired[Bar]) - 88), 20);
        bd_input_update(panels[Bar], editing, input);
        if (editing && (layoutFlags & 16)) {
            // Consume the request before AppKit can reenter. Replaying this
            // frame after the user changes windows must not reclaim the keys.
            layoutFlags &= ~16;
            editorOrigin = NSWorkspace.sharedWorkspace.frontmostApplication;
            requestingEditorFocus = YES;
            bd_input_focus();
            requestingEditorFocus = NO;
        }
        NSView *controls = panels[Bar].contentView;
        if (controlsChanged) [panels[Bar] invalidateCursorRectsForView:controls];
        NSString *feedback = bd_bar_feedback(layoutFlags);
        if (controls.accessibilityValue != feedback && ![controls.accessibilityValue isEqual:feedback])
            controls.accessibilityValue = feedback;
        if (controlsChanged) NSAccessibilityPostNotification(controls, NSAccessibilityLayoutChangedNotification);
        [NSApp updateWindows];
    }
}

void bd_shutdown(void) {
    @autoreleasepool {
        if (!appDelegate) return;
        revokeNative();
        [NSWorkspace.sharedWorkspace.notificationCenter removeObserver:appDelegate];
        [NSDistributedNotificationCenter.defaultCenter removeObserver:appDelegate];
        hidePanels();
        bd_input_dispose();
        for (NSUInteger i = 0; i < PanelCount; ++i) {
            panels[i].delegate = nil;
            [panels[i] close];
            panels[i] = nil;
        }
        NSApp.delegate = nil;
        appDelegate = nil;
        revealAfterUnhide = NO;
        screen = nil;
        first = count = 0;
        urgentEvent = 0;
    }
}
