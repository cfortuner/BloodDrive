#pragma once
#import <AppKit/AppKit.h>
#include <math.h>

// One native pin, one panel and one exact path. The ticket is local to
// ClickReview and Control. Neither a planner nor the host ABI receives it.
typedef struct {
    CGPoint start, end;
    double expires;
} BDDragRequest;

static inline BOOL BDDragValid(BDDragRequest r, double now) {
    return isfinite(now) && isfinite(r.expires) && now < r.expires &&
        r.start.x >= 0 && r.start.x <= 1 && r.start.y >= 0 && r.start.y <= 1 &&
        r.end.x >= 0 && r.end.x <= 1 && r.end.y >= 0 && r.end.y <= 1 &&
        !CGPointEqualToPoint(r.start, r.end);
}

static inline BOOL BDDragMatches(BDDragRequest a, BDDragRequest b) {
    return a.expires == b.expires && CGPointEqualToPoint(a.start, b.start) &&
        CGPointEqualToPoint(a.end, b.end);
}

static inline BOOL BDDragSeparated(CGPoint a, CGPoint b) {
    return hypot(a.x - b.x, a.y - b.y) >= 32;
}

int32_t BDPinDrag(BDDragRequest request, uint64_t *ticket);
BOOL BDDecideDrag(uint64_t ticket, BOOL allow);
