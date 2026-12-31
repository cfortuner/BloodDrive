#pragma once
#import <AppKit/AppKit.h>

// Session-local identity, never a reusable PID or a model-provided app name.
// The caller rechecks liveness and focus before using a remembered instance.
NSRunningApplication *bd_app_target(void);
id bd_app_window(void); // AX window identity when observed, nil otherwise.
void bd_app_adopt(NSRunningApplication *app);

// Read-only bundle resolution. Only a genuine absence (-1) may let Pilot
// consider a website. Ambiguity and unsafe requests (-3) require handoff.
// The caller must still bind the exact URL to a unique Dock item before input.
NSInteger bd_visible_bundle_status(NSString *name, NSURL **choice);
NSURL *bd_visible_bundle(NSString *name, BOOL useDefaultBrowser);
BOOL bd_visible_is_browser(NSURL *bundle);

// A unique whole-word suffix lets a short request identify a longer label.
// Exact matches always take precedence. Callers handle ties explicitly.
static inline int bd_app_match(NSString *name, NSString *label) {
    if (!name.length || !label.length) return 0;
    NSString *request = name.lowercaseString, *candidate = label.lowercaseString;
    if ([candidate isEqual:request]) return 2;
    return [candidate hasSuffix:[@" " stringByAppendingString:request]] ? 1 : 0;
}
