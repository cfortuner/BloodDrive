// Explicit opt-in Mac smoke. Only the child launched here can receive input.
// The child's own Start button and receipts gate this one fixed sequence.
#import "Drive.h"
#import "Marker.h"
#import "VisibleInput.h"
#import <QuartzCore/QuartzCore.h>
#include <fcntl.h>
#include <unistd.h>

static NSTask *child;
static NSRunningApplication *target;
static NSFileHandle *reader;
static CGDirectDisplayID display;
static CGRect bounds;
static CGPoint point, origin, pointer;
static double began, expires, finished;
static NSArray<NSString *> *chunks;
static NSUInteger chunk, expectedBytes;
static enum {
    Waiting, Moving, Hover, Arrived, Press, Focus, Typing, Input, Submit, Display, Settling
} stage;

// Only the standalone posting path is available. No general-control binding,
// captures, microphone, model, Dock resolution or persistent preferences.
BOOL bd_capture_current(void) { abort(); }
BOOL bd_capture_active(void) { abort(); }
pid_t bd_target_pid(void) { abort(); }
int32_t bd_voice_gate(int32_t mode) { (void)mode; return 0; }
int32_t bd_voice_input_blocked(int32_t dock) { return dock != 0; }
double bd_now(void) { return CACurrentMediaTime() * 1000; }
int32_t bd_reduce(void) { return NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion; }
int32_t bd_preference_flags(void) { return 0; }
uint32_t bd_display_id(void) {
    return display && CGDisplayIsActive(display) && CGRectEqualToRect(bounds, CGDisplayBounds(display)) &&
        child.running && !target.terminated && target.processIdentifier == child.processIdentifier &&
        [target isEqual:NSWorkspace.sharedWorkspace.frontmostApplication] ? display : 0;
}

static void finish(const char *error) __attribute__((noreturn));
static void finish(const char *error) {
    static const char *const names[] = {"start", "travel", "hover", "marker", "press", "focus",
                                        "keys", "editor", "submit", "display", "settle"};
    bd_marker_clear();
    bd_intervention(0);
    if (child.running) [child terminate];
    if (error) fprintf(stderr, "FAIL  %s (%s). No retry.\n", error, names[stage]);
    else puts("PASS  Local Storefront received one exact search. Mac pointer samples stayed fixed.");
    exit(error ? 1 : 0);
}

static void begin(const char *line) {
    char extra;
    if (sscanf(line, "start %u %lf %lf%c", &display, &point.x, &point.y, &extra) != 3 ||
        !display || !CGDisplayIsActive(display)) finish("Invalid start receipt");
    bounds = CGDisplayBounds(display);
    target = [NSRunningApplication runningApplicationWithProcessIdentifier:child.processIdentifier];
    if (![target.bundleIdentifier isEqual:@"local.qa.Storefront"] ||
        ![target.executableURL.URLByResolvingSymlinksInPath.path
            isEqual:child.executableURL.URLByResolvingSymlinksInPath.path] ||
        !bd_display_id() || !CGRectContainsPoint(bounds, point) || !bd_marker_origin(point, &origin))
        finish("Storefront identity, display or focus changed");
    pointer = NSEvent.mouseLocation;
    bd_intervention(1);
    began = bd_now();
    expires = began + 8000;
    stage = Moving;
    puts("Started. Target receipts follow in ms, event, bytes, submits.");
}

static void receive(const char *line) {
    if (!strncmp(line, "invalid\t", 8)) {
        fprintf(stderr, "Storefront rejected the trial (%s).\n", line + 8);
        finish("Target rejected an event");
    }
    if (stage == Waiting) { begin(line); return; }
    unsigned long long ms;
    unsigned bytes, submits;
    char event[16], extra;
    if (sscanf(line, "%llu %15[a-z] %u %u%c", &ms, event, &bytes, &submits, &extra) != 4 ||
        bytes != expectedBytes || submits != (stage == Submit || stage == Display))
        finish("Invalid receipt or unexpected submission");
    if (stage == Hover && !strcmp(event, "hover")) stage = Arrived;
    else if (stage == Press && !strcmp(event, "press")) stage = Focus;
    else if (stage == Focus && !strcmp(event, "focus")) stage = Typing;
    else if (stage == Input && !strcmp(event, "input")) stage = Typing;
    else if (stage == Submit && !strcmp(event, "submit")) stage = Display;
    else if (stage == Display && !strcmp(event, "display")) {
        stage = Settling;
        finished = bd_now();
    } else finish("Unexpected or duplicate receipt");
    printf("%llu\t%s\t%u\t%u\n", ms, event, bytes, submits);
    fflush(stdout);
}

static void receipts(void) {
    static char line[128];
    static size_t used;
    char c;
    for (;;) {
        ssize_t n = read(reader.fileDescriptor, &c, 1);
        if (n < 0 && (errno == EAGAIN || errno == EWOULDBLOCK)) return;
        if (n != 1 || !c || used >= sizeof(line) - 1) finish("Target closed or invalid stream");
        if (c == '\n') {
            line[used] = 0;
            used = 0;
            receive(line);
        } else line[used++] = c;
    }
}

static void guard(void) {
    if (!bd_display_id() || !bd_visible_guard(child.processIdentifier, expires))
        finish("Input guard denied the next step");
}

static void tick(void) {
    receipts();
    double now = bd_now();
    if (now >= expires) finish(stage == Waiting ? "Start timed out" : "No verified delivery before deadline");
    if (stage == Waiting) return;
    if (!bd_display_id()) finish("Target, display or focus changed");
    if (!NSEqualPoints(pointer, NSEvent.mouseLocation)) finish("Mac pointer moved");
    if (bd_intervention_pending()) finish("Takeover");
    if (stage == Moving) {
        double t = bd_reduce() ? 1.0 : MIN(1.0, (now - began) / 185);
        double eased = t*t*(3 - 2*t);
        CGPoint next = t == 1 ? point : CGPointMake(origin.x + (point.x - origin.x)*eased,
                                                    origin.y + (point.y - origin.y)*eased);
        if (!bd_marker_show(next, t == 1)) finish("Marker unavailable");
        if (t == 1) {
            guard();
            if (!bd_visible_move(point)) finish("Hover denied");
            stage = Hover;
        }
    } else if (stage == Arrived && bd_marker_ready(point)) {
        guard();
        if (!bd_visible_click(point)) finish("Click denied");
        bd_marker_clear();
        stage = Press;
    } else if (stage == Typing) {
        guard();
        if (chunk < chunks.count) {
            NSString *part = chunks[chunk++];
            if (!bd_visible_type(part)) finish("Key denied");
            expectedBytes += [part lengthOfBytesUsingEncoding:NSUTF8StringEncoding];
            stage = Input;
        } else {
            if (!bd_visible_return()) finish("Return denied");
            stage = Submit;
        }
    } else if (stage == Settling && now - finished >= 1200) finish(NULL);
}

int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc != 2 || strcmp(argv[1], "--device")) return 2;
        int32_t access = bd_visible_access();
        if (access != BD_VISIBLE_COMPLETE) {
            fprintf(stderr, "BLOCKED  %s. No input or permission request.\n",
                access == BD_VISIBLE_PERMISSION ? "Accessibility unavailable" :
                access == BD_VISIBLE_POST_DENIED ? "Posting unavailable" : "Secure Input active");
            return 1;
        }
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
        chunks = bd_visible_chunks(@"running shoes under $100");
        if (!chunks.count) finish("Cannot prepare fixed test text");
        NSURL *root = NSBundle.mainBundle.executableURL.URLByDeletingLastPathComponent;
        child = [NSTask new];
        child.executableURL = [root URLByAppendingPathComponent:@"Storefront.app/Contents/MacOS/Storefront"];
        child.arguments = @[@"--device-child"];
        child.environment = @{@"PATH":@"/usr/bin:/bin"};
        child.standardInput = NSFileHandle.fileHandleWithNullDevice;
        NSPipe *pipe = [NSPipe pipe];
        child.standardOutput = pipe;
        reader = pipe.fileHandleForReading;
        if (fcntl(reader.fileDescriptor, F_SETFL, O_NONBLOCK) < 0 ||
            ![child launchAndReturnError:nil]) finish("Unable to start Storefront");
        expires = bd_now() + 60000;
        puts("Review Storefront and click Start local input test. Close it to cancel.");
        fflush(stdout);
        [NSTimer scheduledTimerWithTimeInterval:0.015 repeats:YES block:^(NSTimer *timer) {
            (void)timer;
            tick();
        }];
        [NSApp run];
        return 1;
    }
}
