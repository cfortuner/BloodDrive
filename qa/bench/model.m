// Only the benchmark can link these ports. Paint the test window directly
// into a bitmap. No NSApplication, view, screen lookup or screenshot API.
#import "Drive.h"
#import "Connections.h"
#import <CoreText/CoreText.h>
#import <ImageIO/ImageIO.h>
#include <signal.h>
#include <unistd.h>

static NSData *encoded;
static volatile sig_atomic_t interrupted;
static void stopBenchmark(int sig) { (void)sig; interrupted = 1; }

// These symbols occur in the unused Settings panel in Connections.m.
void bd_send(int32_t event, double x, double y) { (void)event; (void)x; (void)y; abort(); }
int32_t bd_preference_flags(void) { abort(); }
pid_t bd_target_pid(void) { abort(); }

int32_t bd_model_prepare(void) {
    signal(SIGINT, stopBenchmark);
    signal(SIGTERM, stopBenchmark);
    signal(SIGHUP, stopBenchmark);
    return bd_prefer_codex() == BDCodex;
}

int32_t bd_model_stopped(void) { return interrupted; }
void bd_model_yield(void) { usleep(2000); }

static void label(CGContextRef c, NSString *text, CGRect r, CGFloat size) {
    CTFontRef font = CTFontCreateUIFontForLanguage(kCTFontUIFontSystem, size, NULL);
    NSDictionary *attrs = @{(__bridge NSString *)kCTFontAttributeName:(__bridge id)font,
                            (__bridge NSString *)kCTForegroundColorFromContextAttributeName:@YES};
    NSAttributedString *string = [[NSAttributedString alloc] initWithString:text attributes:attrs];
    CTLineRef line = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)string);
    CGFloat ascent, descent;
    double width = CTLineGetTypographicBounds(line, &ascent, &descent, NULL);
    CGContextSetTextPosition(c, CGRectGetMidX(r)-width/2, CGRectGetMidY(r)-(ascent-descent)/2);
    CTLineDraw(line, c);
    CFRelease(line);
    CFRelease(font);
}

static void button(CGContextRef c, NSString *text, CGRect r) {
    CGContextSetRGBFillColor(c, 0.13, 0.33, 0.68, 1);
    CGContextFillRect(c, r);
    CGContextSetGrayFillColor(c, 1, 1);
    label(c, text, r, 24);
}

// The scored rectangle and label come from the same fixed Blood fixture.
// Core Graphics uses a bottom-left origin. The decoder uses top-left pixels.
int32_t bd_model_render(int32_t width, int32_t height, int32_t left, int32_t top,
                        int32_t w, int32_t h, const uint8_t *p, uint64_t n) {
    @autoreleasepool {
        encoded = nil;
        NSString *name = [[NSString alloc] initWithBytes:p length:n encoding:NSUTF8StringEncoding];
        if (!name.length || width != 1024 || height != 640) return 0;
        CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        CGContextRef c = CGBitmapContextCreate(NULL, width, height, 8, width*4, space, kCGImageAlphaNoneSkipLast);
        CGColorSpaceRelease(space);
        if (!c) return 0;
        CGContextSetGrayFillColor(c, 0.88, 1);
        CGContextFillRect(c, CGRectMake(0, 0, width, height));
        CGContextSetGrayFillColor(c, 1, 1);
        CGContextFillRect(c, CGRectMake(48, 36, 928, 568));
        CGRect bar = CGRectMake(48, 548, 928, 56);
        CGContextSetRGBFillColor(c, 0.13, 0.17, 0.25, 1);
        CGContextFillRect(c, bar);
        CGContextSetGrayFillColor(c, 1, 1);
        label(c, @"Workspace", bar, 21);
        button(c, @"History", CGRectMake(104, 82, w, h));
        button(c, @"Options", CGRectMake(704, 418, w, h));
        button(c, name, CGRectMake(left, height-top-h, w, h));

        CGImageRef image = CGBitmapContextCreateImage(c);
        CGContextRelease(c);
        if (!image) return 0;
        NSMutableData *jpeg = [NSMutableData data];
        CGImageDestinationRef out = CGImageDestinationCreateWithData((__bridge CFMutableDataRef)jpeg,
                                                                     CFSTR("public.jpeg"), 1, NULL);
        if (out) {
            NSDictionary *props = @{(__bridge NSString *)kCGImageDestinationLossyCompressionQuality:@0.86};
            CGImageDestinationAddImage(out, image, (__bridge CFDictionaryRef)props);
            if (CGImageDestinationFinalize(out)) encoded = [jpeg base64EncodedDataWithOptions:0];
            CFRelease(out);
        }
        CGImageRelease(image);
        return (int32_t)encoded.length;
    }
}

int32_t bd_model_byte_at(int32_t i) {
    if (i < 0 || (NSUInteger)i >= encoded.length) return -1;
    return ((const uint8_t *)encoded.bytes)[i];
}
