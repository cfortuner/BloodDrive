// Real Still.m logic, in-memory pixels and ImageIO. Stub only the desktop,
// permission and capture boundaries. No application or screen is opened.
#import "../mac/Drive.h"
#import <ScreenCaptureKit/ScreenCaptureKit.h>
#import <ImageIO/ImageIO.h>
#include <assert.h>
#include <unistd.h>

#ifdef NDEBUG
#error "Still QA requires assertions"
#endif

static BOOL allowed, active;
static CGDirectDisplayID selected;
uint32_t bd_display_id(void) { return selected; }
static BOOL preflight(void) { return allowed; }
static BOOL isActive(CGDirectDisplayID display) { return active && (display == 7 || display == 8); }

@interface TestDisplay : NSObject
@property CGDirectDisplayID displayID;
@property NSInteger width, height;
@end
@implementation TestDisplay
@end

@interface TestApp : NSObject
@property pid_t processID;
@property(copy) NSString *bundleIdentifier;
@end
@implementation TestApp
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
    if ((self = [super init])) self.pointPixelScale = 2;
    return self;
}
@end

@interface TestConfig : NSObject
@property size_t width, height;
@property BOOL showsCursor, capturesAudio, captureMicrophone;
@end
@implementation TestConfig
- (instancetype)init {
    if ((self = [super init])) self.showsCursor = self.capturesAudio = self.captureMicrophone = YES;
    return self;
}
@end

@class TestContent;
typedef void (^CatalogBlock)(TestContent *, NSError *);
typedef void (^ImageBlock)(CGImageRef, NSError *);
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
+ (void)captureImageWithFilter:(TestFilter *)filter configuration:(TestConfig *)config
    completionHandler:(ImageBlock)block {
    assert(filter && !config.capturesAudio && !config.captureMicrophone && !config.showsCursor);
    assert(config.width > 0 && config.width <= 1440 && config.height > 0 && config.height <= 1440);
    assert(!shot);
    shot = block;
    lastConfig = config;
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
#define SCShareableContent TestContent
#define SCRunningApplication TestApp
#define SCDisplay TestDisplay
#define SCContentFilter TestFilter
#define SCStreamConfiguration TestConfig
#define SCStreamErrorDomain @"SyntheticCapture"
#define SCScreenshotManager TestScreenshot
#define CGPreflightScreenCaptureAccess preflight
#define CGDisplayIsActive isActive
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

static void emitPatch(ImageBlock callback, size_t w, size_t h, double fraction, double level) {
    CGColorSpaceRef srgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef ctx = CGBitmapContextCreate(NULL, w, h, 8, 0, srgb, kCGImageAlphaNoneSkipLast);
    CGColorSpaceRelease(srgb);
    assert(ctx && callback);
    CGContextSetRGBFillColor(ctx, 0, 0, 0, 1);
    CGContextFillRect(ctx, CGRectMake(0, 0, w, h));
    CGContextSetRGBFillColor(ctx, level, level, level, 1);
    CGContextFillRect(ctx, CGRectMake(0, 0, w * fraction, h));
    CGImageRef image = CGBitmapContextCreateImage(ctx);
    callback(image, nil);
    CGImageRelease(image);
    CGContextRelease(ctx);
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
    for (int i = 0; i < size; ++i) ((uint8_t *)base64.mutableBytes)[i] = bd_still_byte(i);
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
    emitImage(popShot(), 2560, 1600);
    verifyJpeg(1440, 900);
    selected = 8;
    assert(bd_still_state() == -4 && bd_still_byte(0) == -1);
    selected = 7;
    assert(bd_still_start() == 1);
    sendCatalog(fixture(900, 1440));
    assert(lastConfig.width == 900 && lastConfig.height == 1440);
    emitImage(popShot(), 1600, 2560);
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

int main(void) {
    @autoreleasepool {
        mainApp = app(getpid(), @"app.blooddrive.studio");
        checkErrors();
        checkSiblings();
        checkCancellation();
        checkImages();
        checkObservations();
        puts("PASS  Offline still isolation, access and display changes, cancellation, JPEG, change detection and preview");
    }
}
