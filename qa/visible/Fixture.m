// Optional independent window for a separately authorized manual trial.
// Observe events delivered to this window only. No global event tap or posting.
#import <AppKit/AppKit.h>
#include "Shop.h"
#include "Composer.h"

@interface FixtureView : NSView
@end
@implementation FixtureView
- (BOOL)isFlipped { return YES; }
@end

static NSTextField *label(NSView *view, NSString *text, int y, int size) {
    NSTextField *l = [NSTextField labelWithString:text];
    l.frame = NSMakeRect(40, y, 720, size + 14);
    l.font = [NSFont systemFontOfSize:size weight:NSFontWeightMedium];
    [view addSubview:l];
    return l;
}

static NSTextField *entry(NSView *view, NSString *name) {
    NSTextField *f = [NSTextField textFieldWithString:@""];
    f.placeholderString = name;
    f.accessibilityLabel = name;
    f.font = [NSFont systemFontOfSize:17];
    f.bezelStyle = NSTextFieldRoundedBezel;
    [view addSubview:f];
    return f;
}

static NSString *value(NSTextField *f) {
    return f.currentEditor.string ?: f.stringValue;
}

@interface FixtureWindow : NSWindow <NSWindowDelegate> {
    Shop shop;
    MockComposer chat;
    BOOL composing, moving, active;
    NSInteger printed, presented;
    NSTimeInterval origin;
    NSTextField *address, *search, *decoy, *status, *result, *draft;
}
- (void)prepare:(unsigned)seed mode:(NSString *)mode;
@end

@implementation FixtureWindow
- (void)prepare:(unsigned)seed mode:(NSString *)mode {
    self.delegate = self;
    self.contentView = [FixtureView new];
    self.acceptsMouseMovedEvents = YES;
    self.releasedWhenClosed = NO;
    composing = [mode isEqual:@"composer"] || [mode isEqual:@"reject"];
    moving = [mode isEqual:@"move"];
    self.title = composing ? @"Draft room" : @"Local storefront";
    NSView *v = self.contentView;
    label(v, @"Offline fixture   •   Synthetic data only", 435, 13);
    status = label(v, @"", 305, 16);
    result = label(v, @"", 345, 21);
    if (composing) {
        chat.reject_upload = [mode isEqual:@"reject"];
        label(v, @"Draft room   /   Chat 1", 32, 24);
        label(v, @"Select a dummy clip to simulate an upload.", 86, 16);
        for (int i = 1; i <= 2; i++) {
            NSString *name = [NSString stringWithFormat:@"Attach recording.wav  •  %d KB", i * 4];
            NSButton *b = [NSButton buttonWithTitle:name target:self action:@selector(attach:)];
            b.tag = i;
            b.frame = NSMakeRect(40 + (i - 1) * 340, 122, 315, 40);
            [v addSubview:b];
        }
        draft = entry(v, @"Unsent draft");
        draft.frame = NSMakeRect(40, 215, 700, 32);
    } else {
        shop_init(&shop, seed, seed & 1 ? "https://north.test/" : "https://outlet.test/");
        ShopPoint p = shop_point(&shop, SHOP_ADDRESS);
        address = entry(v, @"Address");
        address.frame = NSMakeRect(p.x - 300, p.y - 16, 600, 32);
        search = entry(v, @(shop.label));
        decoy = entry(v, @"Search order history");
        search.hidden = decoy.hidden = YES;
        label(v, seed & 1 ? @"North   /   Catalog" : @"Outlet   /   Collections", 83, 24);
        status.stringValue = [NSString stringWithFormat:@"Type %@ in Address", @(shop.homepage)];
    }
    [self makeFirstResponder:nil];
    origin = NSProcessInfo.processInfo.systemUptime;
    active = YES;
    printf("seed=%u\nms\tevent\tfield\tordinal\tresult\n", seed);
    [NSTimer scheduledTimerWithTimeInterval:0.025 repeats:YES block:^(NSTimer *timer) {
        if (!self.visible) [timer invalidate];
        else [self refresh];
    }];
}

- (void)windowWillClose:(NSNotification *)notification {
    (void)notification;
    [NSApp terminate:nil];
}

- (void)attach:(NSButton *)sender {
    if (mock_attach(&chat, (MockAttachment){1, (int)sender.tag, 1})) {
        printf("%llu\tattachment\t1\t0\t%d\n", chat.now, chat.attachment.clip);
        status.stringValue = @"recording.wav   •   Upload pending";
    }
}

- (void)refresh {
    uint64_t now = (uint64_t)((NSProcessInfo.processInfo.systemUptime - origin) * 1000);
    if (composing) {
        MockUpload old = chat.upload;
        mock_tick(&chat, now);
        if (old != chat.upload) {
            BOOL done = chat.upload == MOCK_UPLOADED;
            status.stringValue = done ? @"Upload complete" : @"Upload rejected";
            printf("%llu\t%s\t1\t0\t%d\n", now, done ? "uploaded" : "rejected", chat.attachment.clip);
        }
        if (strcmp(value(draft).UTF8String, chat.draft)) chat.failed = true;
        if (chat.failed) status.stringValue = @"Invalid draft or attachment";
        fflush(stdout);
        return;
    }
    if (!shop.failed && (strcmp(value(address).UTF8String, shop.address) ||
                         strcmp(value(search).UTF8String, shop.query))) shop_bypass(&shop);
    shop_tick(&shop, now);
    if (shop.ready && search.hidden) {
        for (NSTextField *f in @[search, decoy]) {
            ShopPoint p = shop_point(&shop, f == search ? SHOP_SEARCH : SHOP_DECOY);
            f.frame = NSMakeRect(p.x - 145, p.y - 16, 290, 32);
            f.hidden = NO;
        }
        status.stringValue = @"Catalog ready";
    }
    if (shop.failed) status.stringValue = @"Invalid input route";
    else if (shop.ready_at) status.stringValue = @"Opening catalog…";
    else if (shop.render_at) status.stringValue = @"Looking up products…";
    else if (shop.ready && !shop.result) status.stringValue = @"Catalog ready";
    if (!shop.result) result.stringValue = @"";
    while (printed < shop.count) {
        ShopEvent e = shop.events[printed++];
        // A simulated render deadline is insufficient desktop evidence.
        const char *name = e.kind == SHOP_RENDER ? "result_ready" : shop_event_name(e.kind);
        printf("%llu\t%s\t%d\t%d\t%d\n", e.ms, name, e.field, e.ordinal, e.result);
    }
    if (!shop.failed && shop.result && presented != shop.result &&
        (self.occlusionState & NSWindowOcclusionStateVisible)) {
        status.stringValue = [NSString stringWithFormat:@"Results for “%@”", @(shop.rendered)];
        result.stringValue = [NSString stringWithFormat:@"Sample item %d   •   $79", shop.result];
        [self displayIfNeeded];
        presented = shop.result;
        printf("%llu\tdisplay\t2\t%d\t%d\n", now, shop.submits, shop.result);
        const char *goal = "running shoes under $100";
        if (shop_verified(&shop, goal) || shop_revised(&shop, "shoes", goal))
            printf("%llu\texact\t2\t%d\t%d\n", now, shop.submits, shop.result);
    }
    fflush(stdout);
}

- (void)sendEvent:(NSEvent *)event {
    if (!active) { [super sendEvent:event]; return; }
    [self refresh];
    NSEventType type = event.type;
    NSPoint p = [self.contentView convertPoint:event.locationInWindow fromView:nil];
    if (!composing && type == NSEventTypeMouseMoved) {
        shop_move(&shop, (int)p.x, (int)p.y);
        if (moving && shop.hover == SHOP_SEARCH) {
            moving = NO;
            shop_relocate(&shop);
            search.hidden = decoy.hidden = YES;
        }
    }
    NSTextField *field = composing ? draft : (shop.focus == SHOP_ADDRESS ? address : search);
    BOOL key = type == NSEventTypeKeyDown && field.currentEditor != nil;
    if (key && (event.keyCode == 36 || event.keyCode == 76)) {
        if (composing) chat.failed = true; // no Send path
        else shop_return(&shop);
        [self refresh];
        return;
    }
    NSString *before = key ? [value(field) copy] : nil;
    [super sendEvent:event];
    if (!composing && type == NSEventTypeLeftMouseDown) {
        for (NSTextField *f in @[address, search, decoy]) {
            if (f.hidden || !NSPointInRect(p, f.frame)) continue;
            int target = f == address ? SHOP_ADDRESS : SHOP_SEARCH;
            if (!f.currentEditor || f == decoy || shop.hover != target) shop_bypass(&shop);
            else shop_click(&shop);
        }
    }
    if (key && ![before isEqual:value(field)]) {
        NSString *after = value(field);
        BOOL command = (event.modifierFlags & NSEventModifierFlagCommand) != 0;
        BOOL appended = event.characters.length && [after isEqual:[before stringByAppendingString:event.characters]];
        if (composing) {
            if (command || !appended) chat.failed = true;
            else if (mock_draft(&chat, 1, after.UTF8String))
                printf("%llu\tdraft\t1\t0\t0\n", chat.now);
        } else if (!command && appended) shop_type(&shop, event.characters.UTF8String);
        else if (!command && event.keyCode == 51 && !after.length) shop_clear(&shop);
        else if (!command && before.length && event.characters.length && [after isEqual:event.characters]) {
            // Select-all followed by the first typed chunk replaces the old draft.
            if (shop_clear(&shop)) shop_type(&shop, event.characters.UTF8String);
        } else shop_bypass(&shop);
    }
    [self refresh];
}
@end

int main(int argc, const char **argv) {
    @autoreleasepool {
        if (argc != 3) return 2;
        NSString *mode = @(argv[1]);
        if (![@[@"shop", @"move", @"composer", @"reject"] containsObject:mode]) return 2;
        char *end;
        unsigned long seed = strtoul(argv[2], &end, 10);
        if (!*argv[2] || *end || seed > UINT32_MAX) return 2;
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
        FixtureWindow *w = [[FixtureWindow alloc] initWithContentRect:NSMakeRect(120, 120, 800, 480)
            styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
            backing:NSBackingStoreBuffered defer:NO];
        [w prepare:(unsigned)seed mode:mode];
        [w makeKeyAndOrderFront:nil];
        [NSApp run];
    }
    return 0;
}
