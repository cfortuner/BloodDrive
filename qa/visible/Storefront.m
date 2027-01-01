// Standalone local target. Observe only events delivered to this window.
// No Studio linkage, browser, clipboard, capture, provider or input posting.
#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>
#include "Receipt.h"

// Diagnostic metadata only, never an authorization or an identity guarantee.
static const int64_t inputTag = INT64_C(0x424456495349424C);

static NSTextField *label(NSView *v, NSString *text, NSRect frame, CGFloat size) {
    NSTextField *f = [NSTextField labelWithString:text];
    f.font = [NSFont systemFontOfSize:size weight:NSFontWeightMedium];
    f.frame = frame;
    [v addSubview:f];
    return f;
}

static NSTextField *entry(NSView *v, NSString *name, CGFloat x) {
    NSTextField *f = [NSTextField textFieldWithString:@""];
    f.placeholderString = f.accessibilityLabel = name;
    f.font = [NSFont systemFontOfSize:18];
    f.bezelStyle = NSTextFieldRoundedBezel;
    f.frame = NSMakeRect(x, 218, 325, 36);
    [v addSubview:f];
    return f;
}

static NSString *value(NSTextField *f) {
    return f.currentEditor.string ?: f.stringValue;
}

@interface Storefront : NSWindow <NSWindowDelegate> {
    StoreReceipt receipt;
    NSTextField *search, *history, *status, *result;
    BOOL armed, returning, failed;
    CFTimeInterval origin, drawn;
    CADisplayLink *display;
}
- (void)prepare;
@end

@implementation Storefront
- (void)prepare {
    self.delegate = self;
    self.releasedWhenClosed = NO;
    self.title = @"Storefront";
    self.acceptsMouseMovedEvents = YES;
    self.restorable = NO;
    NSView *v = self.contentView;
    label(v, @"North  /  Storefront", NSMakeRect(36, 310, 680, 44), 28);
    label(v, @"Products", NSMakeRect(36, 262, 320, 22), 14);
    label(v, @"Orders", NSMakeRect(399, 262, 320, 22), 14);
    search = entry(v, @"Search catalog", 36);
    history = entry(v, @"Search order history", 399);
    search.target = self;
    search.action = @selector(submit:);
    [search.cell setSendsActionOnEndEditing:NO];
    status = label(v, @"", NSMakeRect(36, 155, 695, 32), 17);
    result = label(v, @"", NSMakeRect(36, 95, 690, 40), 24);
    label(v, @"Local test  •  Synthetic data only  •  No network or checkout",
          NSMakeRect(36, 23, 675, 22), 13);
    // Begin away from the requested field, so focus must actually change.
    self.initialFirstResponder = history;
    [self makeFirstResponder:history];
    status.stringValue = @"Ready";
    origin = CACurrentMediaTime();
    armed = YES;
    puts("ms\tevent\tbytes\tsubmits");
    fflush(stdout);
    [NSTimer scheduledTimerWithTimeInterval:0.025 repeats:YES block:^(NSTimer *timer) {
        (void)timer;
        if (self->armed && ![self unchanged]) [self reject:"mutation"];
    }];
}

- (void)windowWillClose:(NSNotification *)note {
    (void)note;
    [NSApp terminate:nil];
}

- (BOOL)unchanged {
    return !value(history).length && store_current(&receipt, value(search).UTF8String);
}

- (void)reject:(const char *)reason {
    if (failed) return;
    failed = YES;
    [display invalidate];
    status.stringValue = @"Invalid trial. Close and restart Storefront.";
    result.stringValue = @"";
    printf("invalid\t%s\n", reason);
    fflush(stdout);
}

- (BOOL)observe:(StoreEvent)kind sender:(int64_t)pid characters:(NSString *)text {
    if (failed) return NO;
    if (!store_receive(&receipt, kind, pid, text.UTF8String, value(search).UTF8String)) {
        [self reject:"sequence"];
        return NO;
    }
    const char *names[] = {"idle", "hover", "press", "focus", "input", "submit", "display"};
    printf("%llu\t%s\t%u\t%u\n", (uint64_t)((CACurrentMediaTime() - origin) * 1000),
           names[kind], receipt.bytes, receipt.submits);
    fflush(stdout);
    return YES;
}

- (void)refreshed:(CADisplayLink *)link {
    if (link.timestamp <= drawn || !(self.occlusionState & NSWindowOcclusionStateVisible)) return;
    [link invalidate];
    if (![self unchanged] || ![status.stringValue isEqual:@"Results for “" STORE_QUERY "”"] ||
        ![result.stringValue isEqual:@"Trail runner   •   $79"]) {
        [self reject:"render"];
        return;
    }
    [self observe:STORE_DISPLAY sender:receipt.sender characters:nil];
}

- (void)submit:(NSTextField *)sender {
    // A physical Return must also trigger the text field's own action.
    if (!returning || sender != search) { [self reject:"action"]; return; }
    if (![self observe:STORE_SUBMIT sender:receipt.sender characters:nil]) return;
    status.stringValue = [NSString stringWithFormat:@"Results for “%@”", value(search)];
    result.stringValue = @"Trail runner   •   $79";
    [self displayIfNeeded];
    drawn = CACurrentMediaTime();
    display = [self displayLinkWithTarget:self selector:@selector(refreshed:)];
    if (!display) { [self reject:"display"]; return; }
    [display addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
}

- (void)sendEvent:(NSEvent *)event {
    NSEventType type = event.type;
    if (!armed || failed || (type != NSEventTypeMouseMoved && type != NSEventTypeLeftMouseDown &&
                             type != NSEventTypeKeyDown)) { [super sendEvent:event]; return; }
    if (![self unchanged]) { [self reject:"mutation"]; return; }
    CGEventRef raw = event.CGEvent;
    BOOL tagged = raw && CGEventGetIntegerValueField(raw, kCGEventSourceUserData) == inputTag;
    int64_t pid = tagged ? CGEventGetIntegerValueField(raw, kCGEventSourceUnixProcessID) : 0;
    if (tagged && (pid <= 0 || (receipt.sender && pid != receipt.sender))) {
        [self reject:"sender"];
        return;
    }
    if (type != NSEventTypeKeyDown) {
        NSPoint p = [self.contentView convertPoint:event.locationInWindow fromView:nil];
        BOOL hit = NSPointInRect(p, search.frame);
        if (!tagged) {
            if (type == NSEventTypeLeftMouseDown && (hit || NSPointInRect(p, history.frame)))
                [self reject:"untagged"];
            [super sendEvent:event];
            return;
        }
        if (!hit) { [self reject:"wrong_field"]; return; }
        if (type == NSEventTypeMouseMoved) {
            [self observe:STORE_HOVER sender:pid characters:nil];
            [super sendEvent:event];
        } else if ([self observe:STORE_PRESS sender:pid characters:nil]) {
            [super sendEvent:event];
            if (!search.currentEditor) [self reject:"focus"];
            else [self observe:STORE_FOCUS sender:pid characters:nil];
        }
        return;
    }
    if (!pid || pid != receipt.sender || !search.currentEditor || event.isARepeat ||
        (event.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagControl |
                                NSEventModifierFlagOption))) { [self reject:"key"]; return; }
    returning = event.keyCode == 36 || event.keyCode == 76;
    [super sendEvent:event];
    if (returning) {
        returning = NO;
        if (receipt.last != STORE_SUBMIT) [self reject:"return"];
    } else [self observe:STORE_INPUT sender:pid characters:event.characters];
}
@end

int main(int argc, char **argv) {
    @autoreleasepool {
        (void)argv;
        if (argc != 1) return 2;
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
        Storefront *w = [[Storefront alloc] initWithContentRect:NSMakeRect(0, 0, 760, 390)
            styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
            backing:NSBackingStoreBuffered defer:NO];
        [w center];
        [w prepare];
        [w makeKeyAndOrderFront:nil];
        [NSApp activate];
        [NSApp run];
    }
    return 0;
}
