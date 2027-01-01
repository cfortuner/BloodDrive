#pragma once
#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>

// All frames here are in points in the 600-point, top-origin setup window.
static NSColor *ink(unsigned hex) {
    return [NSColor colorWithSRGBRed:(hex >> 16) / 255.0 green:((hex >> 8) & 255) / 255.0
                                 blue:(hex & 255) / 255.0 alpha:1];
}
static NSColor *ruby(void) { return ink(0xF33150); }

static NSBezierPath *rounded(NSRect rect, CGFloat r) {
    return [NSBezierPath bezierPathWithRoundedRect:rect xRadius:r yRadius:r];
}

static void keycap(NSRect box, NSString *text, CGFloat press) {
    [ink(0x09070A) setFill];
    [rounded(NSOffsetRect(box,0,1.8),4) fill];
    box.origin.y += 1.6 * press;
    [[ink(0x302C30) blendedColorWithFraction:press ofColor:ruby()] setFill];
    [rounded(box,4) fill];
    [[NSColor.whiteColor colorWithAlphaComponent:0.14 + 0.28 * press] setStroke];
    [rounded(NSInsetRect(box,0.4,0.4),4) stroke];
    CGFloat size = NSHeight(box) < 23 ? 7 : (text.length > 2 ? 8 : 11);
    NSDictionary *attributes = @{NSFontAttributeName:[NSFont systemFontOfSize:size weight:NSFontWeightMedium],
        NSForegroundColorAttributeName:press > 0.1 ? NSColor.whiteColor : ink(0xCCC6CB)};
    NSSize label = [text sizeWithAttributes:attributes];
    [text drawAtPoint:NSMakePoint(NSMidX(box)-label.width/2,NSMidY(box)-label.height/2)
        withAttributes:attributes];
}

static void keyboard(NSString *shortcut, CGFloat time, BOOL still) {
    NSRect deck = NSMakeRect(47,94,506,208);
    [NSGraphicsContext saveGraphicsState];
    NSShadow *shadow = [NSShadow new];
    shadow.shadowColor = [NSColor.blackColor colorWithAlphaComponent:0.48];
    shadow.shadowBlurRadius = 21;
    shadow.shadowOffset = NSMakeSize(0,-10);
    [shadow set];
    [ink(0x161417) setFill];
    [rounded(deck,14) fill];
    [NSGraphicsContext restoreGraphicsState];
    [ink(0x635A62) setStroke];
    [rounded(NSInsetRect(deck,0.5,0.5),14) stroke];
    NSArray *rows = @[
        @"esc ☀︎ ☀︎ ▤ ⌕ ♩ ☾ ◀︎ ▶︎ ▶︎ ♫ − + ◎",
        @"\x60 1 2 3 4 5 6 7 8 9 0 - = delete",
        @"tab Q W E R T Y U I O P [ ] \\",
        @"caps A S D F G H J K L ; ' return",
        @"shift Z X C V B N M , . / shift"
    ];
    // Key widths in standard keyboard units. The space bar is blank.
    CGFloat edges[][2] = {{1.5,1},{1,1.5},{1.5,1},{1.75,1.75},{2.25,2.25},{1,1}};
    for (NSInteger row = 0; row < 6; ++row) {
        NSArray *keys = row == 5 ? @[@"fn",@"⌃",@"⌥",@"⌘",@"",@"⌘",@"⌥",@"←",@"↕",@"→"]
                                : [rows[row] componentsSeparatedByString:@" "];
        CGFloat x = 54;
        for (NSInteger col = 0; col < (NSInteger)keys.count; ++col) {
            NSString *title = keys[col];
            CGFloat units = col == 0 ? edges[row][0] : col == (NSInteger)keys.count-1 ? edges[row][1] : 1;
            if (row == 5) units = col == 4 ? 5 : [title isEqual:@"⌘"] ? 1.25 : 1;
            CGFloat pitch = units * (495.0 / 14.5);
            NSRect frame = NSMakeRect(x,row ? 124 + (row-1)*34 : 101,pitch-3.4,row ? 30 : 19);
            NSString *key = !title.length ? @"Space" : [title isEqual:@"shift"] ? @"⇧" : title;
            BOOL selected = shortcut && ((row == 5 && col >= 1 && col <= 4) ||
                (row == 4 && (col == 0 || [title isEqual:@"B"]))) && [shortcut containsString:key];
            CGFloat t = fmod(time,2.7) - ([title isEqual:@"B"] || !title.length ? 0.56 : 0.30);
            CGFloat press = still ? 1 : MAX(0,MIN(1,MIN(t/0.14,(1.60-t)/0.2)));
            keycap(frame,title,selected ? press : 0);
            x += pitch;
        }
    }
}

@interface BDSetupArt : NSView
@property NSString *shortcut;
@property BOOL voice;
@property BOOL still;
@property CFTimeInterval began;
@end
@implementation BDSetupArt
- (BOOL)isFlipped { return YES; }
- (void)drawRect:(NSRect)rect {
    NSRectClip(self.bounds);
    NSGradient *dusk = [[NSGradient alloc] initWithColors:
        @[ink(0x110B12),ink(0x390F20),ink(0x931635),ink(0xFB725C)]];
    [dusk drawFromPoint:NSMakePoint(220,0) toPoint:NSMakePoint(315,418) options:
        NSGradientDrawsBeforeStartingLocation | NSGradientDrawsAfterEndingLocation];
    CGFloat t = CACurrentMediaTime()-self.began;
    if (!self.voice) { keyboard(self.shortcut,t,self.still); return; }
    CGFloat y = self.still ? 0 : 5 * sin(4.6*t);
    NSBezierPath *arrow = [NSBezierPath bezierPath];
    [arrow moveToPoint:NSMakePoint(284,246+y)];
    [arrow curveToPoint:NSMakePoint(308,163+y) controlPoint1:NSMakePoint(292,220+y)
          controlPoint2:NSMakePoint(302,181+y)];
    [arrow moveToPoint:NSMakePoint(273,178+y)];
    [arrow lineToPoint:NSMakePoint(308,161+y)];
    [arrow lineToPoint:NSMakePoint(329,196+y)];
    arrow.lineWidth = 8;
    arrow.lineCapStyle = NSLineCapStyleRound;
    arrow.lineJoinStyle = NSLineJoinStyleRound;
    [NSColor.whiteColor setStroke];
    [arrow stroke];
}
@end
