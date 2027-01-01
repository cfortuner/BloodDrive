// Native window, drag source and permission observations. Blood decides when
// setup advances, and whether a mic action actually opens a listening session.
#import "Drive.h"
#import "Connections.h"
#import "RealtimeAudio.h"
#import "SetupArtwork.h"
#import <AVFoundation/AVFoundation.h>
#import <ApplicationServices/ApplicationServices.h>

enum { AccessPage = 1, ShortcutPage, VoicePage, FinishSetup };
enum { DesktopAX = 1, DesktopScreen = 2, DesktopReady = 3 };
static NSString *const completedKey = @"BloodDrive.SetupCompleted";
static NSString *accessName(int bit) {
    return bit == DesktopAX ? @"Accessibility" : @"Screen Recording";
}

// The user supplies the grant by dragging or toggling in System Settings.
// Preflights neither request screen pixels nor prompt for Accessibility.
static int desktopBits(void) {
    return (AXIsProcessTrusted() ? DesktopAX : 0) |
           (CGPreflightScreenCaptureAccess() ? DesktopScreen : 0);
}
static BOOL openPane(NSString *pane) {
    NSString *base = @"x-apple.systempreferences:com.apple.preference.security?Privacy_";
    return [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:[base stringByAppendingString:pane]]];
}
static BOOL reduced(void) { return NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion; }

// Publishing the running .app as a file drag from Downloads can trigger
// Files and Folders consent. Check the bundle path without opening the folder.
static BOOL needsInstall(NSString *path, NSString *home) {
    for (NSString *dir in @[@"Downloads", @"Desktop", @"Documents"]) {
        NSString *prefix = [[home stringByAppendingPathComponent:dir] stringByAppendingString:@"/"];
        if ([path rangeOfString:prefix options:NSAnchoredSearch | NSCaseInsensitiveSearch].location == 0) return YES;
    }
    return [path containsString:@"/AppTranslocation/"] ||
        [path hasPrefix:@"/Volumes/BloodDrive/"] ||
        [path hasPrefix:@"/Volumes/BloodDrive "];
}

static BOOL settingsInFront(void) {
    NSRunningApplication *front = NSWorkspace.sharedWorkspace.frontmostApplication;
    return [front.bundleIdentifier isEqual:@"com.apple.systempreferences"] && !front.hidden;
}

@interface BDSetupView : NSView
@end
@implementation BDSetupView
- (BOOL)isFlipped { return YES; }
@end

static void surface(NSView *v, NSColor *color, CGFloat radius) {
    v.wantsLayer = YES;
    v.layer.backgroundColor = color.CGColor;
    v.layer.cornerRadius = radius;
    v.layer.cornerCurve = kCACornerCurveContinuous;
    v.layer.borderColor = [NSColor.whiteColor colorWithAlphaComponent:0.095].CGColor;
    v.layer.borderWidth = 1;
}
static NSTextField *caption(NSView *root, NSString *text, NSRect frame, CGFloat size, NSFontWeight weight) {
    NSTextField *label = [NSTextField wrappingLabelWithString:text];
    label.frame = frame;
    label.font = [NSFont systemFontOfSize:size weight:weight];
    label.textColor = size < 14 ? ink(0xACA6AB) : ink(0xFCF9FB);
    label.alignment = NSTextAlignmentCenter;
    [root addSubview:label];
    return label;
}
static NSImage *glyph(NSString *symbol, CGFloat size, NSColor *tint) {
    NSImageSymbolConfiguration *config = [NSImageSymbolConfiguration
        configurationWithPointSize:size weight:NSFontWeightSemibold];
    config = [config configurationByApplyingConfiguration:
        [NSImageSymbolConfiguration configurationWithPaletteColors:@[tint]]];
    return [[NSImage imageWithSystemSymbolName:symbol accessibilityDescription:nil]
        imageWithSymbolConfiguration:config];
}
static NSImageView *icon(NSView *root, NSImage *image, NSRect frame) {
    NSImageView *iv = [NSImageView imageViewWithImage:image];
    iv.frame = frame;
    iv.imageScaling = NSImageScaleProportionallyUpOrDown;
    iv.accessibilityElement = NO;
    [root addSubview:iv];
    return iv;
}
static NSButton *pill(NSView *parent, NSString *name, NSRect frame, id target, SEL selector) {
    NSButton *button = [NSButton buttonWithTitle:name target:target action:selector];
    button.frame = frame;
    button.bordered = NO;
    button.focusRingType = NSFocusRingTypeExterior;
    button.font = [NSFont systemFontOfSize:13 weight:NSFontWeightMedium];
    button.contentTintColor = NSColor.whiteColor;
    button.accessibilityLabel = name;
    surface(button,ink(0x302C30),frame.size.height/2);
    [parent addSubview:button];
    return button;
}
static NSButton *backButton(NSView *parent, NSRect frame, id target, SEL action) {
    NSButton *back = pill(parent,@"Back",frame,target,action);
    back.image = glyph(@"chevron.left",12,NSColor.whiteColor);
    back.imagePosition = NSImageOnly;
    return back;
}

@interface BDAppDrag : BDSetupView <NSDraggingSource>
@property (copy) void (^finished)(BDAppDrag *, NSPoint, NSDragOperation);
@end
@implementation BDAppDrag
- (BOOL)acceptsFirstMouse:(NSEvent *)event { return YES; }
- (BOOL)mouseDownCanMoveWindow { return NO; }
- (NSView *)hitTest:(NSPoint)p { return [super hitTest:p] ? self : nil; }
- (NSDragOperation)draggingSession:(NSDraggingSession *)session sourceOperationMaskForDraggingContext:(NSDraggingContext)context {
    return context == NSDraggingContextOutsideApplication ? NSDragOperationCopy | NSDragOperationLink | NSDragOperationGeneric : NSDragOperationNone;
}
- (void)draggingSession:(NSDraggingSession *)session endedAtPoint:(NSPoint)point operation:(NSDragOperation)operation {
    if (_finished) _finished(self,point,operation);
}
- (void)mouseDown:(NSEvent *)event { /* Only publish a file after actual movement. */ }
- (void)mouseDragged:(NSEvent *)event {
    NSURL *url = NSBundle.mainBundle.bundleURL;
    if (!url.isFileURL || ![url.pathExtension isEqual:@"app"] ||
        needsInstall(url.path,NSHomeDirectory()) || !settingsInFront()) return;
    NSDraggingItem *drag = [[NSDraggingItem alloc] initWithPasteboardWriter:url];
    NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
    [drag setDraggingFrame:NSMakeRect(p.x-19,p.y-19,38,38) contents:NSApp.applicationIconImage];
    [self beginDraggingSessionWithItems:@[drag] event:event source:self];
}
@end

// Window metadata only. macOS uses a top-left origin for the primary screen.
// Match the actual System Settings process, including on a secondary display.
static NSRect settingsFrame(CGWindowID *window, NSString **title) {
    NSRunningApplication *settings = NSWorkspace.sharedWorkspace.frontmostApplication;
    if (![settings.bundleIdentifier isEqual:@"com.apple.systempreferences"] || settings.hidden)
        return NSZeroRect;
    NSArray *list = CFBridgingRelease(CGWindowListCopyWindowInfo(
        kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements,kCGNullWindowID));
    for (NSDictionary *w in list) {
        if ([w[(id)kCGWindowOwnerPID] intValue] != settings.processIdentifier ||
            [w[(id)kCGWindowLayer] intValue] != 0) continue;
        CGRect r;
        if (!CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)w[(id)kCGWindowBounds],&r)
            || r.size.width < 460 || r.size.height < 320) return NSZeroRect;
        *window = [w[(id)kCGWindowNumber] unsignedIntValue];
        *title = w[(id)kCGWindowName]; // Can be absent before Screen Recording.
        r.origin.y = NSMaxY(NSScreen.screens.firstObject.frame)-NSMaxY(r);
        return r;
    }
    return NSZeroRect;
}

static NSRect helperFrame(NSRect window, NSRect safe) {
    CGFloat width = MIN(530,MIN(NSWidth(safe)-16,NSWidth(window)-24));
    CGFloat right = MIN(NSMaxX(window)-12,NSMaxX(safe)-8);
    return NSMakeRect(round(MAX(NSMinX(safe)+8,right-width)),
        round(MIN(NSMaxY(safe)-118,MAX(NSMinY(safe)+8,NSMinY(window)+13))),width,110);
}

@interface BDSetup : NSObject <NSWindowDelegate>
@property NSPanel *panel, *helper;
@property BDSetupView *root;
@property BDSetupArt *art;
@property NSButton *access, *record, *next, *mic;
@property NSTextField *feedback, *instructions;
@property NSTimer *timer;
@property NSInteger page, desktop, guiding, dropped;
@property BOOL waiting, ended, moveRequired;
@property CGWindowID settingsWindow;
@property NSRect settingsBounds;
@property (copy) NSString *settingsTitle;
@property CFTimeInterval opened;
@end

@implementation BDSetup
- (instancetype)init {
    if (!(self = [super init])) return nil;
    _panel = [[NSPanel alloc] initWithContentRect:NSMakeRect(0,0,600,600)
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskFullSizeContentView
        backing:NSBackingStoreBuffered defer:NO];
    _panel.title = @"BloodDrive";
    _panel.titlebarAppearsTransparent = YES;
    _panel.titleVisibility = NSWindowTitleHidden;
    _panel.releasedWhenClosed = NO;
    _panel.restorable = NO;
    // System Settings sends Quit & Reopen while this modal is still up.
    // Let the normal quit delegate clean up. Relaunch rechecks both grants.
    _panel.preventsApplicationTerminationWhenModal = NO;
    _panel.movableByWindowBackground = YES;
    _panel.hidesOnDeactivate = NO;
    _panel.delegate = self;
    _panel.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    _panel.backgroundColor = ink(0x1B181B);
    [_panel center];
    return self;
}

- (void)updateRow:(NSButton *)button granted:(BOOL)done enabled:(BOOL)enabled {
    button.title = @"Allow";
    button.hidden = done;
    NSTextField *status = (id)[button.superview viewWithTag:100];
    status.hidden = !done;
    button.accessibilityLabel = [NSString stringWithFormat:@"%@ %@",done ? @"Allowed" : @"Allow",accessName((int)button.tag)];
    button.enabled = !done && enabled;
    button.layer.backgroundColor = (enabled ? ruby() : ink(0x393538)).CGColor;
    button.layer.borderWidth = 0;
    button.alphaValue = enabled ? 1 : 0.52;
    button.attributedTitle = [[NSAttributedString alloc] initWithString:button.title
        attributes:@{NSForegroundColorAttributeName:NSColor.whiteColor,NSFontAttributeName:[NSFont systemFontOfSize:13 weight:NSFontWeightSemibold]}];
}
- (void)refresh:(int)bits {
    if (bits == _desktop && !((bits & _guiding) || (bits & _dropped))) return;
    _desktop = bits;
    [self updateRow:_access granted:bits & DesktopAX enabled:!_moveRequired];
    [self updateRow:_record granted:(bits & DesktopScreen) != 0 enabled:!_moveRequired && (bits & DesktopAX)];
    _next.enabled = bits == DesktopReady;
    _next.alphaValue = _next.enabled ? 1 : 0.42;
    _next.layer.backgroundColor = (_next.enabled ? ruby() : ink(0x302C30)).CGColor;
    _instructions.stringValue = _moveRequired && !_next.enabled
        ? @"Move BloodDrive to Applications, then reopen it there."
        : @"Allow both in System Settings to use your Mac with BloodDrive.";
    if (_dropped & bits) {
        _dropped = 0;
        _feedback.stringValue = @"";
        if (settingsInFront()) [self returnToSetup];
    }
    if (_guiding & bits) [self closeGuideReturning:settingsInFront()];
    else if (_guiding == DesktopScreen && !(bits & DesktopAX)) [self closeGuideReturning:NO];
}

- (NSButton *)row:(int)kind y:(CGFloat)y {
    BOOL ax = kind == DesktopAX;
    BDSetupView *card = [[BDSetupView alloc] initWithFrame:NSMakeRect(50,y,500,81)];
    surface(card,ink(0x242024),25);
    [_root addSubview:card];
    if (ax) {
        NSImageView *badge = icon(card,glyph(@"accessibility",42,NSColor.whiteColor),NSMakeRect(13,13,55,55));
        surface(badge,ruby(),27.5);
        badge.imageScaling = NSImageScaleProportionallyDown;
    } else {
        icon(card,glyph(@"viewfinder",43,ink(0xC7BFC5)),NSMakeRect(17,17,47,47));
        icon(card,glyph(@"camera.fill",20,ink(0xE4DDE1)),NSMakeRect(28,28,25,25));
    }
    caption(card,accessName(kind),NSMakeRect(84,20,318,22),16,NSFontWeightSemibold).alignment = NSTextAlignmentLeft;
    caption(card,ax ? @"Let BloodDrive click and type when you ask." :
        @"Let BloodDrive see your screen while it is working.",
        NSMakeRect(84,44,328,22),13,NSFontWeightMedium).alignment = NSTextAlignmentLeft;
    NSTextField *done = caption(card,@"Done ✓",NSMakeRect(406,31,80,22),13,NSFontWeightSemibold);
    done.textColor = ink(0xFBF7F9);
    done.accessibilityLabel = [accessName(kind) stringByAppendingString:@" allowed"];
    done.tag = 100;
    NSButton *b = pill(card,@"Allow",NSMakeRect(418,28,64,25),self,@selector(allow:));
    b.tag = kind;
    return b;
}

- (void)accessPage {
    NSImage *gear = [[NSImage alloc] initWithContentsOfFile:
        @"/System/Applications/System Settings.app/Contents/Resources/SystemSettings.icns"];
    if (!gear) gear = glyph(@"gearshape.fill",55,ink(0xC8C5CA));
    icon(_root,gear,NSMakeRect(265,39,70,70));
    caption(_root,@"BloodDrive works with macOS",NSMakeRect(24,116,552,36),26,NSFontWeightBold);
    _instructions = caption(_root,@"",NSMakeRect(20,154,560,24),14,NSFontWeightMedium);
    _access = [self row:DesktopAX y:206];
    _record = [self row:DesktopScreen y:300];
    _feedback = caption(_root,@"",NSMakeRect(30,400,540,36),13,NSFontWeightRegular);
    caption(_root,@"BloodDrive can click and type across apps. Shared screens can include other windows, messages and notifications.",
        NSMakeRect(85,449,430,38),13,NSFontWeightMedium);
    NSButton *learn = [NSButton buttonWithTitle:@"Learn more" target:self action:@selector(learn:)];
    learn.frame = NSMakeRect(235,481,130,23);
    learn.bordered = NO;
    learn.attributedTitle = [[NSAttributedString alloc] initWithString:@"Learn more"
        attributes:@{NSForegroundColorAttributeName:ink(0xFF677D),NSFontAttributeName:[NSFont systemFontOfSize:13 weight:NSFontWeightMedium]}];
    [_root addSubview:learn];
    _next = pill(_root,@"Continue",NSMakeRect(509,560,79,28),self,@selector(advance:));
    _next.keyEquivalent = @"\r";
    _desktop = -1;
    _moveRequired = needsInstall(NSBundle.mainBundle.bundlePath,NSHomeDirectory());
    [self refresh:desktopBits()];
}
- (void)learn:(id)sender {
    _feedback.stringValue = @"Screenshots go to your selected planner only when you approve sharing. You can revoke access in System Settings → Privacy & Security.";
}

- (void)returnToSetup {
    if (!_ended && NSApp.modalWindow == _panel && _page == AccessPage) {
        [NSApp activate];
        [_panel makeKeyAndOrderFront:nil];
    }
}
- (void)closeGuideReturning:(BOOL)reveal {
    if (!_helper) return;
    [NSWorkspace.sharedWorkspace.notificationCenter removeObserver:self
        name:NSWorkspaceDidActivateApplicationNotification object:nil];
    [_helper orderOut:nil];
    _helper = nil;
    _guiding = 0;
    _settingsWindow = 0;
    _settingsTitle = nil;
    _settingsBounds = NSZeroRect;
    if (reveal) [self returnToSetup];
}
- (void)dismissGuide:(id)sender {
    [self closeGuideReturning:YES];
}
- (void)activated:(NSNotification *)note {
    NSRunningApplication *app = note.userInfo[NSWorkspaceApplicationKey];
    if (_settingsWindow && ![app.bundleIdentifier isEqual:@"com.apple.systempreferences"])
        [self closeGuideReturning:NO];
}
- (void)dragEnded:(BDAppDrag *)source at:(NSPoint)point operation:(NSDragOperation)operation {
    if (!_helper || source.window != _helper || _ended) return;
    // A duplicate entry can reject a drop. Leave a cancelled drag retryable.
    if (operation == NSDragOperationNone &&
        (!NSPointInRect(point,_settingsBounds) || NSPointInRect(point,_helper.frame))) return;
    _dropped = _guiding;
    [self closeGuideReturning:NO];
    _feedback.stringValue = _dropped == DesktopScreen
        ? @"Turn on BloodDrive in Screen Recording. If macOS asks, choose Quit & Reopen."
        : @"Check that BloodDrive is on in Accessibility. If an older entry is already on, remove it and add this copy.";
    // A completed drag is never proof of permission.
    [self refresh:desktopBits()];
}

- (void)positionGuide {
    if (!_helper) return;
    CGWindowID window = 0;
    NSString *title = nil;
    NSRect settings = settingsFrame(&window,&title);
    if (!window || NSIsEmptyRect(settings)) {
        // Wait briefly for the deep link. Never invent a window on the desktop.
        if (_settingsWindow || CACurrentMediaTime()-_opened > 3) [self closeGuideReturning:NO];
        return;
    }
    if ((_settingsWindow && window != _settingsWindow) ||
        (_settingsTitle.length && title.length && ![title isEqual:_settingsTitle])) {
        [self closeGuideReturning:NO];
        return;
    }
    _settingsWindow = window;
    _settingsBounds = settings;
    // Allow Settings to finish navigating away from the previous pane.
    if (title.length && CACurrentMediaTime()-_opened > 0.5) _settingsTitle = title;
    NSRect safe = NSZeroRect;
    CGFloat overlap = 0;
    for (NSScreen *screen in NSScreen.screens) {
        NSRect visible = NSIntersectionRect(settings,screen.visibleFrame);
        CGFloat area = NSWidth(visible)*NSHeight(visible);
        if (area > overlap) {
            safe = screen.visibleFrame;
            overlap = area;
        }
    }
    if (!overlap) { [self closeGuideReturning:NO]; return; }
    NSRect dest = helperFrame(settings,safe);
    if (!_helper.visible) {
        BOOL animate = !reduced();
        _helper.alphaValue = animate ? 0.0 : 1;
        NSRect source = dest;
        if (animate) {
            NSButton *origin = _guiding == DesktopAX ? _access : _record;
            NSRect cell = [_panel convertRectToScreen:[origin convertRect:origin.bounds toView:nil]];
            source.origin.y = NSMidY(cell)-NSHeight(source)/2;
            source.origin.x = NSMidX(cell)-NSWidth(source)/2;
            if (!NSContainsRect(safe,source)) source = NSOffsetRect(dest,0,100);
        }
        [_helper setFrame:source display:YES];
        [_helper orderFrontRegardless];
        [NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) {
            context.duration = animate ? 0.39 : 0;
            context.timingFunction = [CAMediaTimingFunction functionWithControlPoints:0.16 :0.83 :0.24 :1.0];
            [self.helper.animator setFrame:dest display:YES];
            self.helper.animator.alphaValue = 1;
        } completionHandler:nil];
        _opened = CACurrentMediaTime();
    } else if (CACurrentMediaTime()-_opened > 0.42 && !NSEqualRects(_helper.frame,dest)) {
        [_helper setFrame:dest display:YES];
    }
}

- (void)allow:(NSButton *)sender {
    if (_helper || !sender.enabled || (sender != _access && sender != _record)) return;
    [self refresh:desktopBits()];
    if (!sender.enabled) return;
    BOOL ax = sender == _access;
    if (!openPane(ax ? @"Accessibility" : @"ScreenCapture")) {
        _feedback.stringValue = @"Open Privacy & Security in System Settings.";
        return;
    }
    _feedback.stringValue = @"";
    _dropped = 0;
    _guiding = sender.tag;
    _opened = CACurrentMediaTime();
    _helper = [[NSPanel alloc] initWithContentRect:NSMakeRect(0,0,530,110)
        styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
        backing:NSBackingStoreBuffered defer:NO];
    _helper.title = @"BloodDrive access";
    _helper.worksWhenModal = YES;
    _helper.hidesOnDeactivate = NO;
    _helper.opaque = NO;
    _helper.backgroundColor = NSColor.clearColor;
    _helper.hasShadow = YES;
    _helper.releasedWhenClosed = NO;
    _helper.level = NSFloatingWindowLevel;
    _helper.collectionBehavior = NSWindowCollectionBehaviorFullScreenAuxiliary;
    _helper.appearance = _panel.appearance;
    BDSetupView *guide = [[BDSetupView alloc] initWithFrame:NSMakeRect(0,0,530,110)];
    surface(guide,ink(0x221E22),18);
    _helper.contentView = guide;
    backButton(guide,NSMakeRect(15,54,30,30),self,@selector(dismissGuide:));
    NSString *tip = [NSString stringWithFormat:@"Drag BloodDrive to the list above to allow %@",accessName((int)_guiding)];
    NSTextField *label = caption(guide,tip,NSMakeRect(95,19,427,22),13,NSFontWeightMedium);
    label.alignment = NSTextAlignmentLeft;
    label.textColor = ink(0xEBE5E9);
    label.autoresizingMask = NSViewWidthSizable;
    NSImageView *arrow = icon(guide,glyph(@"arrow.up",24,ink(0xFF4766)),NSMakeRect(67,10,25,28));
    arrow.wantsLayer = YES;
    if (!reduced()) {
        CABasicAnimation *rise = [CABasicAnimation animationWithKeyPath:@"transform.translation.y"];
        rise.fromValue = @(-2);
        rise.toValue = @(4);
        rise.duration = 0.52;
        rise.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
        rise.autoreverses = YES;
        rise.repeatCount = HUGE_VALF;
        [arrow.layer addAnimation:rise forKey:@"point"];
    }
    BDAppDrag *item = [[BDAppDrag alloc] initWithFrame:NSMakeRect(61,48,459,42)];
    __weak BDSetup *weak = self;
    item.finished = ^(BDAppDrag *source, NSPoint point, NSDragOperation operation) {
        [weak dragEnded:source at:point operation:operation];
    };
    item.autoresizingMask = NSViewWidthSizable;
    item.accessibilityElement = YES;
    item.accessibilityRole = NSAccessibilityGroupRole;
    item.accessibilityLabel = tip;
    surface(item,ink(0x211D20),8);
    icon(item,NSApp.applicationIconImage,NSMakeRect(4,5,32,32));
    caption(item,@"BloodDrive",NSMakeRect(40,11,200,24),14,NSFontWeightMedium).alignment = NSTextAlignmentLeft;
    [guide addSubview:item];
    [NSWorkspace.sharedWorkspace.notificationCenter addObserver:self selector:@selector(activated:)
        name:NSWorkspaceDidActivateApplicationNotification object:nil];
    // The setup window remains behind System Settings. The nonactivating
    // panel stays draggable even before this process has Accessibility.
    [self positionGuide];
}

- (void)tutorial:(BOOL)voice {
    _art = [[BDSetupArt alloc] initWithFrame:NSMakeRect(0,0,600,395)];
    _art.clipsToBounds = YES;
    _art.voice = voice;
    _art.began = CACurrentMediaTime();
    _art.still = reduced();
    _art.shortcut = bd_shortcut_name();
    [_root addSubview:_art];
    if (!voice) {
        NSString *key = _art.shortcut;
        NSString *title = key ? [NSString stringWithFormat:@"Press %@ to start BloodDrive",key] : @"Open BloodDrive from the menu bar";
        NSTextField *headline = caption(_root,title,NSMakeRect(20,449,560,35),22,NSFontWeightMedium);
        if (key) {
            NSMutableAttributedString *value = [headline.attributedStringValue mutableCopy];
            [value addAttribute:NSForegroundColorAttributeName value:ink(0xFF526B) range:[title rangeOfString:key]];
            headline.attributedStringValue = value;
        } else {
            _next = pill(_root,@"Continue",NSMakeRect(509,560,79,28),self,@selector(advance:));
            _next.keyEquivalent = @"\r";
        }
        caption(_root,key ? @"Use this shortcut anywhere to show or hide the bar." :
            @"The keyboard shortcut is in use by another app.",NSMakeRect(30,490,540,27),14,NSFontWeightRegular);
        return;
    }
    // A real mic target, visually aligned with the arrow. No audio capture,
    // permission request or network setup is performed while showing this page.
    _mic = pill(_root,@"Start voice",NSMakeRect(275,77,66,66),self,@selector(speak:));
    _mic.image = glyph(@"mic.fill",29,NSColor.whiteColor);
    _mic.imagePosition = NSImageOnly;
    _mic.layer.backgroundColor = ruby().CGColor;
    _mic.layer.shadowColor = NSColor.blackColor.CGColor;
    _mic.layer.shadowOpacity = 0.34;
    _mic.layer.shadowRadius = 12;
    _mic.layer.shadowOffset = NSMakeSize(0,-4);
    NSString *title = @"Click  ●  to use BloodDrive with voice";
    NSTextField *header = caption(_root,title,NSMakeRect(20,429,560,40),21,NSFontWeightMedium);
    NSMutableAttributedString *text = [header.attributedStringValue mutableCopy];
    NSTextAttachment *mic = [NSTextAttachment new];
    mic.image = glyph(@"mic",16,NSColor.whiteColor);
    mic.bounds = NSMakeRect(0,-3,16,20);
    [text replaceCharactersInRange:[title rangeOfString:@"●"] withAttributedString:
        [NSAttributedString attributedStringWithAttachment:mic]];
    header.attributedStringValue = text;
    NSString *note = @"When your mic is on, BloodDrive sends audio to OpenAI.\nThis can include conversations nearby.";
    if (bd_voice_provider() == BDVoiceAzure)
        note = @"When your mic is on, BloodDrive sends audio to Azure OpenAI.\nThis can include conversations nearby.";
    if (bd_voice_provider() == BDVoiceApple)
        note = @"Your Mac transcribes speech locally. Your planner can receive\nyour request, including nearby speech.";
    if (bd_voice_provider() == BDVoiceOpenAI && !bd_voice_endpoint())
        note = [note stringByAppendingString:@"\nAdd a voice API key in Settings to connect."];
    _feedback = caption(_root,note,NSMakeRect(35,474,530,65),13,NSFontWeightRegular);
    _mic.accessibilityHelp = note;
    _next = pill(_root,@"Continue without voice",NSMakeRect(411,560,177,28),self,@selector(advance:));
    _next.keyEquivalent = @"\r";
}

- (void)speak:(NSButton *)sender {
    if (_waiting || _ended || sender != _mic || _page != VoicePage || NSApp.modalWindow != _panel) return;
    AVAuthorizationStatus access = [AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeAudio];
    if (access == AVAuthorizationStatusDenied || access == AVAuthorizationStatusRestricted) {
        _feedback.stringValue = @"Microphone access is off. Allow microphone access to use voice.";
        if (access == AVAuthorizationStatusDenied) openPane(@"Microphone");
        return;
    }
    _waiting = YES;
    _mic.enabled = NO;
    __weak BDSetup *weak = self;
    [BDRealtimeAudio authorize:^(BOOL granted) {
        BDSetup *owner = weak;
        if (!owner || owner.ended || !owner.waiting || owner.page != VoicePage ||
            owner.mic != sender || NSApp.modalWindow != owner.panel) return;
        owner.waiting = NO;
        owner.mic.enabled = YES;
        if (granted) [NSApp stopModalWithCode:2];
        else owner.feedback.stringValue = @"Microphone access is off. Allow microphone access to use voice.";
    }];
}

- (void)advance:(id)sender {
    if (_page == AccessPage) {
        [self refresh:desktopBits()];
        if (_desktop != DesktopReady) return;
    }
    _waiting = NO;
    [NSApp stopModalWithCode:1];
}
- (void)back:(id)sender {
    _waiting = NO;
    [NSApp stopModalWithCode:-1];
}
- (BOOL)windowShouldClose:(NSWindow *)sender {
    _waiting = NO;
    [NSApp abortModal];
    return NO;
}
- (void)loadPage:(NSInteger)page {
    [self closeGuideReturning:NO];
    _dropped = 0;
    _page = page;
    _art = nil;
    _mic = _next = _access = _record = nil;
    _feedback = _instructions = nil;
    _root = [[BDSetupView alloc] initWithFrame:NSMakeRect(0,0,600,600)];
    _root.wantsLayer = YES;
    _root.layer.backgroundColor = _panel.backgroundColor.CGColor;
    _root.layer.cornerRadius = 15;
    _root.layer.masksToBounds = YES;
    if (page == AccessPage) [self accessPage];
    else {
        [self tutorial:page == VoicePage];
        backButton(_root,NSMakeRect(12,560,28,28),self,@selector(back:));
    }
    if (_panel.visible && !reduced()) {
        CATransition *transition = [CATransition animation];
        transition.type = kCATransitionFade;
        transition.duration = 0.20;
        [_panel.contentView.superview.layer addAnimation:transition forKey:@"step"];
    }
    _panel.contentView = _root;
    _panel.identifier = page == AccessPage ? @"BloodDrive.Setup.Access" :
        page == ShortcutPage ? @"BloodDrive.Setup.Shortcut" : @"BloodDrive.Setup.Voice";
    _panel.initialFirstResponder = page == AccessPage ? (_access.enabled ? _access : _record.enabled ? _record : _next) : nil;
}
- (int)present:(int)page {
    [self loadPage:page];
    [NSApp activate];
    __weak BDSetup *weak = self;
    NSTimeInterval interval = page == AccessPage ? 0.24 : 1.0/30;
    if (page == AccessPage || !_art.still) {
        _timer = [NSTimer timerWithTimeInterval:interval repeats:YES block:^(NSTimer *clock) {
            BDSetup *owner = weak;
            if (!owner || owner.ended || owner.timer != clock) return;
            if (owner.page == AccessPage) {
                [owner refresh:desktopBits()];
                if (owner.helper) [owner positionGuide];
            } else owner.art.needsDisplay = YES;
        }];
        [NSRunLoop.mainRunLoop addTimer:_timer forMode:NSRunLoopCommonModes];
    }
    NSModalResponse result = [NSApp runModalForWindow:_panel];
    [_timer invalidate];
    _timer = nil;
    _waiting = NO;
    if (result == -1 || result == 1 || result == 2) return (int)result;
    return 0;
}
- (void)end {
    _ended = YES;
    _waiting = NO;
    [_timer invalidate];
    [self closeGuideReturning:NO];
    _panel.delegate = nil;
    [_panel orderOut:nil];
    [_panel close];
}
@end

static BDSetup *activeSetup;
int32_t bd_setup_start(void) {
    if (![NSUserDefaults.standardUserDefaults boolForKey:completedKey]) return 2;
    return desktopBits() == DesktopReady ? 1 : 3;
}
int32_t bd_setup(int32_t page) {
    @autoreleasepool {
        if (!NSThread.isMainThread || !NSApp || NSApp.modalWindow) return 0;
        if (page >= AccessPage && page <= VoicePage) {
            if (!activeSetup) activeSetup = [BDSetup new];
            return [activeSetup present:page];
        }
        if (page == FinishSetup && activeSetup) {
            if (desktopBits() != DesktopReady) return -1;
            [NSUserDefaults.standardUserDefaults setBool:YES forKey:completedKey];
        }
        [activeSetup end];
        activeSetup = nil;
        return page == FinishSetup ? 1 : 0;
    }
}
