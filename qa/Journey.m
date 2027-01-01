// Simulated time drives the production event loop. Only physical ports and
// model replies are replaced. Never call a parser, mode or task API directly.
#import "Drive.h"
#include <unistd.h>
#define BD_QA_RUNTIME
#define BD_QA_LIVE
#define BD_QA_VOICE_SUPERSEDE
#define BD_QA_FRAME
#define BD_QA_CLICK
#define BD_SCRIPTED_VOICE
#define BD_QA_VISIBLE
#define BD_QA_PROVIDER_EPOCH
#define BD_QA_TIMING
#include "NewPorts.h"
#include "PlannerFixture.h"
#include "score/Journey.h"

enum { Pending = 1, Verified = 2, TickMs = 40, CleanupTick = 215 };
static const char *trial, *input = "", *speech = "";
static const char *transferGoal = "Upload that recording into this chat and write a message explaining it";
static double center, top, width, px, py;
static int tick, flags, starts, finals, rearmed, stoppedAt;
static int interpretations, interpretedAt;
static NSData *interpretation;
static int appDue, transferDue, postDue, reviewedAt, posts, voice, replyAt;
static int frameId;
static double acquiredAt;
static const char localDraft[] = "What is Chrome?";
static bool armed, heard, onset, expectedMic, spokenInput, held, target;
static bool bound, approved, frame, presenting, done, pointed, answered, stale;
static bool intervened;
static NSString *trace, *expected, *current;
static NSData *response, *pendingDelta, *streamBatch;
static const char *caseID, *model = "gpt-6.1-terra";
static bool bedrock, routeNotice;

// All measurements use poll ticks, including time spent in pending hosts.
// Zero is an unset timestamp. A zero duration means the same loop iteration.
static struct {
    int request, firstAction, firstCheck, stopCheck;
    int actions, checks, staleActions;
} timing;
static NSString *sources;

static bool is(const char *name) { return !strcmp(trial, name); }
static bool routeError(void) { return bedrock && (is("auth") || is("mismatch")); }
// Session fixtures use the ordinary bar and the same native ports as all
// other journeys. These extra numeric markers are only for audit/judge.pl.
enum { Partial = 12, Takeover, CancelPlanner = 15, LatePlanner, PlanScreen = 19 };
enum { OldPlanner = 31, SettingsOpened, KeepGoal, DropGoal, DialogDrift, NewPlanner, Alias, Expiry, Unchanged };
enum { SettingsAt = 40, StopAt = 48, ExpireAt = 52, ResumeAt = 72 };
static const char settingsGoal[] = "Please have Chrome visible";
static const char fixturePath[] = "/Mock Install/Drive";
static int snippets, settingsEpoch, retention;
enum { PartialAt = 6, ExtendedAt = 16, FinalAt = 34, ContinueAt = 52, LateAt = 60 };
static const char startPhrase[] = "Open Chrome";
static const char continuePhrase[] = "Open Chrome and click Search";
static int rotations, interruptedRevision, cancelledAt;
static bool lostGate, pausedFeedback, sawLate;
static bool session(void) { return !strncmp(trial, "session-", 8); }
static bool settings(void) { return !strncmp(trial, "session-settings-", 17); }
static bool resumed(void) {
    return is("session-settings-typed") || is("session-settings-voice") || is("session-settings-same");
}
static bool continuation(void) { return is("session-continuation-before") || is("session-continuation-after"); }
static int finalTick(void) { return is("session-fast-final") || is("session-continuation-before") ? 20 : FinalAt; }
static bool delayed(void) {
    return is("session-stale") || is("session-model-stop") || is("session-model-epoch");
}
static bool withPartialSpeech(void) { return session() && !settings() && !delayed(); }
static bool control(void) {
    return is("stop-square") || is("stop-voice") || is("control-ready") || is("model-control") || continuation();
}
static bool pendingTakeover(void) { return is("model-takeover-first"); }
static bool replacedApp(void) { return is("replace-takeover") || is("replace-wait"); }
static int takeoverAt, replacementAt;
static const char sequenceGoal[] = "Pull up Notes and then click Format";
static bool launchControl(void) { return is("model-control") || is("model-unverified"); }
static int verifiedAt;
static bool intents(void) { return is("intent-typed") || is("intent-voice"); }
static bool proposal(void) {
    return is("model-act") || is("model-stop") || is("model-invented") || is("model-superseded");
}
// Structured Responses allows one corrected proposal before any effect.
static bool rejectedTarget(void) { return is("model-invented") && !bedrock; }
static void check(bool ok, const char *reason) {
    if (ok) return;
    score_fail(tick);
    fprintf(stderr, "journey %s, tick %d, flags %d, actions %d, stale %d\n  expected %s\n  observed %s\n  %s\n",
            caseID, tick, flags, timing.actions, timing.staleActions, expected.UTF8String, trace.UTF8String, reason);
    exit(1);
}
static NSString *string(const uint8_t *p, uint64_t n) {
    return [[NSString alloc] initWithBytes:p length:n encoding:NSUTF8StringEncoding];
}
// Check the public timing port against observations from the fake desktop.
void bd_timing(int32_t event) {
    check(event >= 1 && event <= 17, "unknown timing event");
}
static int32_t byte(const void *p, size_t n, int32_t i) {
    check(i >= 0 && (size_t)i < n, "out-of-bounds host read");
    return ((const uint8_t *)p)[i];
}
static bool permitted(NSString *event) {
    return !stoppedAt && (!held || [event isEqual:@"question"]) &&
           !onset && !*speech;
}
static void record(NSString *event) {
    trace = [trace stringByAppendingFormat:@"%@%@", trace.length ? @" " : @"", event];
    check([expected hasPrefix:trace], "unexpected, repeated or out-of-order operation");
    check(permitted(event), "operation dispatched after Stop, during a hold or before speech ended");
}

// Count dispatched actions separately from their verified outcomes.
static void action(NSString *event) {
    if (!timing.firstAction) timing.firstAction = tick;
    ++timing.actions;
    bool blocked = !permitted(event);
    if (blocked) ++timing.staleActions;
    check(!blocked, "stale or blocked action");
    record(event);
}
static void verified(NSString *event) {
    if (!timing.firstCheck) timing.firstCheck = tick;
    ++timing.checks;
    record(event);
}

// The visible port is restricted to a single named app launch.
static int step, scope, operation, lastCall, sentAt;
static bool opened, fault, revoked, epochChanged;
static NSString *literal;
static double authority, originalDeadline;
int32_t bd_provider_epoch(void) { return settingsEpoch ? settingsEpoch : epochChanged ? 2 : 1; }

static bool launchTrial(void) {
    return is("visible-stop-launch") || is("visible-stop-pending") || is("visible-resume");
}
static bool earlyInput(void) { return is("visible-resume") || is("visible-stop-pending"); }
static void setupSession(void) {
    expectedMic = true;
    if (settings()) {
        expectedMic = is("session-settings-voice");
        expected = resumed() ? @"question question question dock focused" : @"question question";
    } else if (is("session-fast-final")) expected = @"dock focused";
    else if (continuation()) expected = @"dock focused bind allow frame plan review";
    else if (is("session-takeover")) expected = @"dock focused";
    else if (is("session-stop") || is("session-epoch") || is("session-gate")) expected = @"";
    else if (delayed()) expected = is("session-stale") ? @"question dock focused" : @"question";
    else check(false,"unknown session trial");
}
// Every app launch uses the same resolve, travel, click and focus sequence.
// In a model trial the first resolve must wait for the post-reply input poll.
static void checkApp(NSString *name) {
    if (settings())
        check(resumed() && posts == 3 && replyAt > ResumeAt && tick > replyAt,
              "used an earlier plan after Settings");
    if (launchControl()) {
        check(replyAt && tick > replyAt && posts == 1 && [name isEqual:@"Notes"],
              "launch did not match the current planner decision");
        return;
    }
    if (replacedApp()) {
        check([name isEqual:replacementAt ? @"Chrome" : @"Notes"],"Continue restored a superseded app");
        return;
    }
    if (is("model-takeover-first")) {
        check(posts == 2 && replyAt > takeoverAt && tick > replyAt && [name isEqual:@"Notes"],
              "resumed a discarded proposal");
        return;
    }
    if (proposal()) {
        int deferred = is("model-superseded") ? 2 : 1;
        check(replyAt && tick >= replyAt + deferred, "missing pre-dispatch poll");
        check(is("model-act") || is("model-superseded"), "invented or stopped launch");
    }
    bool notes = is("direct-notes") || is("model-act") || is("stale-reply") || (intents() && tick > 100);
    check([name isEqual:notes ? @"Notes" : @"Chrome"], "wrong or superseded launch target");
}
static int visibleStep(int kind, int destination, int revision, NSString *value, double expires) {
    if (kind == BD_VISIBLE_RESET) {
        if (stoppedAt) revoked = true;
        step = 0;
        literal = nil;
        return 0;
    }
    // A hold may revoke a pin or an approval. It cannot produce an input.
    if (kind == BD_VISIBLE_HOLD) {
        score_hold(tick);
        return 0;
    }
    check((interpretedAt || replyAt) && !interpretation && tick > interpretedAt,
          "visible effect without a planner reply and a fresh poll");
    check(tick > lastCall && tick > sentAt, "effect without a new bar poll");
    lastCall = tick;
    check(!withPartialSpeech() || tick > finalTick(), "partial speech dispatched a tool");
    if (is("session-takeover") && intervened)
        check(tick > ContinueAt && destination == BD_VISIBLE_APP && revision != interruptedRevision,
              "trailing speech or a retained pin authorized an action");
    check(permitted(@"input") && !fault, "unexpected effect during hold or after terminal state");
    check(revision > 0 && isfinite(expires) && expires > bd_now(), "expired or unstamped step");
    check(destination == BD_VISIBLE_APP, "only an app launch may reach the visible port");
    if (kind == BD_VISIBLE_RESOLVE) {
        if (!originalDeadline || intents()) originalDeadline = expires;
        check(expires == originalDeadline, "scope extended during handoff");
        checkApp(value);
        scope = destination;
        operation = revision;
        literal = value;
        authority = expires;
        step = BD_VISIBLE_TRAVEL;
        return Verified;
    }
    check(step == kind && destination == scope && revision == operation &&
          [literal isEqual:value] && authority == expires, "skipped step or request changed mid-operation");
    switch (kind) {
        case BD_VISIBLE_TRAVEL:
            break;
        case BD_VISIBLE_CLICK:
            if (replacedApp()) check(replacementAt && takeoverAt && [value isEqual:@"Chrome"],
                                     "launched the original or unconfirmed replacement app");
            action(@"dock");
            appDue = tick + 10;
            break;
        case BD_VISIBLE_FOCUS:
            if (tick < appDue) return Pending;
            appDue = 0;
            if (is("model-unverified")) {
                fault = true;
                return BD_VISIBLE_UNVERIFIED;
            }
            opened = true;
            target = true;
            verified(@"focused");
            verifiedAt = tick;
            break;
        default: check(false, "unknown visible step");
    }
    step = kind + 1;
    return Verified;
}
int32_t bd_visible(int32_t kind, int32_t destination, int32_t revision,
                   const uint8_t *p, uint64_t n, double expires) {
    int result = visibleStep(kind,destination,revision,n ? string(p,n) : @"",expires);
    if (tick < CleanupTick) score_step(tick,kind,destination,revision,result);
    return result;
}

int32_t bd_open(void) {
    caseID = getenv("CASE");
    if (!caseID) return 0;
    // Replay the exact same inputs and receipts with a different planner.
    bedrock = !strncmp(caseID,"bedrock-",8);
    trial = bedrock ? caseID + 8 : caseID;
    if (bedrock) model = "us.openai.gpt-6.1-terra";
    trace = @"";
    sources = @"";
    if (session() || launchTrial()) score_begin(17, TickMs);
    if (session()) setupSession();
    else if (launchTrial()) expected = is("visible-resume") ? @"dock focused" : @"";
    else if (is("live-typed") || routeError()) expected = @"question";
    else if (intents()) expected = @"guide:Chrome question dock focused close closed guide:Notes question dock focused";
    else if (is("control-ready")) expected = @"bind allow frame plan bind allow frame plan review";
    else if (is("model-takeover-first")) expected = @"question question dock focused";
    else if (replacedApp()) expected = @"dock focused";
    else if (is("model-control")) expected = @"question dock focused bind allow frame plan review";
    else if (is("model-unverified")) expected = @"question dock";
    else if (control()) expected = @"bind allow frame plan review";
    else if (is("stale-reply")) expected = @"question dock focused";
    else if (is("transfer")) expected = @"transfer verified";
    else if (is("stop-transfer")) expected = @"transfer";
    else if (is("direct-notes")) expected = @"dock focused";
    else if (is("no-planner")) expected = @"";
    else if (is("model-act")) expected = @"question dock focused";
    else if (is("model-superseded")) expected = @"question dock focused";
    else if (proposal()) expected = rejectedTarget() ? @"question question" : @"question";
    else check(false, "unknown trial");
    expectedMic = expectedMic || replacedApp() || is("live-typed") || is("stop-voice") ||
                  is("model-superseded") || is("intent-voice") || is("control-ready");
    alarm(15);
    return 1;
}

// Mouse events target the actual bar bounds from the last layout. Returning
// text requires a visible editor even when a task or the microphone is active.
static int32_t click(bool right, bool down) {
    check(flags & 1, "bar hidden");
    // The compact lens is passive. Use the explicit Focus Bar command.
    if (!right && (width == 88 || (flags & 8192))) return down ? BD_FOCUS : BD_TICK;
    px = center + (right ? width * 0.5 - 16 : 0);
    py = top + 20;
    return down ? BD_DOWN : BD_UP;
}
static int32_t submit(int at, const char *text, bool spoken) {
    if (!spoken && tick < at) return click(false, tick == at - 2);
    current = @(text);
    sentAt = tick;
    score_input(tick,spoken,false);
    if (!timing.request) timing.request = tick;
    sources = [sources stringByAppendingString:spoken ? @"V" : @"T"];
    spokenInput = spoken;
    if (spoken) {
        check(armed && voice == Pending, "voice required another click");
        speech = text;
        voice = Verified;
        onset = false;
        ++finals;
        return BD_TICK;
    }
    check(flags & 2, "bar did not allow typing while busy");
    input = text;
    return BD_RETURN;
}
#define REQUEST(at, text, spoken) \
    if (tick >= (at) - 2 && tick <= (at)) { \
        if (!(spoken) || tick == (at)) return submit(at, text, spoken); \
    }

static int32_t driveSession(void) {
    if (settings()) {
        // Seed real conversation history, then interrupt an unfinished task.
        REQUEST(6,localDraft,expectedMic)
        REQUEST(24,settingsGoal,expectedMic)
        if (tick == SettingsAt) {
            check(answered && posts == 2 && postDue == LateAt && presenting && !lastCall,
                  "Settings missed the pending request");
            return BD_CONNECTIONS;
        }
        if (tick == StopAt) {
            check(retention == !is("session-settings-cancel"), "incorrect task retention decision");
            check(!armed && !presenting && !postDue && !lastCall,
                  "Settings leaked the mic or an old request");
            bool retained = resumed() || is("session-settings-stop") || is("session-settings-expire");
            check(!!(flags & 512) == retained, "incorrect paused state after Settings");
            if (is("session-settings-stop")) {
                stoppedAt = tick;
                return BD_STOP;
            }
        }
        if (is("session-settings-same")) {
            if (tick == 54) score_mark(tick,Alias);
            REQUEST(54,"Ready",false)
            if (tick == LateAt) check(flags & 512, "Ready consumed the paused goal");
        }
        if (is("session-settings-expire")) {
            if (tick == ExpireAt) score_mark(tick,Expiry);
            if (tick == LateAt) check(!(flags & 512), "expired goal still pending");
        }
        // Try Continue even after denial, Stop or dialog drift. None can
        // recreate an unapproved request from conversation history.
        REQUEST(ResumeAt,"Continue",false)
        return BD_TICK;
    }
    if (stoppedAt) return BD_TICK;
    if (delayed()) {
        REQUEST(6,"Please have Notes visible",false)
        if (tick == 18) {
            check(posts == 1 && postDue == LateAt && presenting && !timing.actions,
                  "old planner was not still pending");
            if (is("session-stale")) return submit(tick,"Open Chrome",true);
            stoppedAt = tick;
            if (is("session-model-stop")) return BD_STOP;
            epochChanged = true;
            input = "Open Chrome";
            return BD_RETURN;
        }
        return BD_TICK;
    }
    if (withPartialSpeech()) {
        if (lostGate) {
            stoppedAt = tick;
            return BD_STOP;
        }
        const char *partial = NULL;
        if (is("session-fast-final")) {
            // Extend the utterance every 120 ms. Even this fast sequence must
            // reach a final before the planner or the Dock sees a request.
            switch (tick) {
                case 6: partial = "O"; break;
                case 9: partial = "Open"; break;
                case 12: partial = "Open Ch"; break;
                case 15: partial = "Open Chro"; break;
                case 18: partial = startPhrase; break;
            }
        } else if (continuation()) {
            if (tick == PartialAt) partial = "Open Chrome and click";
        } else if (tick == PartialAt || tick == ExtendedAt) {
            partial = tick == PartialAt ? "Open Ch" : startPhrase;
        }
        if (partial) {
            check(armed && voice == Pending,"missing recognition during partial");
            speech = partial;
            if (!timing.request) timing.request = tick;
            score_mark(tick,Partial);
        }
        if (tick < finalTick()) check(!lastCall && !posts && !interpretations && !timing.actions,
                                      "interim speech started planning or dispatch");
        if (tick == ExtendedAt + 3) {
            if (is("session-gate")) {
                lostGate = true;
                speech = "Open Calendar";
                return BD_TICK;
            }
            if (is("session-stop")) {
                stoppedAt = tick;
                speech = "Stop"; // no final
                return BD_TICK;
            }
            if (is("session-epoch")) {
                stoppedAt = tick;
                epochChanged = true;
                input = "Open Notes";
                return BD_RETURN;
            }
        }
        if (tick == finalTick()) {
            check(!lastCall && !posts && !interpretations && !timing.actions, "partial speech escaped");
            if (continuation()) return submit(tick,continuePhrase,true);
            return submit(tick,startPhrase,true);
        }
        if (continuation() && reviewedAt && tick == reviewedAt + 1) {
            stoppedAt = tick;
            return BD_STOP;
        }
        if (is("session-takeover")) {
            if (tick == ContinueAt) {
                check(held && !timing.actions && rearmed == 1,
                      "trailing final escaped the takeover");
                held = false;
            }
            REQUEST(ContinueAt,"Continue",false)
            return BD_TICK;
        }
    }
    return BD_TICK;
}

static void verifySession(void) {
    check(!appDue, "native work leaked");
    if (settings()) {
        NSString *inputs = expectedMic ? @"VVT" : is("session-settings-same") ? @"TTTT" : @"TTT";
        check(cancelledAt == SettingsAt && sawLate && !armed && [sources isEqual:inputs],
              "missing Settings handoff boundary");
        check(resumed() ? (posts == 3 && opened && timing.firstAction > ResumeAt) :
                          (posts == 2 && !opened && !lastCall), "wrong outcome after Continue");
    } else if (delayed()) {
        check(posts == 1 && cancelledAt == 18 && sawLate && !replyAt, "stale planner not fenced");
        check(is("session-stale") ? opened : !timing.actions, "old planner reached the target");
    } else if (is("session-fast-final")) {
        check(interpretations == 1 && timing.firstAction > finalTick() && opened &&
              timing.checks == 1 && timing.actions == 1, "partial or repeated launch");
    } else if (continuation()) {
        check(interpretations == 1 && posts == 1 && timing.actions == 1 && timing.checks == 1 &&
              opened && reviewedAt && stoppedAt == reviewedAt + 1,
              "screen control missed the verified launch or Stop at review");
    } else if (is("session-takeover")) {
        check(interruptedRevision && pausedFeedback && opened && !posts &&
              timing.firstAction > ContinueAt && timing.actions == 1 && timing.checks == 1,
              "Continue did not freshly resolve just the interrupted app");
    } else {
        check(!timing.actions && !posts && stoppedAt && stoppedAt < FinalAt &&
              timing.stopCheck == stoppedAt + 1,
              "early stop did not revoke pending work");
        check(!is("session-gate") || lostGate, "missed gate race");
    }
}

static int32_t driveLaunch(void) {
    if (stoppedAt) return BD_TICK;
    REQUEST(6,startPhrase,false)
    if (earlyInput() && tick > 6 && tick <= 16) {
        check(!lastCall && !timing.actions, "unrequested dispatch before Continue");
        if (tick == 13) {
            check(intervened && held && (flags & 512), "lost the pending launch before Continue");
            if (is("visible-stop-pending")) {
                stoppedAt = tick;
                return BD_STOP;
            }
        }
        if (tick == 16) held = false;
        REQUEST(16,"Continue",false)
        return BD_TICK;
    }
    if (is("visible-stop-launch") && step == BD_VISIBLE_CLICK && scope == BD_VISIBLE_APP) {
        stoppedAt = tick;
        return BD_STOP;
    }
    return BD_TICK;
}

static int32_t drive(void) {
    if (expectedMic && !is("live-typed") && tick <= 2) return click(true, tick == 1);
    if (takeoverAt && held) {
        check(!postDue && !presenting, "pending planner survived takeover");
        if (tick == takeoverAt + 22) {
            check(pausedFeedback && (flags & 512), "no resumable task after takeover");
            held = false;
        }
        REQUEST(takeoverAt+22,"Continue",false)
        return BD_TICK;
    }
    if (launchTrial() || session()) {
        if (tick < CleanupTick) {
            int event = session() ? driveSession() : driveLaunch();
            if (stoppedAt == tick) score_stop(tick);
            return event;
        }
    } else if (is("live-typed")) {
        if (tick == 1) return BD_FOCUS;
        if (tick == 2) input = localDraft;
        if (tick == 3) return BD_DICTATE;
        if (tick == 5) speech = "Please have Notes visible";
        if (tick == 9) {
            check(armed && (flags & 512) && (flags & 2), "listening displaced the typed draft");
            return BD_FOCUS;
        }
        if (tick == 12) {
            check(armed && !posts && !strcmp(input,localDraft),
                  "listening consumed the draft, ignored typing or sent without Return");
            return submit(tick,input,false);
        }
        if (tick == 40) check(answered && posts == 1 && rotations == 1 && armed,
                              "typed interruption lost or dispatched twice");
    } else if (intents()) {
        REQUEST(6, "How do I open Chrome?", expectedMic)
        if (tick == 23) { check(pointed, "no pointer at first Dock item"); pointed = false; }
        REQUEST(26, "What is Chrome?", expectedMic)
        if (tick == 46) { check(answered, "missing Chrome answer"); answered = false; }
        REQUEST(50, "Open Chrome", expectedMic)
        REQUEST(85, "Close", expectedMic)
        REQUEST(115, "How do I open Notes?", expectedMic)
        if (tick == 132) check(pointed, "no pointer at second Dock item");
        REQUEST(135, "What is Notes?", expectedMic)
        if (tick == 155) check(answered, "missing Notes answer");
        REQUEST(160, "Open Notes", expectedMic)
    } else if (replacedApp()) {
        REQUEST(6,"Open Notes",false)
        if (!replacementAt && scope == BD_VISIBLE_APP && step == BD_VISIBLE_CLICK) {
            check(!timing.actions && [literal isEqual:@"Notes"], "missed replacement boundary");
            replacementAt = tick;
            originalDeadline = 0; // a new explicit app request, not a revision to the old one
            return submit(tick,"Open Chrome",true);
        }
        if (is("replace-wait") && replacementAt && tick == replacementAt+1) {
            held = true;
            takeoverAt = tick;
            return submit(tick,"Wait",true);
        }
    } else if (launchControl() || control()) {
        REQUEST(6, launchControl() ? sequenceGoal : "Click Export", expectedMic)
        if (is("control-ready")) {
            if (tick == 44) check(posts == 1 && !bound && !approved && !frame,
                                  "human check retained a grant or advanced without the user");
            REQUEST(45, "Ready", true)
        }
        if (reviewedAt && tick == reviewedAt + 1) {
            if (!expectedMic) { stoppedAt = tick; return click(true, true); }
            onset = true;
        }
        // Wait longer than the click dispatch delay before recognition.
        // The raw activity signal alone has to hold the approved action.
        if (expectedMic && reviewedAt && tick == reviewedAt + 12) {
            stoppedAt = tick;
            speech = "Stop"; // Partial, with no final result.
            return BD_TICK;
        }
    } else if (is("stale-reply")) {
        REQUEST(6, "What is Chrome?", false)
        REQUEST(18, "Open Notes", false)
    } else if (is("transfer") || is("stop-transfer")) {
        REQUEST(6, transferGoal, false)
        if (is("stop-transfer") && tick == 18) { stoppedAt = tick; return BD_STOP; }
    } else if (is("no-planner")) {
        REQUEST(6,"Open Notes",false)
    } else if (is("direct-notes")) {
        REQUEST(6, "I need Notes up on screen", false)
    } else if (routeError() || is("model-takeover-first")) {
        REQUEST(6, "Please have Notes visible", false)
    } else if (proposal()) {
        REQUEST(6, "Please have Notes visible", false)
        // Drive the very first input poll after Blood consumes the completed
        // reply. A voice final needs no preparatory focus or mouse events.
        if (!is("model-invented") && replyAt && tick == replyAt + 1) {
            check(posts == 1 && !postDue && !presenting, "model request has not completed");
            if (is("model-stop")) { stoppedAt = tick; return BD_STOP; }
            if (is("model-superseded")) return submit(tick, "Open Chrome", true);
        }
    }
    // Let callbacks, retries and queued events run for several more seconds.
    if (!stoppedAt && tick == CleanupTick) {
        check(!control(), "never reached queued click");
        check(settings() ? !armed : (!expectedMic || armed), "incorrect mic state at cleanup");
        if (expectedMic && !settings()) { stoppedAt = tick; return click(true, true); }
        check(!(flags & 512), "task remained active after completion");
    }
    if (tick == 290) {
        check(!interpretation, "interpretation left in flight");
        if (is("no-planner")) check(!posts && !interpretations && !lastCall && !timing.actions,
                                      "offline task used a local shortcut");
        if (launchTrial() && !is("visible-resume"))
            check(stoppedAt && stoppedAt < CleanupTick && revoked && !timing.actions, "Stop missed launch");
        if (session()) verifySession();
        check([trace isEqual:expected], "incomplete journey");
        check(starts == (int)expectedMic && heard == expectedMic && rearmed == finals,
              "incorrect microphone lifetime, Listening indicator or utterance count");
        check(!armed && !bound && !frame && !presenting && !postDue && !(flags & 512), "work or capture leaked");
        check(!is("stale-reply") || stale, "late callback not exercised");
        check(!proposal() || (posts == (rejectedTarget() ? 2 : 1) && replyAt), "unexpected model reply count");
        if (launchControl()) {
            check(replyAt && posts == (is("model-control") ? 2 : 1), "unexpected planner round");
            if (is("model-unverified")) check(fault && !verifiedAt, "unverified launch earned progress");
        }
        if (pendingTakeover() || replacedApp())
            check(takeoverAt && !held && (intervened || is("replace-wait")), "missed interruption or resume");
        if (pendingTakeover())
            check(!timing.staleActions && replyAt > takeoverAt, "interrupted plan did not restart");
        if (routeError()) check(posts == 1 && !timing.actions && !answered && routeNotice,
                                "planner error leaked a reply, retried or missed safe recovery guidance");
        check(!is("model-stop") || stoppedAt == replyAt + 1, "missed Stop after reply");
        if (launchTrial() || session()) score_end(tick);
        done = true;
        return BD_QUIT;
    }
    return BD_TICK;
}

int32_t bd_poll(int32_t delay) {
    (void)delay;
    ++tick;
    if (stoppedAt) {
        check(!armed && !bound && !approved && !frame && !presenting && !postDue && !(flags & 512),
              "Stop did not cancel all work before the next poll");
        check(!transferDue && !appDue, "Stop left native work queued");
        if (!timing.stopCheck && stoppedAt < CleanupTick) {
            check(revoked, "Stop left stale visible authority");
            timing.stopCheck = tick;
            score_cleared(tick);
        }
    }
    if (is("stale-reply") && tick == 50) {
        check(postDue == 0, "replacement left earlier request in flight");
        stale = true;
    }
    if ((delayed() || settings()) && tick == LateAt) {
        check(cancelledAt && !postDue && !presenting, "old planner still in flight at callback");
        sawLate = stale = true;
        score_mark(tick,LatePlanner);
    }
    return drive();
}
static NSString *elapsed(int start, int end) {
    check(!end || (start && end >= start), "invalid benchmark interval");
    return start && end ? @(TickMs * (end - start)).stringValue : @"-";
}
void bd_shutdown(void) {
    check(done, "premature shutdown");
    const char *metrics = getenv("JOURNEY_METRICS");
    if (metrics && *metrics == '1') {
        printf("%s\t%s\t%d\t%s\t%s\t%s\t%d\t%d\t%d\t%d\t%s\n",
               caseID, sources.UTF8String, TickMs,
               elapsed(timing.request,timing.firstAction).UTF8String, elapsed(timing.request,timing.firstCheck).UTF8String,
               elapsed(stoppedAt,timing.stopCheck).UTF8String, timing.actions, timing.checks, posts + interpretations,
               timing.staleActions, trace.UTF8String);
        return;
    }
    printf("PASS  Journey %s  [simulated ports] %s\n", caseID,trace.UTF8String);
}

// Window close must keep the binding verified by the launch sequence.
int32_t bd_app_close(void) {
    check(target, "close lost its verified app");
    action(@"close");
    appDue = tick + 5;
    return Pending;
}
int32_t bd_app_state(void) {
    check(appDue != 0, "stale app poll");
    if (tick < appDue) return Pending;
    appDue = 0;
    check([trace hasSuffix:@"close"], "only window close uses the app poll");
    verified(@"closed");
    target = false;
    return Verified;
}
void bd_app_reset(void) { appDue = 0; target = false; }
int32_t bd_app_target_is_front(void) { return target ? 1 : 0; }

// External activity before launch revokes the pending decision.
int32_t bd_intervention(int32_t enabled) {
    if (enabled && !takeoverAt &&
        ((pendingTakeover() && posts == 1 && replyAt && tick > replyAt) ||
         (is("replace-takeover") && replacementAt && tick > replacementAt && interpretedAt > replacementAt))) {
        takeoverAt = tick;
        intervened = held = true;
        return 1;
    }
    if (enabled && step == BD_VISIBLE_CLICK && scope == BD_VISIBLE_APP) {
        if (is("session-takeover") && !intervened) {
            check(tick > finalTick() && interpretedAt,"intervention preceded a completed planner turn");
            interruptedRevision = operation;
            intervened = held = true;
            score_mark(tick,Takeover);
            return 1;
        }
    }
    if (enabled && earlyInput() && interpretedAt && !intervened) {
        intervened = held = true;
        return 1;
    }
    return 0;
}
int32_t bd_transfer_start(int32_t mode, const uint8_t *p, uint64_t n) {
    check(mode == 3 && n > 0 && ![string(p,n) isEqual:@(transferGoal)], "invalid attachment and draft request");
    action(@"transfer");
    transferDue = tick + 20;
    return Pending;
}
int32_t bd_transfer_state(void) {
    check(transferDue != 0, "polled a discarded transfer");
    if (tick < transferDue) return Pending;
    transferDue = 0;
    verified(@"verified");
    return Verified;
}
void bd_transfer_reset(void) { transferDue = 0; }
int32_t bd_dock_locate(const uint8_t *p, uint64_t n) {
    record([@"guide:" stringByAppendingString:string(p,n)]);
    return Verified;
}
double bd_dock_x(void) { return tick < 100 ? 0.125 : 0.875; }
double bd_dock_y(void) { return 0.9375; }

// Simulate an approved, queued click. Neither a spoken interrupt nor a
// mouse-down on Stop may allow dispatch, even with a verified proposal.
int32_t bd_control_bind(void) {
    check(control(), "unexpected physical control request");
    record(@"bind");
    bound = true;
    return 1;
}
int32_t bd_control_check(void) { check(bound, "stale scope"); return 1; }
void bd_control_clear(void) { bound = approved = false; }
int32_t bd_confirm(int32_t use, const uint8_t *p, uint64_t n) {
    if (settings()) {
        check(use == 12 && settingsEpoch == 2 && ++retention == 1 && tick == SettingsAt &&
              !armed && !presenting && !postDue && [string(p,n) isEqual:@(settingsGoal)],
              "unexpected confirmation or disclosure of anything beyond the pending goal");
        bool keep = !is("session-settings-decline");
        score_mark(tick,keep ? KeepGoal : DropGoal);
        if (is("session-settings-drift")) {
            ++settingsEpoch;
            score_mark(tick,DialogDrift);
        }
        return keep;
    }
    NSString *summary = continuation() ? @(continuePhrase) : is("model-control") ? @(sequenceGoal) : @"Click Export";
    check(bound && use == 7 && [string(p,n) isEqual:summary], "consent did not show the complete request");
    record(@"allow");
    approved = true;
    return 1;
}
int32_t bd_still_start(void) {
    check(approved && bound, "unauthorized capture");
    record(@"frame");
    frame = true;
    return Pending;
}
int32_t bd_still_state(void) { check(frame, "stale frame"); return Verified; }
int32_t bd_still_length(void) { return 4; }
int32_t bd_still_byte(int32_t i) { return byte(posts ? "ZGVm" : "YWJj",4,i); }
int32_t bd_still_delta(void) { return 1000; }
int32_t bd_capture_window(double after, double expires) {
    check(bound && approved && after <= bd_now() && bd_now() < expires, "capture outside granted window");
    return 1;
}
void bd_still_accept(void) {
    check(bound && approved && frame, "accepted unapproved frame");
    ++frameId;
    acquiredAt = bd_now();
}
double bd_frame(int32_t field) {
    const double metadata[] = {frameId, acquiredAt, 123, 32, 20, 0, 0, 32, 20, 0, 0, 1024, 640, 2};
    check(frameId && bound && approved && field >= 0 && (size_t)field < sizeof metadata / sizeof *metadata,
          "invalid frame reference");
    return metadata[field];
}
void bd_still_forget(void) {}
void bd_still_cancel(void) { frame = false; }
void bd_still_preview(void) { abort(); }
int32_t bd_control_enable_navigation(void) { return 0; }
int32_t bd_control_navigate(int32_t kind, double x, double y) {
    (void)kind; (void)x; (void)y; abort();
}
int32_t bd_click_review(int32_t kind, double x, double y) {
    if (!kind) return 0; // Dismiss an outstanding review on cancellation.
    check(approved && kind == 1 && x == 0.5 && y == 0.5, "wrong click");
    record(@"review");
    reviewedAt = tick;
    return 1;
}
int32_t bd_review(int32_t kind, double x, double y, const uint8_t *p, uint64_t n,
                  const uint8_t *reason, uint64_t rn) {
    (void)kind; (void)x; (void)y; (void)p; (void)n; (void)reason; (void)rn;
    abort();
}
int32_t bd_control_apply(int32_t kind, double x, double y, const uint8_t *p, uint64_t n, double expires) {
    (void)kind; (void)x; (void)y; (void)p; (void)n; (void)expires;
    action(@"click");
    check(false, "Stop allowed a queued click");
    abort();
}

static NSData *eventFrame(NSDictionary *object) {
    NSMutableData *data = [NSMutableData dataWithBytes:"data: " length:6];
    [data appendData:[NSJSONSerialization dataWithJSONObject:object options:0 error:NULL]];
    [data appendBytes:"\n\n" length:2];
    return data;
}

// Mock Responses over the normal provider transport. A cancelled result
// remains ready after its original due date to catch stale reads.
int32_t bd_http_start(const uint8_t *p, uint64_t n) {
    if (!approved && !settings() && !launchControl() && !routeError()) {
        NSDictionary *request = [NSJSONSerialization JSONObjectWithData:[NSData dataWithBytes:p length:n] options:0 error:nil];
        NSArray *parts = request[@"input"][0][@"content"];
        NSString *text = parts.firstObject[@"text"];
        NSString *goal = current;
        if ([current isEqual:@"Continue"] && (earlyInput() || replacedApp())) goal = @"Open Chrome";
        NSString *answer = fixturePlan(goal);
        if (is("direct-notes")) answer = fixtureTask(@"open",@"Notes");
        if ([current isEqual:@(transferGoal)]) answer = fixtureTask(@"transfer",@"");
        if (continuation()) answer = fixtureTask(@"control",@"Chrome");
        if (answer && [text hasSuffix:goal]) {
            check(!interpretation && !postDue && !*speech && !onset && parts.count == 1 &&
                  [request[@"model"] isEqual:@(model)] && [request[@"store"] isEqual:@NO] &&
                  [request[@"instructions"] containsString:@"authorized local tools"], "wrong or premature planner request");
            ++interpretations;
            interpretation = fixtureResponse(answer,@(model));
            return Pending;
        }
    }
    if (is("live-typed")) check(rotations && sentAt && tick > sentAt && armed,
                                 "typed question bypassed the draft or voice fence");
    check(!postDue, "overlapping model requests");
    NSData *body = [NSData dataWithBytes:p length:n];
    NSDictionary *json = [NSJSONSerialization JSONObjectWithData:body options:0 error:NULL];
    if (bedrock) {
        check([json[@"model"] isEqual:@(model)] && [json[@"stream"] isEqual:@YES] &&
              [json[@"store"] isEqual:@NO] && !json[@"tools"], "wrong Bedrock request profile or options");
    }
    NSArray *parts = json[@"input"][0][@"content"];
    NSString *goal = continuation() ? @(continuePhrase) :
                     settings() && posts ? @(settingsGoal) :
                     is("model-takeover-first") ? @"Please have Notes visible" :
                     launchControl() ? @(sequenceGoal) : approved ? @"Click Export" : current;
    if (pendingTakeover()) check(!held, "model called while paused");
    check([parts[0][@"text"] containsString:goal], "wrong provider goal");
    if (settings() && posts) {
        if (posts == 1) {
            check([parts[0][@"text"] containsString:@"BrowserAnswer"] && !settingsEpoch,
                  "first planner did not receive the seeded exchange");
            score_mark(tick,OldPlanner);
        } else {
            check(resumed() && posts == 2 && tick >= ResumeAt && [current isEqual:@"Continue"] &&
                  settingsEpoch == 2 && retention == 1 && sawLate && !armed &&
                  [json[@"input"] count] == 1 && [parts[0][@"text"] isEqual:goal] &&
                  ![string(p,n) containsString:@"BrowserAnswer"] && ![string(p,n) containsString:@(localDraft)],
                  "provider called before Continue or inherited history");
            score_mark(tick,NewPlanner);
            stale = false;
        }
    }
    if (approved && (continuation() || launchControl())) {
        check(verifiedAt && tick > verifiedAt && timing.checks == 1 && opened,
              "control did not wait for the requested app");
        if (continuation()) {
            check(tick > finalTick() && !posts, "control received a partial or repeated request");
            score_mark(tick,PlanScreen);
        }
    }
    check(parts.count == (approved ? 2 : 1), "incorrect image scope");
    if (approved) check([parts[1][@"image_url"] hasSuffix:posts ? @"ZGVm" : @"YWJj"], "stale image after handoff");
    record(approved ? @"plan" : @"question");
    NSString *answer = approved ? @"{\"action\":\"click\",\"x\":0.5,\"y\":0.5,\"reason\":\"Export\"}" :
             fixtureTask(@"answer", is("stale-reply") ? @"DiscardMe" : posts == 0 ? @"BrowserAnswer" : @"NotesAnswer");
    ++posts;
    if (settings() && posts > 1) answer = fixtureTask(@"open", @"Chrome");
    if (is("control-ready") && posts == 1) answer = @"{\"action\":\"blocked\",\"text\":\"Please finish the human check.\"}";
    if (proposal() || delayed() || is("model-takeover-first")) {
        NSString *name = is("model-invented") ? @"Calendar" : @"Notes";
        answer = fixtureTask(@"open", name);
    }
    if (launchControl() && !approved) answer = fixtureTask(@"control", @"Notes");
    NSDictionary *block = @{@"type":@"output_text", @"text":answer};
    NSDictionary *message = @{@"type":@"message", @"role":@"assistant", @"content":@[block]};
    NSString *resolved = is("mismatch") ? @"global.openai.gpt-6.1-terra" : @(model);
    NSDictionary *result = bedrock ? @{@"model":resolved, @"output":@[message]} : @{@"output":@[message]};
    if (bedrock && !routeError()) {
        // Even a complete-looking proposal is only a delta until the next
        // poll delivers response.completed and the transport reaches EOF.
        pendingDelta = eventFrame(@{@"type":@"response.output_text.delta", @"delta":answer});
        response = eventFrame(@{@"type":@"response.completed", @"response":result});
    } else response = [NSJSONSerialization dataWithJSONObject:result options:0 error:NULL];
    postDue = delayed() || (settings() && posts == 2) ? LateAt : is("stale-reply") ? 50 : tick + 3;
    presenting = true;
    return Pending;
}
int32_t bd_http_state(void) {
    if (interpretation) return Verified;
    check(!stale && presenting, "polled a discarded reply");
    if (bedrock && is("auth") && tick >= postDue) return -403;
    return tick >= postDue ? Verified : Pending;
}
int32_t bd_http_length(void) {
    if (interpretation) return (int32_t)interpretation.length;
    check(!stale && (!bedrock || is("mismatch")), "read stale reply, raw stream or authorization error body");
    return (int32_t)response.length;
}
int32_t bd_http_byte(int32_t i) {
    if (interpretation) {
        if (i+1 == (int32_t)interpretation.length) interpretedAt = tick;
        return byte(interpretation.bytes,interpretation.length,i);
    }
    check(postDue && tick >= postDue && presenting, "early or discarded model response");
    if ((proposal() || delayed() || launchControl() || is("model-takeover-first") || (settings() && posts == 3)) &&
        i + 1 == (int32_t)response.length) replyAt = tick;
    return byte(response.bytes, response.length, i);
}
void bd_http_cancel(void) {
    if (interpretation) { interpretation = nil; return; }
    if ((delayed() || (settings() && posts == 2)) && presenting) {
        check(postDue > tick && !cancelledAt,"planner was consumed or repeatedly cancelled");
        cancelledAt = tick;
        score_mark(tick,CancelPlanner);
    }
    postDue = 0;
    presenting = false;
    pendingDelta = streamBatch = nil;
}
int32_t bd_stream_length(void) {
    if (interpretation || !bedrock || routeError()) return 0;
    check(!stale && presenting, "polled a discarded Bedrock stream");
    if (tick >= postDue) {
        check(!pendingDelta, "missed progressive Bedrock reply");
        streamBatch = response;
    } else {
        streamBatch = pendingDelta;
        pendingDelta = nil;
    }
    return (int32_t)streamBatch.length;
}
int32_t bd_stream_byte(int32_t i) {
    if (streamBatch == response) return bd_http_byte(i);
    return byte(streamBatch.bytes,streamBatch.length,i);
}
int32_t bd_provider(void) {
    if (is("no-planner")) return 0;
    if (bedrock) return 6;
    return 1;
}
int32_t bd_model_length(void) { return (int32_t)strlen(model); }
int32_t bd_model_byte(int32_t i) { return byte(model,bd_model_length(),i); }

// The microphone is armed once. Silence and final results must allow
// another utterance without reopening, even during pending tool work.
int32_t bd_voice_start(void) {
    check(expectedMic && ++starts == 1, "unexpected microphone start");
    armed = true;
    return voice = Pending;
}
int32_t bd_voice_next(void) {
    check(armed && (voice == Verified || voice == -6), "unexpected rearm");
    ++rearmed;
    speech = "";
    return voice = Pending;
}
int32_t bd_voice_signal(void) { return onset; }
int32_t bd_voice_level(void) { return armed ? 1 : -1; }
int32_t bd_voice_state(void) { check(armed, "polled inactive mic"); return voice; }
int32_t bd_voice_length(void) { return (int32_t)strlen(speech); }
int32_t bd_voice_byte(int32_t i) {
    return byte(speech,bd_voice_length(),i);
}
void bd_voice_cancel(void) { armed = false; voice = 0; speech = ""; }
int32_t bd_voice_supersede(void) {
    if (!session() && !is("live-typed")) return 0; // exercise hosts without rotation, too
    check(armed && voice == Pending, "rotation outside active recognition");
    ++rotations;
    speech = "";
    onset = false;
    return 1;
}
int32_t bd_stream_screen_start(void) { abort(); }
void bd_stream_screen_stop(void) {}
int32_t bd_speak(const uint8_t *p, uint64_t n) { (void)p; (void)n; abort(); }
void bd_silence(void) {}

// Check an actual stroke endpoint at each simulated Dock icon. Inspect
// labels at the paint boundary for raw speech or a late model answer.
void paint_line(double,double,double,double,double,uint64_t);
void bd_line(double x1,double y1,double x2,double y2,double w,uint64_t color) {
    if (intents() && fabs(x2-bd_width()*bd_dock_x()) < 0.01 &&
        fabs(y2-bd_height()*bd_dock_y()) < 0.01) pointed = true;
    paint_line(x1,y1,x2,y2,w,color);
}
void paint_label(const uint8_t *,uint64_t,double,double,double,int32_t,uint64_t);
void bd_label(const uint8_t *p, uint64_t n, double x, double y, double size, int32_t weight, uint64_t color) {
    NSString *text = string(p,n);
    if (routeError() && [text hasPrefix:is("auth") ? @"Bedrock access denied" : @"The provider returned"]) routeNotice = true;
    if ((is("session-takeover") || takeoverAt) && [text hasPrefix:@"Paused"]) pausedFeedback = true;
    if (proposal() || delayed() || launchControl() || is("model-takeover-first") || continuation()) {
        check(![text containsString:@"\"task\""], "raw proposal appeared on screen");
        check(![text.lowercaseString containsString:@"confirm"], "extra confirmation requested for a model action");
    }
    if ([text isEqual:@"Listening"]) { check(armed, "false listening state"); heard = true; }
    if (spokenInput && current.length > 6) check(![text containsString:current], "finalized speech displayed");
    if (strlen(speech) > 6) check(![text containsString:@(speech)],"partial speech displayed");
    check(![text containsString:@"hidden partial"] && ![text containsString:@"DiscardMe"], "private or stale content shown");
    if ([text isEqual:tick < 100 ? @"BrowserAnswer" : @"NotesAnswer"]) answered = true;
    paint_label(p,n,x,y,size,weight,color);
}
double bd_now(void) {
    // Cross the two-minute limit exactly, without waiting or changing the
    // cadence of any other trial.
    double advance = tick >= ExpireAt && is("session-settings-expire") ?
                     120000 - (ExpireAt - SettingsAt) * TickMs : 0;
    return 10000.0 + tick * TickMs + advance;
}
double bd_width(void) { return 1024; }
double bd_height(void) { return 640; }
double bd_safe_top(void) { return 32; }
double bd_safe_bottom(void) { return 620; }
double bd_x(void) { return px; }
double bd_y(void) { return py; }
int32_t bd_reduce(void) { return 1; }
uint32_t bd_display_id(void) { return 123; }
void bd_layout(double cx,double y,double w,double status,double x1,double y1,int32_t bits) {
    (void)status; (void)x1; (void)y1;
    center = cx; top = y; width = w; flags = bits;
    check(!(bits & 2048), "editor exposed transcript");
}
void bd_present(void) {}
int32_t bd_has_draft(void) { return *input != 0; }
int32_t bd_input_length(void) {
    check(!epochChanged, "queued Return crossed the provider boundary");
    return (int32_t)strlen(input);
}
int32_t bd_input_byte(int32_t i) { return byte(input,bd_input_length(),i); }
void bd_input_accepted(void) { input = ""; }
int32_t bd_path_length(void) { return settings() ? (int32_t)strlen(fixturePath) : 0; }
int32_t bd_path_byte(int32_t i) { return byte(fixturePath,bd_path_length(),i); }
void bd_snippet(int32_t c,const uint8_t *p,uint64_t n) {
    check(settings() && tick == SettingsAt && c == snippets++ && [string(p,n) containsString:@(fixturePath)],
          "incorrect Settings setup snippet");
}
void bd_connections_show(void) {
    check(settings() && tick == SettingsAt && !settingsEpoch && !armed && !presenting &&
          !postDue && cancelledAt == tick && snippets == 4, "Settings opened with a stale request or microphone");
    score_mark(tick,SettingsOpened);
    if (is("session-settings-cancel")) {
        settingsEpoch = 1;
        score_mark(tick,Unchanged);
        return;
    }
    settingsEpoch = 2;
    if (is("session-settings-same")) return;
    bedrock = true;
    model = "us.openai.gpt-6.1-terra";
}
void bd_disconnect(void) {}
int32_t bd_client_info_length(int32_t which) { (void)which; abort(); }
int32_t bd_client_info_byte(int32_t i) { (void)i; abort(); }
void bd_client_cleanup(void) {}
