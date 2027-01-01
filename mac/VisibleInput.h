#pragma once
#import <AppKit/AppKit.h>
#include <stdint.h>

// Native only. Event tags identify BloodDrive's posts, never grant permission.
#define BD_INPUT_TAG INT64_C(0x424456495349424C)

// Poll without consuming a takeover. A disarmed detector also blocks input.
// Blood owns arming and acknowledging via bd_intervention.
BOOL bd_intervention_pending(void);
uint64_t bd_intervention_epoch(void);

// Read-only preflight. Only BD_VISIBLE_COMPLETE permits a step.
int32_t bd_visible_access(void);
NSArray<NSString *> *bd_visible_chunks(NSString *literal);
