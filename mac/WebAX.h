#pragma once
#import <Foundation/Foundation.h>
#import <CoreGraphics/CGGeometry.h>

// The window and search walks may each request one extra child to detect overflow.
enum { BDWebTraversalLimit = 240 };

// Read-only AX binding. Locate and verify on a worker. A failed or stale
// read confers no input authority.
@interface BDVisibleField : NSObject
+ (instancetype)locate:(pid_t)pid address:(BOOL)address origin:(NSURL *)origin;
@property(nonatomic,readonly) CGPoint point;      // global CG points
@property(nonatomic,readonly) id window;
@property(nonatomic,readonly) id pageIdentity;    // browser, window, tab, document and URL
@property(nonatomic,readonly) NSURL *origin;      // HTTPS site root, if available
@property(nonatomic,readonly) NSString *value;    // fresh, nil on failure
@property(nonatomic,readonly) BOOL focused, allSelected;
- (BOOL)sameTarget:(BDVisibleField *)other;
- (BOOL)matches:(BOOL)hit;                       // YES requires topmost hit
- (BOOL)verified:(NSString *)literal;             // new evidence after Return
- (BOOL)resultCurrent;                           // recheck on consuming success
// Retain for comparison with a fresh lookup only after resultCurrent.
@property(nonatomic,readonly) id resultIdentity;
@property(atomic,readonly) BDVisibleField *resultDraft; // verified results field echoing the query, if any
@end
