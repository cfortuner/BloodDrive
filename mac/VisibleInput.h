#pragma once
#import <AppKit/AppKit.h>
#include <stdint.h>

// Native only. Event tags identify Studio's posts, never grant permission.
#define BD_INPUT_TAG INT64_C(0x424456495349424C)

// Poll without consuming a takeover. A disarmed detector also blocks input.
// Blood owns arming and acknowledging via bd_intervention.
BOOL bd_intervention_pending(void);
uint64_t bd_intervention_epoch(void);

// Read-only preflight. Only BD_VISIBLE_COMPLETE permits a step.
int32_t bd_visible_access(void);
NSArray<NSString *> *bd_visible_chunks(NSString *literal);

// Main thread. After resolving and rechecking the target, call guard and
// exactly one primitive in the same turn. All targets require a positive
// PID. Only send a hover at the separate marker's final destination.
// Success means posted, not delivered. Verify through a fresh observation.
BOOL bd_visible_guard(pid_t pid, double expires);
BOOL bd_visible_move(CGPoint point);
BOOL bd_visible_click(CGPoint point);
BOOL bd_visible_select_all(void);
BOOL bd_visible_type(NSString *chunk);
BOOL bd_visible_return(void);
