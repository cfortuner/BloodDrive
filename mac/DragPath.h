#pragma once
#import <CoreGraphics/CoreGraphics.h>
#include <math.h>

// Review always shows the two actual endpoints, including with Reduce
// Motion. A hollow circle marks the start. The arrow tip is the end.
static inline void BDDrawDragPath(CGContextRef context, CGPoint start, CGPoint end) {
    CGFloat dx = end.x - start.x, dy = end.y - start.y;
    CGFloat length = hypot(dx, dy);
    if (!context || !isfinite(length) || length < 32) return;
    CGContextSaveGState(context);
    CGContextTranslateCTM(context, start.x, start.y);
    CGContextRotateCTM(context, atan2(dy, dx));
    CGContextSetLineJoin(context, kCGLineJoinRound);
    CGContextSetLineCap(context, kCGLineCapRound);
    for (int pass = 0; pass < 2; ++pass) {
        if (pass) CGContextSetRGBStrokeColor(context, 0.86, 0.055, 0.21, 1);
        else CGContextSetGrayStrokeColor(context, 1, 1);
        CGContextSetLineWidth(context, pass ? 2.5 : 5.5);
        CGContextStrokeEllipseInRect(context, CGRectMake(-9,-9,18,18));
        CGContextMoveToPoint(context, 9, 0);
        CGContextAddLineToPoint(context, length, 0);
        CGContextMoveToPoint(context, length-10, 7);
        CGContextAddLineToPoint(context, length, 0);
        CGContextAddLineToPoint(context, length-10, -7);
        CGContextStrokePath(context);
    }
    CGContextRestoreGState(context);
}
