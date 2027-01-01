#import "Drive.h"
#import <ImageIO/ImageIO.h>
#import <ScreenCaptureKit/ScreenCaptureKit.h>
#import <CoreMedia/CoreMedia.h>
#import <CoreVideo/CoreVideo.h>
#ifndef BD_STILL_HEADLESS
#import <Carbon/Carbon.h>
#endif
#include <mach/mach_time.h>
#include <math.h>
#include <unistd.h>

// Blood authorizes each observation session. Capture and sample state are
// confined to the main queue. This boundary never requests a macOS grant.
enum { Idle = 0, Busy = 1, Ready = 2, Failed = -1, Denied = -2, InProgress = -3,
       DisplayChanged = -4, RasterMismatch = -5, InvalidSample = -6, ExclusionError = -7,
       MaxPixels = 1440, ThumbWidth = 128, ThumbHeight = 72,
       ObservePixels = 160, ObserveFPS = 10, MaxBytes = 6 * 1024 * 1024 };
static uint64_t generation;
static CGDirectDisplayID target;
static int32_t state;
static NSMutableData *encoded;
static NSMutableData *thumbnail, *reference;
// Bind both sides of the async capture to the same display configuration.
// A display ID alone survives a resize, a move and a backing-scale change.
typedef struct {
    CGDirectDisplayID display;
    CGRect bounds;
    double scale;
    int32_t provider, providerEpoch;
} BDScope;

typedef struct {
    BDScope scope;
    int32_t serial, localRevision;
    double acquired;
    CGSize pixels;
} BDFrame;

static BDScope grant, request, context;
static BDFrame candidate, accepted;
static int32_t lastFrame, grantFailure;
static double afterMs, grantExpires, requestExpires, requestAfter;
static uint64_t lastAcquisition;
static CFRunLoopTimerRef watchdog;
static void monitorCapture(void);
static int32_t checkCapture(BOOL verifyPermission);
static void clearEvidence(void);
static void cancelSnapshot(void);

#ifndef BD_STILL_HEADLESS
static double displayScale(CGDirectDisplayID display) {
    @autoreleasepool {
        for (NSScreen *s in NSScreen.screens)
            if ([s.deviceDescription[@"NSScreenNumber"] unsignedIntValue] == display)
                return s.backingScaleFactor;
        return 0;
    }
}
#endif

static BDScope displayScope(CGDirectDisplayID display) {
    if (!display || !CGDisplayIsActive(display)) return (BDScope){0};
    CGRect bounds = CGDisplayBounds(display);
    double scale = displayScale(display);
    if (CGRectIsEmpty(bounds) || !isfinite(scale) || scale <= 0) return (BDScope){0};
    return (BDScope){display, bounds, scale, bd_provider(), bd_provider_epoch()};
}

static int32_t scopeStatus(BDScope scope) {
    if (!scope.display || scope.display != bd_display_id() || !CGDisplayIsActive(scope.display) ||
        !CGRectEqualToRect(scope.bounds, CGDisplayBounds(scope.display)) ||
        scope.scale != displayScale(scope.display)) return DisplayChanged;
    if (scope.provider != bd_provider() || scope.providerEpoch != bd_provider_epoch()) return Denied;
    if (IsSecureEventInputEnabled()) return BD_VISIBLE_SECURE_INPUT;
    return Busy;
}

// SCStreamFrameInfoDisplayTime is mach absolute time. Host.now uses the
// same uptime domain in milliseconds, excluding sleep.
static double acquisitionMs(uint64_t when) {
    mach_timebase_info_data_t base;
    mach_timebase_info(&base);
    return (double)when * base.numer / base.denom / 1000000.0;
}

// The stream and the requested sample have separate lifetimes. In particular,
// skipping an unchanged thumbnail must not tear down the feed or its baseline.
@interface BDScreenFeed : NSObject <SCStreamOutput, SCStreamDelegate>
@property CGDirectDisplayID display;
@property BDScope scope;
@property double expires;
@property double heartbeat;
@property BOOL stopped;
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
@property double changedAt;
@property uint64_t measuredTime;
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
    bd_target_pid(); // focus can change while the approved capture is pending
    [NSApp activate];
    [preview makeKeyAndOrderFront:nil];
}
#endif

static void clearEvidence(void) {
    [reference resetBytesInRange:NSMakeRange(0, reference.length)];
    reference = nil;
    context = (BDScope){0};
    accepted = (BDFrame){0};
    @autoreleasepool { closePreview(); }
}

static int32_t resetStill(int32_t next) {
    ++generation;
    cancelSnapshot();
    live.waiting = 0;
    local.waiting = 0;
    target = kCGNullDirectDisplay;
    candidate = (BDFrame){0};
    request = (BDScope){0};
    requestAfter = requestExpires = 0;
    [encoded resetBytesInRange:NSMakeRange(0, encoded.length)];
    encoded = nil;
    [thumbnail resetBytesInRange:NSMakeRange(0, thumbnail.length)];
    thumbnail = nil;
    state = next;
    if (next == DisplayChanged || next == Denied || next == BD_VISIBLE_SECURE_INPUT) clearEvidence();
    return state;
}

void bd_still_cancel(void) {
    resetStill(liveFailure ?: grantFailure);
    if (context.display && scopeStatus(context) != Busy) clearEvidence();
}

int32_t bd_still_state(void) {
    if (liveFailure || grantFailure) return liveFailure ?: grantFailure;
    if (checkCapture(state == Ready) < 0) return state;
    if (live) live.heartbeat = bd_now() + 10000.0;
    if (live && state == Ready) checkFeed(live);
    return state;
}

double bd_frame(int32_t field) {
    if (state < 0 || checkCapture(field == BD_FRAME_ID) != Busy) return 0;
    BDFrame frame = state == Ready ? candidate : accepted;
    if (!frame.serial || frame.acquired <= afterMs) return 0;
    switch (field) {
        case BD_FRAME_ID: return frame.serial;
        case BD_FRAME_ACQUIRED_MS: return frame.acquired;
        case BD_FRAME_DISPLAY: return frame.scope.display;
        case BD_FRAME_PIXEL_WIDTH: case BD_FRAME_CONTENT_WIDTH: return frame.pixels.width;
        case BD_FRAME_PIXEL_HEIGHT: case BD_FRAME_CONTENT_HEIGHT: return frame.pixels.height;
        // Full-display output is scaled to fill the raster. No letterbox.
        case BD_FRAME_CONTENT_X: case BD_FRAME_CONTENT_Y: return 0;
        case BD_FRAME_DISPLAY_X: return frame.scope.bounds.origin.x;
        case BD_FRAME_DISPLAY_Y: return frame.scope.bounds.origin.y;
        case BD_FRAME_DISPLAY_WIDTH: return frame.scope.bounds.size.width;
        case BD_FRAME_DISPLAY_HEIGHT: return frame.scope.bounds.size.height;
        case BD_FRAME_SCALE: return frame.scope.scale;
        default: return 0;
    }
}

// A local luma change can veto a proposal. It can never prove the target.
// Control independently checks the actual window, element and hit test.
BOOL bd_capture_active(void) {
    return grant.display && local && checkFeed(local);
}

// Polling while an asynchronous measurement is pending is different from
// observing a changed view. Neither state is permission to use the frame.
// A dropped sample newer than the JPEG must also invalidate that proposal.
static int32_t localReadiness(void) {
    double now = bd_now();
    if (!grant.display || !local || !accepted.serial || accepted.acquired <= afterMs ||
        accepted.acquired > now || now - accepted.acquired >= 30000.0) return -3;
    if (!local.revision || local.measuring || local.latest) return -1;
    if (accepted.localRevision <= 0 || accepted.acquired < local.changedAt ||
        accepted.localRevision != local.revision ||
        (local.measuredTime < local.displayTime && acquisitionMs(local.displayTime) > accepted.acquired))
        return -2;
    return 1;
}

BOOL bd_capture_current(void) {
    return bd_capture_active() && localReadiness() == 1;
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
    if (!reference || context.display != target) return 1000;
    const int count = ThumbWidth * ThumbHeight;
    int32_t changed = changedSamples(thumbnail, reference);
    return (changed * 1000 + count / 2) / count;
}

void bd_still_accept(void) {
    if (bd_still_state() != Ready) return;
    [reference resetBytesInRange:NSMakeRange(0, reference.length)];
    reference = [thumbnail mutableCopy];
    context = request;
    accepted = candidate;
}

void bd_still_preview(void) {
    @autoreleasepool {
        if (bd_still_state() != Ready) return;
        NSData *jpeg = [[NSData alloc] initWithBase64EncodedData:encoded options:0];
        if (jpeg.length) {
            context = request;
            showPreview(jpeg, target);
        }
    }
}

int32_t bd_still_length(void) {
    return bd_still_state() == Ready ? (int32_t)encoded.length : 0;
}

int32_t bd_still_byte(int32_t i) {
    if (i < 0 || (NSUInteger)i >= encoded.length) return -1;
    if (bd_still_state() != Ready) return -1;
    return ((const uint8_t *)encoded.bytes)[i];
}

// One exact-sized bulk copy avoids millions of cross-language calls on
// the UI thread. Check again after the copy in case its lease expired.
int32_t bd_still_copy(uint8_t *data, uint64_t n) {
    if (!data || !n || n > MaxBytes || bd_still_state() != Ready || n != encoded.length) return Failed;
    memcpy(data, encoded.bytes, n);
    if (bd_still_state() == Ready) return (int32_t)n;
    memset(data, 0, n);
    return Failed;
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

// The timed stop can run while the main thread is held in a review. Only
// the stop flag and timer bounds cross threads. Samples stay on the UI loop.
static void stopStream(BDScreenFeed *source, SCStream *stream) {
    if (!stream) return;
    @synchronized (source) {
        if (source.stopped) return;
        source.stopped = YES;
    }
    [stream stopCaptureWithCompletionHandler:nil];
}

static void scheduleStop(BDScreenFeed *source, SCStream *stream) {
    __weak BDScreenFeed *weakSource = source;
    __weak SCStream *weakStream = stream;
    double until = fmin(source.expires, source.heartbeat);
    int64_t delay = (int64_t)(fmax(0, until - bd_now()) * NSEC_PER_MSEC);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, delay), dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        BDScreenFeed *current = weakSource;
        SCStream *active = weakStream;
        if (!current || !active || current.stopped) return;
        if (bd_now() >= fmin(current.expires, current.heartbeat)) stopStream(current, active);
        else scheduleStop(current, active);
    });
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
    if (result < 0 && grant.display) grantFailure = result;
    if (!localOnly || (result < 0 && (grant.display || request.display || context.display))) {
        resetStill(result);
        clearEvidence();
    }
    stopStream(old, stream);
}

static void clearGrant(void) {
    grant = (BDScope){0};
    grantFailure = 0;
    afterMs = grantExpires = 0;
}

void bd_stream_screen_stop(void) {
    if (live || liveFailure) closeFeed(Idle);
    if (!local && !observationArmed) clearGrant();
}

// Called directly from the native Stop, suspend, hide, display and quit
// handlers, including inside a nested approval panel.
void bd_still_forget(void) {
    if (local || live || liveFailure) closeFeed(Idle);
    observationArmed = NO;
    clearGrant();
    resetStill(Idle);
    clearEvidence();
}

static int32_t revokeCapture(int32_t reason) {
    if (live || local) closeFeed(reason);
    else {
        resetStill(reason);
        clearEvidence();
    }
    if (grant.display) grantFailure = reason;
    return reason;
}

static BOOL captureExpired(void) {
    BDScreenFeed *source = live ?: local;
    double now = bd_now();
    return (grantExpires && now >= grantExpires) || (requestExpires && now >= requestExpires) ||
        (source && (source.stopped || now >= source.expires || now >= source.heartbeat));
}

static int32_t checkCapture(BOOL verifyPermission) {
    if (liveFailure || grantFailure) return liveFailure ?: grantFailure;
    BDScreenFeed *source = live ?: local;
    if (captureExpired()) return revokeCapture(Failed);
    BDScope scope = grant.display ? grant : source ? source.scope : request.display ? request : context;
    if (!scope.display) return Busy;
    int32_t result = scopeStatus(scope);
    if (result != Busy) return revokeCapture(result);
    if (verifyPermission && !CGPreflightScreenCaptureAccess()) return revokeCapture(Denied);
    return captureExpired() ? revokeCapture(Failed) : Busy;
}

static BOOL checkFeed(BDScreenFeed *source) {
    if (!currentFeed(source) || checkCapture(YES) != Busy) return NO;
    if (!exclusionsCurrent(source)) closeFeed(ExclusionError);
    else if (captureExpired()) closeFeed(Failed);
    return currentFeed(source);
}

// AppKit's modal session pumps its own mode. A dispatch to the main queue
// alone can wait until the panel closes. Run cleanup in that mode as well.
static void monitorCapture(void) {
    double now = bd_now(), until = now + 250;
    BDScreenFeed *source = live ?: local;
    if (grantExpires) until = fmin(until, grantExpires);
    if (requestExpires) until = fmin(until, requestExpires);
    if (source) until = fmin(until, fmin(source.expires, source.heartbeat));
    CFAbsoluteTime fire = CFAbsoluteTimeGetCurrent() + fmax(0, until - now) / 1000;
    if (watchdog) {
        if (fire < CFRunLoopTimerGetNextFireDate(watchdog)) CFRunLoopTimerSetNextFireDate(watchdog, fire);
        return;
    }
    watchdog = CFRunLoopTimerCreateWithHandler(NULL, fire, 0, 0, 0, ^(CFRunLoopTimerRef timer) {
        @autoreleasepool {
            CFRunLoopTimerInvalidate(timer);
            CFRelease(watchdog);
            watchdog = NULL;
            BDScreenFeed *current = live ?: local;
            if (current) {
                if (checkFeed(current) && current.latest && bd_now() - acquisitionMs(current.displayTime) > 500)
                    current.latest = nil;
            } else checkCapture(YES);
            if (live || local || request.display || context.display || (grant.display && !grantFailure))
                monitorCapture();
        }
    });
    CFRunLoopAddTimer(CFRunLoopGetMain(), watchdog, kCFRunLoopCommonModes);
    CFRunLoopAddTimer(CFRunLoopGetMain(), watchdog, (__bridge CFStringRef)NSModalPanelRunLoopMode);
}

int32_t bd_capture_window(double after, double expires) {
    double now = bd_now();
    if (!isfinite(after) || !isfinite(expires) || after < 0 || after > now || expires <= now ||
        expires - now > (double)INT64_MAX / NSEC_PER_MSEC ||
        (grant.display && (expires != grantExpires || after < afterMs))) return revokeCapture(Failed);
    if (!grant.display) {
        if (live || local || request.display) return revokeCapture(Failed);
        BDScope scope = displayScope(bd_display_id());
        if (!scope.display) return DisplayChanged;
        if (scope.providerEpoch <= 0 || !CGPreflightScreenCaptureAccess()) return Denied;
        clearEvidence();
        grant = scope;
        grantExpires = expires;
        monitorCapture();
    }
    if (after > afterMs) {
        afterMs = after;
        if (request.display) resetStill(Idle);
        if (accepted.acquired <= after) accepted = (BDFrame){0};
        BDScreenFeed *source = live ?: local;
        if (source.latest && acquisitionMs(source.displayTime) <= after) source.latest = nil;
    }
    return checkCapture(NO);
}

// Identity is checked before modifying anything, including on late errors.
static BOOL pending(uint64_t ticket, NSError *error) {
    if (ticket != generation || state != Busy) return NO;
    if (live ? !checkFeed(live) : checkCapture(YES) != Busy) return NO;
    if (!error) return YES;
    revokeCapture(captureError(error));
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

static BOOL fresh(uint64_t when);

// One ticket, one surface. Keep the actual acquisition time even if
// ImageIO or the main run loop takes a long time to return.
static void encodeStill(uint64_t ticket, id surface, uint64_t when) {
    if (!pending(ticket, nil)) return;
    double acquired = acquisitionMs(when);
    if (!surface || !fresh(when) || acquired <= requestAfter || when <= lastAcquisition ||
        lastFrame == INT32_MAX) { resetStill(InvalidSample); return; }
    lastAcquisition = when;
    CVPixelBufferRef buffer = (__bridge CVPixelBufferRef)surface;
    CGSize pixels = CGSizeMake(CVPixelBufferGetWidth(buffer), CVPixelBufferGetHeight(buffer));
    BDFrame stamp = {request, ++lastFrame, local.revision, acquired, pixels};
    double expires = fmin(requestExpires, grantExpires ?: INFINITY);
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        @autoreleasepool {
            if (bd_now() >= expires) return;
            CGImageRef image = imageFromSurface((__bridge CVPixelBufferRef)surface);
            NSMutableData *result = image ? [jpegBytes(image) mutableCopy] : nil;
            NSMutableData *sample = image ? grayThumbnail(image) : nil;
            if (image) CGImageRelease(image);
            if (bd_now() >= expires) {
                [result resetBytesInRange:NSMakeRange(0, result.length)];
                [sample resetBytesInRange:NSMakeRange(0, sample.length)];
                return;
            }
            dispatch_async(dispatch_get_main_queue(), ^{
                BOOL current = pending(ticket, nil);
                if (!current || acquired <= afterMs || !sample || !result.length || result.length > MaxBytes) {
                    [result resetBytesInRange:NSMakeRange(0, result.length)];
                    [sample resetBytesInRange:NSMakeRange(0, sample.length)];
                    if (current) resetStill(Failed);
                    return;
                }
                candidate = stamp;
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
    BDScope scope = source ? source.scope : request;
    if (display.width <= 0 || display.height <= 0 || !CGRectEqualToRect(display.frame, scope.bounds))
        return DisplayChanged;
    SCRunningApplication *ownApp = nil;
    for (SCRunningApplication *app in content.applications) {
        if (app.processID == getpid()) { ownApp = app; break; }
    }
    // A GUI process and one or more --mcp processes can share this bundle.
    // A sibling alone is never proof that our own windows can be excluded.
    if (!ownApp) return ExclusionError;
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
        if (!exclusionsCurrent(source)) return ExclusionError;
    }
    SCContentFilter *filter = [[SCContentFilter alloc] initWithDisplay:display
        excludingApplications:excluded exceptingWindows:@[]];
    if (!filter) return ExclusionError;
    if (filter.pointPixelScale != scope.scale) return DisplayChanged;
    SCStreamConfiguration *config = [SCStreamConfiguration new];
    int cap = source && source == local ? ObservePixels : MaxPixels;
    double scale = fmin(fmax(1, filter.pointPixelScale), (double)cap / MAX(display.width, display.height));
    // The compositor can align an odd request to an even IOSurface size.
    // Request that size ourselves, including for one-shot screenshots.
    config.width = MAX(2, (lround(display.width * scale) / 2) * 2);
    config.height = MAX(2, (lround(display.height * scale) / 2) * 2);
    // The source is the complete display. Disable automatic padding after
    // rounding to whole pixels, so the destination is the full image rect.
    config.preservesAspectRatio = NO;
    config.pixelFormat = kCVPixelFormatType_32BGRA;
    config.colorSpaceName = kCGColorSpaceSRGB;
    config.showsCursor = config.capturesAudio = config.captureMicrophone = NO;

    *outFilter = filter;
    *outConfig = config;
    return Busy;
}

static NSDictionary *sampleInfo(CMSampleBufferRef sample) {
    CFArrayRef array = sample && CMSampleBufferIsValid(sample)
        ? CMSampleBufferGetSampleAttachmentsArray(sample, false) : NULL;
    return array && CFArrayGetCount(array) ? (__bridge NSDictionary *)CFArrayGetValueAtIndex(array, 0) : nil;
}

static BOOL newFrame(NSNumber *status) {
    return [status isKindOfClass:NSNumber.class] &&
        (status.integerValue == SCFrameStatusComplete || status.integerValue == SCFrameStatusStarted);
}

// Display time is authoritative when supplied. Some screen samples instead
// carry a host-clock PTS. Do not replace an old timestamp with a newer one.
// A sample without timing cannot establish when its pixels were acquired.
static uint64_t sampleTime(CMSampleBufferRef sample, NSDictionary *info) {
    if (!sample || !CMSampleBufferIsValid(sample) || !CMSampleBufferDataIsReady(sample)) return 0;
    NSNumber *display = info[SCStreamFrameInfoDisplayTime];
    if (display && ![display isKindOfClass:NSNumber.class]) return 0;
    if (display.unsignedLongLongValue) return display.unsignedLongLongValue;
    CMTime pts = CMSampleBufferGetPresentationTimeStamp(sample);
    if (CMTIME_IS_NUMERIC(pts) && pts.value != 0) {
        if (pts.epoch || pts.value < 0 || pts.timescale <= 0) return 0;
        return CMClockConvertHostTimeToSystemUnits(pts);
    }
    return 0;
}

// Unlike SCStream, a one-shot screenshot may omit stream attachments.
// A present idle, blank, suspended or stopped status always vetoes it.
static CVPixelBufferRef snapshotBuffer(CMSampleBufferRef sample, NSDictionary *info) {
    NSNumber *status = info[SCStreamFrameInfoStatus];
    if ((status && !newFrame(status)) || !sample || !CMSampleBufferIsValid(sample) ||
        !CMSampleBufferDataIsReady(sample) || CMSampleBufferGetNumSamples(sample) != 1) return NULL;
    return CMSampleBufferGetImageBuffer(sample);
}

static BOOL matchesRaster(CVPixelBufferRef surface, SCStreamConfiguration *config, NSDictionary *info,
                          BDScope scope) {
    if (!surface || CVPixelBufferGetPixelFormatType(surface) != kCVPixelFormatType_32BGRA ||
        CVPixelBufferGetWidth(surface) != config.width || CVPixelBufferGetHeight(surface) != config.height)
        return NO;
    // The filter and display scope already verify backing scale. Frame
    // coordinates can describe the source display in points or the entire
    // downsampled IOSurface, including a 1:1 output on a Retina display.
    // Require a complete, unpadded image in one of those coordinate spaces.
    NSNumber *scale = info[SCStreamFrameInfoScaleFactor];
    if (scale && ![scale isKindOfClass:NSNumber.class]) return NO;
    BOOL sourceScale = !scale || scale.doubleValue == scope.scale;
    id value = info[SCStreamFrameInfoContentRect];
    if (!value) return sourceScale; // Full display, aspect preservation off.
    CGRect rect;
    if ([value isKindOfClass:NSDictionary.class]) {
        if (!CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)value, &rect)) return NO;
    } else if ([value isKindOfClass:NSValue.class] && !strcmp([value objCType], @encode(CGRect))) {
        [value getValue:&rect size:sizeof(rect)];
    } else return NO;
    if (rect.origin.x != 0 || rect.origin.y != 0 || CGRectIsEmpty(rect)) return NO;
    if (rect.size.width == config.width && rect.size.height == config.height)
        return sourceScale || scale.doubleValue == 1;
    return sourceScale && (CGSizeEqualToSize(rect.size, scope.bounds.size) ||
           (fabs(rect.size.width * scope.scale - config.width) < 1 &&
            fabs(rect.size.height * scope.scale - config.height) < 1));
}

// SCScreenshotManager can return a buffer without acquisition metadata.
// Discard it. A new, short-lived stream must provide a timed frame using
// the same approved filter and output geometry. No receipt-time estimates.
@interface BDOneShot : BDScreenFeed
@property(nonatomic, copy) void (^deliver)(id surface, uint64_t when);
@end
static BDOneShot *snapshot;

static void cancelSnapshot(void) {
    BDOneShot *old = snapshot;
    snapshot = nil;
    old.deliver = nil;
    stopStream(old, old.stream);
    old.stream = nil;
}

@implementation BDOneShot
- (void)stream:(SCStream *)sender didOutputSampleBuffer:(CMSampleBufferRef)sample
       ofType:(SCStreamOutputType)type {
    if (self != snapshot || sender != self.stream || type != SCStreamOutputTypeScreen ||
        !pending(self.waiting, nil)) return;
    if (bd_now() >= self.expires || self.stopped) { revokeCapture(InvalidSample); return; }
    if (!exclusionsCurrent(self)) { revokeCapture(ExclusionError); return; }
    NSDictionary *info = sampleInfo(sample);
    if (!newFrame(info[SCStreamFrameInfoStatus])) return;
    uint64_t when = sampleTime(sample, info);
    if (!fresh(when) || when <= self.displayTime || when <= lastAcquisition ||
        acquisitionMs(when) <= requestAfter) return;
    CVPixelBufferRef buffer = snapshotBuffer(sample, info);
    if (!buffer) return;
    if (!matchesRaster(buffer, self.config, info, self.scope)) { revokeCapture(RasterMismatch); return; }
    void (^deliver)(id, uint64_t) = self.deliver;
    cancelSnapshot();
    deliver((__bridge id)buffer, when);
}
- (void)stream:(SCStream *)sender didStopWithError:(NSError *)error {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self == snapshot && sender == self.stream && pending(self.waiting, nil))
            revokeCapture(captureError(error));
    });
}
@end

static void timedSnapshot(uint64_t ticket, SCContentFilter *filter, SCStreamConfiguration *config,
                          void (^deliver)(id surface, uint64_t when)) {
    if (!pending(ticket, nil)) return;
    cancelSnapshot();
    BDOneShot *source = [BDOneShot new];
    snapshot = source;
    source.waiting = ticket;
    source.deliver = deliver;
    source.config = config;
    source.scope = request;
    source.siblings = local ? local.siblings : live ? live.siblings : runningSiblings(nil);
    source.reportedBundle = (local ?: live).reportedBundle;
    source.excludedPIDs = (local ?: live).excludedPIDs;
    if (!exclusionsCurrent(source)) { revokeCapture(ExclusionError); return; }
    source.expires = fmin(bd_now() + 2000, fmin(requestExpires, grantExpires ?: INFINITY));
    source.heartbeat = source.expires;
    SCStream *stream = [[SCStream alloc] initWithFilter:filter configuration:config delegate:source];
    source.stream = stream;
    NSError *failure = nil;
    if (![stream addStreamOutput:source type:SCStreamOutputTypeScreen
              sampleHandlerQueue:dispatch_get_main_queue() error:&failure]) {
        revokeCapture(captureError(failure));
        return;
    }
    source.displayTime = mach_absolute_time();
    [stream startCaptureWithCompletionHandler:^(NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (source != snapshot) {
                if (!error) [stream stopCaptureWithCompletionHandler:nil];
            } else if (error) revokeCapture(captureError(error));
        });
    }];
    scheduleStop(source, stream);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        if (source == snapshot && pending(ticket, nil)) revokeCapture(InvalidSample);
    });
}

static void captureStill(uint64_t ticket, SCContentFilter *filter, SCStreamConfiguration *config) {
    if (!pending(ticket, nil)) return;
    BDScope scope = request;
    double expires = fmin(requestExpires, grantExpires ?: INFINITY);
    [SCScreenshotManager captureSampleBufferWithFilter:filter configuration:config
        completionHandler:^(CMSampleBufferRef sample, NSError *error) {
        if (bd_now() >= expires) return;
        NSDictionary *info = sampleInfo(sample);
        uint64_t when = sampleTime(sample, info);
        CVPixelBufferRef buffer = snapshotBuffer(sample, info);
        id surface = matchesRaster(buffer, config, info, scope) ? (__bridge id)buffer : nil;
        BOOL mismatch = buffer && !surface;
        NSNumber *status = info[SCStreamFrameInfoStatus];
        BOOL blocked = status && !newFrame(status) && ![status isEqual:@(SCFrameStatusIdle)];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!pending(ticket, error)) return;
            if (mismatch) { revokeCapture(RasterMismatch); return; }
            if (blocked) { revokeCapture(InvalidSample); return; }
            if (!surface || !fresh(when) || when <= lastAcquisition || acquisitionMs(when) <= requestAfter) {
                timedSnapshot(ticket, filter, config, ^(id pixels, uint64_t time) {
                    encodeStill(ticket, pixels, time);
                });
                return;
            }
            encodeStill(ticket, surface, when);
        });
    }];
}

static void takeStill(uint64_t ticket, SCShareableContent *content, NSError *error) {
    if (!pending(ticket, error)) return;
    SCContentFilter *filter = nil;
    SCStreamConfiguration *config = nil;
    int32_t result = content ? captureSetup(content, target, nil, &filter, &config) : Failed;
    if (result != Busy) { revokeCapture(result); return; }
    captureStill(ticket, filter, config);
}

static void requestStill(uint64_t ticket) {
    if (!pending(ticket, nil)) return;
    [SCShareableContent getShareableContentExcludingDesktopWindows:NO onScreenWindowsOnly:NO
        completionHandler:^(SCShareableContent *content, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            takeStill(ticket, content, error);
        });
    }];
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
    if (!fresh(when) || acquisitionMs(when) <= afterMs) return;
    source.measuredTime = when;
    NSMutableData *previous = source.fingerprint;
    int minimum = MAX(6, ((int)sample.length + 999) / 1000);
    if (previous && changedSamples(sample, previous) < minimum) return;
    source.fingerprint = sample;
    source.changedAt = acquisitionMs(when);
    source.revision = ++lastRevision;
    [previous resetBytesInRange:NSMakeRange(0, previous.length)];
    // A change monitor warming up must not race a second capture setup.
    // Its first valid revision is the baseline, never the shared image.
    if (source.waiting) {
        uint64_t ticket = source.waiting;
        source.waiting = 0;
        if (snapshot.waiting == ticket) cancelSnapshot();
        requestStill(ticket);
    }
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
            NSMutableData *sample = source.stopped || bd_now() >= source.expires
                ? nil : localLuma((__bridge CVPixelBufferRef)surface);
            dispatch_async(dispatch_get_main_queue(), ^{
                source.measuring = NO;
                compareLuma(source, sample, when);
                if (source.fingerprint != sample) [sample resetBytesInRange:NSMakeRange(0, sample.length)];
                measureChanges(source);
            });
        }
    });
}

// A static display can produce only idle notifications at startup. In
// that case ask for one fresh 160px sample through the very same filter.
// Its luma stays local. No full-size capture until a valid baseline exists.
static void primeObservation(BDChangeFeed *source) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 700 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        if (source != local || source.revision || source.measuring || !source.waiting || !checkFeed(source)) return;
        uint64_t ticket = source.waiting;
        if (!pending(ticket, nil)) return;
        timedSnapshot(ticket, source.filter, source.config, ^(id surface, uint64_t when) {
            if (source != local || source.waiting != ticket || source.revision ||
                source.measuring || !pending(ticket, nil) || !checkFeed(source) ||
                when <= source.displayTime || acquisitionMs(when) <= afterMs) return;
            source.displayTime = when;
            source.latest = surface;
            measureChanges(source);
        });
    });
}

static void sampleFeed(BDScreenFeed *source) {
    uint64_t ticket = source.waiting;
    if (!ticket || !source.started || live != source || ticket != generation) return;
    if (source.latest && fresh(source.displayTime) && source.displayTime > lastAcquisition &&
        acquisitionMs(source.displayTime) > afterMs) {
        source.waiting = 0;
        encodeStill(ticket, source.latest, source.displayTime);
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
    if (currentFeed(self) && !exclusionsCurrent(self)) closeFeed(ExclusionError);
}

- (void)stream:(SCStream *)sender didOutputSampleBuffer:(CMSampleBufferRef)sample
       ofType:(SCStreamOutputType)type {
    if (sender != self.stream || type != SCStreamOutputTypeScreen || !checkFeed(self)) return;
    NSDictionary *info = sampleInfo(sample);
    NSNumber *status = info[SCStreamFrameInfoStatus];
    if (![status isKindOfClass:NSNumber.class]) { self.latest = nil; return; }
    switch (status.integerValue) {
        case SCFrameStatusIdle: return;
        case SCFrameStatusBlank:
        case SCFrameStatusSuspended:
        case SCFrameStatusStopped: closeFeed(DisplayChanged); return;
        case SCFrameStatusStarted:
        case SCFrameStatusComplete: break;
        default: self.latest = nil; return;
    }
    uint64_t when = sampleTime(sample, info);
    CVPixelBufferRef surface = when ? CMSampleBufferGetImageBuffer(sample) : NULL;
    if (!surface || !when) { self.latest = nil; return; }
    if (!fresh(when) || when <= self.displayTime || acquisitionMs(when) <= afterMs) return;
    if (!matchesRaster(surface, self.config, info, self.scope)) {
        closeFeed(RasterMismatch);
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

static void startFeed(BDScreenFeed *source, SCShareableContent *content, NSError *error) {
    if (!checkFeed(source)) return;
    if (error || !content) { closeFeed(captureError(error)); return; }
    SCContentFilter *filter = nil;
    SCStreamConfiguration *config = nil;
    int32_t result = captureSetup(content, source.display, source, &filter, &config);
    if (result != Busy) { closeFeed(result); return; }
    config.queueDepth = 3;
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
    if (!checkFeed(source)) return;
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
            if (source == local) {
                measureChanges(local);
                if (local.waiting && !local.revision) primeObservation(local);
            }
            else if (source.waiting) sampleFeed(source);
        });
    }];
    scheduleStop(source, stream);
}

static void openFeed(BDScreenFeed *source, CGDirectDisplayID display) {
    source.display = display;
    source.scope = grant.display ? grant : displayScope(display);
    source.expires = grantExpires ?: (source == local ? bd_now() + 120000.0 : INFINITY);
    source.heartbeat = source == live ? bd_now() + 10000.0 : source.expires;
    if (!source.scope.display) { closeFeed(DisplayChanged); return; }
    if (source.scope.providerEpoch <= 0) { closeFeed(Denied); return; }
    if (checkCapture(NO) != Busy) return;
    source.siblings = runningSiblings(nil);
    [NSWorkspace.sharedWorkspace addObserver:source forKeyPath:@"runningApplications"
                                    options:0 context:&runningAppsContext];
    source.observing = YES;
    monitorCapture();
    [SCShareableContent getShareableContentExcludingDesktopWindows:NO onScreenWindowsOnly:NO
        completionHandler:^(SCShareableContent *content, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{ startFeed(source, content, error); });
    }];
}

// Blood owns the control grant. A failure remains unavailable until explicitly
// disarmed. TCC is checked at startup, on frames and by the idle watchdog,
// never by each UI tick. A readiness query cannot arm or restart the feed.
int32_t bd_observe(int32_t armed) {
    @autoreleasepool {
        if (armed == 2) {
            if (!observationArmed || !grant.display || !local || checkCapture(NO) != Busy) return -3;
            return localReadiness();
        }
        if (armed != 1) {
            if (local) closeFeed(Idle);
            observationArmed = NO;
            return 0;
        }
        if (!observationArmed) {
            observationArmed = YES;
            if (live || liveFailure || grantFailure || !CGPreflightScreenCaptureAccess() ||
                IsSecureEventInputEnabled()) return 0;
            CGDirectDisplayID display = bd_display_id();
            if (!display || !CGDisplayIsActive(display)) return 0;
            local = [BDChangeFeed new];
            openFeed(local, display);
        }
        if (local && checkCapture(NO) != Busy) return 0;
        return local.revision;
    }
}

int32_t bd_stream_screen_start(void) {
    @autoreleasepool {
        if (live || local || state == Busy) return InProgress;
        if (liveFailure || grantFailure) return liveFailure ?: grantFailure;
        bd_still_cancel();
        clearEvidence();
        if (!CGPreflightScreenCaptureAccess()) return resetStill(Denied);
        if (IsSecureEventInputEnabled()) return resetStill(BD_VISIBLE_SECURE_INPUT);
        CGDirectDisplayID display = bd_display_id();
        if (!display || !CGDisplayIsActive(display)) return resetStill(DisplayChanged);
        live = [BDScreenFeed new];
        openFeed(live, display);
        return live ? Busy : liveFailure;
    }
}

int32_t bd_still_start(void) {
    @autoreleasepool {
        if (state == Busy) return InProgress;
        if (liveFailure || grantFailure) return liveFailure ?: grantFailure;
        if (live && !checkFeed(live)) return liveFailure;
        bd_still_cancel();
        if (!live && !CGPreflightScreenCaptureAccess()) return revokeCapture(Denied);
        if (!live && IsSecureEventInputEnabled()) return revokeCapture(BD_VISIBLE_SECURE_INPUT);
        target = bd_display_id();
        request = displayScope(target);
        // The previous thumbnail remains a change baseline only. No previous
        // frame ID may satisfy a new request, including a failed replacement.
        accepted = (BDFrame){0};
        if (!request.display) return revokeCapture(DisplayChanged);
        requestAfter = live ? afterMs : fmax(afterMs, bd_now());
        requestExpires = bd_now() + 10000.0;
        if (checkCapture(NO) != Busy) return state;
        monitorCapture();
        state = Busy;
        uint64_t ticket = generation;
        if (live) {
            live.waiting = ticket;
            sampleFeed(live);
            return state;
        }
        if (grant.display && observationArmed && !local) return revokeCapture(InvalidSample);
        if (grant.display && local && !local.revision) {
            if (!checkFeed(local)) return state;
            local.waiting = ticket;
            if (local.started) primeObservation(local);
        } else requestStill(ticket);
        return state;
    }
}
