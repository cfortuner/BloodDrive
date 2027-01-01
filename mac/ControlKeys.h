#pragma once
#import <AppKit/AppKit.h>
#import <Carbon/Carbon.h>

// Review and dispatch use the same closed set. Each entry is one key pair
// delivered to a verified PID. No global hotkeys, clipboard or arbitrary
// combinations of modifiers are accepted.
typedef struct {
    __unsafe_unretained NSString *name;
    __unsafe_unretained NSString *title;
    CGKeyCode code;
    CGEventFlags flags;
} BDControlKey;

static inline const BDControlKey *bd_control_key(NSString *name) {
    static const BDControlKey keys[] = {
        {@"return", @"Return", kVK_Return, 0},
        {@"tab", @"Tab", kVK_Tab, 0},
        {@"escape", @"Escape", kVK_Escape, 0},
        {@"space", @"Space", kVK_Space, 0},
        {@"left", @"Left Arrow", kVK_LeftArrow, 0},
        {@"right", @"Right Arrow", kVK_RightArrow, 0},
        {@"up", @"Up Arrow", kVK_UpArrow, 0},
        {@"down", @"Down Arrow", kVK_DownArrow, 0},
        {@"backspace", @"Backspace", kVK_Delete, 0},
        {@"home", @"Home", kVK_Home, 0},
        {@"end", @"End", kVK_End, 0},
        {@"pageup", @"Page Up", kVK_PageUp, 0},
        {@"pagedown", @"Page Down", kVK_PageDown, 0},
        {@"shift+tab", @"Shift–Tab", kVK_Tab, kCGEventFlagMaskShift},
        {@"shift+left", @"Shift–Left Arrow", kVK_LeftArrow, kCGEventFlagMaskShift},
        {@"shift+right", @"Shift–Right Arrow", kVK_RightArrow, kCGEventFlagMaskShift},
        {@"shift+up", @"Shift–Up Arrow", kVK_UpArrow, kCGEventFlagMaskShift},
        {@"shift+down", @"Shift–Down Arrow", kVK_DownArrow, kCGEventFlagMaskShift},
        {@"option+left", @"Option–Left Arrow", kVK_LeftArrow, kCGEventFlagMaskAlternate},
        {@"option+right", @"Option–Right Arrow", kVK_RightArrow, kCGEventFlagMaskAlternate},
        {@"cmd+left", @"Command–Left Arrow", kVK_LeftArrow, kCGEventFlagMaskCommand},
        {@"cmd+right", @"Command–Right Arrow", kVK_RightArrow, kCGEventFlagMaskCommand},
        {@"cmd+up", @"Command–Up Arrow", kVK_UpArrow, kCGEventFlagMaskCommand},
        {@"cmd+down", @"Command–Down Arrow", kVK_DownArrow, kCGEventFlagMaskCommand},
        {@"cmd+a", @"Command–A", kVK_ANSI_A, kCGEventFlagMaskCommand},
        {@"cmd+l", @"Command–L", kVK_ANSI_L, kCGEventFlagMaskCommand},
        {@"cmd+t", @"Command–T", kVK_ANSI_T, kCGEventFlagMaskCommand},
        {@"cmd+f", @"Command–F", kVK_ANSI_F, kCGEventFlagMaskCommand},
    };
    for (size_t i = 0; i < sizeof(keys) / sizeof(*keys); ++i)
        if ([keys[i].name isEqualToString:name]) return &keys[i];
    return NULL;
}

// A switch can only pin a process already in this task's numbered list.
// Return its identity to the native review dialog, never to the provider.
NSRunningApplication *bd_control_pin_switch(NSString *index);
