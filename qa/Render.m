// Deterministic test host, linked only by qa/render.sh. The Blood executable
// still owns its real event loop, layout, animation, artwork and text.
#import "Drive.h"

enum { Width = 1352, Height = 878, Seconds = 33 };
static int scale, fps, frame;
static bool sequence, playing, visible, movie;
static CGColorSpaceRef rgb;
static CGContextRef backdrop;
static CGContextRef prior;
static bool verifyReuse, reuseInk;
static CGRect bar, status;
static unsigned checked;

static void require(bool ok, const char *reason) {
    if (!ok) {
        fprintf(stderr, "render: %s\n", reason);
        exit(1);
    }
}

static CGContextRef bitmap(void) {
    CGContextRef context = CGBitmapContextCreate(NULL, Width * scale, Height * scale, 8, 4 * Width * scale,
        rgb, kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
    require(context != NULL, "bitmap allocation failed");
    return context;
}

int32_t bd_open(void) {
    @autoreleasepool {
        NSDictionary *env = NSProcessInfo.processInfo.environment;
        scale = [env[@"SCALE"] intValue];
        fps = [env[@"FPS"] intValue];
        sequence = [env[@"SEQUENCE"] boolValue];
        rgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        backdrop = bitmap();
        const CGFloat charcoal[] = { 0.205, 0.225, 0.255, 1, 0.067, 0.071, 0.085, 1 };
        const CGFloat daylight[] = { 0.992, 0.984, 0.980, 1, 0.839, 0.852, 0.877, 1 };
        const CGFloat *colors = [env[@"BACKDROP"] isEqual:@"light"] ? daylight : charcoal;
        CGGradientRef gradient = CGGradientCreateWithColorComponents(rgb, colors, NULL, 2);
        CGPoint center = CGPointMake(Width * scale * 0.46, Height * scale * 0.70);
        CGContextDrawRadialGradient(backdrop, gradient, center, 0, center, Width * scale * 0.69,
                                    kCGGradientDrawsAfterEndLocation);
        CGGradientRelease(gradient);
        movie = [env[@"MOVIE"] boolValue];
        verifyReuse = [env[@"VERIFY_REUSE"] boolValue];
        return 1;
    }
}

// Sample after each stroke and also during the streaming caption.
static NSString *snapshotName(void) {
    const int ms[] = { 1500, 6100, 10200, 14400, 18200, 21850, 25200, 27800 };
    NSArray *names = @[@"pointer", @"arrow", @"ring", @"highlight", @"box", @"drag", @"reveal", @"caption"];
    for (NSUInteger i = 0; i < names.count; ++i) {
        if (frame == (ms[i] * fps + 500) / 1000) return names[i];
    }
    return nil;
}

// Inspect rendered pixels, not just the presence of drawing commands. Broad
// color thresholds tolerate OS font and antialiasing differences at both DPIs.
static void checkPixels(NSString *name, const uint8_t *pixels) {
    static int revealArea;
    const uint8_t *base = CGBitmapContextGetData(backdrop);
    int stop = 0, square = 0, type = 0, ink = 0, marker = 0;
    int cursor = 0, rim = 0, paper = 0, caret = 0;
    // The action sits 18 points inside the bar's right edge. The recorded
    // repaint bounds include four extra points above and on either side.
    int stopX = (int)((CGRectGetMaxX(bar) - 22) * scale);
    int stopY = (int)((CGRectGetMinY(bar) + 24) * scale);
    for (int y = 0; y < Height * scale; ++y) {
        for (int x = 0; x < Width * scale; ++x, pixels += 4, base += 4) {
            // Unchanged points on a light desktop should never count as text.
            if (!memcmp(pixels, base, 4)) continue;
            int b = pixels[0], g = pixels[1], r = pixels[2];
            bool white = r > 218 && g > 208 && b > 208;
            bool ruby = r > 145 && r < 215 && g < 60 && b > g + 13 && b < 97;
            if (y < stopY + 19 * scale) {
                int dx = x - stopX, dy = y - stopY;
                if (dx*dx + dy*dy <= 100 * scale * scale && white) ++stop;
                // Only count the central 8 pt square. The surrounding pill
                // is also charcoal and must not mask a missing stop glyph.
                if (dx >= -4*scale && dx < 4*scale && dy >= -4*scale && dy < 4*scale &&
                    abs(r - 36) <= 8 && abs(g - 35) <= 8 && abs(b - 36) <= 8) ++square;
                continue;
            }
            // Exclude the top bar and distinguish the scarlet pen from the
            // darker, smaller ruby pointer that accompanies a drawing.
            if (r > 209 && g < 82 && b < 119 && b > g + 9) ++ink;
            if (y < 155 * scale) continue;
            if (y < 380 * scale && x > Width / 2 * scale) {
                if (ruby) ++cursor;
                if (r > 245 && g > 245 && b > 245) ++rim;
            }
            if (white && y > 380 * scale) ++type;
            if (r <= 45 && g <= 39 && b <= 42) ++paper;
            if (r > 230 && g > 130 && g < 218 && b > g && b < 230) ++marker;
            if (r > 235 && g > 80 && g < 120 && b > 100 && b < 145) ++caret;
        }
    }
    int area = scale * scale;
    require(stop > 150 * area && square > 40 * area, "missing white and charcoal stop control");
    require(type > 120 * area, "missing caption or text");
    if ([name isEqual:@"pointer"]) {
        require(cursor > 40 * area, "missing ruby pointer");
        require(rim > 6 * area, "missing white pointer outline");
    }
    if ([name isEqual:@"arrow"] || [name isEqual:@"ring"] || [name isEqual:@"box"])
        require(ink > 90 * area, "missing scarlet annotation");
    if ([name isEqual:@"highlight"]) require(marker > 500 * area, "missing rose marker fill");
    if ([name isEqual:@"drag"]) require(caret > 120 * area, "missing activity chart line");
    if ([name isEqual:@"reveal"]) {
        require(caret > 60 * area, "missing rose caption caret");
        revealArea = paper;
    }
    if ([name isEqual:@"caption"]) {
        require(caret < 10 * area, "caption caret did not disappear");
        require(revealArea > 0 && paper > revealArea, "caption did not expand during reveal");
    }
}

// AppKit repaints the command bar and task independently. Prove that every
// pixel outside those exact rectangles is stable on each reused frame.
static void verifyUnchangedInk(CGContextRef current) {
    if (reuseInk) {
        require(prior != NULL, "no previous frame to reuse");
        size_t stride = CGBitmapContextGetBytesPerRow(current);
        const uint8_t *a = CGBitmapContextGetData(prior);
        const uint8_t *b = CGBitmapContextGetData(current);
        for (int y = 0; y < Height * scale; ++y, a += stride, b += stride) {
            if (!memcmp(a,b,stride)) continue;
            CGRect r = y < CGRectGetMinY(status)*scale ? bar : status;
            require(y >= CGRectGetMinY(r)*scale && y < CGRectGetMaxY(r)*scale, "changed ink row");
            size_t left = CGRectGetMinX(r)*scale*4, right = CGRectGetMaxX(r)*scale*4;
            require(left <= right && right <= stride &&
                    !memcmp(a,b,left) && !memcmp(a+right,b+right,stride-right), "changed ink outside panels");
        }
        checked++;
    }
    if (prior) CGContextRelease(prior);
    prior = CGContextRetain(current);
}

static void render(void) {
    NSString *name = snapshotName();
    if (!sequence && !name && !movie && !verifyReuse) return;
    if (name) require(visible && !CGRectIsEmpty(bd_paint_bounds()), "empty tour checkpoint");

    CGContextRef ctx = bitmap();
    uint8_t *dst = CGBitmapContextGetData(ctx);
    size_t bytes = CGBitmapContextGetBytesPerRow(ctx) * Height * scale;
    memcpy(dst, CGBitmapContextGetData(backdrop), bytes);
    [NSGraphicsContext saveGraphicsState];
    [NSGraphicsContext setCurrentContext:[NSGraphicsContext graphicsContextWithCGContext:ctx flipped:YES]];
    CGContextTranslateCTM(ctx, 0, Height * scale);
    CGContextScaleCTM(ctx, scale, -scale);
    if (visible) bd_paint_replay(scale);
    [NSGraphicsContext restoreGraphicsState];

    if (name) checkPixels(name, dst);
    if (verifyReuse) verifyUnchangedInk(ctx);
    if (sequence || name) {
        CGImageRef image = CGBitmapContextCreateImage(ctx);
        NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithCGImage:image];
        NSData *png = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
        CGImageRelease(image);
        if (name) require([png writeToFile:[name stringByAppendingString:@".png"] atomically:YES],
                          "could not write snapshot");
        if (sequence) require([png writeToFile:[NSString stringWithFormat:@"frame-%04d.png", frame]
                                    atomically:YES], "could not write sequence");
    }
    if (movie) {
        // Stream raw BGRA rows. Keeping images in memory avoids thousands of
        // temporary PNG files and no encoder is linked into the app or tests.
        require(fwrite(dst, 1, bytes, stdout) == bytes, "movie stream interrupted");
    }
    CGContextRelease(ctx);
}

int32_t bd_poll(int32_t delay_ms) {
    // Commit the preceding frame here, since Blood may skip bd_present on an
    // unchanged scene. The movie still needs one frame per time step.
    @autoreleasepool {
        if (!playing) {
            playing = true;
            return BD_TOUR;
        }
        render();
        ++frame;
        return frame >= Seconds * fps ? BD_QUIT : BD_TICK;
    }
}

void bd_shutdown(void) {
    @autoreleasepool {
        if (movie) require(fflush(stdout) == 0, "movie stream did not finish");
        require(frame == Seconds * fps, "tour ended before the last frame");
        if (verifyReuse) {
            require(checked > 5u * fps, "expected at least five seconds of desktop reuse");
            fprintf(stderr, "Verified %u frames with unchanged desktop artwork\n",checked);
            if (prior) CGContextRelease(prior);
        }
        CGContextRelease(backdrop);
        CGColorSpaceRelease(rgb);
    }
}

double bd_now(void) { return 10000.0 + 1000.0 * frame / fps; }
double bd_width(void) { return Width; }
double bd_height(void) { return Height; }
double bd_safe_top(void) { return 32; }
double bd_safe_bottom(void) { return Height - 32; }
double bd_x(void) { return 0; }
double bd_y(void) { return Height - 1; }
int32_t bd_reduce(void) { return 0; }
int32_t bd_has_draft(void) { return 0; }
int32_t bd_input_length(void) { return 0; }
int32_t bd_input_byte(int32_t index) { return 0; }
void bd_input_accepted(void) {}
void bd_set_draft(const uint8_t *p, uint64_t n) { (void)p; (void)n; }
void bd_layout(double cx, double y, double width, double statusWidth, double nx, double ny, int32_t flags) {
    visible = (flags & 1) != 0;
    reuseInk = (flags & 256) != 0;
    bar = CGRectIntegral(CGRectMake(cx-width*.5-4,y-4,width+8,44));
    status = CGRectIntegral(CGRectMake(cx-statusWidth*.5,y+44,statusWidth,28));
}
void bd_present(void) {}
