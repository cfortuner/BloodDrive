#pragma once
#import <AppKit/AppKit.h>

// Session-local identity, never a reusable PID or a model-provided app name.
// The caller rechecks liveness and focus before using a remembered instance.
NSRunningApplication *bd_app_target(void);
id bd_app_window(void); // AX window identity when observed, nil otherwise.
void bd_app_adopt(NSRunningApplication *app);

// Read-only resolution. Distinguish an absent app from an ambiguous request.
NSInteger bd_visible_bundle_status(NSString *name, NSURL **choice);
BOOL bd_visible_is_browser(NSURL *bundle);

// Keep the installation identity private to the current operation. The caller
// supplies a final cancellation check and verifies the returned app's window.
id bd_app_installation(NSURL *bundle);
int32_t bd_app_launch(NSURL *bundle, id installation, int32_t (^preflight)(void),
                      void (^receipt)(NSRunningApplication *app));

// A unique whole-word suffix lets a short request identify a longer label.
// Exact matches always take precedence. Callers handle ties explicitly.
static inline int bd_app_match(NSString *name, NSString *label) {
    if (!name.length || !label.length) return 0;
    NSString *request = name.lowercaseString, *candidate = label.lowercaseString;
    if ([candidate isEqual:request]) return 2;
    return [candidate hasSuffix:[@" " stringByAppendingString:request]] ? 1 : 0;
}
