#import "Drive.h"
#import <ImageIO/ImageIO.h>
#import <ScreenCaptureKit/ScreenCaptureKit.h>
#include <math.h>
#include <unistd.h>

// Blood calls these functions on the main thread. Only an explicitly approved
// request may start a still. Never ask macOS for a grant from this boundary.
enum { Idle = 0, Busy = 1, Ready = 2, Failed = -1, Denied = -2, InProgress = -3,
       DisplayChanged = -4, MaxPixels = 1440 };
static uint64_t generation;
static CGDirectDisplayID target;
static int32_t state;
static NSData *encoded;

static int32_t resetStill(int32_t next) {
    ++generation;
    target = kCGNullDirectDisplay;
    encoded = nil;
    state = next;
    return state;
}

void bd_still_cancel(void) { resetStill(Idle); }

int32_t bd_still_state(void) {
    if (state == Busy || state == Ready) {
        if (!target || bd_display_id() != target || !CGDisplayIsActive(target))
            return resetStill(DisplayChanged);
        if (state == Ready && !CGPreflightScreenCaptureAccess()) return resetStill(Denied);
    }
    return state;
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
            CGImageRelease(retained);
            dispatch_async(dispatch_get_main_queue(), ^{
                if (!pending(ticket, nil)) return;
                if (!result.length || result.length > INT32_MAX) { resetStill(Failed); return; }
                encoded = result;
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
