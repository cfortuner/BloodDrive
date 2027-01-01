// Offscreen. Exercise the actual geometry, presentation checks and painter
// with a fake display and an in-memory target. No window or input services.
#import "Drive.h"
#define BD_MARKER_FIXTURE
#import "../mac/Marker.m"

enum { Width = 800, Height = 440 };
static int frame;
static const char *states[] = {"idle","listening","typing","moving","held",
    "handoff","review","arrival","reduced","revoked"};
static NSRect bar;
NSString *bd_paint_feedback(void);

static void check(BOOL condition, const char *message) {
    if (!condition) { fprintf(stderr,"marker [%d] %s\n",frame,message); exit(1); }
}

static void checkGlide(void) {
    // Remaining distance in the 60 Hz address-field approach, in pixels.
    const double remaining[] = {862,833,486,219,83,29,6,0};
    for (int i=0; i<8; ++i) {
        double y = 862*(1-bd_marker_glide(i/11.0));
        check(fabs(y-remaining[i]) <= 1,"flight moved off the recorded path");
    }
    double prior = 0;
    for (int i=0; i<=1200; ++i) {
        double p = bd_marker_glide(i/1200.0);
        check(p >= prior && p <= 1 && (i == 1200 || p < 1),"motion reversed or overshot");
        prior = p;
    }
    check(bd_marker_glide(-1) == 0 && bd_marker_glide(1) == 1 && bd_marker_glide(2) == 1,
          "arrival timing or endpoint changed");
}

static void checkPresentation(CGFloat scale) {
    NSRect bounds = NSMakeRect(-800,-220,Width,Height);
    NSRect screen = NSMakeRect(-800,640,Width,Height);
    BDMarker m;
    CGPoint target = CGPointMake(-200.25,0.5);
    check(locateMarker(&m,target,YES,2,bounds,screen,scale), "missing target");
    check(NSMinX(m.frame)+m.tip.x == target.x && NSMaxY(m.frame)-m.tip.y == 859.5,
          "negative-origin display or fractional tip shifted");
    check(CGPointEqualToPoint(markerOrigin(m,NSZeroRect),CGPointMake(-400,-172)), "wrong fallback");
    check(CGPointEqualToPoint(markerOrigin(m,NSMakeRect(-475,940,200,40)),CGPointMake(-375,-76)),
          "glide did not start below the bar");
    markerRefresh(&m,10,YES);
    check(!markerDwelled(m,m,11), "timer substituted for arrival draw");
    m.drawnAt = 11;
    markerRefresh(&m,11,YES);
    check(!markerDwelled(m,m,12), "same refresh authorized input");
    markerRefresh(&m,12,YES);
    check(!markerDwelled(m,m,12.089) && markerDwelled(m,m,12.091), "arrival dwell lost");
    check(markerPressure(m,12) == 1 && fabs(markerPressure(m,12.05)-0.835)<0.001 &&
          markerPressure(m,12.23) == 1, "arrival compression and recovery");
    BDMarker other = m;
    other.scale += 1;
    check(!markerDwelled(m,other,13), "scale change retained arrival");
    other = m;
    other.global.x += 0.25;
    check(!markerDwelled(m,other,13), "shifted point reused arrival");
    other = m;
    other.display++;
    check(!markerDwelled(m,other,13), "display change retained arrival");
    other = m;
    other.frame.size.width--;
    check(!markerDwelled(m,other,13), "resized marker retained arrival");
    other = m;
    other.arrived = NO;
    check(!markerDwelled(other,other,13), "in-flight draw counted as arrival");
    markerRefresh(&m,13,NO);
    check(!markerDwelled(m,m,14), "occluded cursor retained arrival");
    m.quiet = YES;
    check(markerPulse(m,12) == markerPulse(m,20), "Reduce Motion pulsed");
    check(markerPressure(m,12.05) == 1,"Reduce Motion compressed");
    markerRefresh(&m,14,YES);
    check(!markerDwelled(m,m,14) && markerDwelled(m,m,14.1), "Reduce Motion skipped dwell");
    m = (BDMarker){0};
    markerRefresh(&m,15,YES);
    check(!markerDwelled(m,m,16), "late callback revived a cleared marker");
    check(!locateMarker(&m,CGPointMake(0,0),YES,2,bounds,screen,scale) &&
          !locateMarker(&m,CGPointMake(-800,220),YES,2,bounds,screen,scale) &&
          !locateMarker(&m,CGPointMake(NAN,0),YES,2,bounds,screen,scale) &&
          !locateMarker(&m,CGPointMake(-801,0),YES,2,bounds,screen,scale) &&
          locateMarker(&m,CGPointMake(-800,-220),YES,2,bounds,screen,scale) &&
          CGPointEqualToPoint(m.tip,CGPointZero), "invalid display edge accepted or valid corner lost");
}

static int ruby(CGContextRef ctx, int scale, int x, int y, int w, int h) {
    const uint8_t *pixels = CGBitmapContextGetData(ctx);
    int total = 0;
    for (int j=y*scale; j<(y+h)*scale; ++j) {
        for (int i=x*scale; i<(x+w)*scale; ++i) {
            const uint8_t *p = pixels + 4*(j*Width*scale + i);
            if (p[2]>110 && p[2]-p[1]>45 && p[2]-p[0]>35) total++;
        }
    }
    return total;
}

// Measure the resting outline including the white rim. Exclude the soft
// shadow and the pulse, which is drawn only after arrival.
static void checkSilhouette(CGContextRef ctx, CGPoint tip, int scale) {
    const uint8_t *pixels = CGBitmapContextGetData(ctx);
    int left = 100, top = 100, right = -100, bottom = -100;
    for (int j=-4*scale; j<24*scale; ++j) for (int i=-4*scale; i<24*scale; ++i) {
        int x = (int)tip.x*scale+i, y = (int)tip.y*scale+j;
        const uint8_t *p = pixels + 4*(y*Width*scale+x);
        BOOL face = p[2] > 130 && p[2]-p[1] > 55;
        BOOL rim = p[0] > (scale == 1 ? 135 : 244);
        if (!face && !rim) continue;
        left = MIN(left,i);
        top = MIN(top,j);
        right = MAX(right,i);
        bottom = MAX(bottom,j);
    }
    int w = right-left+1, h = bottom-top+1;
    printf("Marker at %dx: %d × %d pixels, tip inset (%d, %d)\n",scale,w,h,-left,-top);
    check(abs(w-17*scale) <= 1 && abs(h-18*scale) <= 1,"cursor silhouette size");
    check(abs(left) <= 2*scale && abs(top) <= 2*scale,"hotspot moved off the tip");
}

static void snapshot(int scale) {
    CGColorSpaceRef rgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef ctx = CGBitmapContextCreate(NULL,Width*scale,Height*scale,8,4*Width*scale,rgb,
        kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
    CGColorSpaceRelease(rgb);
    check(ctx != NULL,"bitmap allocation failed");
    [NSGraphicsContext saveGraphicsState];
    [NSGraphicsContext setCurrentContext:[NSGraphicsContext graphicsContextWithCGContext:ctx flipped:YES]];
    CGContextTranslateCTM(ctx,0,Height*scale);
    CGContextScaleCTM(ctx,scale,-scale);
    NSRect screen = NSMakeRect(0,0,Width,Height);
    [[NSColor colorWithWhite:scale == 1 ? 0.16 : 0.92 alpha:1] setFill];
    NSRectFill(screen);
    BOOL preview = frame == 3 || (frame >= 6 && frame <= 8);
    if (preview) {
        [[NSColor colorWithWhite:scale == 1 ? 0.32 : 1 alpha:1] setFill];
        [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(184,201,432,38) xRadius:11 yRadius:11] fill];
        [@"Search this store" drawAtPoint:NSMakePoint(200,211) withAttributes:@{
            NSFontAttributeName:[NSFont systemFontOfSize:14],
            NSForegroundColorAttributeName:scale == 1 ? NSColor.whiteColor : NSColor.darkGrayColor}];
    }
    bd_paint_replay(scale);
    if (frame == 2) {
        // Synthetic typed draft in the field reserved for the AppKit editor.
        [@"Show me the search field" drawAtPoint:NSMakePoint(NSMinX(bar)+16,NSMinY(bar)+12)
            withAttributes:@{NSFontAttributeName:[NSFont systemFontOfSize:13 weight:NSFontWeightMedium],
                             NSForegroundColorAttributeName:NSColor.whiteColor}];
    }
    check((ruby(ctx,scale,574,194,52,52) > 16*scale*scale) == preview,
          "first frame lacks a control preview or revoked target remained visible");
    if (frame == 3 || frame == 7 || frame == 8) {
        BOOL arrived = frame != 3;
        CGPoint p = arrived ? CGPointMake(600,220) : CGPointMake(492,154);
        BDMarker m;
        check(locateMarker(&m,p,arrived,2,screen,screen,scale),"cursor unavailable");
        m.presentedAt = 1;
        m.quiet = frame == 8;
        CGContextTranslateCTM(ctx,NSMinX(m.frame),Height-NSMaxY(m.frame));
        drawMarker(ctx,m,1.08);
        if (!arrived) checkSilhouette(ctx,p,scale);
        check(ruby(ctx,scale,p.x,p.y,23,26) > 90*scale*scale,"red cursor missing at the target");
        check((ruby(ctx,scale,p.x-18,p.y-18,18,18)>0) == arrived,"incorrect arrival pulse");
    }
    [NSGraphicsContext restoreGraphicsState];
    CGImageRef image = CGBitmapContextCreateImage(ctx);
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithCGImage:image];
    NSData *png = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    NSString *path = [NSString stringWithFormat:@"%s-%dx.png",states[frame],scale];
    check([png writeToFile:path atomically:YES],"could not save preview");
    CGImageRelease(image);
    CGContextRelease(ctx);
}

void bd_layout(double x, double y, double w, double status, double nx, double ny, int32_t flags) {
    (void)status; (void)nx; (void)ny;
    bar = NSMakeRect(x-w/2,y,w,40);
    check((flags & 1) && ((flags & 512) != 0) == (frame != 0 && frame != 2),"incorrect Stop state");
    check(((flags & 2) != 0) == (frame == 2),"unexpected text editor");
    check(((flags & 16384) != 0) == (frame == 1),"incorrect microphone state");
    check(((flags & 8192) != 0) == (frame == 1),"incorrect microphone session state");
}
void bd_present(void) {
    @autoreleasepool {
        check(frame < 10,"unexpected preview frame");
        NSString *feedback = bd_paint_feedback();
        if (frame == 1) check([feedback containsString:@"Listening"],"missing listening status");
        if (frame == 4 || frame == 9) check([feedback containsString:@"Paused"],"missing hold");
        if (frame == 5) check([feedback containsString:@"Your turn"],"missing handoff");
        if (frame == 6) check([feedback containsString:@"Review"] && [feedback containsString:@"Click"],
                              "missing immediate review guidance");
        for (int scale=1; scale<=2; ++scale) snapshot(scale);
        frame++;
    }
}
void bd_shutdown(void) {
    check(frame == 10,"incomplete preview set");
    checkGlide();
    checkPresentation(1);
    checkPresentation(2);
    puts("PASS  marker geometry, refresh, dwell, invalidation and 20 offscreen previews");
}

int32_t bd_open(void) { abort(); }
int32_t bd_poll(int32_t delay) { (void)delay; abort(); }
double bd_now(void) { abort(); }
double bd_width(void) { return Width; }
double bd_height(void) { return Height; }
double bd_safe_top(void) { return 18; }
double bd_safe_bottom(void) { return Height - 18; }
double bd_x(void) { abort(); }
double bd_y(void) { abort(); }
int32_t bd_reduce(void) { return 0; }
int32_t bd_has_draft(void) { return 0; }
int32_t bd_input_length(void) { abort(); }
int32_t bd_input_byte(int32_t index) { (void)index; abort(); }
void bd_input_accepted(void) { abort(); }
