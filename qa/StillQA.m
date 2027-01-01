// Real Still.m logic, in-memory pixels and ImageIO. Stub only the desktop,
// permission and capture boundaries. No application or screen is opened.
#import "../mac/Drive.h"
#import <ScreenCaptureKit/ScreenCaptureKit.h>
#import <ImageIO/ImageIO.h>
#import <CoreMedia/CoreMedia.h>
#import <CoreVideo/CoreVideo.h>
#include <mach/mach_time.h>
#include <assert.h>
#include <unistd.h>

#ifdef NDEBUG
#error "Still QA requires assertions"
#endif

static BOOL allowed, active, secure;
static int32_t provider = 3, epoch = 1;
static double backingScale = 2;
static CGRect bounds = {{0, 0}, {128, 72}};
int32_t bd_provider(void) { return provider; }
int32_t bd_provider_epoch(void) { return epoch; }
double bd_now(void) { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1000000.0; }
static BOOL secureInput(void) { return secure; }
static double displayScale(CGDirectDisplayID display) { (void)display; return backingScale; }
static CGRect displayBounds(CGDirectDisplayID display) { (void)display; return bounds; }
static int preflights, denyAt;
static CGDirectDisplayID selected;
uint32_t bd_display_id(void) { return selected; }
static BOOL preflight(void) {
    if (++preflights == denyAt) allowed = NO;
    return allowed;
}
static BOOL isActive(CGDirectDisplayID display) { return active && (display == 7 || display == 8); }

@interface TestDisplay : NSObject
@property CGDirectDisplayID displayID;
@property CGRect frame;
@property NSInteger width, height;
@end
@implementation TestDisplay
@end

@interface TestApp : NSObject
@property pid_t processID;
@property(copy) NSString *bundleIdentifier;
@property(readonly) pid_t processIdentifier;
@end
@implementation TestApp
- (pid_t)processIdentifier { return self.processID; }
@end

// Use Foundation's actual observing behavior, with no access to running apps.
@interface TestWorkspace : NSObject
@property(copy) NSArray<TestApp *> *runningApplications;
@property NSInteger observers;
@end
@implementation TestWorkspace
+ (TestWorkspace *)sharedWorkspace {
    static TestWorkspace *workspace;
    if (!workspace) workspace = [TestWorkspace new];
    return workspace;
}
- (void)addObserver:(NSObject *)observer forKeyPath:(NSString *)key
            options:(NSKeyValueObservingOptions)options context:(void *)context {
    assert([key isEqual:@"runningApplications"] && self.observers == 0);
    ++self.observers;
    [super addObserver:observer forKeyPath:key options:options context:context];
}
- (void)removeObserver:(NSObject *)observer forKeyPath:(NSString *)key context:(void *)context {
    assert([key isEqual:@"runningApplications"] && self.observers == 1);
    --self.observers;
    [super removeObserver:observer forKeyPath:key context:context];
}
- (void)replaceSilently:(NSArray<TestApp *> *)apps {
    _runningApplications = [apps copy];
}
@end

static TestApp *mainApp;
@interface TestBundle : NSObject
@end
@implementation TestBundle
+ (TestApp *)mainBundle { return mainApp; }
@end

static NSSet<TestApp *> *expectedExclusions;
@interface TestFilter : NSObject
@property CGFloat pointPixelScale;
@end
@implementation TestFilter
- (instancetype)initWithDisplay:(TestDisplay *)display excludingApplications:(NSArray<TestApp *> *)excluded
              exceptingWindows:(NSArray *)exceptions {
    assert(display.displayID == selected && !exceptions.count);
    assert(excluded.count == expectedExclusions.count);
    assert([[NSSet setWithArray:excluded] isEqualToSet:expectedExclusions]);
    if ((self = [super init])) self.pointPixelScale = backingScale;
    return self;
}
@end

@interface TestConfig : NSObject
@property size_t width, height;
@property NSInteger queueDepth;
@property OSType pixelFormat;
@property(assign) CFStringRef colorSpaceName;
@property CMTime minimumFrameInterval;
@property BOOL showsCursor, capturesAudio, captureMicrophone, preservesAspectRatio;
@end
@implementation TestConfig
- (instancetype)init {
    if ((self = [super init])) self.showsCursor = self.capturesAudio = self.captureMicrophone = YES;
    return self;
}
@end

@class TestContent;
typedef void (^CatalogBlock)(TestContent *, NSError *);
typedef void (^ImageBlock)(CMSampleBufferRef, NSError *);
static CatalogBlock catalog;
static ImageBlock shot;
static TestConfig *lastConfig;

@interface TestContent : NSObject
@property NSArray<TestDisplay *> *displays;
@property NSArray<TestApp *> *applications;
@end
@implementation TestContent
+ (void)getShareableContentExcludingDesktopWindows:(BOOL)exclude onScreenWindowsOnly:(BOOL)visible
    completionHandler:(CatalogBlock)block {
    assert(!exclude && !visible && !catalog);
    catalog = block;
}
@end

@interface TestScreenshot : NSObject
@end
@implementation TestScreenshot
+ (void)captureSampleBufferWithFilter:(TestFilter *)filter configuration:(TestConfig *)config
    completionHandler:(ImageBlock)block {
    assert(filter && !config.capturesAudio && !config.captureMicrophone && !config.showsCursor);
    assert(config.width > 0 && config.width <= 1440 && config.height > 0 && config.height <= 1440);
    assert(!shot && !config.preservesAspectRatio && config.pixelFormat == kCVPixelFormatType_32BGRA);
    shot = block;
    lastConfig = config;
}
@end

// ScreenCaptureKit never links into this executable. Only the in-memory
// CoreMedia attachments and BGRA image buffers are real.
@class TestStream;
@protocol TestStreamOutput <NSObject>
- (void)stream:(TestStream *)sender didOutputSampleBuffer:(CMSampleBufferRef)sample
       ofType:(SCStreamOutputType)type;
@end
@protocol TestStreamDelegate <NSObject>
- (void)stream:(TestStream *)sender didStopWithError:(NSError *)error;
@end
static TestStream *lastStream;
static BOOL refuseOutput;
@interface TestStream : NSObject
@property(nonatomic, weak) id<TestStreamOutput> output;
@property(nonatomic, weak) id<TestStreamDelegate> delegate;
@property(copy) void (^completion)(NSError *);
@property NSInteger stops;
@end
@implementation TestStream
- (instancetype)initWithFilter:(TestFilter *)filter configuration:(TestConfig *)config
                      delegate:(id<TestStreamDelegate>)delegate {
    assert(filter && delegate && config);
    assert(!config.capturesAudio && !config.captureMicrophone && !config.showsCursor);
    assert(config.queueDepth == 3 && config.pixelFormat == kCVPixelFormatType_32BGRA);
    assert(CFEqual(config.colorSpaceName, kCGColorSpaceSRGB));
    assert(CMTimeCompare(config.minimumFrameInterval, CMTimeMake(1, 3)) == 0 ||
           CMTimeCompare(config.minimumFrameInterval, CMTimeMake(1, 10)) == 0);
    if ((self = [super init])) {
        lastConfig = config;
        lastStream = self;
        self.delegate = delegate;
    }
    return self;
}
- (BOOL)addStreamOutput:(id<TestStreamOutput>)output type:(SCStreamOutputType)type
     sampleHandlerQueue:(dispatch_queue_t)queue error:(NSError **)error {
    (void)error;
    assert(type == SCStreamOutputTypeScreen && queue == dispatch_get_main_queue());
    self.output = output;
    return !refuseOutput;
}
- (void)startCaptureWithCompletionHandler:(void (^)(NSError *))block {
    assert(self.output && !self.completion && block);
    self.completion = block;
}
- (void)stopCaptureWithCompletionHandler:(void (^)(NSError *))block {
    self.stops++;
    if (block) block(nil);
}
@end

// Verify the JPEG actually offered to the local preview without opening AppKit.
#define BD_STILL_HEADLESS 1
static NSData *previewJPEG;
static void closePreview(void) { previewJPEG = nil; }
static void showPreview(NSData *jpeg, CGDirectDisplayID display) {
    assert(display == selected);
    previewJPEG = jpeg;
}

#define NSBundle TestBundle
#define NSWorkspace TestWorkspace
#define NSRunningApplication TestApp
#define SCShareableContent TestContent
#define SCRunningApplication TestApp
#define SCDisplay TestDisplay
#define SCContentFilter TestFilter
#define SCStreamConfiguration TestConfig
#define SCStreamErrorDomain @"SyntheticCapture"
#define SCScreenshotManager TestScreenshot
#define SCStream TestStream
#define SCStreamOutput TestStreamOutput
#define SCStreamDelegate TestStreamDelegate
#define SCStreamFrameInfoStatus @"syntheticStatus"
#define SCStreamFrameInfoDisplayTime @"syntheticTime"
#define SCStreamFrameInfoScaleFactor @"syntheticScale"
#define SCStreamFrameInfoContentRect @"syntheticContentRect"
#define CGPreflightScreenCaptureAccess preflight
#define CGDisplayIsActive isActive
#define CGDisplayBounds displayBounds
#define NSModalPanelRunLoopMode @"test-modal-panel"
#define IsSecureEventInputEnabled secureInput
#import "../mac/Still.m"

static TestApp *app(pid_t pid, NSString *bundle) {
    TestApp *a = [TestApp new];
    a.processID = pid;
    a.bundleIdentifier = bundle;
    return a;
}

static TestContent *fixture(NSInteger width, NSInteger height) {
    // A GUI, two MCP processes, unrelated apps and a missing bundle identifier.
    pid_t pid = getpid();
    TestApp *own = app(pid, @"app.blooddrive.studio");
    TestApp *sibling = app(pid + 1, own.bundleIdentifier);
    TestApp *another = app(pid + 2, own.bundleIdentifier.uppercaseString);
    TestApp *unrelated = app(pid + 3, @"app.blooddrive.studio.other");
    TestApp *anonymous = app(pid + 4, @"");
    TestContent *content = [TestContent new];
    content.applications = @[sibling, unrelated, anonymous, own, another];
    expectedExclusions = [NSSet setWithObjects:own, sibling, another, nil];
    TestDisplay *other = [TestDisplay new];
    other.displayID = 6;
    other.width = other.height = 10;
    TestDisplay *display = [TestDisplay new];
    display.displayID = selected;
    display.frame = bounds;
    display.width = width;
    display.height = height;
    content.displays = @[other, display];
    return content;
}

// Pump the main queue until callbacks already scheduled by the fixture finish.
static void drain(void) {
    __block BOOL done = NO;
    dispatch_async(dispatch_get_main_queue(), ^{ done = YES; });
    NSDate *limit = [NSDate dateWithTimeIntervalSinceNow:5];
    while (!done && limit.timeIntervalSinceNow > 0)
        CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.005, true);
    assert(done);
}

static void awaitState(int32_t wanted) {
    NSDate *limit = [NSDate dateWithTimeIntervalSinceNow:5];
    while (bd_still_state() == 1 && limit.timeIntervalSinceNow > 0)
        CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.005, true);
    assert(bd_still_state() == wanted);
}

static void sendCatalog(TestContent *content) {
    assert(catalog);
    catalog(content, nil);
    catalog = nil;
    drain();
}

static ImageBlock popShot(void) {
    assert(shot);
    ImageBlock result = shot;
    shot = nil;
    return result;
}

static CGRect contentRect;
static CMSampleBufferRef createSample(CVPixelBufferRef pixels, SCFrameStatus status, uint64_t timestamp) {
    CMVideoFormatDescriptionRef fmt = NULL;
    assert(CMVideoFormatDescriptionCreateForImageBuffer(NULL, pixels, &fmt) == noErr);
    CMSampleTimingInfo timing = { CMTimeMake(1, 3), kCMTimeZero, kCMTimeInvalid };
    CMSampleBufferRef buf = NULL;
    assert(CMSampleBufferCreateReadyWithImageBuffer(NULL,pixels,fmt,&timing,&buf) == noErr);
    CFArrayRef attachments = CMSampleBufferGetSampleAttachmentsArray(buf, true);
    NSMutableDictionary *info = (__bridge NSMutableDictionary *)CFArrayGetValueAtIndex(attachments, 0);
    info[SCStreamFrameInfoStatus] = @(status);
    info[SCStreamFrameInfoDisplayTime] = @(timestamp);
    info[SCStreamFrameInfoScaleFactor] = @(backingScale);
    if (!CGRectIsEmpty(contentRect))
        info[SCStreamFrameInfoContentRect] = CFBridgingRelease(CGRectCreateDictionaryRepresentation(contentRect));
    CFRelease(fmt);
    return buf;
}

static void emitTimedPatch(ImageBlock callback, size_t w, size_t h, double fraction, double level, uint64_t when) {
    CVPixelBufferRef pixels = NULL;
    assert(CVPixelBufferCreate(NULL, w, h, kCVPixelFormatType_32BGRA, NULL, &pixels) == kCVReturnSuccess);
    assert(CVPixelBufferLockBaseAddress(pixels, 0) == kCVReturnSuccess);
    uint8_t *bytes = CVPixelBufferGetBaseAddress(pixels);
    size_t row = CVPixelBufferGetBytesPerRow(pixels);
    memset(bytes, 0, row * h);
    for (size_t y = 0; y < h; y++) memset(bytes + row * y, (int)(255 * level), 4 * (size_t)(w * fraction));
    CVPixelBufferUnlockBaseAddress(pixels, 0);
    CMSampleBufferRef sample = createSample(pixels, SCFrameStatusComplete, when);
    callback(sample, nil);
    CFRelease(sample);
    CVPixelBufferRelease(pixels);
}

static void emitPatch(ImageBlock callback, size_t w, size_t h, double fraction, double level) {
    emitTimedPatch(callback, w, h, fraction, level, mach_absolute_time());
}

static void emitImage(ImageBlock callback, size_t w, size_t h) {
    emitPatch(callback, w, h, 1, 0.6);
}

static void verifyJpeg(size_t w, size_t h) {
    awaitState(2);
    int32_t size = bd_still_length();
    assert(size > 0 && !(size % 4));
    assert(bd_still_byte(-1) == -1 && bd_still_byte(size) == -1);
    NSMutableData *base64 = [NSMutableData dataWithLength:size];
    assert(bd_still_copy(NULL, size) < 0);
    assert(bd_still_copy(base64.mutableBytes, size - 1) < 0);
    assert(bd_still_copy(base64.mutableBytes, size + 1) < 0);
    assert(bd_still_copy(base64.mutableBytes, size) == size);
    assert(((const uint8_t *)base64.bytes)[0] == bd_still_byte(0));
    assert(((const uint8_t *)base64.bytes)[size - 1] == bd_still_byte(size - 1));
    assert(bd_frame(BD_FRAME_PIXEL_WIDTH) == w && bd_frame(BD_FRAME_PIXEL_HEIGHT) == h);
    assert(bd_frame(BD_FRAME_DISPLAY) == selected && bd_frame(BD_FRAME_ID) > 0);
    assert(bd_frame(BD_FRAME_ACQUIRED_MS) > 0 && bd_frame(BD_FRAME_ACQUIRED_MS) <= bd_now());
    NSData *jpeg = [[NSData alloc] initWithBase64EncodedData:base64 options:0];
    assert(jpeg.length > 2 && ((const uint8_t *)jpeg.bytes)[0] == 0xff && ((const uint8_t *)jpeg.bytes)[1] == 0xd8);
    CGImageSourceRef source = CGImageSourceCreateWithData((__bridge CFDataRef)jpeg, nil);
    assert(source);
    CGImageRef decoded = CGImageSourceCreateImageAtIndex(source, 0, NULL);
    assert(decoded && CGImageGetWidth(decoded) == w && CGImageGetHeight(decoded) == h);
    CGImageRelease(decoded);
    CFRelease(source);
}

static void checkErrors(void) {
    assert(bd_still_state() == 0 && !bd_still_length() && bd_still_byte(0) == -1);
    assert(bd_still_start() == -2 && !catalog && !shot);
    allowed = YES;
    assert(bd_still_start() == -4 && !catalog);
    selected = 7;
    assert(bd_still_start() == -4 && !catalog);
    active = YES;
    assert(bd_still_start() == 1);
    catalog(nil, [NSError errorWithDomain:SCStreamErrorDomain code:SCStreamErrorUserDeclined userInfo:nil]);
    catalog = nil;
    awaitState(-2);
    assert(!shot && bd_still_start() == 1);
    sendCatalog(fixture(1440, 900));
    popShot()(NULL, [NSError errorWithDomain:SCStreamErrorDomain code:SCStreamErrorNoCaptureSource userInfo:nil]);
    awaitState(-4);
    assert(bd_still_start() == 1);
    TestContent *missing = fixture(1440, 900);
    missing.displays = @[];
    sendCatalog(missing);
    assert(!shot && bd_still_state() == -4);
    assert(bd_still_start() == 1);
    allowed = NO;
    sendCatalog(fixture(1440, 900));
    assert(!shot && bd_still_state() == -2);
    allowed = YES;
    assert(bd_still_start() == 1);
    sendCatalog(fixture(1440, 900));
    popShot()(NULL, nil);
    awaitState(-1);
    assert(!bd_still_length());
}

static void checkSiblings(void) {
    assert(bd_still_start() == 1);
    TestContent *missingSelf = fixture(1440, 900);
    missingSelf.applications = @[missingSelf.applications.firstObject];
    sendCatalog(missingSelf);
    assert(!shot && bd_still_state() == -1); // A sibling is not our PID.

    assert(bd_still_start() == 1);
    TestContent *fromBundle = fixture(1440, 900);
    for (TestApp *a in fromBundle.applications) if (a.processID == getpid()) a.bundleIdentifier = @"";
    sendCatalog(fromBundle);
    popShot()(NULL, nil);
    awaitState(-1);

    // A non-bundled executable can still identify its siblings from the PID record.
    mainApp.bundleIdentifier = nil;
    assert(bd_still_start() == 1);
    sendCatalog(fixture(1440, 900));
    popShot()(NULL, nil);
    awaitState(-1);
    mainApp.bundleIdentifier = @"app.blooddrive.studio";
}

static void checkCancellation(void) {
    assert(bd_still_start() == 1 && bd_still_start() == -3 && bd_still_state() == 1);
    bd_still_cancel();
    sendCatalog(fixture(1440, 900));
    assert(!shot && bd_still_state() == 0);
    assert(bd_still_start() == 1);
    sendCatalog(fixture(1440, 900));
    ImageBlock old = popShot();
    bd_still_cancel();
    assert(bd_still_start() == 1);
    emitImage(old, 64, 48);
    drain();
    assert(bd_still_state() == 1 && !bd_still_length());
    bd_still_cancel();
    sendCatalog(fixture(1440, 900));
    assert(!shot && bd_still_state() == 0);
}

static void checkImages(void) {
    assert(bd_still_start() == 1);
    sendCatalog(fixture(1440, 900));
    assert(lastConfig.width == 1440 && lastConfig.height == 900);
    emitImage(popShot(), 1440, 900);
    verifyJpeg(1440, 900);
    selected = 8;
    assert(bd_still_state() == -4 && bd_still_byte(0) == -1);
    selected = 7;
    assert(bd_still_start() == 1);
    sendCatalog(fixture(900, 1440));
    assert(lastConfig.width == 900 && lastConfig.height == 1440);
    emitImage(popShot(), 900, 1440);
    verifyJpeg(900, 1440);
    allowed = NO;
    assert(bd_still_state() == -2 && bd_still_byte(0) == -1);
    allowed = YES;
    assert(bd_still_start() == 1);
    sendCatalog(fixture(160, 120));
    assert(lastConfig.width == 320 && lastConfig.height == 240);
    emitImage(popShot(), 320, 240);
    verifyJpeg(320, 240);
    bd_still_cancel();
    bd_still_cancel();
    assert(bd_still_state() == 0 && !bd_still_length() && bd_still_byte(0) == -1);
    assert(bd_still_start() == 1);
    sendCatalog(fixture(1440, 900));
    active = NO;
    emitImage(popShot(), 32, 32);
    drain();
    assert(bd_still_state() == -4 && !bd_still_length());
}

static int32_t delta(double fraction, double level) {
    assert(bd_still_start() == 1);
    sendCatalog(fixture(128, 72));
    emitPatch(popShot(), 256, 144, fraction, level);
    awaitState(2);
    return bd_still_delta();
}

static void checkObservations(void) {
    active = YES;
    selected = 7;
    bd_still_forget();
    bd_still_cancel();
    bd_still_accept();
    bd_still_preview();
    assert(!previewJPEG && !bd_still_delta());
    assert(delta(0, 0) == 1000);
    bd_still_accept();
    bd_still_cancel();
    assert(!bd_still_length() && !bd_still_delta());
    assert(delta(0, 0) == 0);
    assert(delta(1, 0.003) == 0); // Near-black noise.
    int32_t quarter = delta(0.25, 1);
    assert(quarter >= 240 && quarter <= 260);
    // Skipping a sample keeps the black baseline, so cumulative change is visible.
    int32_t half = delta(0.5, 1);
    assert(half >= 490 && half <= 510);
    assert(delta(1, 1) == 1000);
    bd_still_accept();
    assert(delta(1, 1) == 0);

    bd_still_preview();
    assert(previewJPEG && [[previewJPEG base64EncodedDataWithOptions:0] isEqualToData:encoded]);
    bd_still_cancel();
    assert(previewJPEG.length && !bd_still_length());
    NSMutableData *accepted = reference;
    bd_still_forget();
    assert(!previewJPEG && !reference && accepted.length);
    for (NSUInteger i = 0; i < accepted.length; ++i) assert(((const uint8_t *)accepted.bytes)[i] == 0);
    assert(delta(1, 1) == 1000);
    bd_still_preview();
    bd_still_cancel();
    assert(previewJPEG && !reference); // Preview alone must never accept a frame.
    selected = 8;
    bd_still_cancel();
    assert(!previewJPEG && delta(1, 1) == 1000);
    bd_still_accept();
    bd_still_preview();
    bd_still_cancel();
    selected = 7;
    assert(delta(1, 1) == 1000 && !previewJPEG);
    bd_still_accept();
    assert(delta(1, 1) == 0);
    bd_still_preview();
    allowed = NO;
    assert(bd_still_state() == -2 && !previewJPEG && !reference);
    allowed = YES;
    assert(delta(1, 1) == 1000);
    bd_still_cancel();
    bd_still_forget();
}

static void finishStart(TestStream *stream, NSError *error) {
    void (^completion)(NSError *) = stream.completion;
    assert(completion);
    stream.completion = nil;
    completion(error);
    drain();
}

static TestStream *prepareStream(void) {
    assert(!catalog && !shot);
    assert(bd_stream_screen_start() == 1);
    assert(bd_stream_screen_start() == -3);
    sendCatalog(fixture(128, 72));
    assert(lastStream && lastStream.output && lastStream.completion && !lastStream.stops);
    assert(CMTimeCompare(lastConfig.minimumFrameInterval, CMTimeMake(1, 3)) == 0);
    return lastStream;
}

static TestStream *startStream(void) {
    TestStream *stream = prepareStream();
    finishStart(stream, nil);
    return stream;
}

static void sendPattern(TestStream *stream, SCFrameStatus status, uint64_t timestamp,
                        uint8_t level, size_t width, size_t height, size_t flecks) {
    CVPixelBufferRef pixels = NULL;
    assert(CVPixelBufferCreate(NULL, width, height, kCVPixelFormatType_32BGRA, NULL, &pixels) == kCVReturnSuccess);
    assert(CVPixelBufferLockBaseAddress(pixels, 0) == kCVReturnSuccess);
    uint8_t *bytes = CVPixelBufferGetBaseAddress(pixels);
    memset(bytes, level, CVPixelBufferGetBytesPerRow(pixels) * height);
    assert(flecks <= width);
    memset(bytes, 255, 4 * flecks);
    CVPixelBufferUnlockBaseAddress(pixels, 0);
    CMSampleBufferRef buf = createSample(pixels, status, timestamp);
    [stream.output stream:stream didOutputSampleBuffer:buf ofType:SCStreamOutputTypeScreen];
    CFRelease(buf);
    CVPixelBufferRelease(pixels);
}

static void sendPixels(TestStream *stream, SCFrameStatus status, uint64_t timestamp,
                       uint8_t level, size_t width) {
    sendPattern(stream, status, timestamp, level, width, 144, 0);
}

static void emitFrame(TestStream *stream, uint8_t level) {
    sendPixels(stream, SCFrameStatusComplete, mach_absolute_time(), level, 256);
}

static void checkSurface(void) {
    // Asymmetric rows exercise BGRA order, orientation, row padding and the
    // provider's ability to outlive a released CVPixelBuffer reference.
    enum { w = 17, h = 9 };
    CVPixelBufferRef buffer = NULL;
    assert(CVPixelBufferCreate(NULL, w, h, kCVPixelFormatType_32BGRA, NULL, &buffer) == kCVReturnSuccess);
    assert(CVPixelBufferLockBaseAddress(buffer, 0) == kCVReturnSuccess);
    uint8_t *data = CVPixelBufferGetBaseAddress(buffer);
    for (int y = 0; y < h; ++y) {
        uint8_t *row = data + y * CVPixelBufferGetBytesPerRow(buffer);
        for (int x = 0; x < w; ++x) {
            row[4*x] = y ? 255 : 0;
            row[4*x+1] = 0;
            row[4*x+2] = y ? 0 : 255;
            row[4*x+3] = 255;
        }
    }
    CVPixelBufferUnlockBaseAddress(buffer, 0);
    CGImageRef image = imageFromSurface(buffer);
    CVPixelBufferRelease(buffer);
    uint8_t rgba[h][w][4] = {0};
    CGColorSpaceRef rgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef output = CGBitmapContextCreate(rgba, w, h, 8, w*4, rgb, kCGImageAlphaPremultipliedLast);
    assert(image && output);
    CGContextDrawImage(output, CGRectMake(0, 0, w, h), image);
    assert(rgba[0][w-1][0] == 255 && rgba[0][0][2] == 0);
    assert(rgba[h-1][0][2] == 255 && rgba[h-1][w-1][0] == 0);
    CGContextRelease(output);
    CGImageRelease(image);
    CGColorSpaceRelease(rgb);
}

static void checkStreamStartup(void) {
    allowed = NO;
    assert(bd_stream_screen_start() == -2 && !catalog);
    allowed = YES;
    active = NO;
    assert(bd_stream_screen_start() == -4 && !catalog);
    active = YES;
    selected = 7;
    assert(bd_stream_screen_start() == 1 && catalog);
    bd_stream_screen_stop();
    sendCatalog(fixture(128, 72));
    assert(!live && !lastStream && !shot);
    assert(bd_stream_screen_start() == 1 && bd_still_start() == 1);
    TestContent *missing = fixture(128, 72);
    missing.applications = @[missing.applications[0]];
    sendCatalog(missing);
    assert(!live && !lastStream && bd_still_state() == -1 && bd_still_start() == -1 && !catalog);
    bd_stream_screen_stop();
    refuseOutput = YES;
    assert(bd_stream_screen_start() == 1);
    sendCatalog(fixture(128, 72));
    assert(!live && lastStream.stops && bd_still_state() == -1);
    bd_stream_screen_stop();
    refuseOutput = NO;
    assert(bd_stream_screen_start() == 1);
    sendCatalog(fixture(1440, 935));
    assert(lastConfig.width == 1440 && lastConfig.height == 934);
    finishStart(lastStream, nil);
    bd_stream_screen_stop();
    TestStream *old = prepareStream();
    bd_stream_screen_stop();
    assert(old.stops == 1);
    TestStream *newer = prepareStream();
    finishStart(old, nil);
    assert(old.stops == 2 && !newer.stops && live.stream == newer);
    finishStart(newer, [NSError errorWithDomain:SCStreamErrorDomain code:SCStreamErrorUserDeclined userInfo:nil]);
    assert(bd_still_state() == -2 && bd_still_start() == -2 && !catalog);
    bd_stream_screen_stop();
}

static void checkStreamSamples(void) {
    // A request can precede the catalog, first frame and startup completion.
    assert(bd_stream_screen_start() == 1 && bd_still_start() == 1 && bd_still_start() == -3);
    sendCatalog(fixture(128, 72));
    TestStream *stream = lastStream;
    emitFrame(stream, 0);
    assert(live.latest && bd_still_state() == 1);
    finishStart(stream, nil);
    verifyJpeg(256, 144);
    assert(!live.latest && bd_still_delta() == 1000);
    bd_still_accept();
    bd_still_cancel();
    assert(!stream.stops && reference && !bd_still_length());
    // Two complete frames coalesce. An older frame arriving late must not win.
    emitFrame(stream, 0);
    uint64_t previous = live.displayTime;
    emitFrame(stream, 255);
    sendPixels(stream, SCFrameStatusComplete, previous, 0, 256);
    sendPixels(stream, SCFrameStatusIdle, mach_absolute_time(), 0, 256);
    assert(bd_still_start() == 1);
    verifyJpeg(256, 144);
    assert(bd_still_delta() == 1000);
    bd_still_cancel();
    assert(bd_still_start() == 1);
    sendPixels(stream, SCFrameStatusComplete, UINT64_MAX, 255, 256);
    sendPixels(stream, SCFrameStatusComplete, 1, 255, 256);
    assert(!live.latest && bd_still_state() == 1);
    emitFrame(stream, 0);
    verifyJpeg(256, 144);
    assert(bd_still_delta() == 0);
    bd_still_cancel();
    assert(bd_still_start() == 1);
    bd_still_cancel();
    emitFrame(stream, 255);
    assert(bd_still_state() == 0 && !stream.stops && live.latest);
    live.displayTime = 1; // stale frame cannot be recycled on an idle desktop
    assert(bd_still_start() == 1 && !live.latest);
    NSDate *limit = [NSDate dateWithTimeIntervalSinceNow:3];
    while (!shot && limit.timeIntervalSinceNow > 0)
        CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.01, true);
    emitImage(popShot(), 256, 144);
    verifyJpeg(256, 144);
    bd_still_preview();
    assert(previewJPEG && reference);
    bd_stream_screen_stop();
    bd_stream_screen_stop();
    assert(!previewJPEG && !live && !reference && !encoded && !thumbnail && !shot && stream.stops == 1);
    assert(bd_still_state() == 0);
}

static void checkStreamRevocation(void) {
    TestStream *stream = startStream();
    emitFrame(stream, 255);
    assert(bd_still_start() == 1);
    // Pending JPEG cannot land after stop, even across an immediate restart.
    bd_stream_screen_stop();
    stream = startStream();
    assert(bd_still_start() == 1);
    drain();
    assert(bd_still_state() == 1 && !bd_still_length());
    emitFrame(stream, 22);
    verifyJpeg(256, 144);
    bd_still_accept();
    allowed = NO;
    assert(bd_still_state() == -2 && !live && !reference && !bd_still_length() && stream.stops);
    allowed = YES;
    bd_still_cancel();
    assert(bd_still_state() == -2 && bd_still_start() == -2 && !catalog);
    bd_stream_screen_stop();
    stream = startStream();
    emitFrame(stream, 55);
    selected = 8;
    assert(bd_still_start() == -4 && !live && !catalog && stream.stops);
    selected = 7;
    bd_stream_screen_stop();
    stream = startStream();
    sendPixels(stream, SCFrameStatusComplete, mach_absolute_time(), 0, 128);
    assert(bd_still_state() == -4 && !live && stream.stops);
    bd_stream_screen_stop();
    for (NSNumber *status in @[@(SCFrameStatusBlank), @(SCFrameStatusSuspended), @(SCFrameStatusStopped)]) {
        stream = startStream();
        emitFrame(stream, 9);
        sendPixels(stream, status.integerValue, mach_absolute_time(), 0, 256);
        assert(bd_still_state() == -4 && !live && stream.stops);
        bd_stream_screen_stop();
    }
    stream = startStream();
    [stream.delegate stream:stream didStopWithError:[NSError errorWithDomain:SCStreamErrorDomain
        code:SCStreamErrorNoCaptureSource userInfo:nil]];
    drain();
    assert(!live && stream.stops && bd_still_state() == -4);
    bd_stream_screen_stop();

    // No requested frame, no polling and no updates from a static desktop.
    // Permission revocation must still invalidate the feed and buffered image.
    stream = startStream();
    emitFrame(stream, 88);
    assert(live.latest);
    allowed = NO;
    NSDate *limit = [NSDate dateWithTimeIntervalSinceNow:4];
    while (live && limit.timeIntervalSinceNow > 0)
        CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.01, true);
    assert(!live && stream.stops && bd_still_state() == -2 && !shot && !catalog);
    allowed = YES;
    bd_stream_screen_stop();
}

static void checkStreamSiblings(void) {
    TestWorkspace *workspace = TestWorkspace.sharedWorkspace;
    TestApp *known = app(getpid()+1, mainApp.bundleIdentifier);
    TestApp *other = app(getpid()+88, @"app.blooddrive.studio.other");
    TestApp *newcomer = app(getpid()+90, mainApp.bundleIdentifier.uppercaseString);
    assert(!workspace.observers);
    workspace.runningApplications = @[mainApp, known];

    // Install the observer before asking for the asynchronous catalog.
    assert(bd_stream_screen_start() == 1 && workspace.observers == 1);
    workspace.runningApplications = @[mainApp, known, newcomer];
    assert(!workspace.observers && !live && bd_still_state() == -1);
    sendCatalog(fixture(128, 72));
    assert(!live && !shot && bd_still_start() == -1);
    bd_stream_screen_stop();

    // Workspace already sees a sibling that is missing from the catalog.
    assert(bd_stream_screen_start() == 1);
    sendCatalog(fixture(128, 72));
    assert(!workspace.observers && !live && bd_still_state() == -1);
    bd_stream_screen_stop();

    workspace.runningApplications = @[mainApp, known];
    TestStream *stream = startStream();
    BDScreenFeed *old = live;
    workspace.runningApplications = @[mainApp, known, other];
    assert(workspace.observers == 1 && live == old && !stream.stops);
    emitFrame(stream, 88);
    assert(bd_still_start() == 1);
    verifyJpeg(256, 144);
    bd_still_accept();
    bd_still_preview();
    emitFrame(stream, 33);
    assert(old.latest && previewJPEG && reference && thumbnail && encoded);
    workspace.runningApplications = @[mainApp, known, other, newcomer];
    assert(!live && !workspace.observers && stream.stops == 1 && bd_still_state() == -1);
    assert(!old.latest && !old.config && !old.filter && !reference && !thumbnail && !encoded && !previewJPEG);
    bd_stream_screen_stop();

    // A new process can reuse an excluded PID while JPEG encoding is pending.
    workspace.runningApplications = @[mainApp, known];
    stream = startStream();
    emitFrame(stream, 200);
    assert(bd_still_start() == 1);
    workspace.runningApplications = @[mainApp];
    assert(live && !stream.stops);
    workspace.runningApplications = @[mainApp, app(known.processID, mainApp.bundleIdentifier)];
    drain();
    assert(!workspace.observers && !live && stream.stops == 1 && !bd_still_length());
    assert(bd_still_state() == -1);
    bd_stream_screen_stop();

    // A queued notification need not arrive before the sample consumer runs.
    workspace.runningApplications = @[mainApp];
    stream = startStream();
    emitFrame(stream, 99);
    [workspace replaceSilently:@[mainApp, newcomer]];
    assert(bd_still_start() == -1 && !shot && !workspace.observers && stream.stops);
    bd_stream_screen_stop();
    workspace.runningApplications = @[mainApp];
    stream = startStream();
    bd_stream_screen_stop();
    workspace.runningApplications = @[mainApp, newcomer];
    assert(!workspace.observers && !live && bd_still_state() == 0 && stream.stops == 1);
}

static void checkLuma(void) {
    // Includes row padding, varying alpha and all three color channels.
    CVPixelBufferRef buffer = NULL;
    assert(CVPixelBufferCreate(NULL, 2, 2, kCVPixelFormatType_32BGRA, NULL, &buffer) == kCVReturnSuccess);
    assert(CVPixelBufferLockBaseAddress(buffer, 0) == kCVReturnSuccess);
    uint8_t *row = CVPixelBufferGetBaseAddress(buffer);
    memcpy(row, (uint8_t[]){255,0,0,255, 0,255,0,0}, 8);
    memcpy(row + CVPixelBufferGetBytesPerRow(buffer), (uint8_t[]){0,0,255,0, 255,255,255,255}, 8);
    CVPixelBufferUnlockBaseAddress(buffer, 0);
    NSData *sample = localLuma(buffer);
    CVPixelBufferRelease(buffer);
    assert(sample.length == 4 && !memcmp(sample.bytes, (uint8_t[]){29,149,77,255}, 4));
}

static TestStream *prepareObserver(void) {
    assert(!catalog && !shot && !live && !local);
    assert(bd_observe(1) == 0 && catalog && local);
    assert(bd_stream_screen_start() == InProgress && !live);
    sendCatalog(fixture(1920, 1080));
    assert(lastStream.output && lastStream.completion && !lastStream.stops);
    assert(lastConfig.width == 160 && lastConfig.height == 90);
    assert(CMTimeCompare(lastConfig.minimumFrameInterval, CMTimeMake(1, 10)) == 0);
    return lastStream;
}

static void emitLocal(TestStream *stream, uint8_t level, size_t flecks) {
    sendPattern(stream, SCFrameStatusComplete, mach_absolute_time(), level, 160, 90, flecks);
}

static void awaitMeasurement(BDChangeFeed *feed) {
    NSDate *limit = [NSDate dateWithTimeIntervalSinceNow:3];
    while (feed.measuring && limit.timeIntervalSinceNow > 0)
        CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.005, true);
    assert(!feed.measuring && !feed.latest);
}

static void checkLocalChanges(void) {
    TestWorkspace.sharedWorkspace.runningApplications = @[mainApp];
    TestStream *stream = prepareObserver();
    emitLocal(stream, 0, 0);
    assert(!bd_observe(1) && local.latest && !local.measuring);
    finishStart(stream, nil);
    awaitMeasurement(local);
    int32_t initial = bd_observe(1);
    assert(initial > 0 && local.fingerprint.length == 160 * 90);
    int before = preflights;
    for (int i = 0; i < 120; ++i) assert(bd_observe(1) == initial);
    assert(preflights == before && !catalog);

    emitLocal(stream, 0, 5); // Isolated high-contrast noise.
    awaitMeasurement(local);
    emitLocal(stream, 10, 0); // Small luma drift.
    awaitMeasurement(local);
    assert(bd_observe(1) == initial);
    emitLocal(stream, 20, 0); // Accumulates against the original baseline.
    awaitMeasurement(local);
    assert(bd_observe(1) == initial + 1);
    emitLocal(stream, 20, 20);
    awaitMeasurement(local);
    assert(bd_observe(1) == initial + 2);
    sendPattern(stream, SCFrameStatusIdle, mach_absolute_time(), 80, 160, 90, 0);
    sendPattern(stream, SCFrameStatusComplete, local.displayTime, 90, 160, 90, 0);
    sendPattern(stream, SCFrameStatusComplete, UINT64_MAX, 110, 160, 90, 0);
    assert(!local.measuring && bd_observe(1) == initial + 2);
    emitLocal(stream, 80, 0);
    emitLocal(stream, 120, 0);
    emitLocal(stream, 160, 0);
    assert(local.measuring && local.latest);
    awaitMeasurement(local);
    assert(bd_observe(1) == initial + 4 && ((const uint8_t *)local.fingerprint.bytes)[0] == 160);
    assert(!live && !shot && !catalog && !encoded && !thumbnail && !reference && !previewJPEG);
    assert(!bd_still_length() && bd_still_byte(0) == -1);

    // The control screenshot must make its own full-size request. Stopping
    // either path cannot cancel or overwrite the other.
    assert(bd_still_start() == Busy && catalog && !shot);
    sendCatalog(fixture(1440, 900));
    assert(lastConfig.width == 1440 && lastConfig.height == 900);
    emitLocal(stream, 160, 0);
    awaitMeasurement(local);
    assert(shot && bd_still_state() == Busy && bd_observe(1) == initial + 4);
    emitImage(popShot(), 1440, 900);
    verifyJpeg(1440, 900);
    bd_still_accept();
    bd_still_cancel();
    assert(bd_observe(1) == initial + 4 && reference && !stream.stops);
    NSMutableData *held = local.fingerprint;
    BDChangeFeed *retired = local;
    emitLocal(stream, 255, 0);
    assert(retired.measuring);
    assert(!bd_observe(0) && !bd_observe(0) && !local && stream.stops == 1);
    assert(!retired.fingerprint && !retired.revision && !retired.config && !retired.filter);
    for (NSUInteger i = 0; i < held.length; ++i) assert(((const uint8_t *)held.bytes)[i] == 0);
    assert(reference && !TestWorkspace.sharedWorkspace.observers);
    bd_still_forget();
    TestStream *next = prepareObserver();
    awaitMeasurement(retired);
    finishStart(next, nil);
    emitLocal(stream, 90, 0); // Late output from the canceled instance.
    assert(!bd_observe(1) && !local.measuring && !local.fingerprint);
    emitLocal(next, 160, 0);
    awaitMeasurement(local);
    assert(bd_observe(1) == initial + 5);
    assert(!bd_observe(0) && next.stops == 1);
}

static void checkObserverStops(void) {
    allowed = NO;
    assert(!bd_observe(1) && !catalog && !local);
    allowed = YES;
    assert(!bd_observe(1) && !catalog && !local); // No rearm until explicit disarm.
    bd_observe(0);
    active = NO;
    assert(!bd_observe(1) && !catalog && !local);
    active = YES;
    bd_observe(0);
    assert(!bd_observe(1) && catalog);
    bd_observe(0);
    sendCatalog(fixture(1920, 1080));
    assert(!local && !TestWorkspace.sharedWorkspace.observers);

    TestStream *late = prepareObserver();
    bd_observe(0);
    TestStream *stream = prepareObserver();
    finishStart(late, nil);
    assert(late.stops == 2 && !stream.stops && local.stream == stream);
    finishStart(stream, nil);
    emitLocal(stream, 200, 0);
    allowed = NO;
    BDChangeFeed *retired = local;
    awaitMeasurement(retired);
    assert(!bd_observe(1) && !local && stream.stops == 1 && !catalog);
    allowed = YES;
    bd_observe(0);

    stream = prepareObserver();
    finishStart(stream, nil);
    emitLocal(stream, 20, 0);
    awaitMeasurement(local);
    assert(bd_observe(1) > 0);
    selected = 8;
    assert(!bd_observe(1) && !local && stream.stops == 1);
    selected = 7;
    assert(!bd_observe(1) && !catalog);
    bd_observe(0);
    stream = prepareObserver();
    finishStart(stream, nil);
    sendPattern(stream, SCFrameStatusSuspended, mach_absolute_time(), 0, 160, 90, 0);
    assert(!local && !bd_observe(1) && stream.stops == 1);
    bd_observe(0);

    stream = prepareObserver();
    finishStart(stream, nil);
    TestWorkspace *workspace = TestWorkspace.sharedWorkspace;
    workspace.runningApplications = @[mainApp, app(getpid()+82, mainApp.bundleIdentifier)];
    assert(!local && !workspace.observers && !bd_observe(1) && stream.stops == 1);
    workspace.runningApplications = @[mainApp];
    bd_observe(0);
    assert(!liveFailure && bd_still_state() == Idle && !shot && !catalog);
    stream = startStream();
    assert(!bd_observe(1) && !local && !catalog);
    assert(!bd_observe(0) && live && !stream.stops);
    bd_stream_screen_stop();
}

static void checkCleared(NSData *bytes) {
    assert(bytes.length);
    const uint8_t *p = bytes.bytes;
    for (NSUInteger i = 0; i < bytes.length; ++i) assert(p[i] == 0);
}

static void checkFreshness(void) {
    assert(bd_observe(2) == -3 && !local && !catalog && !observationArmed);
    assert(bd_capture_window(NAN, bd_now() + 1000) < 0);
    assert(bd_capture_window(bd_now(), INFINITY) < 0);
    assert(bd_capture_window(1, 1) < 0);
    bd_still_forget();
    double start = bd_now(), expires = start + 10000;
    assert(bd_capture_window(start, expires) == Busy);
    assert(bd_observe(2) == -3 && !local && !catalog && !observationArmed);
    TestStream *stream = prepareObserver();
    finishStart(stream, nil);
    emitLocal(stream, 30, 0);
    awaitMeasurement(local);
    assert(bd_capture_active() && !bd_capture_current());
    assert(delta(1, 1) == 1000);
    double first = bd_frame(BD_FRAME_ID);
    bd_still_accept();
    bd_still_cancel();
    assert(first > 0 && bd_frame(BD_FRAME_ID) == first && bd_capture_current());
    // While an unchanged sample is in flight, wait without automatically
    // spending another JPEG, arming another feed or accepting a stale pin.
    assert(bd_observe(2) == 1 && !shot && !catalog);
    emitLocal(stream, 30, 0);
    assert(local.measuring && bd_observe(2) == -1 && !bd_capture_current());
    awaitMeasurement(local);
    assert(bd_observe(2) == 1 && bd_capture_current() && bd_frame(BD_FRAME_ID) == first);
    assert(!shot && !catalog && !stream.stops && local.measuredTime == local.displayTime);
    // A newer dropped surface is not evidence that the old view persisted.
    uint64_t lastMeasured = local.measuredTime;
    local.measuredTime = 0;
    assert(bd_observe(2) == -2 && !bd_capture_current());
    local.measuredTime = lastMeasured;
    emitLocal(stream, 240, 0);
    assert(bd_observe(2) == -1);
    awaitMeasurement(local);
    assert(bd_observe(2) == -2 && !bd_capture_current() && bd_capture_active());

    // The old sample is still within the 500 ms freshness interval, but it
    // was displayed before dispatch. A delayed callback cannot rescue it.
    uint64_t old = mach_absolute_time();
    double action = bd_now();
    assert(bd_capture_window(action, expires) == Busy);
    assert(!bd_frame(BD_FRAME_ID) && !bd_capture_current() && bd_observe(2) == -3);
    assert(bd_still_start() == Busy);
    sendCatalog(fixture(128, 72));
    emitTimedPatch(popShot(), 256, 144, 1, 0.5, old);
    awaitState(Failed);
    assert(!encoded && !thumbnail && !bd_frame(BD_FRAME_ID));
    assert(bd_still_start() == Busy);
    sendCatalog(fixture(128, 72));
    uint64_t acquired = mach_absolute_time();
    emitTimedPatch(popShot(), 256, 144, 1, 1, acquired);
    verifyJpeg(256, 144);
    assert(bd_frame(BD_FRAME_ACQUIRED_MS) == acquisitionMs(acquired));
    assert(bd_frame(BD_FRAME_ACQUIRED_MS) > action && bd_frame(BD_FRAME_ID) > first);
    assert(!bd_still_delta()); // A new acquisition can show the same view.
    bd_still_accept();
    bd_still_cancel();
    assert(bd_capture_current());

    assert(bd_still_start() == Busy);
    assert(!bd_capture_current() && !bd_frame(BD_FRAME_ID));
    sendCatalog(fixture(128, 72));
    emitTimedPatch(popShot(), 256, 144, 1, 1, acquired);
    awaitState(Failed);
    assert(!encoded && !thumbnail && !bd_capture_current());
    bd_still_cancel();
    assert(!bd_frame(BD_FRAME_ID));
    assert(bd_capture_window(action, expires + 1) < 0); // No extension.
    assert(!local && !reference && stream.stops && bd_still_start() < 0);
    assert(bd_observe(2) == -3 && !local && !catalog && !shot);
    bd_still_forget();

    start = bd_now();
    assert(bd_capture_window(start, start + 10000) == Busy);
    stream = startStream();
    emitFrame(stream, 40);
    old = live.displayTime;
    assert(live.latest && bd_capture_window(bd_now(), start + 10000) == Busy && !live.latest);
    assert(bd_still_start() == Busy);
    sendPixels(stream, SCFrameStatusComplete, old, 33, 256);
    assert(!live.latest && bd_still_state() == Busy);
    emitFrame(stream, 55);
    verifyJpeg(256, 144);
    bd_still_forget();
}

static void checkBoundGeometry(void) {
    bounds = CGRectMake(-128, -35, 128, 72);
    contentRect = CGRectMake(0, 0, 128, 72);
    for (int scale = 1; scale <= 2; ++scale) {
        backingScale = scale;
        assert(bd_still_start() == Busy);
        sendCatalog(fixture(128, 72));
        emitImage(popShot(), 128 * scale, 72 * scale);
        verifyJpeg(128 * scale, 72 * scale);
        assert(bd_frame(BD_FRAME_DISPLAY_X) == -128 && bd_frame(BD_FRAME_DISPLAY_Y) == -35);
        assert(bd_frame(BD_FRAME_DISPLAY_WIDTH) == 128 && bd_frame(BD_FRAME_DISPLAY_HEIGHT) == 72);
        assert(!bd_frame(BD_FRAME_CONTENT_X) && !bd_frame(BD_FRAME_CONTENT_Y));
        assert(bd_frame(BD_FRAME_CONTENT_WIDTH) == 128 * scale && bd_frame(BD_FRAME_CONTENT_HEIGHT) == 72 * scale);
        assert(bd_frame(BD_FRAME_SCALE) == scale);
        bd_still_accept();
        bd_still_preview();
        if (scale == 1) backingScale = 2;
        else bounds.size.width += 1;
        assert(bd_still_state() == DisplayChanged && !bd_frame(BD_FRAME_ID));
        assert(!reference && !previewJPEG && !encoded);
    }
    bounds = CGRectMake(0, 0, 128, 72);
    contentRect = CGRectMake(0, 8, 128, 56);
    assert(bd_still_start() == Busy);
    sendCatalog(fixture(128, 72));
    emitImage(popShot(), 256, 144);
    awaitState(DisplayChanged);
    assert(!encoded);
    contentRect = CGRectZero;
    assert(bd_still_start() == Busy);
    TestContent *stale = fixture(128, 72);
    stale.displays.lastObject.frame = CGRectMake(0, 0, 128, 70);
    sendCatalog(stale);
    assert(!shot && bd_still_state() == DisplayChanged);
    assert(bd_still_start() == Busy);
    sendCatalog(fixture(128, 72));
    emitImage(popShot(), 254, 144);
    awaitState(DisplayChanged);
    assert(!encoded);

    // Even if AppKit silently selects a replacement display before the next
    // request, an approved session remains pinned to the old one.
    double now = bd_now();
    assert(bd_capture_window(now, now + 10000) == Busy);
    selected = 8;
    assert(bd_still_start() == DisplayChanged && !catalog && !shot);
    selected = 7;
    assert(bd_still_start() == DisplayChanged);
    bd_still_forget();
}

static void checkScopeLoss(void) {
    for (int i = 0; i < 4; ++i) {
        double now = bd_now();
        assert(bd_capture_window(now, now + 10000) == Busy);
        TestStream *stream = prepareObserver();
        finishStart(stream, nil);
        emitLocal(stream, 130, 0);
        awaitMeasurement(local);
        NSData *fingerprint = local.fingerprint;
        assert(bd_still_start() == Busy);
        sendCatalog(fixture(128, 72));
        ImageBlock late = popShot();
        if (!i) secure = YES;
        else if (i == 1) ++provider;
        else if (i == 2) ++epoch;
        else allowed = NO;
        emitImage(late, 256, 144);
        drain();
        assert(!bd_capture_active() && !local && !encoded && !reference && !thumbnail);
        assert(bd_still_state() < 0 && stream.stops == 1);
        checkCleared(fingerprint);
        secure = NO;
        provider = 3;
        allowed = YES;
        assert(!bd_observe(1) && !catalog && bd_still_start() < 0);
        bd_still_forget();
    }
    assert(delta(1, 1) == 1000);
    bd_still_preview();
    secure = YES;
    bd_still_preview();
    assert(!previewJPEG && !encoded);
    secure = NO;
    assert(delta(1, 1) == 1000);
    NSInteger count = encoded.length;
    NSMutableData *read = [NSMutableData dataWithLength:count];
    denyAt = preflights + 2; // Lose permission between the two copy guards.
    assert(bd_still_copy(read.mutableBytes, count) < 0);
    checkCleared(read);
    assert(!encoded && !thumbnail);
    allowed = YES;
    bd_still_forget();
}

static void checkStopDuringCapture(void) {
    double now = bd_now();
    assert(bd_capture_window(now, now + 10000) == Busy);
    TestStream *stream = prepareObserver();
    finishStart(stream, nil);
    emitLocal(stream, 30, 0);
    awaitMeasurement(local);
    BDChangeFeed *retired = local;
    NSData *fingerprint = local.fingerprint;
    assert(bd_still_start() == Busy);
    sendCatalog(fixture(128, 72));
    ImageBlock late = popShot();
    emitLocal(stream, 70, 0);
    assert(local.measuring);
    bd_still_forget(); // The native Stop, lock, hide and quit cleanup path.
    assert(!local && !grant.display && !bd_capture_active() && stream.stops == 1);
    checkCleared(fingerprint);
    now = bd_now();
    assert(bd_capture_window(now, now + 10000) == Busy);
    TestStream *replacement = prepareObserver();
    finishStart(replacement, nil);
    emitImage(late, 256, 144);
    awaitMeasurement(retired);
    drain();
    assert(!encoded && !thumbnail && !reference && !local.revision && !bd_frame(BD_FRAME_ID));
    assert(local.stream == replacement && !replacement.stops);
    bd_still_forget();
}

// Pump only the modal mode. No Blood poll or main dispatch queue runs.
static void waitForRevocation(void) {
    double limit = bd_now() + 3000;
    while ((local || live || request.display) && bd_now() < limit)
        CFRunLoopRunInMode((__bridge CFStringRef)NSModalPanelRunLoopMode, 0.02, true);
    assert(!local && !live && !encoded && !reference && !thumbnail && !previewJPEG);
    assert(!candidate.serial && !accepted.serial && !TestWorkspace.sharedWorkspace.observers);
}

static void checkNativeDeadline(void) {
    for (int i = 0; i < 2; ++i) {
        double now = bd_now();
        assert(bd_capture_window(now, now + 350) == Busy);
        TestStream *stream = i ? startStream() : prepareObserver();
        NSData *fingerprint = nil;
        if (i) emitFrame(stream, 33);
        else {
            finishStart(stream, nil);
            emitLocal(stream, 46, 0);
            awaitMeasurement(local);
            fingerprint = local.fingerprint;
        }
        assert(bd_still_start() == Busy);
        if (!i) {
            sendCatalog(fixture(128, 72));
            emitImage(popShot(), 256, 144);
        }
        verifyJpeg(256, 144);
        bd_still_accept();
        bd_still_preview();
        NSData *held = encoded, *baseline = reference;
        if (i) {
            emitFrame(stream, 77);
            assert(live.latest);
        }
        waitForRevocation();
        checkCleared(held);
        checkCleared(baseline);
        if (fingerprint) checkCleared(fingerprint);
        assert(stream.stops == 1 && bd_still_start() < 0 && !catalog);
        bd_still_forget();
    }

    double now = bd_now();
    assert(bd_capture_window(now, now + 200) == Busy);
    TestStream *stream = startStream();
    assert(bd_still_start() == Busy);
    // Simulate a completely blocked main thread. The native stream must
    // already have stopped before any run-loop source receives control.
    double limit = bd_now() + 3000;
    while (!stream.stops && bd_now() < limit) usleep(10000);
    assert(stream.stops == 1);
    waitForRevocation();
    bd_still_forget();

    now = bd_now();
    assert(bd_capture_window(now, now + 200) == Busy);
    assert(bd_still_start() == Busy);
    sendCatalog(fixture(128, 72));
    ImageBlock late = popShot();
    waitForRevocation();
    assert(bd_still_state() < 0 && bd_still_start() < 0);
    bd_still_forget();
    emitImage(late, 256, 144);
    drain();
    assert(!encoded && !bd_frame(BD_FRAME_ID));
}

int main(void) {
    @autoreleasepool {
        mainApp = app(getpid(), @"app.blooddrive.studio");
        checkErrors();
        checkSiblings();
        checkCancellation();
        checkImages();
        checkObservations();
        checkSurface();
        checkStreamStartup();
        checkStreamSamples();
        checkStreamRevocation();
        checkStreamSiblings();
        checkLuma();
        checkLocalChanges();
        checkObserverStops();
        checkFreshness();
        checkBoundGeometry();
        checkScopeLoss();
        checkStopDuringCapture();
        checkNativeDeadline();
        puts("PASS  Post-dispatch timestamps, stale samples, deferred thumbnail measurement and local veto");
        puts("PASS  1x/2x negative origins, resize, wrong raster, missing display and bulk-copy revocation");
        puts("PASS  Secure input, provider epochs, late callbacks, blocked UI and modal capture deadlines");
        puts("PASS  Local 10 fps change revisions, noise filtering, coalescing, still isolation and disarm");
        puts("PASS  Sibling launch races, catalog mismatch, PID reuse, discarded frames and observer cleanup");
        puts("PASS  Continuous stream startup, coalescing, stale rejection, fallback, cancellation and revocation");
        puts("PASS  Offline still isolation, access and display changes, cancellation, JPEG, change detection and preview");
    }
}
