#import "Drive.h"
#import <ImageIO/ImageIO.h>
#import <ScreenCaptureKit/ScreenCaptureKit.h>
#include <math.h>
#include <unistd.h>

// Blood calls these functions on the main thread. Only an explicitly approved
// request may start a still. Never ask macOS for a grant from this boundary.
enum { Idle = 0, Busy = 1, Ready = 2, Failed = -1, Denied = -2, InProgress = -3,
       DisplayChanged = -4, MaxPixels = 1440, ThumbWidth = 128, ThumbHeight = 72 };
static uint64_t generation;
static CGDirectDisplayID target;
static int32_t state;
static NSData *encoded;
static NSMutableData *thumbnail, *reference;
// References and the optional preview both belong to a single display.
static CGDirectDisplayID contextDisplay;

// The headless QA target supplies just these two window operations.
#ifndef BD_STILL_HEADLESS
@interface BDStillWindow : NSWindow
@end
static BDStillWindow *preview;

@implementation BDStillWindow
- (void)cancelOperation:(id)sender { (void)sender; [self close]; }
- (BOOL)performKeyEquivalent:(NSEvent *)event {
    if ((event.modifierFlags & NSEventModifierFlagCommand) &&
        [event.charactersIgnoringModifiers.lowercaseString isEqualToString:@"w"]) {
        [self close];
        return YES;
    }
    return [super performKeyEquivalent:event];
}
- (void)close {
    self.contentView = nil;
    [super close];
    if (preview == self) preview = nil;
}
@end

static void closePreview(void) { [preview close]; }

static void showPreview(NSData *jpeg, CGDirectDisplayID display) {
    NSScreen *screen = nil;
    for (NSScreen *s in NSScreen.screens) {
        if ([s.deviceDescription[@"NSScreenNumber"] unsignedIntValue] == display) { screen = s; break; }
    }
    NSImage *image = [[NSImage alloc] initWithData:jpeg];
    if (!screen || !image.isValid) return;
    image.cacheMode = NSImageCacheNever;
    NSRect area = screen.visibleFrame;
    CGFloat scale = MIN(1, MIN(area.size.width * 0.84 / image.size.width,
                                area.size.height * 0.8 / image.size.height));
    NSSize size = NSMakeSize(round(image.size.width * scale), round(image.size.height * scale));
    NSRect rect = NSMakeRect(NSMidX(area) - size.width / 2, NSMidY(area) - size.height / 2,
                             size.width, size.height);
    closePreview();
    preview = [[BDStillWindow alloc] initWithContentRect:rect
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskResizable
        backing:NSBackingStoreBuffered defer:NO];
    preview.title = @"BloodDrive · Local screen preview";
    preview.releasedWhenClosed = NO;
    preview.restorable = NO;
    preview.sharingType = NSWindowSharingNone;
    preview.tabbingMode = NSWindowTabbingModeDisallowed;
    preview.collectionBehavior = NSWindowCollectionBehaviorMoveToActiveSpace |
                                 NSWindowCollectionBehaviorFullScreenAuxiliary;
    preview.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    preview.backgroundColor = NSColor.blackColor;
    NSImageView *view = [[NSImageView alloc] initWithFrame:(NSRect){NSZeroPoint, size}];
    view.imageScaling = NSImageScaleProportionallyUpOrDown;
    view.editable = NO;
    view.allowsCutCopyPaste = NO;
    view.image = image;
    preview.contentView = view;
    [NSApp activate];
    [preview makeKeyAndOrderFront:nil];
}
#endif

void bd_still_forget(void) {
    [reference resetBytesInRange:NSMakeRange(0, reference.length)];
    reference = nil;
    contextDisplay = kCGNullDirectDisplay;
    @autoreleasepool { closePreview(); }
}

static int32_t resetStill(int32_t next) {
    ++generation;
    target = kCGNullDirectDisplay;
    encoded = nil;
    [thumbnail resetBytesInRange:NSMakeRange(0, thumbnail.length)];
    thumbnail = nil;
    state = next;
    if (next == DisplayChanged || next == Denied) bd_still_forget();
    return state;
}

void bd_still_cancel(void) {
    resetStill(Idle);
    if (contextDisplay && (contextDisplay != bd_display_id() || !CGDisplayIsActive(contextDisplay)))
        bd_still_forget();
}

int32_t bd_still_state(void) {
    if (state == Busy || state == Ready) {
        if (!target || bd_display_id() != target || !CGDisplayIsActive(target))
            return resetStill(DisplayChanged);
        if (state == Ready && !CGPreflightScreenCaptureAccess()) return resetStill(Denied);
    }
    return state;
}

// Share of thumbnail samples that changed by at least 12 gray levels, in
// thousandths. A skipped frame never shifts the baseline for the next one.
int32_t bd_still_delta(void) {
    if (bd_still_state() != Ready) return 0;
    if (!reference || contextDisplay != target) return 1000;
    const uint8_t *now = thumbnail.bytes, *before = reference.bytes;
    int32_t changed = 0;
    const int count = ThumbWidth * ThumbHeight;
    for (int i = 0; i < count; ++i) {
        if (abs(now[i] - before[i]) >= 12) ++changed;
    }
    return (changed * 1000 + count / 2) / count;
}

void bd_still_accept(void) {
    if (bd_still_state() != Ready) return;
    [reference resetBytesInRange:NSMakeRange(0, reference.length)];
    reference = [thumbnail mutableCopy];
    contextDisplay = target;
}

void bd_still_preview(void) {
    @autoreleasepool {
        if (bd_still_state() != Ready) return;
        NSData *jpeg = [[NSData alloc] initWithBase64EncodedData:encoded options:0];
        if (jpeg.length) {
            contextDisplay = target;
            showPreview(jpeg, target);
        }
    }
}

int32_t bd_still_length(void) {
    return bd_still_state() == Ready ? (int32_t)encoded.length : 0;
}

int32_t bd_still_byte(int32_t i) {
    if (i < 0 || (NSUInteger)i >= encoded.length) return -1;
    return ((const uint8_t *)encoded.bytes)[i];
}

// Check identity before changing state so a cancelled request cannot invalidate
// its successor, even if a ScreenCaptureKit callback arrives much later.
static BOOL pending(uint64_t ticket, NSError *error) {
    if (ticket != generation || bd_still_state() != Busy) return NO;
    if (!CGPreflightScreenCaptureAccess()) resetStill(Denied);
    else if (!error) return YES;
    else if (![error.domain isEqualToString:SCStreamErrorDomain]) resetStill(Failed);
    else if (error.code == SCStreamErrorUserDeclined) resetStill(Denied);
    else if (error.code == SCStreamErrorNoDisplayList || error.code == SCStreamErrorNoCaptureSource)
        resetStill(DisplayChanged);
    else resetStill(Failed);
    return NO;
}

static NSData *jpegBytes(CGImageRef image) {
    NSMutableData *jpeg = [NSMutableData data];
    CGImageDestinationRef dest = CGImageDestinationCreateWithData(
        (__bridge CFMutableDataRef)jpeg, CFSTR("public.jpeg"), 1, NULL);
    if (!dest) return nil;
    // ImageIO also enlarges images to this size, so cap it at the actual input.
    size_t longest = MAX(CGImageGetWidth(image), CGImageGetHeight(image));
    NSDictionary *options = @{
        (__bridge NSString *)kCGImageDestinationImageMaxPixelSize: @(MIN(longest, MaxPixels)),
        (__bridge NSString *)kCGImageDestinationLossyCompressionQuality: @0.83
    };
    CGImageDestinationAddImage(dest, image, (__bridge CFDictionaryRef)options);
    BOOL ok = CGImageDestinationFinalize(dest);
    CFRelease(dest);
    return ok ? [jpeg base64EncodedDataWithOptions:0] : nil;
}

static NSMutableData *grayThumbnail(CGImageRef image) {
    NSMutableData *bytes = [NSMutableData dataWithLength:ThumbWidth * ThumbHeight];
    CGColorSpaceRef gray = CGColorSpaceCreateDeviceGray();
    CGContextRef context = CGBitmapContextCreate(bytes.mutableBytes, ThumbWidth, ThumbHeight, 8,
                                                  ThumbWidth, gray, kCGImageAlphaNone);
    CGColorSpaceRelease(gray);
    if (!context) return nil;
    CGContextSetInterpolationQuality(context, kCGInterpolationHigh);
    CGContextDrawImage(context, CGRectMake(0, 0, ThumbWidth, ThumbHeight), image);
    CGContextRelease(context);
    return bytes;
}

// Release a late image without encoding, and check again after background work.
static void encodeStill(uint64_t ticket, CGImageRef retained, NSError *error) {
    if (!pending(ticket, error)) {
        if (retained) CGImageRelease(retained);
        return;
    }
    if (!retained) { resetStill(Failed); return; }
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        @autoreleasepool {
            NSData *result = jpegBytes(retained);
            NSMutableData *sample = grayThumbnail(retained);
            CGImageRelease(retained);
            dispatch_async(dispatch_get_main_queue(), ^{
                if (!pending(ticket, nil)) return;
                if (!sample || !result.length || result.length > INT32_MAX) { resetStill(Failed); return; }
                encoded = result;
                thumbnail = sample;
                state = Ready;
            });
        }
    });
}

static void takeStill(uint64_t ticket, SCShareableContent *content, NSError *error) {
    if (!pending(ticket, error)) return;
    if (!content) { resetStill(Failed); return; }
    SCDisplay *display = nil;
    for (SCDisplay *d in content.displays) {
        if (d.displayID == target) { display = d; break; }
    }
    if (display.width <= 0 || display.height <= 0) { resetStill(DisplayChanged); return; }
    SCRunningApplication *ownApp = nil;
    for (SCRunningApplication *app in content.applications) {
        if (app.processID == getpid()) { ownApp = app; break; }
    }
    // A GUI process and one or more --mcp processes can share this bundle.
    // A sibling alone is never proof that our own windows can be excluded.
    if (!ownApp) { resetStill(Failed); return; }
    NSString *bundle = NSBundle.mainBundle.bundleIdentifier;
    NSString *reported = ownApp.bundleIdentifier;
    NSMutableArray<SCRunningApplication *> *excluded = [NSMutableArray arrayWithObject:ownApp];
    for (SCRunningApplication *app in content.applications) {
        if (app.processID == ownApp.processID) continue;
        NSString *candidate = app.bundleIdentifier;
        if (!candidate.length) continue;
        if ((bundle.length && [candidate caseInsensitiveCompare:bundle] == NSOrderedSame) ||
            (reported.length && [candidate caseInsensitiveCompare:reported] == NSOrderedSame))
            [excluded addObject:app];
    }
    SCContentFilter *filter = [[SCContentFilter alloc] initWithDisplay:display
        excludingApplications:excluded exceptingWindows:@[]];
    if (!filter) { resetStill(Failed); return; }
    SCStreamConfiguration *config = [SCStreamConfiguration new];
    double scale = fmin(fmax(1, filter.pointPixelScale), (double)MaxPixels / MAX(display.width, display.height));
    config.width = MAX(1, lround(display.width * scale));
    config.height = MAX(1, lround(display.height * scale));
    config.showsCursor = config.capturesAudio = config.captureMicrophone = NO;

    [SCScreenshotManager captureImageWithFilter:filter configuration:config
        completionHandler:^(CGImageRef image, NSError *error) {
        // The callback owns image only until it returns.
        CGImageRef retained = image && !error ? CGImageRetain(image) : NULL;
        dispatch_async(dispatch_get_main_queue(), ^{
            encodeStill(ticket, retained, error);
        });
    }];
}

int32_t bd_still_start(void) {
    @autoreleasepool {
        if (state == Busy) return InProgress;
        bd_still_cancel();
        if (!CGPreflightScreenCaptureAccess()) return resetStill(Denied);
        target = bd_display_id();
        if (!target || !CGDisplayIsActive(target)) return resetStill(DisplayChanged);
        state = Busy;
        uint64_t ticket = generation;
        [SCShareableContent getShareableContentExcludingDesktopWindows:NO onScreenWindowsOnly:NO
            completionHandler:^(SCShareableContent *content, NSError *error) {
            dispatch_async(dispatch_get_main_queue(), ^{
                takeStill(ticket, content, error);
            });
        }];
        return Busy;
    }
}
