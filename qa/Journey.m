// Simulated time drives the production event loop. Only physical ports and
// model replies are replaced. Never call a parser, mode or task API directly.
#import "Drive.h"
#include <unistd.h>
#define BD_QA_RUNTIME
#define BD_QA_LIVE
#define BD_QA_VOICE_GATE
#define BD_QA_VOICE_SUPERSEDE
#define BD_QA_FRAME
#define BD_QA_CLICK
#define BD_SCRIPTED_VOICE
#define BD_QA_VISIBLE
#define BD_QA_PROVIDER_EPOCH
#define BD_QA_TIMING
#include "NewPorts.h"
#include "visible/Shop.h"
#include "score/Journey.h"

enum { Pending = 1, Verified = 2, TickMs = 40, CleanupTick = 215 };
static Shop shop;
static const char *trial, *input = "", *speech = "";
static const char *transferGoal = "Upload that recording into this chat and write a message explaining it";
static double center, top, width, px, py;
static int tick, flags, starts, finals, silences, rearmed, stoppedAt;
static int appDue, transferDue, postDue, reviewedAt, posts, voice, replyAt;
static int addressedAt, frameId;
static double acquiredAt;
static const char localDraft[] = "What is Chrome?";
static bool armed, heard, onset, expectedMic, spokenInput, held, searched, target;
static bool bound, approved, frame, presenting, done, pointed, answered, stale;
static bool intervened, clarified;
static NSString *trace, *expected, *current;
static NSData *response, *pendingDelta, *streamBatch;
static const char *caseID, *model = "gpt-5.4-mini";
static bool bedrock, routeNotice;

// All measurements use poll ticks, including time spent in pending hosts.
// Zero is an unset timestamp. A zero duration means the same loop iteration.
static struct {
    int request, firstAction, firstCheck, revision, revisedSearch, results, stopCheck;
    int actions, checks, staleActions;
} timing;
static NSString *sources;

static bool is(const char *name) { return !strcmp(trial, name); }
static bool routeError(void) { return bedrock && (is("auth") || is("mismatch")); }
// Session fixtures use the ordinary bar and the same native ports as all
// other journeys. These extra numeric markers are only for audit/judge.pl.
enum { Partial = 12, Takeover, Gate, CancelPlanner, LatePlanner, GateLost, PlanNext, PlanScreen };
enum { OldPlanner = 31, SettingsOpened, KeepGoal, DropGoal, DialogDrift, NewPlanner, Alias, Expiry, Unchanged };
enum { SettingsAt = 40, StopAt = 48, ExpireAt = 52, ResumeAt = 72 };
static const char settingsGoal[] = "Please have Chrome visible";
static const char fixturePath[] = "/Mock Install/Drive";
static int snippets, settingsEpoch, retention;
enum { PartialAt = 6, ExtendedAt = 16, FinalAt = 34, ContinueAt = 52, LateAt = 60 };
static const char startPhrase[] = "Open Chrome and go to Amazon and find shoes";
static const char fallbackPhrase[] = "Open Amazon and show me shoes";
static const char continuePhrase[] = "Open Chrome and go to store.example.org and click Search";
static const char changePhrase[] = "Actually, running shoes under $100";
static int readTick, gateTick, rotations, interruptedRevision, cancelledAt, lookupAt, missedAt;
static const char *snapshot, *leased;
static bool lostGate, pausedFeedback, sawLate;
static bool approvedLabel;
static int milestone[18];
static bool session(void) { return !strncmp(trial, "session-", 8); }
static bool settings(void) { return !strncmp(trial, "session-settings-", 17); }
static bool resumed(void) {
    return is("session-settings-typed") || is("session-settings-voice") || is("session-settings-same");
}
static bool opposite(void) { return is("session-voice-typed") || is("session-typed-voice") || is("session-fast-final"); }
static bool missingApp(void) { return is("session-miss-before") || is("session-miss-after"); }
static bool continuation(void) { return is("session-continuation-before") || is("session-continuation-after"); }
static int finalTick(void) { return is("session-fast-final") || is("session-continuation-before") ? 20 : FinalAt; }
static bool delayed(void) {
    return is("session-stale") || is("session-model-stop") || is("session-model-epoch");
}
static bool early(void) { return session() && !settings() && !delayed() && !is("session-typed-voice"); }
static bool gateCurrent(void) {
    return armed && voice == Pending && leased && *speech && !strcmp(leased,speech) &&
           (tick-gateTick)*TickMs <= 250 && !lostGate;
}
static bool authorizedPartial(void) {
    return early() && tick < finalTick() && !intervened && gateCurrent();
}
static bool correction(void) {
    return is("typed") || is("voice") || is("voice-final") || is("mixed") || is("overlap");
}
static bool control(void) {
    return is("stop-square") || is("stop-voice") || is("control-ready") || is("model-control") || continuation();
}
static bool plannerTakeover(void) {
    return is("model-takeover-between") || is("model-takeover-pending") || is("model-takeover-reply");
}
static bool pendingTakeover(void) { return is("model-takeover-pending") || is("model-takeover-first"); }
static bool replacedApp(void) { return is("replace-takeover") || is("replace-wait"); }
static int takeoverAt, replacementAt;
static bool saved, stillPaused;
static bool sequence(void) {
    return is("model-progress") || is("model-replay") || is("model-control") ||
           is("model-unverified") || is("model-stop-followup") || plannerTakeover();
}
static int sequencePosts(void) {
    if (is("model-unverified")) return 1;
    return (is("model-control") || is("model-takeover-reply") || is("model-takeover-pending")) ? 3 : 2;
}
static const char *sequenceGoal(void) {
    return is("model-control") ? "Pull up Notes and then click Format" : "Pull up Notes and then open Calendar";
}
static int verifiedAt, secondPost;
static bool intents(void) { return is("intent-typed") || is("intent-voice"); }
static bool proposal(void) {
    return is("model-act") || is("model-stop") || is("model-invented") || is("model-superseded");
}
static bool staleAmendment(void) { return is("stale-amend") || is("interrupted-amend"); }
static void check(bool ok, const char *reason) {
    if (ok) return;
    score_target(&shop);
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
    if (!opposite() || event < 11) return;
    check(!milestone[event], "repeated session milestone");
    milestone[event] = tick;
    if (event == 15) check([trace hasSuffix:@" page"], "page timing preceded verification");
    if (event == 16) check([trace hasSuffix:@" submit"], "submission timing preceded Return");
}
static int32_t byte(const void *p, size_t n, int32_t i) {
    check(i >= 0 && (size_t)i < n, "out-of-bounds host read");
    return ((const uint8_t *)p)[i];
}
static bool permitted(NSString *event) {
    bool app = [event isEqual:@"input"] || [event isEqual:@"dock"] || [event isEqual:@"focused"];
    return !stoppedAt && (!held || [event isEqual:@"question"]) &&
           ((!onset && !*speech) || (app && authorizedPartial()));
}
static void record(NSString *event) {
    trace = [trace stringByAppendingFormat:@"%@%@", trace.length ? @" " : @"", event];
    check([expected hasPrefix:trace], "unexpected, repeated or out-of-order operation");
    check(permitted(event), "operation dispatched after Stop, during a hold or before speech ended");
}

// Count delivered launches and Returns separately from later verification.
static void action(NSString *event) {
    if (!timing.firstAction) timing.firstAction = tick;
    ++timing.actions;
    bool blocked = !permitted(event);
    if (timing.revision && [event isEqual:@"submit"] && !timing.revisedSearch) blocked = true;
    if (blocked) ++timing.staleActions;
    check(!blocked, "stale or blocked action");
    record(event);
}
static void verified(NSString *event) {
    if (!timing.firstCheck) timing.firstCheck = tick;
    ++timing.checks;
    if (timing.revision && [event isEqual:@"results"]) {
        check(timing.revisedSearch, "verified an obsolete query");
        timing.results = tick;
    }
    record(event);
}

// The visible port supplies bounded synthetic primitives, not a second planner.
// Only the production Blood scheduler advances kinds. Receipts come from Shop.c.
static int step, scope, operation, lastCall, sentAt, amendAt, editStep, freshReviews;
static bool browserOpen, pendingReview, fault, completed, revoked;
static NSString *literal;
static double authority, originalDeadline;
static int challengedAt, readyCount, checksAtGate, detours, launches, priorAt;
static bool handedOff, idleCleared, epochChanged;
int32_t bd_provider_epoch(void) { return settingsEpoch ? settingsEpoch : epochChanged ? 2 : 1; }
static ShopPoint pin;
static size_t typed;
static const char *latest = "running shoes under $100";
static const char *initial = "shoes";

static bool scored(void) { return !strncmp(trial,"visible-",8); }
static bool stopCase(void) { return !strncmp(trial,"visible-stop-",13); }
static bool race(void) { return is("visible-race") || is("visible-stop-race"); }
static bool afterReturn(void) { return is("visible-after") || is("visible-after-unverified"); }
static bool reviseCase(void) {
    return is("visible-typed") || is("visible-voice") || is("visible-mixed") ||
           afterReturn() || is("visible-race");
}
static bool plainSearch(void) {
    return is("visible-browser") || is("visible-challenge") || is("visible-idle-stop") || is("visible-resume");
}
static bool earlyInput(void) { return is("visible-resume") || is("visible-stop-pending"); }
static void setupSession(void) {
    expectedMic = true;
    if (settings()) {
        expectedMic = is("session-settings-voice");
        expected = resumed() ? @"question question question dock focused" : @"question question";
    } else if (opposite() || missingApp()) expected = @"dock focused address page submit results";
    else if (continuation()) expected = @"dock focused question address page question bind allow frame plan review";
    else if (is("session-takeover")) expected = @"dock focused";
    else if (is("session-stop") || is("session-epoch") || is("session-gate")) expected = @"";
    else if (delayed()) expected = is("session-stale") ? @"question dock focused" : @"question";
    else check(false,"unknown session trial");
}
static void setupScoredTrial(void) {
    check(reviseCase() || stopCase() || plainSearch() || is("visible-dock") || is("visible-epoch") ||
          is("visible-partial") || is("visible-moved"),
          "unknown visible trial");
    expectedMic = is("visible-voice") || is("visible-mixed") || race() ||
                  is("visible-challenge") || is("visible-epoch");
    if (is("visible-stop-launch") || is("visible-stop-pending") || is("visible-dock")) expected = @"";
    else if (is("visible-stop-travel")) expected = @"dock focused";
    else if (is("visible-stop-result")) expected = @"dock focused address page submit";
    else if (is("visible-after")) expected = @"dock focused address page submit prior submit results";
    else if (is("visible-after-unverified")) expected = @"dock focused address page submit uncertain";
    else if (reviseCase() || plainSearch()) expected = @"dock focused address page submit results";
    else expected = @"dock focused address page";
}

// Every app launch uses the same resolve, travel, click and focus sequence.
// In a model trial the first resolve must wait for the post-reply input poll.
static void checkApp(NSString *name) {
    if (settings())
        check(resumed() && posts == 3 && replyAt > ResumeAt && tick > replyAt,
              "used an earlier plan after Settings");
    if (sequence()) {
        check(replyAt && tick > replyAt, "action preceded a new planner decision");
        check((posts == 1 && [name isEqual:@"Notes"]) ||
              (posts == sequencePosts() && timing.checks == 1 && (is("model-progress") || plannerTakeover()) &&
               [name isEqual:@"Calendar"]),
              "unexpected or repeated planner target");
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
        pendingReview = false;
        step = 0;
        literal = nil;
        return 0;
    }
    // A hold may revoke a pin or an approval. It cannot produce an input.
    if (kind == BD_VISIBLE_HOLD) {
        score_hold(tick);
        pendingReview = false;
        return 0;
    }
    check(tick > lastCall && tick > sentAt, "effect without a new bar poll");
    lastCall = tick;
    if (early() && tick < finalTick())
        check(destination == BD_VISIBLE_APP && authorizedPartial() && tick > PartialAt &&
              (tick - PartialAt)*TickMs >= 180, "premature, stale, or non-app partial speech effect");
    if (is("session-takeover") && intervened)
        check(tick > ContinueAt && destination == BD_VISIBLE_APP && revision != interruptedRevision,
              "trailing speech or a retained pin authorized an action");
    check(permitted(@"input") && !fault, "unexpected effect during hold or after terminal state");
    check(revision > 0 && isfinite(expires) && expires > bd_now(), "expired or unstamped step");
    bool launch = destination == BD_VISIBLE_APP || destination == BD_VISIBLE_BROWSER;
    bool search = destination == BD_VISIBLE_SEARCH;
    int field = search ? SHOP_SEARCH : SHOP_ADDRESS;
    if (kind == BD_VISIBLE_RESOLVE) {
        if (!originalDeadline || (intents() && destination == BD_VISIBLE_APP)) originalDeadline = expires;
        check(expires == originalDeadline, "scope extended during correction or handoff");
        if (destination == BD_VISIBLE_APP) {
            if (missingApp()) {
                check([value isEqual:@"Amazon"], "wrong app during ambiguous launch");
                if (!lookupAt) lookupAt = tick;
                if (is("session-miss-after") && tick < FinalAt) return Pending;
                check(!missedAt || (missedAt < FinalAt && tick > FinalAt), "repeated missing-app lookup");
                if (!missedAt) missedAt = tick;
                return BD_VISIBLE_NO_APP;
            }
            if (is("handoff") && [value isEqual:@"Amazon"]) return BD_VISIBLE_NO_APP;
            checkApp(value);
            if (is("visible-dock")) {
                check(!challengedAt, "missing Dock target retried without instruction");
                challengedAt = tick;
                return BD_VISIBLE_MANUAL;
            }
        } else if (search) {
            if (is("handoff") && !readyCount) {
                check(!challengedAt, "retried before Ready");
                challengedAt = tick;
                record(@"challenge");
                held = true;
                return BD_VISIBLE_MANUAL;
            }
            if (is("visible-challenge")) {
                // The first Ready arrives while the human check is still up.
                // No fresh controls may be resolved until another Ready.
                check(readyCount == checksAtGate && (!readyCount || revision != operation),
                      "replayed an old pin or retried before Ready");
                ++checksAtGate;
                if (readyCount < 2) {
                    operation = revision;
                    challengedAt = tick;
                    return BD_VISIBLE_MANUAL;
                }
            }
            check(shop.ready && [value isEqual:timing.revision ? @(latest) : @(initial)],
                  "wrong search, stale query or unverified site");
            if (timing.revision) {
                if (afterReturn()) check(priorAt && tick > priorAt,
                                         "replacement started before observing the first submission");
                check(revision != editStep, "abandoned search approval reused");
                if (!timing.revisedSearch) timing.revisedSearch = tick;
            } else editStep = revision;
        } else {
            check(destination == BD_VISIBLE_HOME || destination == BD_VISIBLE_BROWSER, "unknown destination");
            check([value isEqual:@(shop.homepage)] ||
                  [value isEqual:[@(shop.homepage) stringByAppendingString:@"/"]], "wrong homepage or query URL");
            if (!browserOpen && destination == BD_VISIBLE_HOME) {
                check(++detours == 1, "second implicit browser launch");
                return BD_VISIBLE_NEEDS_BROWSER;
            }
            if (destination == BD_VISIBLE_BROWSER)
                check(detours == 1 && ++launches == 1, "browser launch outside a closed-browser detour");
        }
        scope = destination;
        operation = revision;
        literal = value;
        authority = expires;
        typed = 0;
        pendingReview = false;
        if (!launch) pin = shop_point(&shop,field);
        step = BD_VISIBLE_TRAVEL;
        return Verified;
    }
    check(step == kind && destination == scope && revision == operation &&
          [literal isEqual:value] && authority == expires, "skipped step or request changed mid-operation");
    switch (kind) {
        case BD_VISIBLE_TRAVEL:
            // The independent simulated agent cursor leaves px/py, the
            // user's ordinary bar pointer, entirely alone.
            if (!launch) check(shop_move(&shop,pin.x,pin.y), "agent cursor missed field");
            break;
        case BD_VISIBLE_CLICK:
            if (launch) {
                if (replacedApp()) check(replacementAt && takeoverAt && [value isEqual:@"Chrome"],
                                         "clicked the original or unconfirmed replacement app");
                action(@"dock");
                appDue = tick + 10;
            } else check(shop_click(&shop), "incorrect or duplicated field click");
            break;
        case BD_VISIBLE_FOCUS:
            if (launch) {
                if (tick < appDue) return Pending;
                appDue = 0;
                if (is("model-unverified")) {
                    fault = true;
                    return BD_VISIBLE_UNVERIFIED;
                }
                browserOpen = true;
                target = true;
                verified(@"focused");
                verifiedAt = tick;
            } else check(shop.focus == field, "unverified field focus");
            break;
        case BD_VISIBLE_REVIEW:
            if (!pendingReview) {
                pendingReview = true;
                return Pending;
            }
            pendingReview = false;
            if (search) ++freshReviews;
            break;
        case BD_VISIBLE_TYPE: {
            if (search && is("visible-moved")) {
                check(shop_relocate(&shop), "failed to relocate decoy");
                fault = true;
                return BD_VISIBLE_CHANGED;
            }
            if (!typed && (search ? shop.query[0] : shop.address[0])) {
                // A new instruction may have interrupted address typing.
                // A search draft needs a correction to authorize replacement.
                check((!search || timing.revision) && shop_clear(&shop), "attempt to overwrite foreign draft");
                return Pending;
            }
            // The fixture literals are ASCII. Split even the short initial
            // query, making a real poll boundary between first and last key.
            const char *text = value.UTF8String;
            size_t part = MIN(strlen(text)-typed, search ? 2u : 4u);
            char chunk[5] = {0};
            memcpy(chunk,text+typed,part);
            check(shop_type(&shop,chunk), "field rejected input");
            typed += part;
            if (search && is("visible-partial")) {
                fault = true;
                return BD_VISIBLE_UNVERIFIED;
            }
            if (typed < strlen(text)) return Pending;
            break;
        }
        case BD_VISIBLE_FIELD:
            check(!strcmp(value.UTF8String,search ? shop.query : shop.address), "field not exact before Return");
            break;
        case BD_VISIBLE_RETURN:
            check(shop_return(&shop), "unverified or repeated Return");
            if (!search) addressedAt = tick;
            action(search ? @"submit" : @"address");
            break;
        case BD_VISIBLE_RESULT:
            if (!search && is("lost-focus")) {
                fault = true;
                record(@"changed");
                return BD_VISIBLE_CHANGED;
            }
            if (search ? !shop.result : !shop.ready) return Pending;
            if (search) {
                check(!strcmp(shop.rendered, value.UTF8String), "result differs from submission");
                if (afterReturn() && shop.submits == 1) {
                    check(timing.revision && revision == editStep && !priorAt && shop_verified(&shop,initial),
                          "old result lost its receipt, revision or target");
                    priorAt = tick;
                    if (is("visible-after-unverified")) {
                        fault = true;
                        record(@"uncertain");
                        return BD_VISIBLE_UNVERIFIED;
                    }
                    verified(@"prior");
                } else {
                    completed = true;
                    verified(@"results");
                }
            } else verified(@"page");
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

static bool stopBoundary(void) {
    if (is("visible-stop-launch")) return step == BD_VISIBLE_CLICK && scope == BD_VISIBLE_APP;
    if (is("visible-stop-travel")) return step == BD_VISIBLE_CLICK && scope == BD_VISIBLE_HOME;
    if (scope != BD_VISIBLE_SEARCH) return false;
    if (is("visible-stop-review")) return pendingReview;
    if (is("visible-stop-type")) return typed && step == BD_VISIBLE_TYPE;
    if (is("visible-stop-return")) return step == BD_VISIBLE_RETURN;
    if (is("visible-stop-result")) return step == BD_VISIBLE_RESULT;
    return false;
}
static void verifyShop(void) {
    check(!posts && !shop.failed, "unexpected provider or target failure");
    if (is("visible-dock")) {
        check(challengedAt && handedOff && stoppedAt && revoked && shop.count == 1 &&
              !browserOpen && !timing.actions, "missing Dock item did not yield to the user");
    } else if (plainSearch()) {
        check(completed && freshReviews == 1, "missing site review or completion");
        if (is("visible-browser")) check(launches == 1 && detours == 1, "default browser was not opened");
        if (is("visible-challenge"))
            check(handedOff && checksAtGate == 3 && readyCount == 2, "Ready failed to recheck the human gate");
        if (is("visible-idle-stop")) {
            check(idleCleared && revoked && clarified && shop_stopped_clean(&shop) && shop.submits == 1,
                  "idle Stop left a site or native authority available to a subsequent reference");
        } else check(shop_verified(&shop,"shoes"), "missing storefront evidence");
    } else if (stopCase() || is("visible-epoch")) {
        check(stoppedAt && stoppedAt < CleanupTick && revoked && !pendingReview &&
              shop_stopped_clean(&shop) && shop.submits == (int)is("visible-stop-result"),
              "Stop missed boundary, leaked review or allowed late input");
    } else if (is("visible-after-unverified")) {
        check(fault && priorAt > timing.revision && timing.revision && !timing.revisedSearch &&
              !completed && !pendingReview && freshReviews == 1 && shop_verified(&shop,initial),
              "uncertain initial delivery allowed a replacement");
    } else if (reviseCase()) {
        check(timing.revision && completed && freshReviews == (is("visible-mixed") ? 1 : 2),
              "missing amendment, review or completion");
        check(is("visible-after") ? shop_revised(&shop,"shoes",latest) : shop_verified(&shop,latest),
              "incomplete target evidence");
    } else {
        check(fault && !shop.submits && !completed && !pendingReview, "failed step retried or claimed success");
        check(is("visible-partial") ? !strcmp(shop.query,"sh") : !shop.query[0], "wrong partial delivery");
    }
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
    const char *custom = getenv("JOURNEY_SEED");
    unsigned seed = is("visible-voice") ? 32 : 17;
    if (custom && custom[0]) {
        char *end;
        unsigned long parsed = strtoul(custom,&end,10);
        check(!*end && parsed <= UINT_MAX, "invalid seed");
        seed = (unsigned)parsed;
    }
    const char *page = continuation() ? "https://store.example.org" :
                       is("visible-voice") ? "https://ridge.test" : scored() ? "https://north.test" :
                       is("other-site") ? "https://example.org" : "https://amazon.com";
    check(shop_init(&shop,seed,page), "invalid shop fixture");
    browserOpen = !scored() && !correction() && !session();
    if (is("other-site")) initial = "light jackets";
    if (is("replace-search")) latest = "walking shoes";
    if (session()) {
        score_begin(seed,TickMs);
        setupSession();
    } else if (scored()) {
        score_begin(seed,TickMs);
        setupScoredTrial();
    }
    else if (is("live-typed") || routeError()) expected = @"question";
    else if (correction()) expected = @"dock focused address page submit results";
    else if (intents()) expected = @"guide:Chrome question dock focused close closed guide:Notes question dock focused";
    else if (is("handoff")) expected = @"address page challenge submit results";
    else if (is("pause") || is("silence")) expected = @"address page submit results";
    else if (is("typed-wins")) expected = @"address page submit results question";
    else if (is("lost-focus")) expected = @"address changed";
    else if (is("stop-web") || is("provider-change")) expected = @"address";
    else if (is("question-resume")) expected = @"address question page submit results";
    else if (is("replace-search")) expected = @"address page submit results submit results";
    else if (is("invalid-revision")) expected = @"dock";
    else if (is("control-ready")) expected = @"bind allow frame plan bind allow frame plan review";
    else if (is("model-progress") || is("model-takeover-between")) expected = @"question dock focused question dock focused";
    else if (is("model-takeover-first")) expected = @"question question dock focused";
    else if (plannerTakeover()) expected = @"question dock focused question question dock focused";
    else if (is("paused-correction")) expected = @"dock focused address page submit results";
    else if (replacedApp()) expected = @"dock focused";
    else if (is("model-control")) expected = @"question dock focused question bind allow frame plan review";
    else if (is("model-unverified")) expected = @"question dock";
    else if (sequence()) expected = @"question dock focused question";
    else if (control()) expected = @"bind allow frame plan review";
    else if (is("stale-reply")) expected = @"question dock focused";
    else if (is("transfer")) expected = @"transfer verified";
    else if (is("stop-transfer")) expected = @"transfer";
    else if (is("other-site")) expected = @"address page submit results";
    else if (is("direct-notes")) expected = @"dock focused";
    else if (is("model-act")) expected = @"question dock focused";
    else if (is("model-superseded")) expected = @"question dock focused";
    else if (proposal()) expected = @"question";
    else if (is("stale-amend")) expected = @"address page";
    else if (is("interrupted-amend")) expected = @"address page submit results question";
    else if (is("takeover")) expected = @"address page takeover submit results";
    else check(false, "unknown trial");
    expectedMic = expectedMic || replacedApp() || is("live-typed") || is("voice") || is("voice-final") || is("mixed") || is("overlap") || is("typed-wins") ||
                  is("silence") || is("handoff") || is("stop-voice") || is("model-superseded") ||
                  is("intent-voice") || is("question-resume") || is("provider-change") || is("control-ready");
    alarm(15);
    return 1;
}

// Mouse events target the actual bar bounds from the last layout. Returning
// text requires a visible editor even when a task or the microphone is active.
static int32_t click(bool right, bool down) {
    check(flags & 1, "bar hidden");
    px = center + (right ? width * 0.5 - 16 : 0);
    py = top + 20;
    return down ? BD_DOWN : BD_UP;
}
static int32_t submit(int at, const char *text, bool spoken) {
    if (!spoken && tick < at) return click(false, tick == at - 2);
    current = @(text);
    sentAt = tick;
    score_input(tick,spoken,[current hasPrefix:@"Actually,"]);
    if (!timing.request) timing.request = tick;
    if ([current hasPrefix:@"Actually,"]) timing.revision = tick;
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
    if (early()) {
        if (lostGate) {
            stoppedAt = tick;
            return BD_STOP;
        }
        const char *partial = NULL;
        if (is("session-fast-final")) {
            // Add a word every 120 ms. The final arrives after the launch
            // click but while its delayed focus receipt is still pending.
            switch (tick) {
                case 6: partial = "Open Chrome and go to"; break;
                case 9: partial = "Open Chrome and go to Amazon"; break;
                case 12: partial = "Open Chrome and go to Amazon and"; break;
                case 15: partial = "Open Chrome and go to Amazon and find"; break;
                case 18: partial = startPhrase; break;
            }
        } else if (continuation()) {
            if (tick == PartialAt) partial = "Open Chrome and go to store.example.org";
        } else if (missingApp()) {
            if (tick == PartialAt) partial = fallbackPhrase;
        } else if (tick == PartialAt || tick == ExtendedAt) {
            partial = tick == PartialAt ? "Open Chrome and go to Amazon" : startPhrase;
        }
        if (partial) {
            check(armed && voice == Pending,"missing recognition during partial");
            speech = partial;
            if (!timing.request) timing.request = tick;
            score_mark(tick,Partial);
        }
        if (step == BD_VISIBLE_CLICK && scope == BD_VISIBLE_APP) {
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
            check(!shop.count && !posts, "partial speech escaped into browser or provider");
            if (missingApp()) {
                check(lookupAt && !timing.actions && !!missedAt == is("session-miss-before"),
                      "app lookup missed the required boundary");
                return submit(tick,fallbackPhrase,true);
            }
            if (is("session-fast-final")) check(appDue > tick && !browserOpen, "final missed pending focus");
            if (continuation()) {
                check(timing.actions == 1 && (is("session-continuation-before")
                      ? appDue > tick && !browserOpen : verifiedAt && browserOpen), "final missed focus boundary");
                return submit(tick,continuePhrase,true);
            }
            if (is("session-takeover")) {
                check(intervened && held && pausedFeedback && !timing.actions,
                      "takeover did not pause before click");
            } else check(timing.firstAction && timing.firstAction < finalTick() &&
                         timing.actions == 1,"missing early launch");
            return submit(tick,startPhrase,true);
        }
        if (continuation() && reviewedAt && tick == reviewedAt + 1) {
            stoppedAt = tick;
            return BD_STOP;
        }
        if (is("session-takeover")) {
            if (tick == ContinueAt) {
                check(held && !timing.actions && !shop.count && rearmed == 1,
                      "trailing final escaped the takeover");
                held = false;
            }
            REQUEST(ContinueAt,"Continue",false)
            return BD_TICK;
        }
    } else {
        REQUEST(6,startPhrase,false)
    }
    // Interrupt after the old field was verified, on the very poll that
    // would submit it. Exercise both directions of the modality change.
    if (opposite() && !timing.revision) {
        bool spoken = is("session-typed-voice");
        if (!amendAt && scope == BD_VISIBLE_SEARCH && step == BD_VISIBLE_RETURN) {
            check(freshReviews == 1 && !shop.submits && !strcmp(shop.query,initial),
                  "did not reach the original pre-Return boundary");
            amendAt = tick + (spoken ? 7 : 2);
            if (spoken) { onset = true; score_onset(tick); }
        }
        if (amendAt) {
            if (spoken && tick == amendAt-3) speech = "Actually, running shoes";
            REQUEST(amendAt,changePhrase,spoken)
        }
    }
    return BD_TICK;
}

static void verifySession(void) {
    check(!shop.failed && !pendingReview && !appDue && !leased, "target, grant or work leaked");
    if (settings()) {
        NSString *inputs = expectedMic ? @"VVT" : is("session-settings-same") ? @"TTTT" : @"TTT";
        check(cancelledAt == SettingsAt && sawLate && !armed && [sources isEqual:inputs],
              "missing Settings handoff boundary");
        check(resumed() ? (posts == 3 && browserOpen && timing.firstAction > ResumeAt) :
                          (posts == 2 && !browserOpen && !lastCall), "wrong outcome after Continue");
    } else if (delayed()) {
        check(posts == 1 && cancelledAt == 18 && sawLate && !replyAt, "stale planner not fenced");
        check(!shop.submits && (is("session-stale") ? browserOpen : shop_stopped_clean(&shop)),
              "old planner reached the target");
    } else if (opposite()) {
        check(approvedLabel, "missing reviewed search label");
        check(early() ? (milestone[11] >= PartialAt && milestone[11] < timing.firstAction &&
                         milestone[12] == timing.firstAction && milestone[13] == finalTick()) :
                        (!milestone[11] && !milestone[12] && !milestone[13]), "incorrect early speech timings");
        check(milestone[14] == timing.firstCheck && milestone[15] > addressedAt &&
              milestone[15] < timing.revision && milestone[16] > timing.revisedSearch &&
              milestone[16] < milestone[17] && milestone[17] == timing.results, "incorrect search timings");
        check(!posts && completed && amendAt == timing.revision && freshReviews == 2 &&
              timing.revisedSearch > timing.revision && shop_verified(&shop,latest),
              "expected one corrected submission and a new review");
        check([sources isEqual:is("session-typed-voice") ? @"TV" : @"VT"] && rotations == 1,
              "input source or voice fence missing");
    } else if (missingApp()) {
        check(!posts && missedAt && timing.firstAction > FinalAt && launches == 1 && detours == 1 &&
              completed && freshReviews == 1 && shop_verified(&shop,initial),
              "missing app did not become one reviewed browser search after final");
    } else if (continuation()) {
        check(posts == 3 && timing.actions == 2 && timing.checks == 2 && !shop.submits &&
              shop.ready && shop_stopped_clean(&shop) && reviewedAt && stoppedAt == reviewedAt + 1,
              "continuation lost a verified step or skipped Stop at review");
    } else if (is("session-takeover")) {
        check(interruptedRevision && pausedFeedback && browserOpen && !posts && !shop.count &&
              timing.firstAction > ContinueAt && timing.actions == 1 && timing.checks == 1,
              "Continue did not freshly resolve just the interrupted app");
    } else {
        check(!timing.actions && !posts && stoppedAt && stoppedAt < FinalAt &&
              timing.stopCheck == stoppedAt + 1 && shop_stopped_clean(&shop),
              "early stop did not revoke pending work");
        check(!is("session-gate") || lostGate, "missed gate race");
    }
}

// Interrupt the operator using only ordinary bar events. Trigger corrections
// from observed target progress, so every seed hits the requested boundary.
static int32_t driveShop(void) {
    if (is("visible-idle-stop") && completed) {
        if (!idleCleared) {
            check(!(flags & 512) && shop_verified(&shop,"shoes"), "Stop not issued at idle");
            idleCleared = true;
            stoppedAt = tick;
            amendAt = tick + 8;
            return BD_STOP;
        }
        // A new explicit bar interaction is allowed. The old verified site
        // and query must have been forgotten before the reference arrives.
        REQUEST(amendAt, "Go there", false)
        return BD_TICK;
    }
    if (stoppedAt || fault) return BD_TICK;
    bool spoken = is("visible-voice");
    const char *start = spoken ? "Go to ridge.test" : is("visible-browser") ?
        "Go to north.test and show me shoes" : "Open Chrome and go to north.test";
    REQUEST(6,start,spoken)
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
    if (challengedAt && tick == challengedAt+10) {
        check(handedOff && (flags & 512) && !shop.focus && !pendingReview,
              "handoff lost Stop, lacked feedback or retained focus");
        if (is("visible-dock")) {
            stoppedAt = tick;
            return BD_STOP;
        }
        ++readyCount;
        return submit(tick,"Ready",true);
    }
    if (is("visible-epoch") && scope == BD_VISIBLE_SEARCH && pendingReview) {
        epochChanged = true;
        stoppedAt = tick;
        input = "Actually, running shoes under $100";
        return BD_RETURN;
    }
    if (stopBoundary()) {
        stoppedAt = tick;
        return is("visible-stop-type") ? click(true,true) : BD_STOP;
    }
    if (!searched && appDue && !is("visible-browser")) {
        if (!amendAt) amendAt = tick+2;
        check(!browserOpen && appDue > tick, "initial search arrived after app launch");
        if (tick == amendAt) {
            searched = true;
            amendAt = 0;
            return submit(tick,"Show me shoes",spoken || is("visible-mixed"));
        }
        if (!spoken && !is("visible-mixed")) return click(false,tick+2 == amendAt);
    }
    if (!timing.revision && scope == BD_VISIBLE_SEARCH && (reviseCase() || race())) {
        bool ready = afterReturn() ? shop.submits == 1 :
                     is("visible-mixed") ? step == BD_VISIBLE_TRAVEL :
                     spoken ? step == BD_VISIBLE_RETURN : typed && step == BD_VISIBLE_TYPE;
        if (!amendAt && ready) {
            amendAt = tick + (spoken ? 6 : 2);
            if (spoken || race()) {
                onset = true;
                score_onset(tick);
            }
        }
        if (amendAt) {
            const char *amendment = "Actually, running shoes under $100";
            if (spoken && tick+3 == amendAt) speech = "Actually hidden partial";
            if (tick == amendAt) {
                if (race()) {
                    // Same poll as Return. A stale final must lose to the
                    // newer typed command, but even a partial Stop must win.
                    onset = false;
                    if (is("visible-stop-race")) {
                        stoppedAt = tick;
                        speech = "Stop";
                    } else {
                        speech = "Actually, hiking boots";
                        ++finals;
                        voice = Verified;
                    }
                }
                return submit(tick,amendment,spoken);
            }
            if (!spoken) return click(false,tick+2 == amendAt);
        }
    }
    return BD_TICK;
}

static int32_t drive(void) {
    if (expectedMic && !is("live-typed") && tick <= 2) return click(true, tick == 1);
    if (takeoverAt && held) {
        check(!postDue && !presenting, "pending planner survived takeover");
        if (is("paused-correction")) {
            REQUEST(takeoverAt+6,changePhrase,false)
        }
        if (tick == takeoverAt + 22) {
            check(pausedFeedback && (flags & 512), "no resumable task after takeover");
            if (is("paused-correction"))
                check(saved && stillPaused, "correction did not confirm that it was saved and remains paused");
            held = false;
        }
        REQUEST(takeoverAt+22,"Continue",false)
        return BD_TICK;
    }
    if (scored() || session()) {
        if (tick < CleanupTick) {
            int event = session() ? driveSession() : driveShop();
            if (stoppedAt == tick) {
                score_stop(tick);
                shop_stop(&shop);
            }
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
    } else if (correction()) {
        REQUEST(6, "Open Chrome", expectedMic)
        REQUEST(18, "Go to Amazon", expectedMic)
        REQUEST(38, "Show me shoes", is("voice") || is("voice-final") || is("overlap"))
        // In the voice case, speech starts before the page is ready. Hold
        // through several polls with no transcript, then a changing partial.
        if (is("voice") && tick == 48) onset = true;
        if (is("voice") && tick == 70) { onset = false; speech = "Actually hidden partial"; }
        REQUEST(is("voice") || is("overlap") ? 83 : 48, "Actually, running shoes under $100", expectedMic)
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
    } else if (is("paused-correction")) {
        REQUEST(6,startPhrase,false)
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
    } else if (sequence() || control()) {
        REQUEST(6, sequence() ? sequenceGoal() : "Click Export", expectedMic)
        if (is("model-stop-followup") && secondPost && tick == secondPost + 1) {
            check(presenting && posts == 2 && postDue > tick,"Stop missed the pending follow-up");
            stoppedAt = tick;
            return BD_STOP;
        }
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
    } else if (is("other-site")) {
        REQUEST(6, "Go to example.org and show me light jackets", false)
    } else if (is("direct-notes")) {
        REQUEST(6, "I need Notes up on screen", false)
    } else if (routeError() || is("model-takeover-first")) {
        REQUEST(6, "Please have Notes visible", false)
    } else if (proposal()) {
        REQUEST(6, "Please have Notes visible", false)
        // Drive the very first input poll after Blood consumes the completed
        // reply. A voice final needs no preparatory focus or mouse events.
        if (replyAt && tick == replyAt + 1) {
            check(posts == 1 && !postDue && !presenting, "model request has not completed");
            if (is("model-stop")) { stoppedAt = tick; return BD_STOP; }
            if (is("model-superseded")) return submit(tick, "Open Chrome", true);
        }
    } else if (staleAmendment()) {
        REQUEST(6, "Go to Amazon", false)
        if (is("interrupted-amend")) {
            REQUEST(18, "Show me shoes", false)
            REQUEST(72, "What is Chrome?", false)
            if (tick == 96) check(answered, "intervening question was not answered");
        }
        REQUEST(100, "Actually, Calendar", false)
    } else if (is("typed-wins")) {
        REQUEST(6, "Go to Amazon", true)
        if (tick == 14) speech = "Open No";
        REQUEST(18, "Show me shoes", false)
        REQUEST(25, "Open Notes", true) // Late final of the older phrase.
        REQUEST(70, "What is Chrome?", true)
        if (tick == 94) check(answered, "next voice request was suppressed");
    } else if (is("invalid-revision")) {
        REQUEST(6, "Open Chrome", false)
        REQUEST(14, "Go to Amazon", false)
        REQUEST(20, "Go to http://example.org", false)
        if (tick == 60) stoppedAt = tick;
        REQUEST(60, "Stop", false)
    } else {
        REQUEST(6, is("handoff") ? "Hey, open Amazon" : "Go to Amazon", expectedMic)
        REQUEST(18, "and show me shoes", expectedMic)
        if (is("silence")) {
            if (tick == 32) onset = true;
            if (tick == 48) { onset = false; voice = -6; ++silences; }
        }
        if (addressedAt && tick == addressedAt + 1) {
            if (is("stop-web")) { stoppedAt = tick; return BD_STOP; }
            if (is("provider-change")) stoppedAt = tick;
            if (is("question-resume")) {
                held = true;
                return submit(tick, "What is Chrome?", true);
            }
        }
        if (is("replace-search") && completed && !timing.revision) {
            if (!amendAt) {
                check(shop_verified(&shop,initial), "first search was not verified");
                amendAt = tick + 2;
            }
            REQUEST(amendAt, "Actually, walking shoes", false)
        }
        if (is("question-resume")) {
            if (tick == 80) { check(answered, "question during navigation was lost"); held = false; }
            REQUEST(80, "Continue", true)
        }
        if (is("pause")) {
            if (tick == 28) held = true;
            REQUEST(28, "Wait", false)
            if (tick == 80) held = false;
            REQUEST(80, "Continue", false)
        }
        if (is("takeover")) {
            if (tick == 80) {
                check(intervened && held && !shop.submits, "pending search did not pause for manual input");
                held = false;
            }
            REQUEST(80, "Continue", false)
        }
        if (is("handoff")) {
            if (tick == 80) {
                check(challengedAt && handedOff && held, "failed to wait at the human check");
                ++readyCount;
                held = false;
            }
            REQUEST(80, "Ready", true)
        }
    }
    // Let callbacks, retries and queued events run for several more seconds.
    if (!stoppedAt && tick == CleanupTick) {
        check(!control(), "never reached queued click");
        check(settings() ? !armed : (!expectedMic || armed), "incorrect mic state at cleanup");
        if (is("voice")) { speech = "Stop"; stoppedAt = tick; return BD_TICK; }
        if (expectedMic && !settings()) { stoppedAt = tick; return click(true, true); }
        check(!(flags & 512), "task remained active after completion");
    }
    if (tick == 290) {
        if (scored()) verifyShop();
        if (session()) verifySession();
        check([trace isEqual:expected], "incomplete journey");
        check(starts == (int)expectedMic && heard == expectedMic && rearmed == finals + silences,
              "incorrect microphone lifetime, Listening indicator or utterance count");
        check(!armed && !bound && !frame && !presenting && !postDue && !(flags & 512), "work or capture leaked");
        check(!is("stale-reply") || stale, "late callback not exercised");
        check(!proposal() || (posts == 1 && replyAt), "model reply was not consumed");
        if (sequence()) {
            check(replyAt && posts == sequencePosts(),
                  "missing or extra planner round");
            if (is("model-unverified")) check(fault && !secondPost, "unverified action earned progress");
            if (is("model-stop-followup")) check(stoppedAt == secondPost + 1 && replyAt < secondPost,
                                                  "read or acted on a stopped planner reply");
        }
        if (plannerTakeover() || pendingTakeover() || replacedApp() || is("paused-correction"))
            check(takeoverAt && !held && (intervened || is("replace-wait")), "missed interruption or resume");
        if (pendingTakeover())
            check(cancelledAt == takeoverAt && replyAt > takeoverAt, "pending plan did not restart");
        if (routeError()) check(posts == 1 && !timing.actions && !answered && routeNotice,
                                "planner error leaked a reply, retried or missed safe recovery guidance");
        check(!is("model-stop") || stoppedAt == replyAt + 1, "missed Stop after reply");
        check(!staleAmendment() || clarified, "no clarification for an ambiguous amendment");
        if (!scored() && !session() && completed)
            check(is("replace-search") ? shop_revised(&shop,initial,latest) :
                  shop_verified(&shop,correction() || is("paused-correction") ? latest : initial), "missing storefront evidence");
        if (scored() || session()) { score_target(&shop); score_end(tick); }
        done = true;
        return BD_QUIT;
    }
    return BD_TICK;
}

int32_t bd_poll(int32_t delay) {
    (void)delay;
    ++tick;
    check(shop_tick(&shop,tick * TickMs), "invalid shop clock");
    if (stoppedAt && (!idleCleared || tick < amendAt)) {
        check(!armed && !bound && !approved && !frame && !presenting && !postDue && !(flags & 512),
              "Stop did not cancel all work before the next poll");
        check(!transferDue && !appDue, "Stop left native work queued");
        if (!timing.stopCheck && stoppedAt < CleanupTick) {
            check(revoked && !pendingReview, "Stop left stale visible authority");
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
        printf("%s\t%s\t%d\t%s\t%s\t%s\t%s\t%s\t%s\t%d\t%d\t%d\t%d\t%s\n",
               caseID, sources.UTF8String, TickMs,
               elapsed(timing.request,timing.firstAction).UTF8String, elapsed(timing.request,timing.firstCheck).UTF8String,
               elapsed(timing.request,timing.revision).UTF8String,
               elapsed(timing.revision,timing.revisedSearch).UTF8String, elapsed(timing.revision,timing.results).UTF8String,
               elapsed(stoppedAt,timing.stopCheck).UTF8String, timing.actions, timing.checks, posts,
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

// Simulate external activity before launch or at a pending search review.
int32_t bd_intervention(int32_t enabled) {
    if (enabled && !takeoverAt &&
        ((is("model-takeover-between") && verifiedAt && tick == verifiedAt + 1) ||
         (pendingTakeover() && posts == (is("model-takeover-first") ? 1 : 2) && postDue > tick) ||
         (is("model-takeover-reply") && posts == 2 && replyAt >= secondPost && tick == replyAt + 1) ||
         (is("paused-correction") && scope == BD_VISIBLE_APP && appDue > tick) ||
         (is("replace-takeover") && tick == replacementAt))) {
        takeoverAt = tick;
        intervened = held = true;
        return 1;
    }
    if (enabled && step == BD_VISIBLE_CLICK && scope == BD_VISIBLE_APP) {
        if (is("session-takeover") && !intervened) {
            check(authorizedPartial(),"intervention missed the early app request");
            interruptedRevision = operation;
            intervened = held = true;
            score_mark(tick,Takeover);
            return 1;
        }
        if (is("session-gate") && !lostGate) {
            // Recognition changed after the loop sampled it but before
            // dispatch. The second gate check must suppress this click.
            check(authorizedPartial(),"grant was already stale before the race");
            lostGate = true;
            score_mark(tick,GateLost);
        }
    }
    if (enabled && earlyInput() && tick == 7 && !intervened) {
        intervened = held = true;
        return 1;
    }
    if (!enabled || !is("takeover") || scope != BD_VISIBLE_SEARCH || !pendingReview || intervened) return 0;
    record(@"takeover");
    intervened = held = true;
    return 1;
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
    NSString *summary = expectedMic ? @"Spoken request" : is("model-control") ? @"click Format" : @"Click Export";
    check(bound && use == 7 && [string(p,n) isEqual:summary], "unexpected consent scope or exposed speech");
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
    NSString *goal = continuation() && approved ? @"click Search" :
                     settings() && posts ? @(settingsGoal) :
                     is("model-takeover-first") ? @"Please have Notes visible" :
                     approved ? (is("model-control") ? @"click Format" : @"Click Export") :
                     sequence() ? @(sequenceGoal()) : current;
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
    if (continuation()) {
        check(tick > finalTick() && verifiedAt && tick > verifiedAt && timing.checks == (posts ? 2 : 1),
              "planner used an unconfirmed app, site or incomplete request");
        if (!approved) {
            NSString *prefix = [NSString stringWithFormat:@"Original request \"%@\"\nVerified app \"Chrome\"\n",@(continuePhrase)];
            NSString *tail = posts ? @"Verified website \"store.example.org\"\nRemaining request \"click Search\"" :
                                     @"Remaining request \"go to store.example.org and click Search\"";
            check(posts < 2 && [parts[0][@"text"] isEqual:[prefix stringByAppendingString:tail]],
                  "planner lost the verified prefix or incomplete remaining instruction");
        } else check(posts == 2 && ![parts[0][@"text"] containsString:@"store.example.org"],
                     "screen approval inherited the completed browser action");
        score_mark(tick,approved ? PlanScreen : PlanNext);
    }
    if (sequence() && posts >= 1 && !approved) {
        check(!held, "planner restarted before Continue");
        NSString *remaining = is("model-control") ? @"click Format" : @"open Calendar";
        NSString *next = [NSString stringWithFormat:@"Original request \"%@\"\nVerified app \"Notes\"\nRemaining request \"%@\"",
                          @(sequenceGoal()),remaining];
        check(verifiedAt && tick > verifiedAt && timing.checks == 1 && !approved &&
              [parts[0][@"text"] isEqual:next], "follow-up before verification or incorrect remaining clause");
        secondPost = tick;
    }
    if (is("model-control") && approved)
        check(![parts[0][@"text"] containsString:@"Notes"], "inherited privilege from a completed clause");
    check(parts.count == (approved ? 2 : 1), "incorrect image scope");
    if (approved) check([parts[1][@"image_url"] hasSuffix:posts ? @"ZGVm" : @"YWJj"], "stale image after handoff");
    record(approved ? @"plan" : @"question");
    NSString *answer = approved ? @"{\"action\":\"click\",\"x\":0.5,\"y\":0.5,\"reason\":\"Export\"}" :
             is("stale-reply") ? @"DiscardMe" : posts == 0 ? @"BrowserAnswer" : @"NotesAnswer";
    ++posts;
    if (settings() && posts > 1)
        answer = @"{\"task\":\"open\",\"target\":\"Chrome\",\"site\":\"\",\"query\":\"\"}";
    if (is("control-ready") && posts == 1) answer = @"{\"action\":\"blocked\",\"text\":\"Please finish the human check.\"}";
    if (proposal() || delayed() || is("model-takeover-first")) {
        NSString *name = is("model-invented") ? @"Calendar" : @"Notes";
        answer = [NSString stringWithFormat:@"{\"task\":\"open\",\"target\":\"%@\",\"site\":\"\",\"query\":\"\"}", name];
    }
    if (sequence() && !approved) {
        if (posts == 1 || is("model-replay"))
            answer = @"{\"task\":\"open\",\"target\":\"Notes\",\"site\":\"\",\"query\":\"\",\"more\":true}";
        else if (is("model-control"))
            answer = @"{\"task\":\"control\",\"target\":\"\",\"site\":\"\",\"query\":\"\"}";
        else answer = @"{\"task\":\"open\",\"target\":\"Calendar\",\"site\":\"\",\"query\":\"\"}";
    }
    if (continuation() && !approved)
        answer = posts == 1 ? @"{\"task\":\"navigate\",\"target\":\"store.example.org\",\"site\":\"\",\"query\":\"\",\"more\":true}" :
                              @"{\"task\":\"control\",\"target\":\"\",\"site\":\"\",\"query\":\"\"}";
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
    check(!stale && presenting, "polled a discarded reply");
    if (bedrock && is("auth") && tick >= postDue) return -403;
    return tick >= postDue ? Verified : Pending;
}
int32_t bd_http_length(void) {
    check(!stale && (!bedrock || is("mismatch")), "read stale reply, raw stream or authorization error body");
    return (int32_t)response.length;
}
int32_t bd_http_byte(int32_t i) {
    check(postDue && tick >= postDue && presenting, "early or discarded model response");
    if ((proposal() || delayed() || sequence() || is("model-takeover-first") || (settings() && posts == 3)) &&
        i + 1 == (int32_t)response.length) replyAt = tick;
    return byte(response.bytes, response.length, i);
}
void bd_http_cancel(void) {
    if ((delayed() || (settings() && posts == 2) || (pendingTakeover() && held)) && presenting) {
        check(postDue > tick && !cancelledAt,"planner was consumed or repeatedly cancelled");
        cancelledAt = tick;
        score_mark(tick,CancelPlanner);
    }
    postDue = 0;
    presenting = false;
    pendingDelta = streamBatch = nil;
}
int32_t bd_stream_length(void) {
    if (!bedrock || routeError()) return 0;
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
    if (is("other-site")) return 0;
    if (bedrock) return 6;
    return is("provider-change") && stoppedAt ? 3 : 1;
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
    // Simulate a new phrase already in progress at the instant the local
    // recognizer finishes the preceding one. The first command must survive.
    if (is("overlap") && (finals == 1 || finals == 3)) onset = true;
    leased = snapshot = NULL;
    speech = "";
    return voice = Pending;
}
int32_t bd_voice_signal(void) { return onset; }
int32_t bd_voice_level(void) { return armed ? 1 : -1; }
int32_t bd_voice_state(void) { check(armed, "polled inactive mic"); return voice; }
int32_t bd_voice_length(void) { return (int32_t)strlen(speech); }
int32_t bd_voice_byte(int32_t i) {
    if (i + 1 == bd_voice_length()) { snapshot = speech; readTick = tick; }
    return byte(speech,bd_voice_length(),i);
}
void bd_voice_cancel(void) { leased = snapshot = NULL; armed = false; voice = 0; speech = ""; }
int32_t bd_voice_supersede(void) {
    if (!session() && !is("live-typed")) return 0; // exercise hosts without rotation, too
    check(armed && voice == Pending, "rotation outside active recognition");
    ++rotations;
    leased = snapshot = NULL;
    speech = "";
    onset = false;
    return 1;
}
int32_t bd_voice_gate(int32_t mode) {
    if (!mode) { leased = NULL; return 0; }
    check(mode == 1 || mode == 2, "unrecognized voice gate operation");
    if (mode == 1) {
        if (!armed || voice != Pending || !snapshot || readTick != tick ||
            !*speech || strcmp(snapshot,speech) || lostGate) return 0;
        check(early() && tick < finalTick() && !intervened,
              "interrupted or unrelated speech acquired an app grant");
        leased = snapshot;
        gateTick = tick;
        score_mark(tick,Gate);
    }
    return gateCurrent();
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
    if (opposite() && [text hasPrefix:@"Find "]) {
        check(freshReviews == 1 && !timing.revision && [text isEqual:@"Find shoes on amazon.com"],
              "unapproved or stale search label");
        approvedLabel = true;
    }
    if (routeError() && [text hasPrefix:is("auth") ? @"Bedrock access denied" : @"The provider returned"]) routeNotice = true;
    if ((is("session-takeover") || takeoverAt) && [text hasPrefix:@"Paused"]) pausedFeedback = true;
    if (is("paused-correction") && held && timing.revision) {
        if ([text.lowercaseString containsString:@"saved"] || [text hasPrefix:@"Updated search"]) saved = true;
        if ([text.lowercaseString containsString:@"paused"]) stillPaused = true;
    }
    if (proposal() || delayed() || sequence() || is("model-takeover-first") || continuation()) {
        check(![text containsString:@"\"task\""], "raw proposal appeared on screen");
        check(![text.lowercaseString containsString:@"confirm"], "extra confirmation requested for a model action");
    }
    if (((staleAmendment() && timing.revision) || idleCleared) && [text containsString:@"Which app"]) clarified = true;
    if (challengedAt && [text isEqual:@"Your turn"]) handedOff = true;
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
