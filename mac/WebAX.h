#pragma once
#import <Foundation/Foundation.h>

// Metadata only. Distinguish a focused search field from an arbitrary
// editable region before offering an independently reviewed search Return.
BOOL bd_web_search_field(id field, id window, pid_t pid, BOOL browser);

// The caller verifies the browser application. Require a focused, visible
// address field in its toolbar. Use YES before the first edit and NO only
// for subsequent chunks of that same edit or independently verified Return.
BOOL bd_web_omnibox_field(id field, id window, pid_t pid, BOOL replaceable);
