#pragma once
#import <Foundation/Foundation.h>
#import <CoreGraphics/CGGeometry.h>

// The window and search walks may each request one extra child to detect overflow.
enum { BDWebTraversalLimit = 240 };

// A local, transient snapshot. Never forward page metadata to a provider.
@interface BDWebPage : NSObject
@property(nonatomic,strong) id window, document, tab;
@property(nonatomic,strong) NSURL *url;
@property(nonatomic,copy) NSString *title;
@property(nonatomic) BOOL humanCheck, loaded;
@end

// Use bd_web_page on a worker. Cancel obsolete reads during traversal.
id bd_web_window(pid_t pid);
BDWebPage *bd_web_page(pid_t pid, BOOL inspectSearch, BOOL (^cancelled)(void));

// Disabled in production. The legacy comparison fixture alone can dispatch
// on its simulated main thread. If fill returns 1, poll the same inspected
// snapshot for focus without issuing another focus request. A 2 acknowledges
// dispatch only. The browser must independently verify results.
int32_t bd_web_fill(pid_t pid, BDWebPage *page, NSString *query);
int32_t bd_web_submit(pid_t pid, BDWebPage *page, NSString *query);

// Read-only AX binding. Locate and verify on a worker. Retain only across
// one visible operation. A failed or stale read confers no input authority.
@interface BDVisibleField : NSObject
+ (instancetype)locate:(pid_t)pid address:(BOOL)address origin:(NSURL *)origin;
@property(nonatomic,readonly) CGPoint point;      // global CG points
@property(nonatomic,readonly) id window;
@property(nonatomic,readonly) NSURL *origin;      // HTTPS site root, if available
@property(nonatomic,readonly) NSString *value;    // fresh, nil on failure
@property(nonatomic,readonly) BOOL focused, allSelected;
- (BOOL)sameTarget:(BDVisibleField *)other;
- (BOOL)matches:(BOOL)hit;                       // YES requires topmost hit
- (BOOL)verified:(NSString *)literal;             // new evidence after Return
- (BOOL)resultCurrent;                           // recheck on consuming success
@end
