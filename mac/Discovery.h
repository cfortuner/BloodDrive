#pragma once
#import <Foundation/Foundation.h>

// Signed-out discovery of a public search form. No page script runs here.
NSURL *bd_search_url(NSData *html, NSURL *source, NSString *query);
int32_t bd_discovery_start(NSURL *destination, NSString *query);
int32_t bd_discovery_status(void);
NSURL *bd_discovery_result(void);
void bd_discovery_reset(void);
