#pragma once
#import <Foundation/Foundation.h>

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

// Main-thread dispatch only. If fill returns 1, poll the same inspected
// snapshot for focus without issuing another focus request. A 2 acknowledges
// dispatch only. The browser must independently verify results.
int32_t bd_web_fill(pid_t pid, BDWebPage *page, NSString *query);
int32_t bd_web_submit(pid_t pid, BDWebPage *page, NSString *query);
