// A synthetic AX Dock tree. The runner verifies that no real AX or desktop
// APIs are linked. The fixture has no action, launch, focus, or input ports.
#import "../mac/Drive.h"
#import "../mac/Applications.h"
#import <ApplicationServices/ApplicationServices.h>
#include <assert.h>
#ifdef NDEBUG
#error Grounding QA requires assertions
#endif

@interface FixtureDock : NSObject
@property NSURL *bundleURL;
@property BOOL terminated;
@property pid_t processIdentifier;
@end
static FixtureDock *app;
@implementation FixtureDock
+ (NSArray *)runningApplicationsWithBundleIdentifier:(NSString *)bundle {
    assert([bundle isEqual:@"com.apple.dock"]);
    return @[app];
}
@end

static BOOL trusted, switchDisplay;
static uint32_t displayID;
static CGRect frame;
static NSDictionary *root, *hit;
static CGPoint hitPoint;
static double now, latency;
double bd_now(void) { return now; }
uint32_t bd_display_id(void) { return displayID; }
static AXUIElementRef fixtureDock(pid_t pid) {
    assert(pid == 10 && trusted);
    return (AXUIElementRef)CFBridgingRetain(root);
}
static AXError fixtureRead(AXUIElementRef node, CFStringRef attribute, CFTypeRef *value) {
    NSDictionary *d = (__bridge NSDictionary *)node;
    NSString *key = (__bridge NSString *)attribute;
    if ([key isEqual:@"AXTitle"]) assert([d[@"AXSubrole"] isEqual:@"AXApplicationDockItem"]);
    else assert(([@[@"AXChildren", @"AXRole", @"AXSubrole", @"AXPosition", @"AXSize"] containsObject:key]));
    now += latency;
    if (!d[key]) return kAXErrorNoValue;
    *value = CFBridgingRetain(d[key]);
    return kAXErrorSuccess;
}
static AXError fixtureHit(AXUIElementRef dock, float x, float y, AXUIElementRef *element) {
    assert((__bridge id)dock == root);
    hitPoint = CGPointMake(x, y);
    if (switchDisplay) displayID++;
    if (!hit) return kAXErrorNoValue;
    *element = (AXUIElementRef)CFBridgingRetain(hit);
    return kAXErrorSuccess;
}
static BOOL readValue(AXValueRef value, void *out) {
    NSData *data = (__bridge NSData *)value;
    assert(data.length == sizeof(CGPoint));
    memcpy(out, data.bytes, data.length);
    return YES;
}
#define NSRunningApplication FixtureDock
#define AXIsProcessTrusted() trusted
#define CGDisplayIsActive(d) ((d) == 42)
#define CGDisplayBounds(d) frame
#define AXUIElementCreateApplication fixtureDock
#define AXUIElementCopyAttributeValue fixtureRead
#define AXUIElementCopyElementAtPosition fixtureHit
#define AXUIElementGetTypeID CFDictionaryGetTypeID
#define AXUIElementSetMessagingTimeout(e, t) ((t) > 0 && (t) <= 0.012f ? kAXErrorSuccess : kAXErrorFailure)
#define AXValueGetTypeID CFDataGetTypeID
#define AXValueGetValue(v, type, out) readValue(v, out)
#import "../mac/Grounding.m"

static NSData *pair(double x, double y) {
    CGPoint p = CGPointMake(x, y);
    return [NSData dataWithBytes:&p length:sizeof(p)];
}
static NSDictionary *icon(NSString *title, double x, double y) {
    return @{@"AXSubrole":@"AXApplicationDockItem", @"AXTitle":title,
             @"AXPosition":pair(x, y), @"AXSize":pair(48, 48)};
}
static void items(NSArray *nodes) {
    root = @{@"AXChildren":@[@{@"AXRole":@"AXList", @"AXChildren":nodes}]};
}
static int32_t locate(const char *s) {
    int32_t result = bd_dock_locate((const uint8_t *)s, strlen(s));
    if (result != 2) assert(bd_dock_x() == -1 && bd_dock_y() == -1);
    return result;
}
int main(void) {
    @autoreleasepool {
        app = [FixtureDock new];
        app.bundleURL = [NSURL fileURLWithPath:@"/System/Library/CoreServices/Dock.app" isDirectory:YES];
        app.processIdentifier = 10;
        displayID = 42;
        frame = CGRectMake(-1600, -800, 1600, 800);
        NSDictionary *window = @{@"AXSubrole":@"AXMinimizedWindowDockItem", @"AXTitle":@"Reader"};
        NSDictionary *shortName = icon(@"Reader", -1224, -49);
        NSDictionary *longName = icon(@"Paper Reader", -1598, -424);
        items(@[window, longName]);
        hit = longName;
        assert(locate("Reader") == -2);
        trusted = YES;
        assert(locate("Reader") == 2 && bd_dock_x() == 26.0 / 1600 && bd_dock_y() == 0.5);
        assert(locate("ead") == -1 && locate("ader") == -1);
        items(@[window, longName, icon(@"News Reader", -1598, -324)]);
        assert(locate("Reader") == -6);
        items(@[longName, shortName, window]);
        hit = shortName;
        assert(locate("rEaDeR") == 2 && bd_dock_x() == 0.25 && bd_dock_y() == 0.96875);
        assert(CGPointEqualToPoint(hitPoint, CGPointMake(-1200, -25)));
        hit = longName;
        assert(locate("Reader") == -7);
        hit = nil;
        assert(locate("Reader") == -7);
        hit = shortName;
        latency = 10;
        assert(locate("Reader") < 0);
        latency = 0;
        switchDisplay = YES;
        assert(locate("Reader") == -3);
        switchDisplay = NO;
        displayID = 42;
        items(@[shortName, shortName]);
        assert(locate("Reader") == -6);
        items(@[shortName, @{@"AXSubrole":@"AXApplicationDockItem"}]);
        assert(locate("Reader") == -7);
        for (NSDictionary *invalid in @[icon(@"Reader", 100, 100), icon(@"Reader", -1224, -2),
                                        icon(@"Reader", NAN, -424)]) {
            hit = invalid;
            items(@[invalid]);
            assert(locate("Reader") == -7);
        }
        assert(locate("Reader\n") == -4 && locate("") == -4);
        puts("PASS  Dock guidance • local match, ambiguity, hidden icons, display coordinates and timeout");
    }
}
