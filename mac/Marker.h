#pragma once
#import <AppKit/AppKit.h>

// Main thread only. Positions are global Core Graphics points. Call show
// for each agent cursor position, with arrived YES only at the final point.
// Poll ready on later ticks, then re-hit-test and recheck authority.
// Clear on cancellation, replacement or completion, even at the same point.
BOOL bd_marker_origin(CGPoint destination, CGPoint *origin);
BOOL bd_marker_show(CGPoint global, BOOL arrived);
BOOL bd_marker_ready(CGPoint global);
void bd_marker_clear(void);
