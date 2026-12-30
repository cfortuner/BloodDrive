// Blood records one frame in display-local points. AppKit may ask any of the
// flipped views to repaint all or part of the last committed frame later.
#import "Drive.h"
#import <CoreText/CoreText.h>
#include <math.h>

typedef void (^BDPaintOp)(CGContextRef, CGRect);
static NSMutableArray<BDPaintOp> *front, *back;
static NSMutableArray<NSMutableArray<BDPaintOp> *> *groups;
static CGRect frontBounds, backBounds;

void bd_paint_begin(void) {
    if (!back) back = [[NSMutableArray alloc] init];
    [back removeAllObjects];
    [groups removeAllObjects];
    backBounds = CGRectNull;
}

static void record(CGRect bounds, void (^paint)(CGContextRef)) {
    if (CGRectIsEmpty(bounds) || !isfinite(bounds.origin.x) || !isfinite(bounds.origin.y)
        || !isfinite(bounds.size.width) || !isfinite(bounds.size.height)) return;
    // Include fractional edge pixels and antialiasing when invalidating a view.
    CGRect area = CGRectIntegral(CGRectInset(bounds, -1, -1));
    backBounds = CGRectUnion(backBounds, area);
    NSMutableArray<BDPaintOp> *target = groups.lastObject ?: back;
    [target addObject:^(CGContextRef ctx, CGRect clip) {
        if (CGRectIntersectsRect(clip, area)) paint(ctx);
    }];
}

// Apply opacity once to the composited group, keeping overlapping pen strokes
// and compound paths seamless when the whole object fades.
void bd_group_begin(double x, double y, double w, double h, double opacity) {
    if (!groups) groups = [[NSMutableArray alloc] init];
    NSMutableArray<BDPaintOp> *members = [[NSMutableArray alloc] init];
    CGRect area = CGRectMake(x, y, w, h);
    record(area, ^(CGContextRef ctx) {
        if (!(opacity > 0)) return;
        CGContextSaveGState(ctx);
        CGContextClipToRect(ctx, area);
        if (opacity < 1) {
            CGContextSetAlpha(ctx, opacity);
            CGContextBeginTransparencyLayerWithRect(ctx, area, NULL);
        }
        CGRect clip = CGContextGetClipBoundingBox(ctx);
        for (BDPaintOp op in members) op(ctx, clip);
        if (opacity < 1) CGContextEndTransparencyLayer(ctx);
        CGContextRestoreGState(ctx);
    });
    [groups addObject:members];
}

void bd_group_end(void) {
    [groups removeLastObject];
}

void bd_paint_end(void) {
    NSMutableArray<BDPaintOp> *old = front;
    front = back;
    back = old;
    frontBounds = backBounds;
}

CGRect bd_paint_bounds(void) {
    return front.count ? frontBounds : CGRectNull;
}

void bd_paint_replay(void) {
    CGContextRef ctx = NSGraphicsContext.currentContext.CGContext;
    if (!ctx || !front.count) return;
    CGContextSaveGState(ctx);
    CGAffineTransform priorText = CGContextGetTextMatrix(ctx);
    CGRect clip = CGContextGetClipBoundingBox(ctx);
    CGContextSetShouldAntialias(ctx, true);
    CGContextSetLineJoin(ctx, kCGLineJoinRound);
    CGContextSetLineCap(ctx, kCGLineCapRound);
    CGContextSetTextMatrix(ctx, CGAffineTransformMakeScale(1, -1));
    for (BDPaintOp op in front) op(ctx, clip);
    CGContextSetTextMatrix(ctx, priorText);
    CGContextRestoreGState(ctx);
}

static inline CGFloat channel(uint64_t color, unsigned shift) {
    return ((color >> shift) & 255) / 255.0;
}

static inline void fillColor(CGContextRef ctx, uint64_t rgba) {
    CGContextSetRGBFillColor(ctx, channel(rgba, 24), channel(rgba, 16),
                             channel(rgba, 8), channel(rgba, 0));
}

static inline void strokeColor(CGContextRef ctx, uint64_t rgba, double width) {
    CGContextSetRGBStrokeColor(ctx, channel(rgba, 24), channel(rgba, 16),
                               channel(rgba, 8), channel(rgba, 0));
    CGContextSetLineWidth(ctx, width);
}

static void addShape(CGContextRef ctx, CGRect bounds, double radius, bool ellipse) {
    if (ellipse) {
        CGContextAddEllipseInRect(ctx, bounds);
    } else if (radius > 0) {
        CGFloat r = fmin(radius, fmin(bounds.size.width, bounds.size.height) * 0.5);
        CGPathRef p = CGPathCreateWithRoundedRect(bounds, r, r, NULL);
        CGContextAddPath(ctx, p);
        CGPathRelease(p);
    } else {
        CGContextAddRect(ctx, bounds);
    }
}

static void shape(CGRect rect, double radius, bool ellipse, uint64_t fill,
                  uint64_t border, double stroke) {
    if (!(fill & 255) && (!(border & 255) || stroke <= 0)) return;
    record(rect, ^(CGContextRef ctx) {
        if (fill & 255) {
            fillColor(ctx, fill);
            addShape(ctx, rect, radius, ellipse);
            CGContextFillPath(ctx);
        }
        if ((border & 255) && stroke > 0) {
            double d = stroke * 0.5;
            CGRect inner = CGRectInset(rect, d, d);
            if (CGRectIsEmpty(inner)) return;
            strokeColor(ctx, border, stroke);
            addShape(ctx, inner, radius - d, ellipse);
            CGContextStrokePath(ctx);
        }
    });
}

void bd_box(double x, double y, double w, double h, double radius,
            uint64_t fill, uint64_t border, double stroke) {
    shape(CGRectMake(x, y, w, h), radius, false, fill, border, stroke);
}

void bd_oval(double x, double y, double w, double h,
             uint64_t fill, uint64_t border, double stroke) {
    shape(CGRectMake(x, y, w, h), 0, true, fill, border, stroke);
}

void bd_shadow(double x, double y, double w, double h, double radius,
               double blur, double dy, uint64_t color) {
    if (!(color & 255) || w <= 0 || h <= 0) return;
    CGRect rect = CGRectMake(x, y, w, h);
    double pad = fmax(0, blur) * 2 + fabs(dy) + 2;
    CGRect bounds = CGRectInset(rect, -pad, -pad);
    record(bounds, ^(CGContextRef ctx) {
        CGContextSaveGState(ctx);
        // Mask the source so a translucent fill won't show a second solid layer.
        CGContextAddRect(ctx, bounds);
        addShape(ctx, rect, radius, false);
        CGContextEOClip(ctx);
        CGColorRef shadow = CGColorCreateSRGB(channel(color, 24), channel(color, 16),
                                              channel(color, 8), channel(color, 0));
        // Quartz shadow offsets stay in unflipped coordinates.
        CGContextSetShadowWithColor(ctx, CGSizeMake(0, -dy), fmax(0, blur), shadow);
        CGColorRelease(shadow);
        CGContextSetGrayFillColor(ctx, 0, 1);
        // A source and its inverse clip both cover fractional edge pixels.
        // Inset by one device pixel to keep that opaque contour out of a fade.
        CGFloat px = fabs(CGContextConvertSizeToUserSpace(ctx, CGSizeMake(1, 0)).width);
        CGRect source = CGRectInset(rect, px, px);
        if (!CGRectIsEmpty(source)) {
            addShape(ctx, source, radius - px, false);
            CGContextFillPath(ctx);
        }
        CGContextRestoreGState(ctx);
    });
}

static CGRect span(double ax, double ay, double bx, double by, double margin) {
    return CGRectMake(fmin(ax, bx) - margin, fmin(ay, by) - margin,
                      fabs(bx - ax) + 2 * margin, fabs(by - ay) + 2 * margin);
}

void bd_line(double ax, double ay, double bx, double by, double width, uint64_t color) {
    if (width <= 0 || !(color & 255)) return;
    record(span(ax, ay, bx, by, width * 0.5), ^(CGContextRef ctx) {
        strokeColor(ctx, color, width);
        CGContextMoveToPoint(ctx, ax, ay);
        CGContextAddLineToPoint(ctx, bx, by);
        CGContextStrokePath(ctx);
    });
}

void bd_curve(double ax, double ay, double cx, double cy, double dx, double dy,
              double bx, double by, double width, uint64_t color) {
    if (width <= 0 || !(color & 255)) return;
    CGRect bounds = CGRectUnion(span(ax, ay, bx, by, width * 0.5),
                                span(cx, cy, dx, dy, width * 0.5));
    record(bounds, ^(CGContextRef ctx) {
        strokeColor(ctx, color, width);
        CGContextMoveToPoint(ctx, ax, ay);
        CGContextAddCurveToPoint(ctx, cx, cy, dx, dy, bx, by);
        CGContextStrokePath(ctx);
    });
}

void bd_triangle(double ax, double ay, double bx, double by, double cx, double cy,
                 double radius, uint64_t fill, uint64_t border, double stroke) {
    bool filled = (fill & 255) != 0, outlined = (border & 255) && stroke > 0;
    if (!filled && !outlined) return;
    double d = outlined ? stroke / 2 : 0;
    record(CGRectUnion(span(ax, ay, bx, by, d), span(bx, by, cx, cy, d)), ^(CGContextRef ctx) {
        if (filled) fillColor(ctx, fill);
        if (outlined) strokeColor(ctx, border, stroke);
        if (radius > 0) {
            CGContextMoveToPoint(ctx, (ax + cx) * 0.5, (ay + cy) * 0.5);
            CGContextAddArcToPoint(ctx, ax, ay, bx, by, radius);
            CGContextAddArcToPoint(ctx, bx, by, cx, cy, radius);
            CGContextAddArcToPoint(ctx, cx, cy, ax, ay, radius);
        } else {
            CGContextMoveToPoint(ctx, ax, ay);
            CGContextAddLineToPoint(ctx, bx, by);
            CGContextAddLineToPoint(ctx, cx, cy);
        }
        CGContextClosePath(ctx);
        CGContextDrawPath(ctx, !filled ? kCGPathStroke : outlined ? kCGPathFillStroke : kCGPathFill);
    });
}

// The cache and drawing blocks own the shaped glyphs. No borrowed Blood UTF-8
// pointer survives a call, and a color or opacity change never reshapes text.
static id textLine(const uint8_t *p, uint64_t n, double size, int32_t weight) {
    if (!p || !n || size <= 0 || !isfinite(size)) return nil;
    NSString *s = [[NSString alloc] initWithBytes:p length:n encoding:NSUTF8StringEncoding];
    if (!s) return nil;
    static NSCache<NSString *, id> *cache;
    if (!cache) {
        cache = [[NSCache alloc] init];
        cache.countLimit = 384;
        cache.totalCostLimit = 2 * 1024 * 1024;
    }
    // Fixed-length NSArray keys hash by count. Hash the actual text and style
    // together so wrapping a long caption doesn't scan every cached line.
    NSString *key = [NSString stringWithFormat:@"%a/%d/%@", size, weight, s];
    id run = [cache objectForKey:key];
    if (!run) {
        // The units digit is the font weight. Higher digits opt in to tighter
        // tracking in tenths of a point, e.g. 34 is regular with -0.3pt kerning.
        int face = weight % 10;
        NSFontWeight w = face >= 7 ? NSFontWeightBold : face == 6 ? NSFontWeightSemibold :
                         face == 5 ? NSFontWeightMedium : NSFontWeightRegular;
        NSMutableDictionary *attrs = [@{
            NSFontAttributeName: [NSFont systemFontOfSize:size weight:w],
            (__bridge NSString *)kCTForegroundColorFromContextAttributeName: @YES
        } mutableCopy];
        if (weight >= 10) attrs[NSKernAttributeName] = @(-(weight / 10) * 0.1);
        NSAttributedString *str = [[NSAttributedString alloc] initWithString:s attributes:attrs];
        run = CFBridgingRelease(CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)str));
        if (run) [cache setObject:run forKey:key cost:n * 20 + 512];
    }
    return run;
}

double bd_measure(const uint8_t *p, uint64_t n, double size, int32_t weight) {
    @autoreleasepool {
        id run = textLine(p, n, size, weight);
        return run ? CTLineGetTypographicBounds((__bridge CTLineRef)run, NULL, NULL, NULL) : 0;
    }
}

void bd_label(const uint8_t *p, uint64_t n, double x, double y, double size,
              int32_t weight, uint64_t color) {
    if (!(color & 255)) return;
    @autoreleasepool {
        id run = textLine(p, n, size, weight);
        if (!run) return;
        CGFloat ascent, descent;
        double width = CTLineGetTypographicBounds((__bridge CTLineRef)run, &ascent, &descent, NULL);
        CGRect bounds = CGRectInset(CGRectMake(x, y, width, ascent + descent), -size * 0.25, -2);
        record(bounds, ^(CGContextRef ctx) {
            fillColor(ctx, color);
            CGContextSetTextPosition(ctx, x, y + ascent);
            CTLineDraw((__bridge CTLineRef)run, ctx);
        });
    }
}
