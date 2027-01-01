// The operator owns a separate, click-through cursor. This panel neither
// reads nor moves the Mac pointer. It can report presentation, never input.
#import "Marker.h"
#import <QuartzCore/QuartzCore.h>
#include <math.h>

typedef struct {
    CGDirectDisplayID display;
    CGFloat scale;
    CGRect bounds, screen, frame;
    CGPoint global, tip;
    BOOL arrived, quiet;
    CFTimeInterval drawnAt, presentedAt;
} BDMarker;

static BOOL locateMarker(BDMarker *m, CGPoint global, BOOL arrived, CGDirectDisplayID display,
                         CGRect bounds, NSRect screen, CGFloat scale) {
    const CGFloat size = 72;
    if (!display || !isfinite(scale) || scale <= 0 || !isfinite(global.x) || !isfinite(global.y) ||
        !CGRectContainsPoint(bounds, global) || !CGSizeEqualToSize(bounds.size, screen.size) ||
        NSWidth(screen) < size || NSHeight(screen) < size) return NO;
    // CG and AppKit coordinates are points, including at 2×. Flip once,
    // then keep the fractional part inside the integral window frame.
    NSPoint point = NSMakePoint(NSMinX(screen) + global.x - CGRectGetMinX(bounds),
                                NSMaxY(screen) - (global.y - CGRectGetMinY(bounds)));
    NSRect frame = NSMakeRect(MIN(MAX(floor(point.x-size/2), NSMinX(screen)), NSMaxX(screen)-size),
                              MIN(MAX(floor(point.y-size/2), NSMinY(screen)), NSMaxY(screen)-size),
                              size, size);
    *m = (BDMarker){ .display=display, .scale=scale, .bounds=bounds, .global=global,
        .screen=screen, .frame=frame, .tip={point.x-NSMinX(frame), NSMaxY(frame)-point.y}, .arrived=arrived };
    return YES;
}

static BOOL sameMarker(BDMarker a, BDMarker b) {
    return a.display && a.display == b.display && a.scale == b.scale && a.arrived == b.arrived &&
        CGRectEqualToRect(a.bounds,b.bounds) && CGRectEqualToRect(a.frame,b.frame) &&
        CGRectEqualToRect(a.screen,b.screen) && CGPointEqualToPoint(a.global,b.global) &&
        CGPointEqualToPoint(a.tip,b.tip);
}

// Never infer presentation from elapsed travel or a queued repaint. Wait
// for a display refresh strictly after the arrival draw, even for a jump.
static void markerRefresh(BDMarker *m, CFTimeInterval timestamp, BOOL visible) {
    if (!visible) { m->presentedAt = 0; return; }
    if (m->arrived && m->drawnAt > 0 && timestamp > m->drawnAt && !m->presentedAt)
        m->presentedAt = timestamp;
}

static BOOL markerDwelled(BDMarker m, BDMarker requested, CFTimeInterval now) {
    return m.arrived && m.presentedAt > 0 && now >= m.presentedAt + 0.090 && sameMarker(m,requested);
}

// The visible bar is an independent departure point. When its display
// differs, start just below the top edge of the destination display.
static CGPoint markerOrigin(BDMarker m, NSRect bar) {
    CGRect bounds = m.bounds;
    if (!NSIsEmptyRect(bar) && NSContainsRect(m.screen,bar)) {
        CGPoint origin = CGPointMake(CGRectGetMinX(bounds) + NSMidX(bar) - NSMinX(m.screen),
            CGRectGetMinY(bounds) + NSMaxY(m.screen) - NSMinY(bar) + 4);
        if (CGRectContainsPoint(bounds,origin)) return origin;
    }
    return CGPointMake(CGRectGetMidX(bounds),CGRectGetMinY(bounds)+48);
}

// The two reference recordings show a 34 × 36 pixel resting silhouette
// at 2×. Both the brief compression and the pulse pivot on the exact tip.
// These are presentation values only, independent of the dwell checks.
static CGFloat markerPhase(BDMarker m, CFTimeInterval now) {
    if (!m.arrived || !m.presentedAt || m.quiet) return 0;
    return MIN(1,MAX(0,(now-m.presentedAt)/0.220));
}

static CGFloat markerPulse(BDMarker m, CFTimeInterval now) {
    if (m.quiet) return 1;
    CGFloat remaining = 1 - markerPhase(m,now);
    return 1 - remaining*remaining;
}

static CGFloat markerPressure(BDMarker m, CFTimeInterval now) {
    CGFloat t = markerPhase(m,now);
    CGFloat amount = t <= 0.23 ? t/0.23 : (1-t)/0.77;
    return 1 - 0.165*amount*amount*(3-2*amount);
}

// Match the rounded, white-edged silhouette used by draw_cursor. Reflect
// at the display boundary without ever shifting the inspected point.
static void drawMarker(CGContextRef ctx, BDMarker m, CFTimeInterval now) {
    CGContextSaveGState(ctx);
    CGContextTranslateCTM(ctx,m.tip.x,m.tip.y);
    if (m.arrived) {
        CGFloat t = markerPulse(m,now);
        CGFloat r = 3 + 11*t;
        CGRect halo = CGRectMake(-r,-r,2*r,2*r);
        CGContextSetRGBFillColor(ctx,0.92,0.157,0.275,0.08-0.055*t);
        CGContextFillEllipseInRect(ctx,halo);
        CGContextSetRGBStrokeColor(ctx,1,1,1,0.74-0.32*t);
        CGContextSetLineWidth(ctx,2.6);
        CGContextStrokeEllipseInRect(ctx,halo);
        CGContextSetRGBStrokeColor(ctx,0.92,0.157,0.275,0.88-0.48*t);
        CGContextSetLineWidth(ctx,1.2);
        CGContextStrokeEllipseInRect(ctx,halo);
    }
    // Include the antialiased rim at both native backing scales.
    CGFloat s = 1.018 * markerPressure(m,now);
    CGContextScaleCTM(ctx, m.global.x > CGRectGetMaxX(m.bounds)-18 ? -s : s,
                           m.global.y > CGRectGetMaxY(m.bounds)-19 ? -s : s);
    CGContextTranslateCTM(ctx,-1.35,-1.35);
    CGColorRef shade = CGColorCreateSRGB(0.14,0.02,0.05,0.60);
    CGContextSetShadowWithColor(ctx,CGSizeMake(0,-1.5),3.5,shade);
    CGColorRelease(shade);
    CGContextBeginPath(ctx);
    CGContextMoveToPoint(ctx,0.70,4.35);
    CGContextAddCurveToPoint(ctx,0.01,1.98,2.09,0.01,4.50,0.72);
    CGContextAddLineToPoint(ctx,14.55,4.19);
    CGContextAddCurveToPoint(ctx,17.07,5.01,17.32,8.57,14.63,9.68);
    CGContextAddLineToPoint(ctx,12.49,10.47);
    CGContextAddCurveToPoint(ctx,11.06,10.98,10.57,11.32,10.25,12.84);
    CGContextAddLineToPoint(ctx,9.56,15.42);
    CGContextAddCurveToPoint(ctx,8.69,17.99,4.99,18.02,4.08,15.50);
    CGContextClosePath(ctx);
    CGContextSetRGBFillColor(ctx,0.88,0.065,0.22,1);
    CGContextSetRGBStrokeColor(ctx,1,1,1,1);
    CGContextSetLineJoin(ctx,kCGLineJoinRound);
    CGContextSetLineWidth(ctx,1.22);
    CGContextDrawPath(ctx,kCGPathFillStroke);
    CGContextRestoreGState(ctx);
}

#ifndef BD_MARKER_FIXTURE
#import "Drive.h"
@interface BDMarkerPanel : NSPanel
@end
@implementation BDMarkerPanel
- (BOOL)canBecomeKeyWindow { return NO; }
- (BOOL)canBecomeMainWindow { return NO; }
- (NSRect)constrainFrameRect:(NSRect)frame toScreen:(NSScreen *)screen {
    (void)screen;
    return frame; // The destination can be in the Dock or menu bar.
}
@end

static BDMarker marker;
static BDMarkerPanel *panel;
static CADisplayLink *refresh;

static BOOL visibleMarker(void) {
    return panel.visible && !NSApp.hidden && (panel.occlusionState & NSWindowOcclusionStateVisible) &&
        NSEqualRects(panel.frame,marker.frame) && panel.backingScaleFactor == marker.scale &&
        [panel.screen.deviceDescription[@"NSScreenNumber"] unsignedIntValue] == marker.display;
}

@interface BDMarkerView : NSView
@end
@implementation BDMarkerView
- (BOOL)isFlipped { return YES; }
- (NSView *)hitTest:(NSPoint)point { (void)point; return nil; }
- (void)drawRect:(NSRect)dirty {
    CGContextRef ctx = NSGraphicsContext.currentContext.CGContext;
    if (!ctx) return;
    CGContextClearRect(ctx,dirty);
    if (!marker.display) return;
    drawMarker(ctx,marker,CACurrentMediaTime());
    if (marker.arrived && !marker.drawnAt && NSContainsRect(dirty,self.bounds))
        marker.drawnAt = CACurrentMediaTime();
}
- (void)refreshed:(CADisplayLink *)link {
    if (link != refresh) return;
    markerRefresh(&marker,link.timestamp,visibleMarker());
    if (!marker.quiet && marker.presentedAt && link.timestamp < marker.presentedAt + 0.250)
        [self setNeedsDisplay:YES];
}
@end

static BOOL positionMarker(BDMarker *out, CGPoint global, BOOL arrived) {
    if (!NSApp || NSApp.hidden) return NO;
    for (NSScreen *screen in NSScreen.screens) {
        CGDirectDisplayID display = [screen.deviceDescription[@"NSScreenNumber"] unsignedIntValue];
        if (locateMarker(out,global,arrived,display,CGDisplayBounds(display),screen.frame,
                         screen.backingScaleFactor)) return YES;
    }
    return NO;
}

BOOL bd_marker_origin(CGPoint destination, CGPoint *origin) {
    if (!origin || !NSThread.isMainThread) return NO;
    @autoreleasepool {
        BDMarker next;
        if (!positionMarker(&next,destination,NO)) return NO;
        if (marker.display == next.display && visibleMarker() &&
            CGRectEqualToRect(marker.bounds,next.bounds)) {
            *origin = marker.global;
            return YES;
        }
        NSRect bar = NSZeroRect;
        for (NSWindow *window in NSApp.windows) {
            if (window.visible && [window.accessibilityIdentifier isEqual:@"BloodDrive.Bar"]) {
                bar = window.frame;
                break;
            }
        }
        *origin = markerOrigin(next,bar);
        return YES;
    }
}

void bd_marker_clear(void) {
    if (!NSThread.isMainThread) return;
    marker = (BDMarker){0};
    [refresh invalidate];
    refresh = nil;
    if (panel.visible) [panel orderOut:nil];
}

BOOL bd_marker_show(CGPoint global, BOOL arrived) {
    if (!NSThread.isMainThread) return NO;
    @autoreleasepool {
        BDMarker next;
        if (!positionMarker(&next,global,arrived)) { bd_marker_clear(); return NO; }
        if (sameMarker(marker,next) && panel.visible) return YES;
        [refresh invalidate];
        refresh = nil;
        marker = next;
        marker.quiet = arrived && (bd_reduce() || (bd_preference_flags() & 64));
        if (!panel) {
            panel = [[BDMarkerPanel alloc] initWithContentRect:marker.frame
                styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
                backing:NSBackingStoreBuffered defer:NO];
            panel.backgroundColor = NSColor.clearColor;
            panel.opaque = NO;
            panel.hasShadow = NO;
            panel.hidesOnDeactivate = NO;
            panel.ignoresMouseEvents = YES;
            panel.animationBehavior = NSWindowAnimationBehaviorNone;
            panel.level = NSStatusWindowLevel + 1;
            panel.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces |
                NSWindowCollectionBehaviorFullScreenAuxiliary | NSWindowCollectionBehaviorStationary |
                NSWindowCollectionBehaviorIgnoresCycle;
            panel.contentView = [[BDMarkerView alloc] initWithFrame:(NSRect){NSZeroPoint,marker.frame.size}];
            panel.accessibilityElement = NO;
            panel.contentView.accessibilityElement = NO;
        }
        [panel setFrame:marker.frame display:NO];
        [panel.contentView setNeedsDisplay:YES];
        if (!panel.visible) [panel orderFrontRegardless];
        [panel displayIfNeeded];
        if (!panel.visible || !NSEqualRects(panel.frame,marker.frame)) { bd_marker_clear(); return NO; }
        if (arrived) {
            refresh = [panel displayLinkWithTarget:panel.contentView selector:@selector(refreshed:)];
            if (!refresh) { bd_marker_clear(); return NO; }
            [refresh addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
        }
        return YES;
    }
}

BOOL bd_marker_ready(CGPoint global) {
    if (!NSThread.isMainThread) return NO;
    @autoreleasepool {
        BDMarker requested;
        if (!positionMarker(&requested,global,YES) || !sameMarker(marker,requested)) {
            bd_marker_clear();
            return NO;
        }
        if (!visibleMarker()) { marker.presentedAt = 0; return NO; }
        return markerDwelled(marker,requested,CACurrentMediaTime());
    }
}
#endif
