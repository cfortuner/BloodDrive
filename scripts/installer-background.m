// Finder draws the two live icons and their labels over this artwork.
#import <AppKit/AppKit.h>

static NSColor *rgb(unsigned value) {
    return [NSColor colorWithSRGBRed:(value >> 16) / 255.0 green:((value >> 8) & 255) / 255.0
                                blue:(value & 255) / 255.0 alpha:1.0];
}

static void glow(NSPoint point, CGFloat radius, NSColor *color, CGFloat opacity) {
    NSGradient *light = [[NSGradient alloc] initWithStartingColor:[color colorWithAlphaComponent:opacity]
        endingColor:[color colorWithAlphaComponent:0]];
    [light drawFromCenter:point radius:0 toCenter:point radius:radius options:0];
}

static void label(NSString *text, NSPoint center, CGFloat size, NSFontWeight weight, NSColor *color) {
    NSDictionary *attributes = @{NSFontAttributeName:[NSFont systemFontOfSize:size weight:weight],
        NSForegroundColorAttributeName:color};
    NSSize extent = [text sizeWithAttributes:attributes];
    [text drawAtPoint:NSMakePoint(round(center.x - extent.width / 2),round(center.y - extent.height / 2))
        withAttributes:attributes];
}

static void paint(NSSize size, CGFloat iconY) {
    CGFloat x = size.width / 2, y = size.height - iconY;
    // Finder can draw black filenames on a custom picture even in Dark Mode.
    NSGradient *base = [[NSGradient alloc] initWithStartingColor:rgb(0xF7F6F9) endingColor:rgb(0xFFFEFF)];
    [base drawInRect:NSMakeRect(0,0,size.width,size.height) angle:90];
    glow(NSMakePoint(0,y+30),size.width * 0.64,rgb(0xFF375D),0.12);
    glow(NSMakePoint(size.width,0),size.width * 0.61,rgb(0x7CAEFF),0.14);
    label(@"Install BloodDrive",NSMakePoint(x,size.height - 41),23,NSFontWeightSemibold,rgb(0x211F26));

    NSBezierPath *arrow = [NSBezierPath bezierPath];
    arrow.lineWidth = 6.5;
    arrow.lineCapStyle = NSLineCapStyleRound;
    arrow.lineJoinStyle = NSLineJoinStyleRound;
    [arrow moveToPoint:NSMakePoint(x-41,y)];
    [arrow lineToPoint:NSMakePoint(x+40,y)];
    [arrow moveToPoint:NSMakePoint(x+21,y+19)];
    [arrow lineToPoint:NSMakePoint(x+41,y)];
    [arrow lineToPoint:NSMakePoint(x+21,y-19)];
    [rgb(0xEE254A) setStroke];
    [arrow stroke];
    // The title bar consumes the top 32 points of the saved window height.
    label(@"Drag to Applications, then open BloodDrive there.",NSMakePoint(x,72),15,NSFontWeightMedium,rgb(0x58535E));
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc != 5) return 1;
        NSSize size = NSMakeSize(atoi(argv[1]),atoi(argv[2]));
        for (int scale = 1; scale <= 2; scale++) {
            NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
                pixelsWide:size.width * scale pixelsHigh:size.height * scale bitsPerSample:8
                samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace
                bytesPerRow:0 bitsPerPixel:0];
            [NSGraphicsContext saveGraphicsState];
            NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
            NSAffineTransform *transform = [NSAffineTransform transform];
            [transform scaleBy:scale];
            [transform concat];
            paint(size,atof(argv[3]));
            [NSGraphicsContext restoreGraphicsState];
            rep.size = size;
            NSString *path = [NSString stringWithFormat:@"%s/%dx.tiff",argv[4],scale];
            NSData *file = [rep TIFFRepresentationUsingCompression:NSTIFFCompressionLZW factor:1];
            if (![file writeToFile:path atomically:YES]) return 1;
        }
    }
    return 0;
}
