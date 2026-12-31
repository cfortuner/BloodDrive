// A deterministic replacement for the Mac host in qa/assistant.sh only.
// Blood owns intent routing, the request builder, event loop and overlay.
// The input image and the optional PNG backgrounds are generated in memory.
#import "Drive.h"
#define BD_QA_LIVE
#define BD_QA_VOICE_SIGNAL
#include "NewPorts.h"

enum Scenario { OfflineAsk, OfflineSee, OfflinePlain, OfflineFollow, TextAsk, DenySee, PlainAfterDenial, PlainVisual, AllowSee, StaleSee, StopAsk,
    StopSee, TextGuide, Unauthorized, CaptureDeadline, CaptureLate,
    SuspendSee, SuspendAsk, PlainAsk, Preview, DenyPreview, StreamAsk,
    DenyFollow, FollowStop, FollowDeadline, FollowComplete, FollowLimit,
    VoiceAsk, VoiceAfterScreen, VoiceAfterControl, VoiceLoop, VoiceInterrupt, VoiceTyped, VoiceSpokenStop,
    VoiceGuide, VoiceStopCapture, VoiceStop, VoiceProviderChange, VoiceDeadline,
    VoiceSilent, VoiceEmpty, VoiceEnded, VoiceCancelled, VoiceCancelStart, VoiceUnsupported, MultiPlan,
    LiveDenied, LiveChanges, LiveWindow, LiveSuspend,
    TalkDenied, TalkLoop, TalkStop, TalkPartialStop, TalkStopAtFinal, TalkDeadline,
    TalkScreen, TalkScreenSilent, TalkScreenDenied, TalkScreenDeadline, TalkScreenLimit, Done };
enum { Width = 1024, Height = 640, Ticks = 125, Busy = 1, Ready = 2, DisplayChanged = -4 };
static const char *names[] = {
    "disconnected Text", "disconnected Screen", "disconnected Return", "disconnected Follow",
    "explicit text request sends directly", "denied Screen", "ordinary question after denial stays text-only",
    "visual question asks for fresh screen consent from the ordinary bar",
    "approved Screen", "display changed during capture", "Stop during HTTP",
    "Stop during capture", "text-only response attempted a visual guide",
    "HTTP 401 explains how to recover",
    "Ready at 10,000 ms rejected", "Ready at 10,500 ms rejected",
    "suspend during capture", "suspend during HTTP",
    "Return sends text directly",
    "offline local preview", "denied local preview",
    "streaming text", "denied Follow", "Follow changes and Stop",
    "Follow expires at 60 seconds", "Follow ends on Goal complete.", "Follow stops at five sends",
    "mic stays armed during inference", "mic disarms Screen", "mic disarms Control",
    "two spoken questions share context without a second tap",
    "speech onset holds a late answer until spoken correction supersedes it",
    "a typed question supersedes a voice request while the mic stays armed",
    "spoken Stop cancels a pending provider call immediately",
    "voice guidance asks for screen consent on a final utterance",
    "spoken Stop discards a newly available still before any pixels are read",
    "Stop discards partial speech",
    "provider change discards a final utterance before submission",
    "listening expires before accepting a late utterance",
    "silent microphone re-arms quietly", "empty final transcript re-arms quietly", "inactive microphone returns quietly",
    "cancelled microphone discards a partial transcript", "cancelled microphone startup returns quietly",
    "on-device speech unavailable", "Next cycles a two-step guide locally",
    "declined continuous vision", "continuous vision suppresses unchanged frames",
    "continuous vision allows six uploads per rolling minute", "suspend ends continuous vision",
    "declined voice conversation", "two hands-free spoken exchanges",
    "Stop silences the conversation", "partial Stop stays local in an approved voice conversation",
    "Stop wins the poll between final speech and provider dispatch", "voice consent expires during playback",
    "screen voice uses a fresh still per question and speaks visual guidance",
    "silent voice retry takes no screen sample", "screen denial ends voice without sending",
    "voice approval expires as a still becomes ready", "voice ends after the 20th screen answer"
};
_Static_assert(sizeof names / sizeof names[0] == Done, "Missing scenario name");
static enum Scenario scenario;
static int tick = -103; // Observe startup for two seconds before the first question.
static double clockMs = 10000.0, captureStart, approvedAt, postedAt;
static int still, http, stillDue, httpDue, selected, speech;
static bool disconnected;
static NSData *jpeg64, *lastPosted, *reply, *quietLens;
static size_t drained, snapshotStart;
static struct {
    int capture, post, accepted;
    bool input, consent, imageRead, cancelled, stale, preview;
    bool editor, settings, idleHint, text, vision, provider, notice, noticeEnd;
    bool suspended, hidden, partial, nextDelta, streamBusy, streamReady, thinking;
    bool stopped, jumped, forgot, deadline, active, watching, compact, compactLabel;
    bool dictated, released, cleared, quietIdle, onset, starting, readAloud;
    bool stepLabel, stepIndex;
    int advanced;
    double completedAt;
    bool streaming, started, ended, speaking, silenced, sessionNotice;
    bool voiceThinking, voiceSpeaking, meter, fullWindow, livePreview;
    int listens, listenTick, finals, partials, spoken, speakTick;
    double uploads[7];
} seen;

static void check(bool ok, const char *reason) {
    if (ok) return;
    fprintf(stderr, "assistant [%s, tick %d, samples %d, posts %d]: %s\n",
        scenario < Done ? names[scenario] : "shutdown", tick, seen.capture, seen.post, reason);
    exit(1);
}

static bool offline(void) { return scenario < TextAsk; }
static bool live(void) { return scenario >= LiveDenied && scenario <= LiveSuspend; }
static bool screenTalk(void) { return scenario >= TalkScreen && scenario <= TalkScreenLimit; }
static bool conversation(void) { return (scenario >= TalkDenied && scenario <= TalkDeadline) || screenTalk(); }
static bool plain(void) {
    return scenario == OfflinePlain || scenario == PlainAsk || scenario == PlainAfterDenial || scenario == PlainVisual;
}
static bool micQuestion(void) { return scenario >= VoiceAsk && scenario <= VoiceSpokenStop; }
static bool micVisual(void) { return scenario == VoiceGuide || scenario == VoiceStopCapture; }
static bool micRequest(void) { return micQuestion() || micVisual(); }
static bool spokenStop(void) { return scenario == VoiceSpokenStop || scenario == VoiceStopCapture; }
static bool superseded(void) {
    return scenario == VoiceInterrupt || scenario == VoiceTyped || scenario == VoiceSpokenStop;
}
static bool rearmSilence(void) { return scenario == VoiceSilent || scenario == VoiceEmpty; }
static bool isText(void) {
    return micQuestion() || scenario == TextAsk || scenario == StopAsk || scenario == TextGuide ||
        scenario == Unauthorized || scenario == SuspendAsk || scenario == PlainAfterDenial ||
        scenario == PlainAsk || scenario == StreamAsk || (conversation() && !screenTalk());
}
static bool directText(void) { return isText() && !conversation(); }
static bool preview(void) { return scenario == Preview || scenario == DenyPreview; }
static bool follow(void) { return scenario >= FollowStop && scenario <= FollowLimit; }
static bool voice(void) { return scenario >= VoiceAsk && scenario <= VoiceUnsupported; }
static bool quietVoice(void) { return scenario >= VoiceSilent && scenario <= VoiceCancelStart; }
static bool visual(void) {
    return scenario == AllowSee || scenario == MultiPlan || scenario == PlainVisual || scenario == VoiceGuide;
}
static bool denied(void) {
    return scenario == DenySee || scenario == DenyPreview ||
        scenario == DenyFollow || scenario == TalkDenied || scenario == LiveDenied;
}
static bool expired(void) { return scenario == CaptureDeadline || scenario == CaptureLate; }
static int32_t interruption(void) {
    if (scenario == StopAsk || scenario == StopSee) return BD_STOP;
    if (scenario == SuspendAsk || scenario == SuspendSee || scenario == LiveSuspend) return BD_SUSPEND;
    return BD_TICK;
}
static int maxCaptures(void) {
    if (scenario == FollowStop) return 4;
    if (scenario == FollowDeadline) return 2;
    if (scenario == FollowComplete) return 1;
    if (scenario == FollowLimit) return 30; // 60 seconds at most, 2 seconds apart.
    if (scenario == LiveChanges) return 4;
    if (scenario == LiveWindow) return 7;
    if (scenario == LiveSuspend) return 1;
    if (scenario == TalkScreen) return 2;
    if (scenario == TalkScreenDenied || scenario == TalkScreenDeadline) return 1;
    if (scenario == TalkScreenLimit) return 20;
    return visual() || scenario == VoiceStopCapture || scenario == StaleSee || scenario == StopSee ||
        scenario == SuspendSee || scenario == Preview || expired();
}
static int posts(void) {
    if (scenario == TalkPartialStop || scenario == TalkStopAtFinal) return 0;
    if (scenario == VoiceLoop || scenario == VoiceInterrupt || scenario == VoiceTyped) return 2;
    if (scenario == FollowStop) return 2;
    if (scenario == FollowDeadline || scenario == FollowComplete) return 1;
    if (scenario == FollowLimit) return 5;
    if (scenario == LiveChanges || scenario == TalkLoop || scenario == TalkScreen) return 2;
    if (scenario == TalkScreenLimit) return 20;
    if (scenario == LiveWindow) return 7;
    return (isText() && !denied()) || visual();
}
// The ordinary bar routes by intent. Explicit events cover the older ports.
static int32_t editorEvent(void) {
    if (plain()) return BD_FOCUS;
    if (live()) return BD_LIVE_VISION;
    if (follow() || scenario == DenyFollow || scenario == OfflineFollow) return BD_FOLLOW;
    if (scenario == OfflineAsk || isText()) return BD_ASK;
    return BD_SEE;
}
static const char *question(void) {
    if (micQuestion()) return "What is a PDF?";
    if (micVisual()) return "Where is Export?";
    if (preview() || voice() || conversation()) return "";
    if (offline() || scenario == PlainVisual) return "Where is Export?";
    if (scenario == PlainAsk || scenario == PlainAfterDenial) return "What is 17 × 23?";
    if (scenario == MultiPlan) return "Check report and export";
    if (follow() || live() || scenario == DenyFollow) return "Find Export";
    return isText() ? "Hello" : "Where?";
}
static const char *followUp(void) {
    return scenario == VoiceTyped ? "What is a JPEG?" : "What about PNG?";
}

static int32_t byteAt(const void *bytes, size_t n, int32_t i) {
    check(i >= 0 && (size_t)i < n, "invalid byte offset");
    return ((const uint8_t *)bytes)[i];
}

static void fixture(void) {
    // The simulated Export button is centered at (.75, .375) of this display.
    [NSColor.whiteColor setFill];
    [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(190,198,644,232)
        xRadius:14 yRadius:14] fill];
    [@"Quarterly report" drawAtPoint:NSMakePoint(214,228) withAttributes:@{
        NSForegroundColorAttributeName:NSColor.blackColor,
        NSFontAttributeName:[NSFont systemFontOfSize:18 weight:NSFontWeightSemibold]}];
    [[NSColor colorWithWhite:0.14 alpha:1] setFill];
    [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(726,224,84,32)
        xRadius:9 yRadius:9] fill];
    [@"Export" drawAtPoint:NSMakePoint(747,231) withAttributes:@{
        NSForegroundColorAttributeName:NSColor.whiteColor,
        NSFontAttributeName:[NSFont systemFontOfSize:14 weight:NSFontWeightMedium]}];
    [[NSColor colorWithWhite:0.92 alpha:1] setFill];
    for (int i = 0; i < 4; ++i)
        NSRectFill(NSMakeRect(214,285+i*32, i == 3 ? 344 : 596, 13));
    if (follow() || live() || screenTalk()) {
        // Distinguish later frames so replaying an old JPEG fails the request check.
        int progress = (scenario == FollowStop || scenario == LiveChanges) && seen.capture == 2 ? 1 : seen.capture;
        [[NSColor colorWithWhite:0.48 alpha:1] setFill];
        NSRectFill(NSMakeRect(214,285,progress*18,13));
    }
}

static NSData *render(bool image, bool overlay) {
    CGColorSpaceRef rgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef ctx = CGBitmapContextCreate(NULL, Width, Height, 8, Width*4, rgb,
        kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
    CGColorSpaceRelease(rgb);
    check(ctx != NULL, "bitmap allocation failed");
    [NSGraphicsContext saveGraphicsState];
    [NSGraphicsContext setCurrentContext:[NSGraphicsContext graphicsContextWithCGContext:ctx flipped:YES]];
    CGContextTranslateCTM(ctx,0,Height);
    CGContextScaleCTM(ctx,1,-1);
    CGContextSetRGBFillColor(ctx,0.12,0.13,0.15,1);
    CGContextFillRect(ctx,CGRectMake(0,0,Width,Height));
    if (image) fixture();
    if (overlay) bd_paint_replay(1);
    [NSGraphicsContext restoreGraphicsState];
    if (image && overlay) {
        // Catch swapped axes, a bottom-left origin, or a plain caption instead of a mark.
        const uint8_t *bgra = CGBitmapContextGetData(ctx);
        int target = scenario == MultiPlan && seen.advanced != 1 ? Width/4 : 3*Width/4;
        int red = 0;
        for (int y = 232; y <= 248; ++y) {
            for (int x = target-8; x <= target+8; ++x) {
                const uint8_t *p = bgra + 4*(y*Width+x);
                if (p[2] > 170 && p[1] < 90 && p[0] < 125) ++red;
            }
        }
        check(red > 4, "missing guide tip at mock target");
    }
    if (scenario == VoiceAsk && overlay) {
        // Check the lens above the pill in raw pixels. Silence must be still
        // across different clock values and actual input must move the lens.
        const uint8_t *pixels = CGBitmapContextGetData(ctx);
        NSData *lens = [NSData dataWithBytes:pixels + 4*Width*44 length:4*Width*45];
        if (tick == 9) quietLens = lens;
        else if (tick == 10) check([lens isEqual:quietLens], "listening animation moved during silence");
        else if (tick == 35) {
            check(quietLens && ![lens isEqual:quietLens], "listening animation ignored microphone activity");
            quietLens = nil;
        }
    }
    CGImageRef frame = CGBitmapContextCreateImage(ctx);
    NSBitmapImageRep *bitmap = [[NSBitmapImageRep alloc] initWithCGImage:frame];
    CGImageRelease(frame);
    CGContextRelease(ctx);
    NSData *bytes = [bitmap representationUsingType:overlay ? NSBitmapImageFileTypePNG : NSBitmapImageFileTypeJPEG
        properties:overlay ? @{} : @{NSImageCompressionFactor:@0.8}];
    check(bytes.length > 0, "could not encode bitmap");
    return bytes;
}

void paint_label(const uint8_t *,uint64_t,double,double,double,int32_t,uint64_t);
void bd_label(const uint8_t *p, uint64_t n, double x, double y, double size, int32_t weight, uint64_t color) {
    if (tick == Ticks-1 && n > 1 && getenv("TRACE_LABELS") && *getenv("TRACE_LABELS"))
        fprintf(stderr,"[%s] %.*s (%llx)\n",names[scenario],(int)n,p,color);
    if (n == strlen("Control computer") && !memcmp(p,"Control computer",n) && (color & 255) > 128)
        seen.idleHint = true;
    if ((quietVoice() || scenario == VoiceStop) && seen.released && (color & 255) > 128) {
        @autoreleasepool {
            NSString *s = [[NSString alloc] initWithBytes:p length:n encoding:NSUTF8StringEncoding];
            check(![s localizedCaseInsensitiveContainsString:@"no speech"] &&
                ![s localizedCaseInsensitiveContainsString:@"try again"] &&
                ![s localizedCaseInsensitiveContainsString:@"cancelled"], "unexpected dictation notice");
            if ([s isEqual:@"Control computer"]) seen.quietIdle = true;
            else if (quietVoice()) check(!s.length, "unexpected overlay after quiet dictation");
        }
    }
    check(n < 6 || memcmp(p,"Asking",6), "obsolete request status");
    if (http == Busy && n >= 8 && !memcmp(p,"Thinking",8)) seen.thinking = true;
    if ((voice() || conversation()) && tick >= 1 && n) {
        @autoreleasepool {
            NSString *s = [[NSString alloc] initWithBytes:p length:n encoding:NSUTF8StringEncoding];
            check(![s containsString:@"Where is"] && ![s containsString:@"What about"] &&
                ![s containsString:@"What is a PDF"] && ![s containsString:@"Discarded reply"],
                "spoken words were painted on the overlay");
        }
    }
    if (speech == Busy && n == 8 && !memcmp(p,"Starting",8)) seen.starting = true;
    if (speech == Busy && n == 9 && !memcmp(p,"Listening",9)) {
        check(scenario != VoiceAsk || tick >= 5, "claimed live input before the microphone started");
        seen.compactLabel = true;
    }
    if (scenario == StreamAsk && http == Busy && tick < 48 && n == 5 && !memcmp(p,"Hello",5))
        seen.partial = true;
    if (scenario == StreamAsk && http == Busy && tick >= 48 && n == 15 && !memcmp(p,"Hello from mock",15))
        seen.nextDelta = true;
    if (follow() && seen.input && n == strlen("Watching · Stop") && !memcmp(p,"Watching · Stop",n))
        seen.watching = true;
    if (scenario == FollowComplete && seen.post && !seen.completedAt &&
        n == strlen("Goal complete.") && !memcmp(p,"Goal complete.",n))
        seen.completedAt = bd_now();
    if (conversation() && tick >= 1 && (color & 255) > 128) {
        @autoreleasepool {
            NSString *s = [[NSString alloc] initWithBytes:p length:n encoding:NSUTF8StringEncoding];
            if (scenario == TalkDenied && [s hasPrefix:@"Voice conversation cancelled"]) seen.sessionNotice = true;
            if ((scenario == TalkDeadline || scenario == TalkScreenDeadline) &&
                [s hasPrefix:@"Voice conversation ended after 10"]) seen.sessionNotice = true;
            if (scenario == TalkScreenLimit && [s hasPrefix:@"Voice conversation ended after 20"])
                seen.sessionNotice = true;
            if (scenario == TalkScreenDenied && [s hasPrefix:@"Screen Recording is off"]) seen.sessionNotice = true;
            if (http == Busy && [s isEqual:screenTalk() ? @"Voice + Screen" : @"Voice · Thinking"])
                seen.voiceThinking = true;
            if (seen.speaking && [s isEqual:screenTalk() ? @"Voice + Screen" : @"Voice · Speaking"])
                seen.voiceSpeaking = true;
        }
    }
    if (scenario == LiveWindow && seen.post == 6 && (color & 255) > 128) {
        @autoreleasepool {
            NSString *s = [[NSString alloc] initWithBytes:p length:n encoding:NSUTF8StringEncoding];
            if ([s hasSuffix:@"6/6 this minute"]) seen.fullWindow = true;
        }
    }
    if (offline() && (color & 255) > 128) {
        @autoreleasepool {
            NSString *s = [[NSString alloc] initWithBytes:p length:n encoding:NSUTF8StringEncoding];
            check(![s isEqual:@"Offline sample"] && ![s isEqual:@"Sample report"] &&
                ![s isEqual:@"Export the report here."], "disconnected question ran a demo");
            if (tick >= 1 && [s hasPrefix:@"Choose a connection"]) seen.notice = true;
            if (tick >= 1 && [s hasSuffix:@"open it."]) seen.noticeEnd = true;
        }
    }
    if ((voice() || scenario == MultiPlan) && tick >= 1 && (color & 255) > 128) {
        @autoreleasepool {
            NSString *s = [[NSString alloc] initWithBytes:p length:n encoding:NSUTF8StringEncoding];
            if (scenario == MultiPlan) {
                bool second = seen.advanced == 1;
                if ([s isEqual:second ? @"Choose Export" : @"Check report"]) seen.stepLabel = true;
                if ([s containsString:second ? @"2/2" : @"1/2"] && [s containsString:@"Next"])
                    seen.stepIndex = true;
            } else if ([s hasPrefix:@"On-device speech"]) seen.notice = true;
        }
    }
    if ((seen.input || micRequest()) && tick >= Ticks/2 && (color & 255) > 128) {
        @autoreleasepool {
            NSString *s = [[NSString alloc] initWithBytes:p length:n encoding:NSUTF8StringEncoding];
            if ([s isEqual:@"Hello from mock"]) seen.text = true;
            if ([s isEqual:@"Export as PDF"]) seen.vision = true;
            if ([s isEqual:@"OpenAI"]) seen.provider = true;
            if (denied() && [s hasPrefix:@"Cancelled."]) seen.notice = true;
            if (scenario == StaleSee && [s hasPrefix:@"The display changed."]) seen.notice = true;
            if (scenario == TextGuide && [s hasPrefix:@"The reply wasn’t"]) seen.notice = true;
            if (scenario == Unauthorized && [s hasPrefix:@"Access denied. Check"]) seen.notice = true;
        }
    }
    paint_label(p,n,x,y,size,weight,color);
}

static void verifyLive(void) {
    check(!seen.active && !seen.streaming && !still && !http, "continuous vision retained active resources");
    if (scenario == LiveDenied) {
        check(!seen.started, "stream opened before approval");
        return;
    }
    check(seen.started && seen.ended, "continuous stream was not closed");
    check(seen.accepted == seen.post && seen.forgot, "continuous vision kept a reference frame");
    if (scenario == LiveSuspend) {
        check(seen.cancelled && seen.suspended && seen.hidden, "suspend did not stop continuous vision");
    } else {
        check(seen.stopped, "never reached Stop during continuous vision");
    }
    if (scenario == LiveWindow) {
        check(seen.uploads[5] - seen.uploads[0] < 60000, "test never exercised a full upload window");
        check(seen.uploads[6] - seen.uploads[0] >= 60000, "seventh upload inside a rolling minute");
        check(seen.fullWindow && seen.livePreview, "missing visible six-image counter");
    }
}

static void verifyConversation(void) {
    check(!speech && !seen.active && !seen.speaking && !http && !still, "voice session retained active resources");
    if (scenario == TalkScreenDenied || scenario == TalkScreenDeadline) {
        check(seen.listens == 1 && seen.finals == 1 && !seen.imageRead && !seen.spoken && seen.sessionNotice,
            "screen failure did not end the turn safely with a visible explanation");
        if (scenario == TalkScreenDeadline) check(seen.jumped, "expiry during capture was not exercised");
        return;
    }
    if (scenario == TalkPartialStop || scenario == TalkStopAtFinal) {
        check(seen.stopped && seen.listens == 1 && seen.finals == (int)(scenario == TalkStopAtFinal) &&
              !seen.post && !seen.spoken, "early Stop allowed capture, dispatch or rearm");
        return;
    }
    check(seen.finals == seen.post && seen.spoken == seen.post, "turns did not match final transcripts");
    if (scenario == TalkScreenSilent) {
        check(seen.listens == 2 && !seen.partials && seen.stopped, "silence did not retry cleanly");
        return;
    }
    if (scenario == TalkDenied) {
        check(!seen.listens && seen.sessionNotice, "voice denial ignored");
        return;
    }
    check(seen.compact && seen.compactLabel && seen.partials >= seen.post,
        "hands-free listening did not stay compact through recognition");
    check(seen.meter && seen.voiceThinking && seen.voiceSpeaking, "missing conversation feedback");
    if (scenario == TalkScreenLimit) {
        check(seen.listens == 20 && seen.sessionNotice && !seen.silenced, "screen voice did not end after playback");
    } else if (scenario == TalkLoop || scenario == TalkScreen) {
        check(seen.listens == 3 && seen.stopped, "did not reopen the microphone after both replies");
    } else {
        check(seen.listens == 1 && seen.silenced, "playback was not interrupted");
        if (scenario == TalkDeadline)
            check(seen.jumped && seen.sessionNotice, "ten-minute voice expiry was not observed");
        else check(seen.stopped, "Stop during speech was not exercised");
    }
}

static void verify(void) {
    check(seen.input == (scenario == VoiceTyped || (!voice() && !preview() && !conversation())),
        "missing or unexpected question submission");
    if (seen.input) check(seen.editor, "question did not focus the editor");
    check(seen.consent == (micVisual() || (!offline() && !voice() && !directText())),
        "missing or unexpected confirmation");
    check(scenario == FollowLimit ? seen.capture >= 5 : seen.capture == maxCaptures(), "wrong sample count");
    check(seen.post == posts(), "wrong HTTP count");
    bool text = (micQuestion() && scenario != VoiceSpokenStop) || scenario == TextAsk ||
        scenario == PlainAsk || scenario == PlainAfterDenial || scenario == StreamAsk;
    check(seen.text == text, "wrong or missing text answer");
    bool oneGuide = visual() && scenario != MultiPlan;
    check(seen.vision == oneGuide, "wrong or missing screen guide");
    if (!follow() && !live()) check(seen.provider == (text || oneGuide), "unexpected provider badge");
    if (text || visual()) {
        if (scenario != PlainAfterDenial && scenario != PlainVisual && !micRequest())
            check(seen.idleHint, "missing connected idle hint");
        check(seen.thinking, "missing Thinking status during provider request");
    }
    if (scenario == DenySee || scenario == StaleSee || scenario == TextGuide || scenario == Unauthorized)
        check(seen.notice, "missing explanation on screen");
    if (live()) {
        verifyLive();
    } else if (conversation()) {
        verifyConversation();
    } else if (voice()) {
        check(seen.dictated && seen.released && !speech && !seen.active, "recognizer not released");
        if (scenario == VoiceUnsupported) check(seen.notice, "missing on-device recognition error");
        else if (quietVoice()) {
            check(seen.quietIdle && !seen.notice, "quiet microphone did not return to idle after Stop");
            if (rearmSilence()) check(seen.listens == 2 && seen.stopped, "silence did not restart listening");
            if (scenario != VoiceCancelStart) check(seen.compact, "missing compact microphone state");
            if (scenario == VoiceCancelled) check(seen.cleared, "cancellation retained the partial transcript");
        } else check(seen.compact && seen.compactLabel && seen.partials, "missing compact listening feedback");
        if (scenario == VoiceStop) check(seen.cleared, "Stop retained dictated text");
        if (scenario == VoiceAsk) check(seen.starting, "missing pending microphone indication");
        if (scenario == VoiceLoop) check(seen.readAloud, "did not exercise Read Answers Aloud with active mic");
        if (micRequest()) {
            int finals = scenario == VoiceLoop || scenario == VoiceInterrupt ? 2 : 1;
            check(seen.finals == finals && seen.listens == finals + 1 && seen.stopped,
                "expected a single microphone start with automatic rearming");
            check(!http && !still && seen.imageRead == (scenario == VoiceGuide), "wrong mic submission");
            if (superseded()) check(seen.cancelled, "old provider call was not discarded");
            if (scenario == VoiceStopCapture) check(seen.cancelled, "Stop did not discard queued image");
            if (scenario == VoiceInterrupt) check(seen.onset, "never observed speech before partial text");
        }
    } else if (scenario == MultiPlan) {
        check(seen.advanced == 2 && seen.stepLabel && seen.stepIndex, "guide failed to wrap to step one");
    } else if (offline()) {
        check(seen.idleHint, "missing disconnected idle hint");
        check((seen.notice && seen.noticeEnd) || seen.settings, "no connection guidance after disconnected question");
        if (scenario == OfflinePlain)
            check([render(false,true) writeToFile:@"offline.png" atomically:YES], "writing offline preview");
    } else if (scenario == TextAsk) {
        check([render(false,true) writeToFile:@"text.png" atomically:YES], "writing text preview");
    } else if (scenario == AllowSee) {
        check([render(true,true) writeToFile:@"vision.png" atomically:YES], "writing vision preview");
    } else if (scenario == Preview) {
        check(seen.preview && !seen.imageRead && !still, "preview missing, retained or sent");
    } else if (scenario == StreamAsk) {
        check(seen.streamBusy && seen.streamReady, "stream did not drain incrementally through completion");
        check(seen.partial && seen.nextDelta, "both deltas must update the caption before HTTP completion");
    } else if (follow()) {
        check(seen.accepted == seen.post && !still && !http, "incorrect follow reference or pending request");
        check(seen.watching && !seen.active, "missing follow indicator or active flag retained");
        check(seen.forgot, "follow kept its reference image after ending");
        if (scenario == FollowStop) check(seen.stopped, "Stop was not exercised");
        if (scenario == FollowDeadline) check(seen.deadline, "deadline did not clear the pending sample");
        // Keep polling with maximum change for many sample periods after
        // the terminal caption. A second capture or POST fails immediately.
        if (scenario == FollowComplete)
            check(seen.completedAt && bd_now() - seen.completedAt >= 30000,
                "missing completion caption or insufficient observation after completion");
    } else if (scenario == StaleSee) {
        check(seen.stale && !seen.imageRead, "stale capture was not rejected");
    } else if (expired()) {
        check(seen.cancelled && !seen.imageRead && !still, "late Ready image was not discarded");
    } else if (interruption()) {
        check(seen.cancelled && !http && !still, "interruption did not cancel the active operation");
        check(!seen.imageRead, "cancelled operation read an image");
        if (interruption() == BD_SUSPEND) {
            check(seen.suspended, "suspend retained the provider");
            check(seen.hidden && CGRectIsEmpty(bd_paint_bounds()), "suspend retained the overlay");
        }
    }
    printf("PASS  %s\n", names[scenario]);
}

// Recognition and playback each take several loop iterations. Never end
// playback just because the host polled it, or a premature listen could pass.
static int32_t conversationEvent(void) {
    if (tick == 1) return BD_CONVERSATION;
    if (scenario == TalkPartialStop && tick == 5) {
        check(!speech && !seen.active, "partial Stop missed the first poll");
        seen.stopped = true;
    }
    if (scenario == TalkStopAtFinal && tick == 8) {
        check(!speech && seen.finals == 1, "did not reach the final transcript");
        seen.stopped = true;
        return BD_STOP;
    }
    if (scenario == TalkScreenSilent && seen.listens == 2 && tick - seen.listenTick == 3) {
        seen.stopped = true;
        return BD_STOP;
    }
    if (speech == Busy && tick - seen.listenTick == 6)
        speech = scenario == TalkScreenSilent ? -6 : Ready;
    if (seen.speaking && tick - seen.speakTick == 2) {
        if (scenario == TalkDeadline) {
            seen.jumped = true;
            clockMs = approvedAt + 600000;
        } else if (scenario == TalkStop) {
            seen.stopped = true;
            return BD_STOP;
        }
    }
    if (scenario == TalkLoop && seen.spoken == 1 && tick - seen.speakTick == 5) {
        @autoreleasepool {
            check([render(false,true) writeToFile:@"conversation.png" atomically:YES], "writing voice preview");
        }
    }
    if (scenario == TalkScreen && seen.spoken == 2 && tick - seen.speakTick == 5) {
        @autoreleasepool {
            check([render(true,true) writeToFile:@"voice-screen.png" atomically:YES], "writing screen voice preview");
        }
    }
    if (seen.speaking && tick - seen.speakTick >= 6) seen.speaking = false;
    if ((scenario == TalkLoop || scenario == TalkScreen) && seen.listens == 3 && tick - seen.listenTick == 3) {
        check(speech == Busy, "third listening interval was not active");
        seen.stopped = true;
        return BD_STOP;
    }
    return BD_TICK;
}

// Drive the ordinary microphone once. Each phrase completes naturally.
// The delayed first reply in VoiceInterrupt arrives on the exact frame
// where audio starts, before the new recognizer has supplied any words.
static int32_t microphoneEvent(void) {
    if (scenario == VoiceLoop && (tick == 0 || tick == 112)) return BD_READ_ALOUD;
    if (tick == 0 && scenario == VoiceAfterScreen) return BD_SEE;
    if (tick == 0 && scenario == VoiceAfterControl) return BD_CONTROL;
    if (tick == 1) return BD_DICTATE;
    if (scenario == VoiceCancelStart || scenario == VoiceUnsupported) return BD_TICK;
    if (tick == 9 && scenario == VoiceAsk) {
        check(seen.compact && seen.compactLabel, "missing compact pill before the first word");
        @autoreleasepool {
            check([render(false,true) writeToFile:@"listening.png" atomically:YES], "writing listening preview");
        }
    }
    if (tick == 10 && scenario == VoiceAsk) {
        @autoreleasepool { (void)render(false,true); }
    }
    if (tick == 35) {
        check(speech == Busy && seen.active && seen.compact, "recognition ended before first utterance");
        if (quietVoice()) {
            speech = scenario == VoiceSilent ? -6 : scenario == VoiceEmpty ? Ready : scenario == VoiceEnded ? 0 : -1;
            return BD_TICK;
        }
        check(seen.partials && !seen.post && !seen.capture && !seen.consent,
            "the first partial was missing or treated as final");
        if (scenario == VoiceStop) {
            seen.stopped = true;
            return BD_STOP;
        }
        if (scenario == VoiceDeadline) clockMs += 600000;
        if (scenario == VoiceAsk) {
            @autoreleasepool {
                check([render(false,true) writeToFile:@"dictation.png" atomically:YES], "writing speech preview");
            }
        }
        speech = Ready;
    }
    if (scenario == VoiceTyped && tick == 42) {
        check(speech == Busy && http == Busy && seen.active, "voice and inference did not overlap");
        return BD_FOCUS;
    }
    if (scenario == VoiceTyped && tick == 48) {
        check(speech == Busy && seen.editor && seen.active, "editor interrupted recognition");
        return BD_RETURN;
    }
    if (scenario == VoiceInterrupt && tick == 46) {
        check(speech == Busy && http == Ready && seen.active, "failed to arrange concurrent reply and onset");
    }
    if (spokenStop() && tick == 47) {
        check(speech == Busy && seen.active && (scenario == VoiceStopCapture ? still == Ready : http == Busy),
            "speech did not interrupt pending work");
        seen.stopped = true; // The partial transcript is the only Stop signal.
    }
    if (spokenStop() && tick == 48)
        check(!speech && !http && !still && !seen.active, "spoken Stop did not win on the same tick");
    if ((scenario == VoiceInterrupt || scenario == VoiceLoop) && tick == 64) {
        check(speech == Busy && seen.active && seen.post == 1, "second partial was sent early");
        speech = Ready;
    }
    if (tick == 110 && ((micRequest() && !spokenStop()) || rearmSilence())) {
        check(speech == Busy && seen.active && !http && !still, "microphone did not stay armed until Stop");
        seen.stopped = true;
        return BD_STOP;
    }
    return BD_TICK;
}

int32_t bd_open(void) { return 1; }
int32_t bd_poll(int32_t delay_ms) {
    (void)delay_ms;
    if (++tick == (scenario == TalkScreenLimit ? 525 : Ticks)) {
        @autoreleasepool { verify(); }
        memset(&seen,0,sizeof seen);
        jpeg64 = lastPosted = nil;
        if (++scenario == Done) return BD_QUIT;
        tick = -2;
    }
    if (scenario == LiveWindow) clockMs += 750;
    else if (live() || follow()) clockMs += 300;
    else if (conversation()) clockMs += 200;
    else clockMs += scenario == MultiPlan ? 40.0 : 20.0;
    if (tick < -2) return BD_TICK;
    if (scenario == OfflineAsk && tick == -2) {
        check(seen.idleHint && !seen.active, "startup should show an idle question bar");
        check(CGRectGetMaxY(bd_paint_bounds()) < Height/3, "startup drew a demo or page annotation");
        @autoreleasepool {
            check([render(false,true) writeToFile:@"idle.png" atomically:YES], "writing idle preview");
        }
    }
    if (tick == -2) return selected == bd_provider() ? BD_TICK : BD_CONNECTIONS;
    if (scenario == TextAsk && tick == -1) {
        check(seen.idleHint && !seen.active && selected == 1, "connection changed the idle prompt");
        @autoreleasepool {
            check([render(false,true) writeToFile:@"connected.png" atomically:YES], "writing connected preview");
        }
    }
    // Start ordinary mic tests from the idle bar without manufacturing a
    // "Started a new conversation" notice that could survive quiet input.
    if (tick == -1 && voice()) return BD_CLEAR;
    // Keep the same chat after declining Screen. No reset may hide a sticky scope.
    if (tick == -1) return scenario == PlainAfterDenial || scenario == PlainVisual ? BD_TICK : BD_NEW_CHAT;
    if (scenario == FollowDeadline && seen.post == 1 && !http && !still && !seen.jumped) {
        // One final sample starts just before expiry and arrives at 60 s.
        clockMs = approvedAt + 59700.0;
        seen.jumped = true;
    }
    if (still == Busy && tick == stillDue) {
        // Simulate a delayed event loop. The first poll after the pause sees
        // a valid JPEG already marked Ready, never Busy at the time limit.
        if (expired()) clockMs = captureStart + (scenario == CaptureDeadline ? 10000.0 : 10500.0);
        if (scenario == TalkScreenDeadline) {
            seen.jumped = true;
            clockMs = approvedAt + 600000;
        }
        still = scenario == StaleSee ? DisplayChanged : scenario == TalkScreenDenied ? -2 : Ready;
    }
    if (http == Busy && tick == httpDue) http = scenario == Unauthorized ? -401 : Ready;
    if (scenario == LiveWindow && seen.post == 6 && !http && tick - httpDue == 3) {
        @autoreleasepool {
            seen.livePreview = [render(false,true) writeToFile:@"live.png" atomically:YES];
        }
    }
    if (conversation()) return conversationEvent();
    if (scenario == StreamAsk && tick == 9) {
        check(http == Busy && seen.thinking, "missing status while waiting for first token");
        @autoreleasepool {
            check([render(false,true) writeToFile:@"thinking.png" atomically:YES], "writing Thinking preview");
        }
    }
    if (preview()) return tick == 1 ? BD_PREVIEW : BD_TICK;
    if (voice()) return microphoneEvent();
    if (tick == 0) return editorEvent();
    if (tick == 1) return BD_RETURN;
    if (scenario == MultiPlan && (tick == 45 || tick == 85)) {
        check(seen.stepLabel && seen.stepIndex, "active step is missing its label or Next status");
        @autoreleasepool {
            NSString *path = seen.advanced ? @"plan2.png" : @"plan1.png";
            check([render(true,true) writeToFile:path atomically:YES], "writing step preview");
        }
        ++seen.advanced;
        seen.stepLabel = seen.stepIndex = false;
        return BD_NEXT;
    }
    if (scenario == FollowStop && seen.post == 2 && !http && !seen.stopped) {
        seen.stopped = true;
        return BD_STOP;
    }
    if ((scenario == LiveChanges || scenario == LiveWindow) && seen.post == posts() && !http && !seen.stopped) {
        check(seen.streaming && seen.active, "continuous vision ended before Stop");
        seen.stopped = true;
        return BD_STOP;
    }
    if (interruption() && tick == 12) {
        check((isText() ? http : still) == Busy, "request not running when interrupted");
        return interruption();
    }
    return BD_TICK;
}

double bd_now(void) { return clockMs; }
double bd_width(void) { return Width; }
double bd_height(void) { return Height; }
double bd_safe_top(void) { return 32; }
double bd_safe_bottom(void) { return 620; }
double bd_x(void) { return 95; }
double bd_y(void) { return 145; }
int32_t bd_reduce(void) { return 0; }
uint32_t bd_display_id(void) { return 123; }
static const char *transcript(void);
void bd_layout(double cx, double top, double w, double status, double x, double y, int32_t flags) {
    (void)cx; (void)top; (void)status; (void)x; (void)y;
    seen.active = (flags & 512) != 0;
    if (flags & 16384) check((flags & 8192) && seen.active && speech == Busy,
        "live microphone accessibility state without an active input session");
    if (scenario == VoiceAsk && tick >= 1 && tick < 5)
        check(!(flags & 16384), "accessibility claimed live input during microphone startup");
    if (scenario == VoiceLoop && speech && (flags & 4096)) seen.readAloud = true;
    if (quietVoice() && seen.released)
        check(!(flags & (2 | 16 | 512 | 2048)), "editor or listening state retained after dictation");
    check(!(flags & 1024), "unexpected reserved editor space");
    if (tick == 0 && !voice() && !preview() && !conversation()) {
        int expected = 1 | 2 | 16;
        seen.editor = (flags & expected) == expected;
    }
    if (seen.completedAt) check(!seen.active && seen.forgot, "follow remained active after completion");
    if ((voice() || conversation()) && tick >= 1) {
        check(!(flags & 2048), "speech opened a transcript field");
        if (scenario == VoiceTyped && tick >= 42 && tick < 48) {
            check((flags & 2) && seen.active && w > 88, "typing did not coexist with listening");
            if (tick == 42 && (flags & 16)) seen.editor = true;
        } else {
            check(!(flags & (2 | 16)), "voice opened or focused an editor");
        }
        if (speech == Busy && !(flags & 2)) {
            check(w == 88 && (flags & 1) && seen.active, "expected compact listening bar throughout speech");
            seen.compact = true;
            // Partial words exist only inside the simulated recognizer.
            if (*transcript()) seen.partials = conversation() ? seen.listens : 1;
        }
    }
    if (interruption() == BD_SUSPEND && tick >= 12) {
        check(!(flags & (1|2|4|8|16|128)), "overlay visible or interactive after suspend");
        seen.hidden = true;
    }
}
void bd_present(void) {}
void bd_shutdown(void) { check(scenario == Done && disconnected, "event loop exited early or without disconnect"); }
int32_t bd_has_draft(void) { return scenario == VoiceTyped && tick >= 44 && tick < 48; }
int32_t bd_input_length(void) {
    if (scenario == VoiceTyped && tick == 48) return (int32_t)strlen(followUp());
    check(!voice() && !preview() && !conversation() && tick == 1, "unexpected editor read");
    return (int32_t)strlen(question());
}
int32_t bd_input_byte(int32_t i) {
    return byteAt(scenario == VoiceTyped ? followUp() : question(),bd_input_length(),i);
}
void bd_input_accepted(void) {
    if (tick <= 0) return; // Clear drafts when changing provider, conversation or mode.
    if (voice()) {
        if (scenario == VoiceTyped && tick == 48) {
            check(!seen.input, "double acknowledgement of typed correction");
            seen.input = true;
        }
        return;
    }
    if (preview() || conversation()) return;
    check(tick == 1 && !seen.input, "unexpected question acknowledgement");
    seen.input = true;
}
int32_t bd_path_length(void) { return 0; }
int32_t bd_path_byte(int32_t i) { (void)i; return -1; }
// No UI, desktop control, action review or spoken output in this test host.
pid_t bd_target_pid(void) { return 0; }
int32_t bd_control_bind(void) { return 0; }
int32_t bd_control_check(void) { return 0; }
int32_t bd_control_pin(int32_t kind, double x, double y) {
    (void)kind; (void)x; (void)y;
    return 0;
}
int32_t bd_control_apply(int32_t kind, double x, double y, const uint8_t *text, uint64_t n, double expires) {
    (void)expires;
    (void)kind; (void)x; (void)y; (void)text; (void)n;
    return 0;
}
void bd_control_clear(void) {}
int32_t bd_review(int32_t kind, double x, double y, const uint8_t *text, uint64_t n,
                  const uint8_t *reason, uint64_t rn) {
    (void)kind; (void)x; (void)y; (void)text; (void)n; (void)reason; (void)rn;
    return 0;
}
static const char *spokenQuestion(int turn) {
    return turn == 1 ? "Where is Export?" : "What about PDF?";
}
static const char *spokenAnswer(int turn) {
    if (scenario == TalkScreen) return turn == 1 ? "Look at the marker." : "Export as PDF.";
    return turn == 1 ? "Choose Export." : "Select PDF.";
}
int32_t bd_speak(const uint8_t *p, uint64_t n) {
    check(conversation() && !denied() && !seen.speaking && !speech && !seen.stopped &&
        seen.spoken + 1 == seen.post, "unexpected or overlapping speech playback");
    const char *expected = spokenAnswer(seen.post);
    check(n == strlen(expected) && !memcmp(p,expected,n), "wrong or partial assistant speech");
    ++seen.spoken;
    seen.speakTick = tick;
    seen.speaking = true;
    return 1;
}
int32_t bd_speaking(void) { return seen.speaking; }
void bd_silence(void) {
    if (!seen.speaking) return;
    check(seen.stopped || seen.jumped, "truncated playback before Stop or expiry");
    seen.speaking = false;
    seen.silenced = true;
}
void bd_set_draft(const uint8_t *p, uint64_t n) {
    (void)p;
    check(!voice() && n == 0, "voice recognition wrote an editor draft");
}
int32_t bd_client_info_length(int32_t which) { (void)which; return 0; }
int32_t bd_client_info_byte(int32_t i) { (void)i; return -1; }
void bd_client_cleanup(void) {}
// Only a final transcript can leave this synthetic recognizer. Pending
// text is available locally to hold a task and act on an immediate Stop.
int32_t bd_voice_start(void) {
    check(voice() && tick == 1 && !seen.dictated && !speech, "unexpected recognition start");
    seen.dictated = true;
    seen.listens = 1;
    return speech = scenario == VoiceUnsupported ? -4 : scenario == VoiceCancelStart ? -1 : Busy;
}
int32_t bd_voice_next(void) {
    if (voice()) {
        check(seen.dictated && !seen.released && !seen.stopped && (speech == Ready || speech == -6),
            "listener restarted after Stop, before final, or from a released microphone");
        if (speech == Ready && !rearmSilence()) ++seen.finals;
        ++seen.listens;
        return speech = Busy;
    }
    check(conversation() && seen.consent && !denied() && !seen.stopped && bd_now() - approvedAt < 600000,
        "listening outside the approved conversation");
    bool retry = scenario == TalkScreenSilent && seen.listens == 1 && tick - seen.listenTick >= 6;
    check(!seen.speaking && !speech && !http && !still && (seen.listens == seen.spoken || retry),
        "microphone restarted during playback or a pending turn");
    if (screenTalk()) check(seen.listens < 20, "microphone restarted after 20 pictured questions");
    ++seen.listens;
    seen.listenTick = tick;
    return speech = Busy;
}
int32_t bd_voice_level(void) {
    if (scenario == VoiceAsk && tick < 5) return -1;
    if (speech == Busy) seen.meter = true;
    if (voice() && speech == Busy && !*transcript()) return 0;
    return speech == Busy ? 200 + 100 * (tick % 6) : -1;
}
int32_t bd_voice_signal(void) {
    if (scenario == VoiceInterrupt && seen.listens == 2 && tick >= 46 && tick < 51) {
        seen.onset = true;
        return 1;
    }
    return speech == Busy && *transcript();
}
int32_t bd_voice_state(void) { return speech; }
static const char *transcript(void) {
    if (scenario == TalkScreenSilent || scenario == VoiceSilent || scenario == VoiceEmpty || scenario == VoiceEnded)
        return "";
    if (conversation()) {
        if (scenario == TalkPartialStop && speech == Busy && tick >= 4) return "Stop";
        if (speech == Ready) return spokenQuestion(seen.listens);
        if (speech != Busy || tick - seen.listenTick < 2) return "";
        return seen.listens == 1 ? "Where is" : "What about";
    }
    if (speech == Ready) {
        if (scenario == VoiceProviderChange || scenario == VoiceDeadline) return "What is a PDF?";
        return seen.listens == 1 ? question() : followUp();
    }
    if (speech != Busy) return "";
    if (seen.listens == 2) {
        if (spokenStop() && tick >= 47) return "Stop";
        return (scenario == VoiceInterrupt || scenario == VoiceLoop) && tick >= 51 ? "What about" : "";
    }
    if (seen.listens != 1 || tick < 10) return "";
    if (micVisual()) return "Where is";
    return tick >= 22 ? "What is a PDF" : "What is";
}
int32_t bd_voice_length(void) {
    check(speech == Ready || ((voice() || conversation()) && speech == Busy), "read a cancelled transcript");
    return (int32_t)strlen(transcript());
}
int32_t bd_voice_byte(int32_t i) { return byteAt(transcript(),bd_voice_length(),i); }
void bd_voice_finish(void) {
    check(false, "Stop tried to submit unfinished speech");
}
void bd_voice_cancel(void) {
    if (speech || (scenario == VoiceEnded && tick == 35)) {
        if (conversation() && speech == Ready) ++seen.finals;
        if (scenario == VoiceStop || scenario == VoiceCancelled) {
            check(tick == 35 && seen.partials, "Stop did not clear the partial immediately");
            seen.cleared = true;
        }
        if (micRequest() || rearmSilence()) check(seen.stopped, "microphone stopped between phrases");
        seen.released = true;
    }
    speech = 0;
}
void bd_snippet(int32_t choice, const uint8_t *text, uint64_t n) {
    (void)choice; (void)text; (void)n; abort();
}
void bd_connections_show(void) {
    if (offline() && tick >= 0 && !seen.settings) {
        seen.settings = true;
        return;
    }
    check(tick == -2 && selected != bd_provider(), "unexpected settings request");
    selected = bd_provider(); // update the real question hint without opening a window
}
void bd_disconnect(void) {
    selected = 0;
    if (interruption() == BD_SUSPEND && tick == 12 && !seen.suspended) {
        seen.suspended = true;
        return;
    }
    check(scenario == Done && !disconnected, "unexpected disconnect");
    disconnected = true;
}
// Each subsequent connected scenario starts with a fresh mock connection.
int32_t bd_provider(void) {
    if (scenario == VoiceProviderChange && tick >= 35) return 2;
    return offline() || preview() || seen.suspended || disconnected ? 0 : 1;
}
static const char model[] = "gpt-5.4-mini";
int32_t bd_model_length(void) { return bd_provider() ? sizeof model - 1 : 0; }
int32_t bd_model_byte(int32_t i) { return byteAt(model,bd_model_length(),i); }

int32_t bd_confirm(int32_t use, const uint8_t *prompt, uint64_t n) {
    check(use != 1 && use != 8 && !directText(), "text submission opened a confirmation dialog");
    check((!voice() || micVisual()) && (bd_provider() || preview()) && !seen.consent,
        "unexpected consent request");
    if (micVisual())
        check(seen.finals == 1 && speech == Busy, "voice requested consent before final or stopped listening");
    int scope = conversation() ? 10 : live() ? 9 : preview() ? 5 : (follow() || scenario == DenyFollow) ? 4 : 2;
    check(use == scope, "wrong consent scope");
    const char *expected = micVisual() ? "Spoken request" : question();
    check(n == strlen(expected) && (!n || !memcmp(prompt,expected,n)), "confirmation prompt mismatch");
    seen.consent = true;
    approvedAt = bd_now();
    if (denied()) return 0;
    return screenTalk() ? 2 : 1;
}

// A selected frame has its own lifetime. Releasing one must not tear down
// and reauthorize the underlying stream for every sample.
int32_t bd_stream_screen_start(void) {
    check(live() && seen.consent && !denied() && !seen.started, "unexpected or duplicate stream start");
    seen.streaming = seen.started = true;
    return 1;
}
void bd_stream_screen_stop(void) {
    if (seen.streaming) {
        seen.streaming = false;
        seen.ended = true;
    }
}
int32_t bd_still_start(void) {
    check(seen.consent && seen.capture < maxCaptures() && !still && !http, "unexpected or unapproved capture");
    if (screenTalk()) {
        check(!speech && !seen.speaking && !seen.stopped && seen.finals == seen.capture + 1 &&
            seen.finals == seen.post + 1 && bd_now() - approvedAt < 600000,
            "voice captured without a fresh final transcript and valid consent");
    }
    if (live()) {
        check(seen.streaming && !seen.stopped, "sampling without a running screen stream");
        if (seen.capture) check(bd_now() - captureStart >= 1000, "continuous sampling too fast");
    }
    if (follow()) {
        check(!seen.stopped && seen.post < 5 && bd_now() - approvedAt < 60000, "sampling after follow ended");
        if (!seen.capture) check(bd_now() - approvedAt <= 300, "follow did not sample immediately");
        else check(bd_now() - captureStart >= 2000, "sampling faster than every two seconds");
    }
    ++seen.capture;
    seen.imageRead = false;
    captureStart = bd_now();
    if (visual() || scenario == VoiceStopCapture || expired() || preview() || follow() || live() || screenTalk()) {
        @autoreleasepool { jpeg64 = [render(true,false) base64EncodedDataWithOptions:0]; }
    }
    stillDue = tick + (interruption() ? 30 : (follow() || live()) ? 1 : 3);
    if (scenario == VoiceStopCapture) stillDue = 47;
    return still = Busy;
}
int32_t bd_still_state(void) {
    if (still == DisplayChanged) seen.stale = true;
    return still;
}
int32_t bd_still_length(void) { return still == Ready ? (int32_t)jpeg64.length : 0; }
int32_t bd_still_delta(void) {
    check(still == Ready && (follow() || live()), "unexpected thumbnail comparison");
    check(!seen.accepted || !seen.forgot, "reference discarded before comparison");
    // The second sample is unchanged, the third below threshold, the fourth exactly at it.
    static const int delta[] = { 0,1000,0,4,5 };
    if (scenario == LiveChanges && seen.capture < 4) return delta[seen.capture];
    return scenario == FollowStop ? delta[seen.capture] : 1000;
}
static bool shareable(void) {
    if (visual()) return true;
    if (screenTalk()) return !seen.stopped && seen.finals == seen.capture && seen.capture == seen.post + 1 &&
        bd_now() - approvedAt < 600000 && bd_now() - captureStart < 10000;
    if (live()) {
        if (!seen.streaming || seen.stopped || (seen.post && bd_now() - postedAt < 3000)) return false;
        return scenario != LiveChanges || seen.capture == 1 || seen.capture == 4;
    }
    if (!follow() || seen.stopped || bd_now() - approvedAt >= 60000) return false;
    if (seen.post && bd_now() - postedAt < 4000) return false;
    return scenario != FollowStop || seen.capture == 1 || seen.capture == 4;
}
void bd_still_accept(void) {
    check((follow() || live()) && still == Ready && shareable(), "accepted an ineligible observation");
    ++seen.accepted;
    seen.forgot = false;
}
void bd_still_forget(void) { seen.forgot = true; }
void bd_still_preview(void) {
    check(scenario == Preview && !seen.preview && still == Ready && jpeg64.length, "invalid local preview");
    seen.preview = true;
}
int32_t bd_still_byte(int32_t i) {
    check(still == Ready && shareable(), "unexpected image read");
    seen.imageRead = true;
    return byteAt(jpeg64.bytes,jpeg64.length,i);
}
void bd_still_cancel(void) {
    if (scenario == VoiceStopCapture && still == Ready && tick == 47) seen.cancelled = true;
    if (still == Busy && interruption() && !isText() && tick == 12) seen.cancelled = true;
    if (still == Ready && expired() && tick == stillDue) seen.cancelled = true;
    if (still == Ready && scenario == FollowDeadline && bd_now() - approvedAt == 60000)
        seen.deadline = true;
    still = 0;
}

// Deliver one event while busy, a second delta later, then a terminal event
// in the very same poll that marks the complete response available.
static const char first[] = "data: {\"type\":\"response.output_text.delta\",\"delta\":\"Hello\"}\n\n";
static const char second[] = "data: {\"type\":\"response.output_text.delta\",\"delta\":\" from mock\"}\n\n";
static const char finish[] = "data: {\"type\":\"response.completed\"}\n\n";
int32_t bd_stream_length(void) {
    if (scenario != StreamAsk || !http) return 0;
    snapshotStart = drained;
    if (http == Ready) drained = reply.length;
    else if (tick >= 48) drained = strlen(first) + strlen(second);
    else if (tick >= 10) drained = strlen(first);
    return (int32_t)(drained - snapshotStart);
}
int32_t bd_stream_byte(int32_t index) {
    if (http == Busy) seen.streamBusy = true;
    if (http == Ready) seen.streamReady = true;
    return byteAt((const uint8_t *)reply.bytes + snapshotStart,drained - snapshotStart,index);
}

int32_t bd_http_start(const uint8_t *body, uint64_t n) {
    if (micRequest()) {
        check(seen.finals + seen.input == seen.post + 1 && !seen.released && speech == Busy &&
            seen.consent == (scenario == VoiceGuide), "sent partial speech or stopped listening during a request");
    } else if (directText()) {
        // Let Stop and a newer instruction win one poll after Return.
        check(tick == 2 && seen.input && !seen.consent, "text did not use the next eligible tick");
    }
    else check(seen.consent, "missing approval before HTTP");
    check(seen.post < posts() && !http,
        "unexpected or unapproved HTTP");
    if (!isText()) check(shareable(), "stale, unchanged or premature POST");
    if (conversation()) {
        check(!speech && !seen.speaking && seen.finals == seen.post + 1 && !seen.stopped &&
            bd_now() - approvedAt < 600000, "sent partial or unapproved speech");
    }
    if (live()) {
        if (seen.post >= 6)
            check(bd_now() - seen.uploads[seen.post-6] >= 60000, "continuous vision exceeded rolling limit");
        seen.uploads[seen.post] = bd_now();
    }
    ++seen.post;
    postedAt = bd_now();
    @autoreleasepool {
        NSData *bytes = [NSData dataWithBytes:body length:n];
        NSDictionary *request = [NSJSONSerialization JSONObjectWithData:bytes options:0 error:nil];
        check([request[@"model"] isEqual:@(model)] && [request[@"store"] isEqual:@NO], "model or store mismatch");
        check([request[@"stream"] isEqual:@YES], "streaming not requested");
        NSArray *input = request[@"input"];
        check(input.count == 1 && [input[0][@"role"] isEqual:@"user"], "unexpected message history");
        NSArray *parts = input[0][@"content"];
        check(parts.count == (isText() ? 1 : 2), "unexpected content count");
        check([parts[0][@"type"] isEqual:@"input_text"], "missing text input");
        NSString *prompt = parts[0][@"text"];
        if (conversation()) {
            check([prompt hasSuffix:@(spokenQuestion(seen.post))], "wrong final spoken question");
        } else if (scenario == VoiceLoop && seen.post == 2) {
            check([prompt containsString:@(question())] && [prompt containsString:@"Hello from mock"] &&
                [prompt hasSuffix:@(followUp())], "continuous voice lost its completed exchange");
        } else if (superseded() && seen.post == 2) {
            check([prompt isEqual:@(followUp())], "correction retained a stale reply or stale question");
        } else if (scenario == PlainVisual) {
            check([prompt hasSuffix:@(question())], "missing visual prompt after typed question");
        } else {
            check((follow() || live()) ? [prompt containsString:@(question())] : [prompt isEqual:@(question())],
                "wrong text content");
        }
        NSString *answer = (follow() || live()) ? @"Select Export." : @"Hello from mock";
        if (superseded() && seen.post == 1) answer = @"Discarded reply";
        if (conversation()) answer = @(spokenAnswer(seen.post));
        if (scenario == TalkScreen) {
            answer = seen.post == 1 ? @"{\"name\":\"draw_ring\",\"arguments\":{\"x\":0.75,\"y\":0.375}}" :
                @"{\"name\":\"draw_label\",\"arguments\":{\"x\":0.75,\"y\":0.375,\"text\":\"Export as PDF.\"}}";
        }
        if (scenario == FollowComplete)
            answer = @"{\"name\":\"overlay_caption\",\"arguments\":{\"text\":\"Goal complete.\"}}";
        if (!isText()) {
            NSString *image = [[NSString alloc] initWithData:jpeg64 encoding:NSASCIIStringEncoding];
            NSString *url = [@"data:image/jpeg;base64," stringByAppendingString:image];
            check(seen.imageRead && [parts[1][@"type"] isEqual:@"input_image"] &&
                [parts[1][@"image_url"] isEqual:url], "image missing, altered or stale");
            check(![jpeg64 isEqual:lastPosted], "resent identical JPEG");
            lastPosted = jpeg64;
        }
        if (scenario == AllowSee || scenario == TextGuide || scenario == VoiceGuide || scenario == PlainVisual) {
            answer = @"{\"name\":\"draw_label\",\"arguments\":{\"x\":0.75,\"y\":0.375,\"text\":\"Export as PDF\"}}";
        }
        if (scenario == MultiPlan) {
            answer = @"{\"steps\":["
                "{\"name\":\"draw_label\",\"arguments\":{\"x\":0.25,\"y\":0.375,\"text\":\"Check report\"}},"
                "{\"name\":\"draw_label\",\"arguments\":{\"x\":0.75,\"y\":0.375,\"text\":\"Choose Export\"}}]}";
        }
        NSDictionary *part = @{@"type":@"output_text", @"text":answer};
        NSDictionary *message = @{@"type":@"message", @"content":@[part]};
        if (scenario == StreamAsk) {
            reply = [[NSString stringWithFormat:@"%s%s%s",first,second,finish] dataUsingEncoding:NSUTF8StringEncoding];
        } else {
            reply = [NSJSONSerialization dataWithJSONObject:@{@"output":@[message]} options:0 error:nil];
        }
    }
    httpDue = tick + (interruption() ? 30 : scenario == StreamAsk ? 62 : scenario == LiveWindow ? 1 : 3);
    if (superseded() && seen.post == 1) httpDue = scenario == VoiceInterrupt ? 46 : 74;
    return http = Busy;
}
int32_t bd_http_state(void) { return http; }
int32_t bd_http_length(void) {
    check(!superseded() || seen.post != 1, "read an obsolete provider reply while the user was steering");
    return http == Ready ? (int32_t)reply.length : 0;
}
int32_t bd_http_byte(int32_t i) { return byteAt(reply.bytes,bd_http_length(),i); }
void bd_http_cancel(void) {
    if (http == Busy && interruption() && isText() && tick == 12) seen.cancelled = true;
    if (superseded() && seen.post == 1 && http) seen.cancelled = true;
    http = 0;
    drained = snapshotStart = 0;
    reply = nil;
}
