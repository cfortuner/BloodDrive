#import "Drive.h"
#import <ImageIO/ImageIO.h>
#import <ScreenCaptureKit/ScreenCaptureKit.h>
#import <CoreMedia/CoreMedia.h>
#import <CoreVideo/CoreVideo.h>
#include <mach/mach_time.h>
#include <math.h>
#include <unistd.h>

// Blood authorizes each observation session. Capture and sample state are
// confined to the main queue. This boundary never requests a macOS grant.
enum { Idle = 0, Busy = 1, Ready = 2, Failed = -1, Denied = -2, InProgress = -3,
       DisplayChanged = -4, MaxPixels = 1440, ThumbWidth = 128, ThumbHeight = 72,
       ObservePixels = 160, ObserveFPS = 10 };
static uint64_t generation;
static CGDirectDisplayID target;
static int32_t state;
static NSData *encoded;
static NSMutableData *thumbnail, *reference;
// References and the optional preview both belong to a single display.
static CGDirectDisplayID contextDisplay;

// The stream and the requested sample have separate lifetimes. In particular,
// skipping an unchanged thumbnail must not tear down the feed or its baseline.
@interface BDScreenFeed : NSObject <SCStreamOutput, SCStreamDelegate>
@property CGDirectDisplayID display;
@property(nonatomic, strong) SCStream *stream;
@property(nonatomic, strong) SCContentFilter *filter;
@property(nonatomic, strong) SCStreamConfiguration *config;
@property(nonatomic, strong) id latest;
@property(nonatomic, copy) NSString *reportedBundle;
@property(nonatomic, copy) NSSet<NSRunningApplication *> *siblings;
@property(nonatomic, copy) NSSet<NSNumber *> *excludedPIDs;
@property uint64_t displayTime, waiting;
@property BOOL started, observing;
@end

// Local observation and continuous sharing are mutually exclusive. Only live
// can supply samples to the still API. Explicit standalone stills are independent.
@interface BDChangeFeed : BDScreenFeed
@property(nonatomic, strong) NSMutableData *fingerprint;
@property int32_t revision;
@property BOOL measuring;
@end
@implementation BDChangeFeed
@end
static char runningAppsContext;
static BDScreenFeed *live;
static BDChangeFeed *local;
static BOOL observationArmed;
static int32_t lastRevision;
static int32_t liveFailure;
static void closeFeed(int32_t result);
static BOOL checkFeed(BDScreenFeed *source);
static void sampleFeed(BDScreenFeed *source);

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
    live.waiting = 0;
    target = kCGNullDirectDisplay;
    encoded = nil;
    [thumbnail resetBytesInRange:NSMakeRange(0, thumbnail.length)];
    thumbnail = nil;
    state = next;
    if (next == DisplayChanged || next == Denied) bd_still_forget();
    return state;
}

void bd_still_cancel(void) {
    resetStill(liveFailure);
    if (contextDisplay && (contextDisplay != bd_display_id() || !CGDisplayIsActive(contextDisplay)))
        bd_still_forget();
}

int32_t bd_still_state(void) {
    if (liveFailure) return liveFailure;
    if (state == Busy || state == Ready) {
        if (live) {
            // Blood polls on every UI tick. Check the TCC grant on output,
            // sample submission, completion and the watchdog, never at 60 Hz.
            if (state == Ready || target != bd_display_id()) checkFeed(live);
            return state;
        }
        if (!target || bd_display_id() != target || !CGDisplayIsActive(target))
            return resetStill(DisplayChanged);
        if (state == Ready && !CGPreflightScreenCaptureAccess()) return resetStill(Denied);
    }
    return state;
}

static int32_t changedSamples(NSData *current, NSData *baseline) {
    const uint8_t *now = current.bytes, *before = baseline.bytes;
    const NSUInteger count = current.length;
    if (baseline.length != count) return (int32_t)count;
    int32_t changed = 0;
    for (NSUInteger i = 0; i < count; ++i) {
        if (abs(now[i] - before[i]) >= 12) ++changed;
    }
    return changed;
}

// Share of thumbnail samples that changed by at least 12 gray levels, in
// thousandths. A skipped frame never shifts the baseline for the next one.
int32_t bd_still_delta(void) {
    if (bd_still_state() != Ready) return 0;
    if (!reference || contextDisplay != target) return 1000;
    const int count = ThumbWidth * ThumbHeight;
    int32_t changed = changedSamples(thumbnail, reference);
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
    if (!i && bd_still_state() != Ready) return -1;
    return ((const uint8_t *)encoded.bytes)[i];
}

static int32_t captureError(NSError *error) {
    if (![error.domain isEqualToString:SCStreamErrorDomain]) return Failed;
    if (error.code == SCStreamErrorUserDeclined) return Denied;
    if (error.code == SCStreamErrorNoDisplayList || error.code == SCStreamErrorNoCaptureSource)
        return DisplayChanged;
    return Failed;
}

static BOOL matchesBundle(NSString *candidate, NSString *bundle, NSString *reported) {
    return candidate.length &&
        ((bundle.length && [candidate caseInsensitiveCompare:bundle] == NSOrderedSame) ||
         (reported.length && [candidate caseInsensitiveCompare:reported] == NSOrderedSame));
}

// ScreenCaptureKit's exclusion list names the processes that existed at setup.
// Workspace identities also distinguish a newly launched app reusing an old PID.
static NSSet<NSRunningApplication *> *runningSiblings(NSString *reported) {
    NSString *bundle = NSBundle.mainBundle.bundleIdentifier;
    NSMutableSet<NSRunningApplication *> *siblings = [NSMutableSet set];
    for (NSRunningApplication *app in NSWorkspace.sharedWorkspace.runningApplications) {
        if (app.processIdentifier != getpid() && matchesBundle(app.bundleIdentifier, bundle, reported))
            [siblings addObject:app];
    }
    return siblings;
}

static BOOL exclusionsCurrent(BDScreenFeed *source) {
    @autoreleasepool {
        for (NSRunningApplication *app in runningSiblings(source.reportedBundle)) {
            if (![source.siblings containsObject:app]) return NO;
            if (source.excludedPIDs && ![source.excludedPIDs containsObject:@(app.processIdentifier)]) return NO;
        }
        return YES;
    }
}

static BOOL currentFeed(BDScreenFeed *source) {
    return source && (source == live || source == local);
}

// An asynchronous stream failure stays latched until explicit stop. Never fall
// through to a fresh standalone capture on a different screen.
static void closeFeed(int32_t result) {
    BDScreenFeed *old = live ?: local;
    BOOL localOnly = local != nil;
    if (localOnly) {
        [local.fingerprint resetBytesInRange:NSMakeRange(0, local.fingerprint.length)];
        local.fingerprint = nil;
        local.revision = 0;
        local = nil;
    } else {
        live = nil;
        liveFailure = result;
    }
    if (old.observing) {
        [NSWorkspace.sharedWorkspace removeObserver:old forKeyPath:@"runningApplications"
                                           context:&runningAppsContext];
        old.observing = NO;
    }
    old.siblings = nil;
    old.excludedPIDs = nil;
    SCStream *stream = old.stream;
    old.stream = nil;
    old.latest = nil;
    old.filter = nil;
    old.config = nil;
    if (!localOnly) {
        resetStill(result);
        bd_still_forget();
    }
    [stream stopCaptureWithCompletionHandler:nil];
}

void bd_stream_screen_stop(void) {
    if (live || liveFailure) closeFeed(Idle);
}

static BOOL checkFeed(BDScreenFeed *source) {
    if (!currentFeed(source)) return NO;
    if (source.display != bd_display_id() || !CGDisplayIsActive(source.display)) closeFeed(DisplayChanged);
    else if (!CGPreflightScreenCaptureAccess()) closeFeed(Denied);
    else if (!exclusionsCurrent(source)) closeFeed(Failed);
    return currentFeed(source);
}

// Identity is checked before modifying anything, including on late errors.
static BOOL pending(uint64_t ticket, NSError *error) {
    if (ticket != generation || state != Busy) return NO;
    if (live ? !checkFeed(live) : bd_still_state() != Busy) return NO;
    if (!live && !CGPreflightScreenCaptureAccess()) resetStill(Denied);
    else if (!error) return YES;
    else if (live) closeFeed(captureError(error));
    else resetStill(captureError(error));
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

static CGImageRef imageFromSurface(CVPixelBufferRef buffer);

// Both paths share a single sample ticket. Locking and reading the selected
// surface, measuring the thumbnail and JPEG encoding all stay off the UI queue.
static void encodeStill(uint64_t ticket, CGImageRef retained, id surface, NSError *error) {
    if (!pending(ticket, error)) {
        if (retained) CGImageRelease(retained);
        return;
    }
    if (!retained && !surface) { resetStill(Failed); return; }
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        @autoreleasepool {
            CGImageRef image = retained ?: imageFromSurface((__bridge CVPixelBufferRef)surface);
            NSData *result = image ? jpegBytes(image) : nil;
            NSMutableData *sample = image ? grayThumbnail(image) : nil;
            if (image) CGImageRelease(image);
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

// One display/exclusion path for snapshots, continuous frames and static fallbacks.
static int32_t captureSetup(SCShareableContent *content, CGDirectDisplayID screen, BDScreenFeed *source,
                            SCContentFilter **outFilter, SCStreamConfiguration **outConfig) {
    SCDisplay *display = nil;
    for (SCDisplay *d in content.displays) {
        if (d.displayID == screen) { display = d; break; }
    }
    if (display.width <= 0 || display.height <= 0) return DisplayChanged;
    SCRunningApplication *ownApp = nil;
    for (SCRunningApplication *app in content.applications) {
        if (app.processID == getpid()) { ownApp = app; break; }
    }
    // A GUI process and one or more --mcp processes can share this bundle.
    // A sibling alone is never proof that our own windows can be excluded.
    if (!ownApp) return Failed;
    NSString *bundle = NSBundle.mainBundle.bundleIdentifier;
    NSString *reported = ownApp.bundleIdentifier;
    NSMutableArray<SCRunningApplication *> *excluded = [NSMutableArray arrayWithObject:ownApp];
    for (SCRunningApplication *app in content.applications) {
        if (app.processID == ownApp.processID) continue;
        if (matchesBundle(app.bundleIdentifier, bundle, reported)) [excluded addObject:app];
    }
    if (source) {
        NSMutableSet *pids = [NSMutableSet set];
        for (SCRunningApplication *app in excluded) [pids addObject:@(app.processID)];
        source.reportedBundle = reported;
        source.excludedPIDs = pids;
        if (!exclusionsCurrent(source)) return Failed;
    }
    SCContentFilter *filter = [[SCContentFilter alloc] initWithDisplay:display
        excludingApplications:excluded exceptingWindows:@[]];
    if (!filter) return Failed;
    SCStreamConfiguration *config = [SCStreamConfiguration new];
    int cap = source && source == local ? ObservePixels : MaxPixels;
    double scale = fmin(fmax(1, filter.pointPixelScale), (double)cap / MAX(display.width, display.height));
    config.width = MAX(1, lround(display.width * scale));
    config.height = MAX(1, lround(display.height * scale));
    config.showsCursor = config.capturesAudio = config.captureMicrophone = NO;

    *outFilter = filter;
    *outConfig = config;
    return Busy;
}

static void captureStill(uint64_t ticket, SCContentFilter *filter, SCStreamConfiguration *config) {
    [SCScreenshotManager captureImageWithFilter:filter configuration:config
        completionHandler:^(CGImageRef image, NSError *error) {
        // The callback owns image only until it returns.
        CGImageRef retained = image && !error ? CGImageRetain(image) : NULL;
        dispatch_async(dispatch_get_main_queue(), ^{
            encodeStill(ticket, retained, nil, error);
        });
    }];
}

static void takeStill(uint64_t ticket, SCShareableContent *content, NSError *error) {
    if (!pending(ticket, error)) return;
    SCContentFilter *filter = nil;
    SCStreamConfiguration *config = nil;
    int32_t result = content ? captureSetup(content, target, nil, &filter, &config) : Failed;
    if (result != Busy) { resetStill(result); return; }
    captureStill(ticket, filter, config);
}

// Keep one complete surface. Lock only the surface actually requested by
// Blood, then let its data provider release the lock after background encoding.
static void unlockSurface(void *info, const void *data, size_t size) {
    (void)data;
    (void)size;
    CVPixelBufferRef buffer = info;
    CVPixelBufferUnlockBaseAddress(buffer, kCVPixelBufferLock_ReadOnly);
    CVPixelBufferRelease(buffer);
}

static CGImageRef imageFromSurface(CVPixelBufferRef buffer) {
    if (CVPixelBufferLockBaseAddress(buffer, kCVPixelBufferLock_ReadOnly) != kCVReturnSuccess) return NULL;
    size_t w = CVPixelBufferGetWidth(buffer), h = CVPixelBufferGetHeight(buffer);
    size_t row = CVPixelBufferGetBytesPerRow(buffer);
    CVPixelBufferRetain(buffer);
    void *bytes = CVPixelBufferGetBaseAddress(buffer);
    CGDataProviderRef data = bytes ? CGDataProviderCreateWithData(buffer, bytes, row * h, unlockSurface) : NULL;
    if (!data) { unlockSurface(buffer, NULL, 0); return NULL; }
    CGColorSpaceRef rgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGImageRef image = CGImageCreate(w, h, 8, 32, row, rgb,
        kCGBitmapByteOrder32Little | kCGImageAlphaNoneSkipFirst, data, NULL, false, kCGRenderingIntentDefault);
    CGColorSpaceRelease(rgb);
    CGDataProviderRelease(data);
    return image;
}

static BOOL fresh(uint64_t when) {
    uint64_t now = mach_absolute_time();
    mach_timebase_info_data_t base;
    mach_timebase_info(&base);
    return when && when <= now && (now - when) <= (uint64_t)500000000 * base.denom / base.numer;
}

// The compositor already scaled this BGRA surface. Read just its luma, with
// no image encoding, preview, provider buffer or disk representation.
static NSMutableData *localLuma(CVPixelBufferRef buffer) {
    size_t w = CVPixelBufferGetWidth(buffer), h = CVPixelBufferGetHeight(buffer);
    if (!w || !h || w > ObservePixels || h > ObservePixels ||
        CVPixelBufferLockBaseAddress(buffer, kCVPixelBufferLock_ReadOnly) != kCVReturnSuccess) return nil;
    size_t row = CVPixelBufferGetBytesPerRow(buffer);
    const uint8_t *bytes = CVPixelBufferGetBaseAddress(buffer);
    NSMutableData *luma = nil;
    if (bytes && row >= w * 4) {
        luma = [NSMutableData dataWithLength:w * h];
        uint8_t *out = luma.mutableBytes;
        for (size_t y = 0; y < h; ++y) {
            const uint8_t *p = bytes + y * row;
            for (size_t x = 0; x < w; ++x, p += 4)
                *out++ = (29 * p[0] + 150 * p[1] + 77 * p[2] + 128) >> 8;
        }
    }
    CVPixelBufferUnlockBaseAddress(buffer, kCVPixelBufferLock_ReadOnly);
    return luma;
}

// Keep the last significant baseline so slow transitions accumulate. Ignore
// scattered noise below one pixel in a thousand, with a six-pixel minimum.
static void compareLuma(BDChangeFeed *source, NSMutableData *sample, uint64_t when) {
    if (!checkFeed(source)) return;
    if (!sample || lastRevision == INT32_MAX) { closeFeed(Failed); return; }
    if (!fresh(when)) return;
    NSMutableData *previous = source.fingerprint;
    int minimum = MAX(6, ((int)sample.length + 999) / 1000);
    if (previous && changedSamples(sample, previous) < minimum) return;
    source.fingerprint = sample;
    source.revision = ++lastRevision;
    [previous resetBytesInRange:NSMakeRange(0, previous.length)];
}

// One worker and at most one newer pending surface.
static void measureChanges(BDChangeFeed *source) {
    if (source != local || !source.started || source.measuring || !source.latest) return;
    id surface = source.latest;
    uint64_t when = source.displayTime;
    source.latest = nil;
    if (!fresh(when)) return;
    source.measuring = YES;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        @autoreleasepool {
            NSMutableData *sample = localLuma((__bridge CVPixelBufferRef)surface);
            dispatch_async(dispatch_get_main_queue(), ^{
                source.measuring = NO;
                compareLuma(source, sample, when);
                if (source.fingerprint != sample) [sample resetBytesInRange:NSMakeRange(0, sample.length)];
                measureChanges(source);
            });
        }
    });
}

static void sampleFeed(BDScreenFeed *source) {
    uint64_t ticket = source.waiting;
    if (!ticket || !source.started || live != source || ticket != generation) return;
    if (source.latest && fresh(source.displayTime)) {
        source.waiting = 0;
        encodeStill(ticket, NULL, source.latest, nil);
        source.latest = nil;
        return;
    }
    source.latest = nil;
    // ScreenCaptureKit can report idle indefinitely for a static desktop.
    // Give a changing desktop two frame intervals, then request a fresh image
    // through the identical exclusion filter. Never promote an old frame.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 700 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        if (source != live || ticket != source.waiting || !pending(ticket, nil)) return;
        source.waiting = 0;
        captureStill(ticket, source.filter, source.config);
    });
}

@implementation BDScreenFeed
- (void)observeValueForKeyPath:(NSString *)path ofObject:(id)object
                        change:(NSDictionary *)change context:(void *)context {
    if (context != &runningAppsContext) {
        [super observeValueForKeyPath:path ofObject:object change:change context:context];
        return;
    }
    // NSWorkspace updates this property on the main run loop, including for
    // accessory apps. Invalidate before any pending sample can be published.
    if (currentFeed(self) && !exclusionsCurrent(self)) closeFeed(Failed);
}

- (void)stream:(SCStream *)sender didOutputSampleBuffer:(CMSampleBufferRef)sample
       ofType:(SCStreamOutputType)type {
    if (sender != self.stream || type != SCStreamOutputTypeScreen || !checkFeed(self)) return;
    CFArrayRef array = sample && CMSampleBufferIsValid(sample)
        ? CMSampleBufferGetSampleAttachmentsArray(sample, false) : NULL;
    NSDictionary *info = array && CFArrayGetCount(array) ? (__bridge NSDictionary *)CFArrayGetValueAtIndex(array, 0) : nil;
    NSNumber *status = info[SCStreamFrameInfoStatus];
    if (!status) { self.latest = nil; return; }
    switch (status.integerValue) {
        case SCFrameStatusIdle: return;
        case SCFrameStatusBlank:
        case SCFrameStatusSuspended:
        case SCFrameStatusStopped: closeFeed(DisplayChanged); return;
        case SCFrameStatusComplete: break;
        default: self.latest = nil; return;
    }
    CVPixelBufferRef surface = CMSampleBufferGetImageBuffer(sample);
    uint64_t when = [info[SCStreamFrameInfoDisplayTime] unsignedLongLongValue];
    if (!surface || !when) { self.latest = nil; return; }
    if (!fresh(when) || when <= self.displayTime) return;
    if (CVPixelBufferGetPixelFormatType(surface) != kCVPixelFormatType_32BGRA ||
        CVPixelBufferGetWidth(surface) != self.config.width ||
        CVPixelBufferGetHeight(surface) != self.config.height) {
        closeFeed(DisplayChanged);
        return;
    }
    self.displayTime = when;
    self.latest = (__bridge id)surface;
    if (self == local) measureChanges(local);
    else if (self.waiting) sampleFeed(self);
}

- (void)stream:(SCStream *)sender didStopWithError:(NSError *)error {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (currentFeed(self) && sender == self.stream) closeFeed(captureError(error));
    });
}
@end

static void monitorFeed(BDScreenFeed *source) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        if (!checkFeed(source)) return;
        if (source.latest && !fresh(source.displayTime)) source.latest = nil;
        monitorFeed(source);
    });
}

static void startFeed(BDScreenFeed *source, SCShareableContent *content, NSError *error) {
    if (!checkFeed(source)) return;
    if (error || !content) { closeFeed(captureError(error)); return; }
    SCContentFilter *filter = nil;
    SCStreamConfiguration *config = nil;
    int32_t result = captureSetup(content, source.display, source, &filter, &config);
    if (result != Busy) { closeFeed(result); return; }
    // Some display aspect ratios round to odd dimensions. Keep the configured
    // raster and the IOSurface dimensions identical on those screens too.
    config.width = MAX(2, (config.width / 2) * 2);
    config.height = MAX(2, (config.height / 2) * 2);
    config.queueDepth = 3;
    config.pixelFormat = kCVPixelFormatType_32BGRA;
    config.colorSpaceName = kCGColorSpaceSRGB;
    config.minimumFrameInterval = CMTimeMake(1, source == local ? ObserveFPS : 3);
    source.filter = filter;
    source.config = config;
    SCStream *stream = [[SCStream alloc] initWithFilter:filter configuration:config delegate:source];
    source.stream = stream;
    NSError *failure = nil;
    if (![stream addStreamOutput:source type:SCStreamOutputTypeScreen
              sampleHandlerQueue:dispatch_get_main_queue() error:&failure]) {
        closeFeed(captureError(failure));
        return;
    }
    source.displayTime = mach_absolute_time();
    [stream startCaptureWithCompletionHandler:^(NSError *problem) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!currentFeed(source)) {
                if (!problem) [stream stopCaptureWithCompletionHandler:nil];
                return;
            }
            if (!checkFeed(source)) return;
            if (problem) { closeFeed(captureError(problem)); return; }
            source.started = YES;
            if (source == local) measureChanges(local);
            else if (source.waiting) sampleFeed(source);
        });
    }];
}

static void openFeed(BDScreenFeed *source, CGDirectDisplayID display) {
    source.display = display;
    source.siblings = runningSiblings(nil);
    [NSWorkspace.sharedWorkspace addObserver:source forKeyPath:@"runningApplications"
                                    options:0 context:&runningAppsContext];
    source.observing = YES;
    monitorFeed(source);
    [SCShareableContent getShareableContentExcludingDesktopWindows:NO onScreenWindowsOnly:NO
        completionHandler:^(SCShareableContent *content, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{ startFeed(source, content, error); });
    }];
}

// Blood owns the control grant. A failure remains unavailable until explicitly
// disarmed. TCC is checked at startup, on frames and by the idle watchdog,
// never by each UI tick. The only value returned to Blood is a revision.
int32_t bd_observe(int32_t armed) {
    @autoreleasepool {
        if (armed != 1) {
            if (local) closeFeed(Idle);
            observationArmed = NO;
            return 0;
        }
        if (!observationArmed) {
            observationArmed = YES;
            if (live || liveFailure || !CGPreflightScreenCaptureAccess()) return 0;
            CGDirectDisplayID display = bd_display_id();
            if (!display || !CGDisplayIsActive(display)) return 0;
            local = [BDChangeFeed new];
            openFeed(local, display);
        }
        if (local && local.display != bd_display_id()) closeFeed(DisplayChanged);
        return local.revision;
    }
}

int32_t bd_stream_screen_start(void) {
    @autoreleasepool {
        if (live || local || state == Busy) return InProgress;
        bd_stream_screen_stop();
        bd_still_cancel();
        bd_still_forget();
        if (!CGPreflightScreenCaptureAccess()) return resetStill(Denied);
        CGDirectDisplayID display = bd_display_id();
        if (!display || !CGDisplayIsActive(display)) return resetStill(DisplayChanged);
        live = [BDScreenFeed new];
        openFeed(live, display);
        return Busy;
    }
}

int32_t bd_still_start(void) {
    @autoreleasepool {
        if (state == Busy) return InProgress;
        if (liveFailure) return liveFailure;
        if (live && !checkFeed(live)) return liveFailure;
        bd_still_cancel();
        if (!live && !CGPreflightScreenCaptureAccess()) return resetStill(Denied);
        target = bd_display_id();
        if (!target || !CGDisplayIsActive(target)) return resetStill(DisplayChanged);
        state = Busy;
        uint64_t ticket = generation;
        if (live) {
            live.waiting = ticket;
            sampleFeed(live);
            return state;
        }
        [SCShareableContent getShareableContentExcludingDesktopWindows:NO onScreenWindowsOnly:NO
            completionHandler:^(SCShareableContent *content, NSError *error) {
            dispatch_async(dispatch_get_main_queue(), ^{
                takeStill(ticket, content, error);
            });
        }];
        return Busy;
    }
}
