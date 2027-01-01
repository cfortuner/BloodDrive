#pragma once
#import <AppKit/AppKit.h>
#include <math.h>

// Sample the same direct glide as cursor.blood. In the 60 Hz reference,
// frame two covered 44% of the path, frame four 90%, frame six 99%.
// Only the caller's original time and fresh hit tests can signal arrival.
static inline double bd_marker_glide(double progress) {
    if (progress <= 0) return 0;
    if (progress >= 1) return 1;
    if (!isfinite(progress)) return progress;
    static const double knots[][4] = {
        {0,     0,     0.013,   0.034},
        {0.034, 0.055, 0.319,   0.436},
        {0.436, 0.553, 0.676,   0.746},
        {0.746, 0.816, 0.874,   0.904},
        {0.904, 0.934, 0.953,   0.966},
        {0.966, 0.979, 0.990,   0.993},
        {0.993, 0.996, 0.99875, 0.999},
        {0.999, 1,     1,       1}
    };
    double phase = progress * 11;
    int i = phase >= 7 ? 7 : (int)phase;
    double t = (phase - i) / (i == 7 ? 4 : 1), q = 1 - t;
    const double *v = knots[i];
    return q*q*q*v[0] + 3*q*t*(q*v[1] + t*v[2]) + t*t*t*v[3];
}

// Main thread only. Positions are global Core Graphics points. Call show
// for each agent cursor position, with arrived YES only at the final point.
// Poll ready on later ticks, then re-hit-test and recheck authority.
// Clear on cancellation, replacement or completion, even at the same point.
BOOL bd_marker_origin(CGPoint destination, CGPoint *origin);
BOOL bd_marker_show(CGPoint global, BOOL arrived);
BOOL bd_marker_ready(CGPoint global);
void bd_marker_clear(void);
