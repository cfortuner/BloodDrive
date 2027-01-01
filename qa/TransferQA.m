// The production transfer state machine runs on synthetic files with a fake
// chat target. Foundation only. No real panels, Accessibility or pasteboard.
#import "Drive.h"
#import "Composer.h"
#import <unistd.h>

#define CHECK(c) do { if (!(c)) { fprintf(stderr,"FAIL  TransferQA.m:%d  %s\n",__LINE__,#c); exit(1); } } while (0)

static double clockMS;
static int chosen, reviewed, pasted, drafted, checks, draftChecks, cancelled, error;
static int attachmentResult, draftResult;
static NSURL *file;
static NSString *expectedText;
static BOOL allowActivation;
static BOOL takeover, voiceBlocked, armed;
static uint32_t display;
static int32_t provider;
static BDUploadStatus uploadStatus;
double bd_now(void) { return clockMS; }
uint32_t bd_display_id(void) { return display; }
int32_t bd_provider(void) { return provider; }
int32_t bd_voice_input_blocked(int32_t dock) { CHECK(!dock); return voiceBlocked; }
int32_t bd_intervention(int32_t active) { armed = active; return active && takeover; }

@interface TestApp : NSObject
@property pid_t processIdentifier;
@property BOOL terminated;
@end

static TestApp *studio, *chat, *other, *front;
@implementation TestApp
+ (instancetype)currentApplication { return studio; }
+ (instancetype)runningApplicationWithProcessIdentifier:(pid_t)pid {
    return pid == chat.processIdentifier ? chat : nil;
}
- (BOOL)activateFromApplication:(TestApp *)app options:(NSUInteger)options {
    CHECK(self == chat && front == studio && app == studio && !options);
    if (allowActivation) front = chat;
    return allowActivation;
}
@end
pid_t bd_target_pid(void) { return front == studio ? chat.processIdentifier : front.processIdentifier; }

@interface TestWorkspace : NSObject @end
@implementation TestWorkspace
+ (instancetype)sharedWorkspace { return [TestWorkspace new]; }
- (TestApp *)frontmostApplication { return front; }
- (NSNotificationCenter *)notificationCenter { return NSNotificationCenter.defaultCenter; }
@end

@interface TestApplication : NSObject @end
@implementation TestApplication
- (id)modalWindow { return nil; }
- (void)yieldActivationToApplication:(TestApp *)target { CHECK(front == studio && target == chat); }
@end
static TestApplication *application;

@implementation BDComposer
+ (instancetype)pinPID:(pid_t)pid error:(int32_t *)result {
    CHECK(pid == chat.processIdentifier);
    *result = error;
    return error ? nil : [BDComposer new];
}
- (NSString *)destination { return @"Test Chat — Fabrication schedule"; }
- (BDUploadStatus)upload { return uploadStatus; }
- (BOOL)clipboardChanged { return pasted > 0; }
- (BOOL)pasteRequested { return pasted > 0; }
- (BOOL)draftRequested { return drafted > 0; }
- (int32_t)attach:(NSURL *)url {
    CHECK(front == chat && [url isEqual:file] && reviewed && !pasted && !drafted);
    CHECK(armed && self.permit && self.permit());
    ++pasted;
    return 1;
}
- (int32_t)verifyAttachment:(NSURL *)url {
    CHECK(front == chat && [url isEqual:file] && pasted == 1 && !drafted);
    ++checks;
    return attachmentResult;
}
- (int32_t)draft:(NSString *)text {
    CHECK(front == chat && reviewed && !drafted && [text isEqual:expectedText]);
    CHECK(armed && self.permit && self.permit());
    if (pasted) CHECK(checks && attachmentResult == 2);
    ++drafted;
    return 1;
}
- (int32_t)verifyDraft:(NSString *)text {
    CHECK(front == chat && drafted == 1 && [text isEqual:expectedText]);
    ++draftChecks;
    return draftResult;
}
- (void)cancel { self.permit = nil; ++cancelled; }
@end

#define NSRunningApplication TestApp
#define NSWorkspace TestWorkspace
#define NSApp application
#define NSWorkspaceDidActivateApplicationNotification @"FakeSwitch"
#define NSWorkspaceApplicationKey @"FakeApp"
#define BD_TEST_TRANSFER
#import "../mac/Transfer.m"

@implementation BDTransfer (Presentation)
- (void)choose { front = studio; ++chosen; }
- (void)review {
    CHECK([self.reviewDetails containsString:self.composer.destination]);
    CHECK([self.reviewDetails containsString:@"won’t press Send or Return"]);
    if (self.mode & 1) {
        CHECK([self.reviewDetails containsString:file.lastPathComponent]);
        CHECK([self.reviewDetails containsString:file.URLByDeletingLastPathComponent.path]);
        CHECK([self.reviewDetails containsString:@"bytes"]);
        CHECK([self.reviewDetails containsString:@"clipboard"]);
        CHECK([self.reviewDetails containsString:@"upload the file immediately"]);
    } else CHECK(![self.reviewDetails containsString:@"clipboard"]);
    if (self.mode & 2) CHECK([self.reviewDetails containsString:@"Accessibility"]);
    front = studio;
    ++reviewed;
}
- (void)dismiss {}
@end

static void reset(void) {
    bd_transfer_reset();
    clockMS = 0;
    chosen = reviewed = pasted = drafted = checks = draftChecks = cancelled = error = 0;
    attachmentResult = draftResult = 2;
    allowActivation = YES;
    display = 1;
    provider = 2;
    voiceBlocked = takeover = NO;
    uploadStatus = BDUploadComplete;
    CHECK(!armed);
    chat.terminated = NO;
    front = chat;
    expectedText = @"An edited draft";
}

static int tick(void) {
    clockMS += 250;
    return bd_transfer_state();
}

static void start(int mode) {
    reset();
    const char *text = mode == 1 ? "" : "Editable suggestion";
    CHECK(bd_transfer_start(mode,(const uint8_t *)text,strlen(text)) == 1);
    CHECK(chosen == (mode & 1) && !reviewed && !pasted && !drafted);
    if (mode & 1) {
        CHECK(tick() == 1 && !pasted && !reviewed);
        [pending selected:file];
    }
    CHECK(tick() == 1 && reviewed == 1 && !pasted && !drafted);
    CHECK(tick() == 1 && !pasted && !drafted);
}

static void approve(void) {
    [pending approveDraft:expectedText];
    [pending approveDraft:@"Ignored second approval"];
    CHECK(bd_transfer_state() == 1 && !pasted && !drafted);
    CHECK(tick() == 1 && !pasted && !drafted);
    CHECK(front == chat);
}

static void chooseOne(NSURL *directory) {
    NSURL *folder = [directory URLByAppendingPathComponent:@"second" isDirectory:YES];
    CHECK([NSFileManager.defaultManager createDirectoryAtURL:folder withIntermediateDirectories:NO
        attributes:nil error:nil]);
    NSURL *original = file;
    file = [folder URLByAppendingPathComponent:original.lastPathComponent];
    CHECK([@"another" writeToURL:file atomically:YES encoding:NSUTF8StringEncoding error:nil]);
    CHECK(![fileIdentity(file) isEqual:fileIdentity(original)]);
    start(1);
    CHECK(chosen == 1 && reviewed == 1 && [pending.reviewDetails containsString:@"7 bytes"]);
    [pending selected:original]; // delayed second choice cannot change the review
    CHECK([pending.url isEqual:file] && [pending.reviewDetails containsString:folder.path]);
    approve();
    uploadStatus = BDUploadUnknown;
    CHECK(tick() == 1 && tick() == 5 && pasted == 1 && !drafted);
    file = original;
}

static void revocations(void) {
    // No call to transfer_state while an editor or utterance holds the loop.
    start(3);
    BDTransfer *stale = pending;
    NSTimer *watchdog = pending.watchdog;
    clockMS = pending.deadline;
    [watchdog fire];
    CHECK(!watchdog.valid && !stale.url && !stale.identity && !stale.draft && !stale.composer);
    [stale approveDraft:expectedText];
    CHECK(tick() == -11 && cancelled == 1 && !pasted && !drafted);

    // Neither restoring the destination nor entering a new phase can extend
    // the original absolute expiry.
    start(3);
    clockMS = pending.deadline - 600;
    approve();
    CHECK(tick() == 1 && pasted == 1 && !drafted);
    CHECK(tick() == -7 && !checks && !drafted && !armed);

    start(3);
    approve();
    CHECK(tick() == 1 && tick() == 1 && pending.attached && !drafted);
    stale = pending;
    bd_transfer_reset();
    CHECK(!stale.url && !stale.identity && !stale.composer && !stale.watchdog && !stale.draft);
    CHECK(!armed && tick() == -1 && pasted == 1 && !drafted);

    start(3);
    approve();
    CHECK(tick() == 1 && tick() == 1);
    takeover = YES;
    CHECK(tick() == 3 && !drafted);
    start(3);
    uploadStatus = BDUploadUnknown;
    approve();
    CHECK(tick() == 1 && tick() == 1);
    clockMS += 5001;
    [pending.watchdog fire];
    CHECK(!pending.composer && !pending.url && !armed && tick() == 6 && !drafted);

    start(3);
    approve();
    voiceBlocked = YES;
    CHECK(tick() == -3 && !pasted && !drafted);
    start(3);
    approve();
    CHECK(tick() == 1 && tick() == 1 && pending.attached && !drafted);
    voiceBlocked = YES;
    [pending.watchdog fire];
    voiceBlocked = NO;
    CHECK(!pending.composer && !armed && tick() == 3 && pasted == 1 && !drafted);
    start(3);
    approve();
    provider++;
    CHECK(tick() == -3 && !pasted);
    start(3);
    approve();
    display++;
    CHECK(tick() == -3 && !pasted);
}

int main(int argc, char **argv) {
    @autoreleasepool {
        CHECK(argc == 2);
        studio = [TestApp new]; studio.processIdentifier = 11;
        chat = [TestApp new]; chat.processIdentifier = 12;
        other = [TestApp new]; other.processIdentifier = 13;
        application = [TestApplication new];
        NSURL *directory = [NSURL fileURLWithPath:@(argv[1]) isDirectory:YES];
        file = [directory URLByAppendingPathComponent:@"Synthetic clip.mov"];
        CHECK([@"fixture" writeToURL:file atomically:YES encoding:NSUTF8StringEncoding error:nil]);

        reset();
        CHECK(bd_transfer_start(0,NULL,0) == -4);
        CHECK(bd_transfer_start(1,(const uint8_t *)"bad",3) == -4);
        CHECK(bd_transfer_start(2,NULL,1) == -4);
        CHECK(bd_transfer_start(2,(const uint8_t *)"\xff",1) == -4);
        CHECK(bd_transfer_start(3,(const uint8_t *)"bad\n",4) == -4);
        CHECK(!chosen && !reviewed && !pasted && !drafted);
        error = -2;
        CHECK(bd_transfer_start(3,NULL,0) == -2 && !chosen && !reviewed);

        chooseOne(directory);
        revocations();

        start(3);
        approve();
        CHECK(tick() == 1 && pasted == 1 && !checks && !drafted);
        attachmentResult = 1;
        CHECK(tick() == 1 && checks == 1 && !drafted);
        attachmentResult = 2;
        CHECK(tick() == 1 && checks == 2 && !drafted);
        CHECK(tick() == 1 && drafted == 1 && !draftChecks);
        CHECK(tick() == 2 && draftChecks == 1 && pasted == 1 && drafted == 1);
        CHECK(cancelled == 1 && tick() == -1);

        start(1);
        approve();
        CHECK(tick() == 1 && tick() == 2 && pasted == 1 && !drafted);

        start(2);
        approve();
        draftResult = 1;
        CHECK(tick() == 1 && tick() == 1 && tick() == 1 && draftChecks == 1);
        draftResult = 2;
        CHECK(tick() == 4 && !chosen && !pasted && drafted == 1 && draftChecks == 2);

        start(3);
        approve();
        attachmentResult = -7;
        CHECK(tick() == 1 && tick() == -7 && pasted == 1 && !drafted);
        start(3);
        approve();
        draftResult = -7;
        CHECK(tick() == 1 && tick() == 1 && tick() == 1 && tick() == 3);
        CHECK(pasted == 1 && drafted == 1 && draftChecks == 1);

        start(3);
        pending.failure = -8;
        CHECK(tick() == -8 && !pasted && !drafted);
        start(3);
        [pending approveDraft:@"Bad\ntext"];
        CHECK(tick() == -4 && !pasted);
        start(3);
        [pending approveDraft:expectedText];
        bd_transfer_reset();
        CHECK(tick() == -1 && !pasted && !drafted);
        start(3);
        approve();
        CHECK(tick() == 1 && pasted == 1);
        bd_transfer_reset();
        CHECK(tick() == -1 && !checks && !drafted);

        reset();
        CHECK(bd_transfer_start(1,NULL,0) == 1);
        BDTransfer *stale = pending;
        CHECK(bd_transfer_start(1,NULL,0) == 1);
        [stale selected:file];
        [stale approveDraft:nil];
        CHECK(tick() == 1 && !reviewed && !pasted);
        [pending selected:nil];
        CHECK(tick() == -8 && !reviewed);

        start(3);
        approve();
        front = other;
        CHECK(tick() == -3 && !pasted);
        start(3);
        approve();
        CHECK(tick() == 1 && pasted == 1);
        front = other;
        CHECK(tick() == -7 && !drafted);
        start(3);
        [NSNotificationCenter.defaultCenter postNotificationName:@"FakeSwitch" object:nil userInfo:@{@"FakeApp":other}];
        [pending approveDraft:expectedText];
        CHECK(tick() == -3 && !pasted);
        start(3);
        allowActivation = NO;
        [pending approveDraft:expectedText];
        CHECK(tick() == -3 && !pasted);
        start(1);
        approve();
        chat.terminated = YES;
        CHECK(tick() == -3 && !pasted);

        start(3);
        clockMS += 120001;
        [pending approveDraft:expectedText];
        CHECK(tick() == -11 && !pasted);
        start(3);
        [pending approveDraft:expectedText];
        clockMS += 3001;
        CHECK(tick() == -11 && !pasted);
        start(3);
        approve();
        CHECK(tick() == 1 && pasted == 1);
        clockMS += 15001;
        CHECK(tick() == -7 && !checks && !drafted);

        start(3);
        approve();
        CHECK([@"changed" writeToURL:file atomically:YES encoding:NSUTF8StringEncoding error:nil]);
        CHECK(tick() == -10 && !pasted);
        CHECK(!fileIdentity(directory));
        NSURL *link = [directory URLByAppendingPathComponent:@"link.mov"];
        CHECK(!symlink(file.fileSystemRepresentation,link.fileSystemRepresentation));
        CHECK(!fileIdentity(link));
        CHECK(!fileIdentity([NSURL URLWithString:@"https://example.invalid/file"]));
        CHECK(!fileIdentity([directory URLByAppendingPathComponent:@"missing"]));
        puts("PASS  Q23/Q24 · picker identity, review, stale approval, watchdog, takeover and partial effects");
    }
}
