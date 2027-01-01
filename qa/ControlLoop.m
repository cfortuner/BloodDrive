// Private host for control-loop.sh. No AppKit window, Accessibility, input
// injection, system capture, account, subprocess or network code is linked.
#import "Drive.h"
#include <unistd.h>
#define BD_QA_CROSS_APP
#define BD_SCRIPTED_VOICE
#define BD_QA_VOICE_SIGNAL
#define BD_QA_OBSERVE
#define BD_QA_CLICK
#define BD_QA_FRAME
#define BD_QA_VISIBLE
#define BD_QA_TIMING
#define BD_QA_PROVIDER_EPOCH
#define BD_QA_DRAG
#define BD_QA_PROOF
#include "NewPorts.h"

enum { Busy = 1, Ready = 2, Click = 1, DoubleClick = 2, Type = 3, TickMs = 30 };
static const char *prompt, *literal;
static const char *model = "gpt-5.4-mini"; // Configured ID only. No service is linked.
static const char revision[] = "Actually, click the Edit menu.";
static const char *trial, *caseID;
static bool bedrock, planned;
static int tick, captures, posts, reviews, applied, checks, lastCheck, reviewedAt;
static int still, http, imageDue, replyDue, settle, partialAt;
static double clockMs, approvedAt, capturedAt, firstWaitAt;
static bool input, triedBind, bound, asked, consent, interrupted, rejected, elapsed;
static bool active, indicator, unverified, verified, pending, cancelled, editor;
static bool transientCheck, transientApply, disconnected, blocked, textAnswer, resumed;
static bool armed, onset, voiceStopped, late, handedOff, held, credentialEcho;
static int bindings, approvals, cleared, followup, readyAt, observations;
static bool observing, monitoring;
static int signalAt, lastObserved;
static double appliedAt;
static NSData *jpeg, *reply;
static NSString *lastURL;

// Exercise frame invalidation and pointer movement across multiple event polls.
typedef struct {
    const char *name;
    int frames, sends, approvals, effects;
} EvidenceCase;
static const EvidenceCase evidenceCases[] = {
    {"fresh-marker",        2, 2, 1, 1},
    {"fresh-auto",          2, 2, 0, 1},
    {"fresh-epoch",         1, 1, 1, 0},
    {"fresh-slow-check",    1, 1, 0, 0},
    {"fresh-no-review",     1, 1, 0, 0},
    {"fresh-stop-moving",   1, 1, 1, 0},
    {"fresh-takeover",      1, 1, 1, 0},
    {"fresh-revoke",        1, 1, 1, 0},
    {"fresh-swap-plan",     1, 1, 0, 0},
    {"fresh-swap-review",   1, 1, 1, 0},
    {"fresh-swap-motion",   1, 1, 1, 0},
    {"fresh-zero",          1, 0, 0, 0},
    {"fresh-nonfinite",     1, 0, 0, 0},
    {"fresh-display",       2, 1, 1, 1},
    {"fresh-stale",         2, 1, 1, 1},
    {"fresh-duplicate",     2, 1, 1, 1},
    {"fresh-padding",       1, 1, 0, 0},
    {"fresh-substring",     1, 1, 0, 0},
    {"fresh-repeat",        2, 2, 1, 1},
    {"fresh-cycle",         3, 3, 2, 2},
    {"fresh-no-receipt",    1, 1, 0, 0},
    {"fresh-partial-focus", 1, 1, 1, 0},
    {"fresh-thumbnail-once",  3, 3, 1, 1},
    {"fresh-thumbnail-twice", 4, 4, 1, 1},
    {"fresh-screen-answer",   1, 1, 0, 0},
    {"fresh-screen-guide",    1, 1, 0, 0},
    {"fresh-measuring",       2, 2, 1, 1},
    {"fresh-measure-timeout", 1, 1, 0, 0},
    {"fresh-measure-lost",    1, 1, 0, 0},
};
static const EvidenceCase *evidence;
static int acceptedFrame, flightAt, arrivalAt, lastMove, deliveries;
static bool invalidated, noReceipt;
static int thumbnailChanges, measureFirst, measureLast, measuring;
static bool screenReply, attributedReport, reportedState;

// A grant may include multiple apps. The model can only act on the
// current one. A reviewed switch needs a new image from the selected app.
typedef struct {
    const char *name;
    int frames, pins, autoPins, reviews, inputs;
} CrossCase;
static const CrossCase crossCases[] = {
    {"cross-switch",        2, 0, 0, 1, 1},
    {"cross-auto",          3, 1, 1, 1, 2},
    {"cross-review",        3, 1, 0, 2, 2},
    {"cross-navigate",      6, 3, 3, 2, 5},
    {"cross-deny",          0, 0, 0, 0, 0},
    {"cross-empty",         0, 0, 0, 0, 0},
    {"cross-invalid-list",  0, 0, 0, 0, 0},
    {"cross-unknown",       1, 0, 0, 0, 0},
    {"cross-self",          1, 0, 0, 0, 0},
    {"cross-name",          1, 0, 0, 0, 0},
    {"cross-stop-preview",  1, 0, 0, 0, 0},
    {"cross-stale-pin",     1, 1, 1, 0, 0},
    {"cross-wrong-focus",   1, 1, 1, 0, 1},
    {"cross-expired",       1, 1, 1, 0, 1},
    {"cross-pin-fail",      1, 1, 0, 0, 0},
    {"cross-stop",          1, 1, 1, 0, 0},
    {"cross-decline",       1, 1, 0, 1, 0},
    {"cross-limit",        64,63,63, 0, 63},
    {"cross-epoch-http",    1, 0, 0, 0, 0},
    {"cross-epoch-pin",     1, 1, 1, 0, 0},
};
static const CrossCase *cross;
static const char allowedApps[] = "1. TextEdit\n2. Notes";
static int pinCalls, autoPins, appBytes;
static bool refocused, requestedApps, jumped;

// One synthetic Tab press belongs to one proposed click. The reuse case
// proposes a different point after verification without a second Tab.
typedef struct {
    const char *name;
    int kind, offers, accepts, inputs;
} TabCase;
static const TabCase tabCases[] = {
    {"tab-once",        Click,       1, 1, 1},
    {"tab-double",      DoubleClick, 1, 1, 1},
    {"tab-reuse",       Click,       2, 1, 1},
    {"tab-decline",     Click,       1, 0, 0},
    {"tab-stale",       Click,       1, 0, 0},
    {"tab-expired",     Click,       1, 0, 0},
    {"tab-stop",        Click,       1, 0, 0},
    {"tab-stop-after",  Click,       1, 1, 0},
    {"tab-target",      Click,       1, 0, 0},
    {"single-review",   Click,       1, 1, 1},
};
static const TabCase *tab;
static int navChecks, tabOpenedAt, lastTabPoll, tabAccepts;
static bool tabDeclined;

// The provider gets just one image. Local comparison against a fresh
// post-action frame is the only evidence that can earn completion.
typedef struct {
    const char *name, *request;
    int kind, result;
} ProofCase;
static const ProofCase proofCases[] = {
    {"proof-type",        "Type Hello",          3, 1},
    {"proof-check",       "Check Notifications",20, 1},
    {"proof-uncheck",     "Uncheck Notifications",21, 1},
    {"proof-unavailable", "Type Hello",          3, 0},
    {"proof-mismatch",    "Check Notifications",20,-1},
    {"proof-swap",        "Type Hello",          3, 1},
    {"return-proof-match",      "Type “Hello” and press Return once", 3, 1},
    {"return-proof-unavailable","Type “Hello” and press Return once", 3, 0},
    {"return-proof-mismatch",   "Type “Hello” and press Return once", 3,-1},
};
static const ProofCase *proof;
static int proofCalls, confirmations, proofAt;
static bool confirmedLabel, manualField;
static bool is(const char *name) { return !strcmp(trial,name); }
static bool returnProof(void) { return !strncmp(trial,"return-proof-",13); }
static bool drag(void) {
    return is("drag-success") || is("drag-stop") || is("drag-swap") || is("drag-decline") ||
           is("drag-unsolicited") || is("drag-reversed");
}
static bool rejectDrag(void) { return is("drag-unsolicited") || is("drag-reversed"); }
static bool crossEpoch(void) { return is("cross-epoch-http") || is("cross-epoch-pin"); }
static bool thumbnail(void) { return is("fresh-thumbnail-once") || is("fresh-thumbnail-twice"); }
// Each stale decision costs one frame in addition to the usable plan
// and its post-action observation. The fixture sets the number of changes.
static int expectedChanges(void) { return evidence->frames - 2; }
static bool screenText(void) { return is("fresh-screen-guide") || is("fresh-screen-answer"); }
static bool singleNavigation(void) { return is("fresh-auto") || is("single-auto") || is("single-review") || is("single-nav-switch"); }
static NSString *clickReason(void) { return is("single-auto") ? @"Focus text field" : @"Open menu"; }
static double duration(void) { return cross ? 600000.0 : 300000.0; }
static int frameLimit(void) { return cross ? 64 : 32; }
static bool crossSwitch(void) {
    return is("cross-switch") || is("cross-unknown") || is("cross-name") || is("cross-self");
}

// All navigation verbs may attempt a pin. Tab and double-click must go
// straight to review. Each proposal is checked against its native payload.
typedef struct { const char *verb; int kind; const char *reason; } NavStep;
static const NavStep navigation[] = {
    {"move",7,"Point at the list"}, {"scrollUp",5,"See earlier items"}, {"scrollDown",6,"See later items"},
    {"key",4,"Move focus"}, {"doubleClick",2,"Select a word"},
};
static const NavStep *navStep(void) {
    return is("cross-navigate") && posts >= 1 && posts <= (int)(sizeof navigation / sizeof *navigation)
           ? &navigation[posts-1] : NULL;
}
static void check(bool ok, const char *reason) {
    if (ok) return;
    fprintf(stderr, "control [%s, tick %d, %d images / %d posts / %d reviews / %d applied]: %s\n",
        caseID, tick, captures, posts, reviews, applied, reason);
    exit(1);
}

static int32_t byteAt(const void *bytes, NSUInteger length, int32_t i) {
    check(i >= 0 && (NSUInteger)i < length, "out-of-range byte read");
    return ((const uint8_t *)bytes)[i];
}
static bool equals(const uint8_t *p, uint64_t n, const char *expected) {
    return n == strlen(expected) && (!n || (p && !memcmp(p,expected,n)));
}
static bool plainText(void) { return is("default-text") || is("after-denial"); }
static bool interruptedType(void) { return is("partial-stop") || is("partial-stale"); }
static bool partial(void) { return is("partial") || interruptedType(); }
static bool completeTask(void) { return is("success") || is("partial") || is("single-auto"); }
static bool unsupported(void) {
    return is("no-provider") || is("text-gateway") || is("missing-model") || is("unknown-model");
}
static bool denied(void) {
    return unsupported() || is("no-access") || is("deny-capture") || is("after-denial") || is("cross-deny");
}
static bool invalid(void) { return is("invalid") || is("unsupplied"); }
static bool stale(void) { return is("stale-capture") || is("stale-review") || is("partial-stale") || is("stale-done"); }
static bool unchanged(void) { return is("unchanged") || is("unchanged-done"); }
static bool retry(void) { return is("loading") || is("loading-limit") || is("loading-stop"); }
static bool voice(void) { return is("voice-stop") || is("voice-revise"); }
static bool replaceClick(void) { return is("steer-review") || is("voice-revise") || is("takeover-review"); }
static bool restart(void) { return is("human-ready") || replaceClick(); }
static bool timing(void) {
    return is("settle-fast") || is("settle-burst") || is("settle-busy") || is("settle-unknown");
}
static bool oneAction(void) {
    return timing() || unchanged() || is("transient") || interruptedType() || retry() || restart();
}
static bool pendingSignal(void) { return is("focus-http") || is("takeover-http"); }
static bool approvedSignal(void) { return is("focus-review") || is("takeover-review"); }
static bool lateCallback(void) { return is("late-http") || is("late-image") || pendingSignal() || is("cross-epoch-http"); }
static bool stopCase(void) {
    return is("stop-http") || is("stop-review") || is("partial-stop") || is("loading-stop") ||
           voice() || is("blocked") || is("credentials") || is("late-http") || is("late-image") || is("takeover-http");
}
static int extraFrames(void) {
    // A stalled view is bounded by elapsed time. Its observation count
    // depends on the scheduler and is verified separately in verifySingle.
    if (is("loading-limit")) return observations;
    return is("loading") || restart();
}

static void verifyCross(void) {
    check(requestedApps == consent, "approved app list was not read after consent");
    check(captures == cross->frames && posts == captures, "incorrect cross-app frame count");
    check(pinCalls == cross->pins && autoPins == cross->autoPins, "incorrect automatic navigation decision");
    check(reviews == cross->reviews && applied == cross->inputs, "incorrect cross-app reviews or inputs");
    check(unverified == (is("cross-auto") || is("cross-review") || is("cross-navigate") || is("cross-switch")), "incorrect cross-app verification status");
    check(invalidated == (is("cross-stale-pin") || crossEpoch()), "missing or unexpected frame/provider swap");
    check(rejected == (is("cross-wrong-focus") || is("cross-pin-fail")), "safety check skipped");
    check(interrupted == (is("cross-stop") || is("cross-stop-preview")) && refocused == is("cross-auto"), "missing Stop or refocus");
    check(jumped == (is("cross-expired") || is("cross-review")), "missing cross-app clock test");
    if (crossEpoch()) {
        check(invalidated && cleared == 1 && late == is("cross-epoch-http"),
              "provider change missed a pending request or navigation pin");
    }
}

static void verifySingle(void) {
    int sent = completeTask() ? 3 : is("limit") ? frameLimit() : oneAction() ? 2+extraFrames() : 1;
    int count = denied() || is("restricted") ? 0 : sent;
    check(captures == count && posts == count - (int)(is("stale-capture") || is("late-image")), "incorrect screenshot / request count");
    int actions = completeTask() ? 2 : is("limit") ? frameLimit()-1 : oneAction() ? 1 : 0;
    int expectedReviews = actions-autoPins;
    if (is("decline") || is("stale-review") || is("stop-review") || is("expired") ||
        is("stale-approval") || is("lost-provider") || replaceClick() ||
        is("voice-stop") || interruptedType() || approvedSignal()) ++expectedReviews;
    check(reviews == expectedReviews && applied == actions, "incorrect approvals or actions");
    check(unverified == (completeTask() || timing() || is("transient") || restart() || is("loading")), "incorrect verification status");
    check(blocked == is("blocked"), "missing or false blocked response");
    check(rejected == (stale() || is("restricted")), "unsafe target not rejected");
    check(transientCheck == is("transient") && transientApply == is("transient"), "missing focus retries");
    check(interrupted == stopCase(), "Stop not exercised");
    check((partialAt != 0) == partial() && resumed == is("partial"), "incorrect handling of partial typing");
    if (is("stop-http") || lateCallback()) check(cancelled, "pending request was not cancelled");
    if (pendingSignal() || approvedSignal()) check(signalAt && cleared == 1+restart(), "missed safety signal");
    check(late == lateCallback(), "late callback not exercised");
    check(!armed && onset == voice() && voiceStopped == onset, "Stop did not end voice capture");
    check(handedOff == (is("human-ready") || is("credentials")) && !credentialEcho, "unsafe or missing handoff");
    if (restart()) check(held && readyAt && bindings == 2 && approvals == 2 && cleared == 2,
                         "resume must discard the old action and obtain fresh approval");
    if (is("loading-limit")) {
        double stalled = capturedAt - firstWaitAt;
        check(firstWaitAt > appliedAt && stalled >= 30000 && stalled < 33500 &&
              captures < frameLimit(), "stalled view ignored the elapsed-time guard");
    } else if (retry()) check(observations == extraFrames(), "incorrect loading retry budget");
    check(elapsed == (is("stale-plan") || is("expired") || is("stale-approval")), "deadline not exercised");
}

static void verifyTab(void) {
    check(reviews == tab->offers && tabAccepts == tab->accepts, "incorrect number of Tab prompts or approvals");
    check(applied == tab->inputs && captures == applied+1 && posts == captures, "incorrect click or verification count");
    check(unverified == (applied && !is("tab-reuse")), "incorrect Tab verification status");
    check(tabDeclined == (is("tab-decline") || is("tab-reuse")), "missing or unexpected click rejection");
    check(interrupted == (is("tab-stop") || is("tab-stop-after")), "Stop did not preempt the click");
    check(elapsed == (is("tab-stale") || is("tab-expired")), "review deadline not exercised");
    check(rejected == is("tab-target"), "missing or unexpected target mismatch");
}

static void verify(void) {
    check(editor && input && triedBind == (!unsupported() && !is("default-text")), "incorrect focus, submission or target binding");
    check(asked == (triedBind && !is("no-access")) && consent == (!denied() && !plainText()), "incorrect sharing decision");
    check(disconnected == is("lost-provider"), "provider change not exercised");
    if (plainText()) {
        check(posts == 1 && textAnswer && !captures && !checks && !reviews && !applied, "expected only a text reply");
    } else if (returnProof()) {
        bool matched = proof->result == 1;
        check(proofCalls == 1 && !confirmations && !confirmedLabel && manualField != matched &&
              unverified == matched, "field check incorrectly confirmed the overall task or lost the handoff");
        check(captures == 2+matched && posts == captures && reviews == 1+matched &&
              applied == reviews && cleared == 1, "Return lacked independent review or fresh post-action evidence");
    } else if (proof) {
        bool confirmed = proof->result == 1 && !is("proof-swap");
        check(proofCalls == 1 && confirmations == confirmed && confirmedLabel == confirmed &&
              unverified != confirmed, "completion did not match independent target evidence");
        check(captures == 2 && posts == 1 && reviews == 1 && applied == 1 && cleared == 1 &&
              invalidated == is("proof-swap"),
              "expected one reviewed operation followed by fresh evidence");
    } else if (drag()) {
        bool delivered = is("drag-success");
        check(reviews == !rejectDrag() && !autoPins && !pinCalls && cleared == 1 &&
              tabAccepts == (delivered || is("drag-stop")), "incorrect drag review");
        check(applied == delivered && captures == 1+delivered && posts == captures && unverified == delivered,
              "unexpected drag effect or verification");
        check(interrupted == is("drag-stop") && invalidated == is("drag-swap") &&
              tabDeclined == is("drag-decline"), "missed drag interruption");
    } else if (cross) verifyCross();
    else if (evidence) {
        check(captures == evidence->frames && posts == evidence->sends, "wrong frame count or stale upload");
        check(reviews == evidence->approvals && applied == evidence->effects,
              "incorrect review or dispatch count");
        check(unverified == (is("fresh-marker") || is("fresh-auto") || thumbnail() || is("fresh-measuring")) &&
              noReceipt == is("fresh-no-receipt"),
              "missing handoff or false completion");
        check(screenReply == screenText(), "missing or unexpected screen answer");
        check(attributedReport == is("fresh-marker") && reportedState == is("fresh-marker") &&
              !confirmations, "visual report was discarded, misattributed or promoted to a native result");
        if (thumbnail())
            check(thumbnailChanges == expectedChanges() && observations == thumbnailChanges,
                  "did not recapture exactly once per stale plan");
        if (is("fresh-measuring")) check(measuring == 2 && reviewedAt > measureLast, "review did not wait for measurement");
        if (is("fresh-measure-timeout")) {
            int wait = (measureLast - measureFirst) * TickMs;
            check(measuring > 1 && wait >= 500 && wait < 500 + TickMs, "unbounded or premature measurement timeout");
        }
        if (is("fresh-measure-lost")) check(measuring == 1, "unknown measurement was ignored or retried");
        check(autoPins == is("fresh-auto"), "incorrect pin decision");
        check(interrupted == (is("fresh-stop-moving") || is("fresh-takeover")) && !!signalAt == is("fresh-takeover"), "missing interruption");
        check(invalidated == (is("fresh-swap-plan") || is("fresh-swap-review") || is("fresh-swap-motion") ||
                              is("fresh-zero") || is("fresh-nonfinite") || is("fresh-display") ||
                              is("fresh-stale") || is("fresh-duplicate") || is("fresh-revoke") ||
                              is("fresh-partial-focus") || is("fresh-epoch") || is("fresh-slow-check") ||
                              is("fresh-no-review")), "missing invalidation");
        check(cleared == 1, "approval outlived control");
    } else {
        check(navChecks == (consent ? approvals : 0), "incorrect single-app navigation grant count");
        check(pinCalls == (is("single-auto") || is("single-review")) && autoPins == is("single-auto"),
              "incorrect single-app navigation decision");
        if (tab) verifyTab(); else verifySingle();
    }
    check(!captures || indicator, "missing active-session stop control");
    check(deliveries == applied, "incorrect dispatch count");
    check(!active && !bound && !pending && !acceptedFrame && !still && !http, "session or operation remained active");
    verified = true;
}

int32_t bd_open(void) {
    caseID = getenv("CASE");
    check(caseID != NULL, "missing test case");
    bedrock = !strncmp(caseID,"bedrock-",8);
    trial = bedrock ? caseID + 8 : caseID;
    if (bedrock) model = "global.openai.gpt-6.1-terra";
    for (size_t i = 0; i < sizeof evidenceCases / sizeof *evidenceCases; ++i) {
        if (is(evidenceCases[i].name)) evidence = &evidenceCases[i];
    }
    check(evidence || strncmp(trial,"fresh-",6), "unknown evidence fixture");
    for (size_t i = 0; i < sizeof crossCases / sizeof *crossCases; ++i) {
        if (is(crossCases[i].name)) cross = &crossCases[i];
    }
    for (size_t i = 0; i < sizeof tabCases / sizeof *tabCases; ++i) {
        if (is(tabCases[i].name)) tab = &tabCases[i];
    }
    for (size_t i = 0; i < sizeof proofCases / sizeof *proofCases; ++i)
        if (is(proofCases[i].name)) proof = &proofCases[i];
    check(proof || (strncmp(trial,"proof-",6) && !returnProof()), "unknown proof fixture");
    check(drag() || strncmp(trial,"drag-",5), "unknown drag fixture");
    check(cross || strncmp(trial,"cross-",6), "unknown cross-app fixture");
    check(tab || strncmp(trial,"tab-",4), "unknown Tab fixture");
    // Native typing splits text longer than 16 UTF-16 code units.
    literal = partial() ? "Hello, BloodDrive!" : "Hello";
    prompt = partial() ? "Open the menu and enter Hello, BloodDrive!" : "Open the menu and enter Hello.";
    if (evidence) prompt = "Click the menu.";
    if (is("fresh-substring")) prompt = "Enter Hello World.";
    if (is("default-text")) prompt = "What season is it?";
    if (restart() || retry() || timing() || is("voice-stop")) prompt = "Click the menu.";
    if (tab) prompt = tab->kind == DoubleClick ? "Double-click the menu." : "Click the menu.";
    if (is("single-auto")) prompt = "Click the text field and enter Hello.";
    if (cross) prompt = "In app one, open the menu and enter Hello.";
    if (crossSwitch()) prompt = "Switch to the second app.";
    if (is("cross-navigate")) prompt = "In app one, point at the list, scroll up and down, press Tab and select a word.";
    if (drag()) prompt = is("drag-unsolicited") ? "Click the menu" : "Drag the slider to the right";
    if (proof) prompt = proof->request;
    alarm(15);
    return 1;
}
int32_t bd_poll(int32_t delay) {
    (void)delay;
    if (crossEpoch() && invalidated)
        check(!bound && !pending && !acceptedFrame && !still && !http && !monitoring && !active,
              "cross-app authority survived a provider change");
    if (!bound) check(!observing && !monitoring && !tabOpenedAt, "observer or pending review outlived the grant");
    if (signalAt && !readyAt) check(!bound && !http && !pending, "safety signal did not immediately cancel in-flight work");
    if (onset && !held) check(!bound && !pending && !http, "speech onset did not revoke an approval");
    clockMs += TickMs;
    check(++tick < duration()/TickMs + 128, "control task failed to settle");
    if (tick == 1) return BD_FOCUS;
    if (tick == 2) return BD_RETURN;
    // Same provider ID and model, different connection. The swap must
    // cancel both an outstanding reply and an already pinned action.
    if ((is("cross-epoch-http") && http == Busy) || (is("cross-epoch-pin") && pending))
        invalidated = true;
    if (voice() && bound && !armed && !voiceStopped) return BD_DICTATE;
    if (asked && is("after-denial") && !followup) {
        check(asked && !consent && !bound && !posts && !captures, "declined control task remained active");
        prompt = "What season is it?";
        followup = tick;
        return BD_FOCUS;
    }
    if (tick == followup+1 && is("after-denial")) return BD_RETURN;
    // Focus and spend longer drafting than the approved dispatch delay.
    // The old click must never be applied, even on resumption.
    if (is("steer-review") && pending && !followup) { followup = tick; return BD_FOCUS; }
    if (is("steer-review") && followup && tick == followup+12) { held = true; return BD_RETURN; }
    if (is("human-ready") && handedOff && !held) { followup = tick; held = true; }
    if (is("takeover-review") && signalAt && !held) { followup = tick; held = true; }
    if (restart() && held && tick == followup+35) {
        check(!bound && !pending && !still && !http && !applied && captures == 1 && cleared == 1,
              "old grant, capture or input survived the handoff");
        readyAt = tick;
        return BD_FOCUS;
    }
    if (readyAt && !voice() && tick == readyAt+1) return BD_RETURN;
    // Age the still or expire the whole grant while Tab is pending.
    if (tabOpenedAt && !elapsed && (is("tab-stale") || is("tab-expired"))) {
        double deadline = is("tab-stale") ? capturedAt + 30000.0 : approvedAt + duration();
        clockMs += deadline - bd_now();
        elapsed = true;
    }
    // Continue beyond the ordinary five-minute limit or expire before the
    // next observation. Near expiry, even a fresh frame has <30 s to act.
    if (applied && !jumped && (is("cross-expired") || is("cross-review"))) {
        clockMs += approvedAt + (is("cross-expired") ? duration() : duration()-29000.0) - bd_now();
        jumped = true;
    }
    if (still == Busy && tick >= imageDue) still = Ready;
    if (is("quit-http") && http == Busy) {
        check(bound && observing && monitoring && posts == 1, "quit did not interrupt active observation");
        return BD_QUIT;
    }
    // A hostile late completion remains readable. The stopped loop must
    // never poll it, dispatch an input or acquire another screenshot.
    if (cancelled && lateCallback() && tick >= (is("late-image") ? imageDue : replyDue)) late = true;
    if (http == Busy && tick >= replyDue) {
        if (is("stale-plan")) {
            clockMs += capturedAt + 30030.0 - bd_now();
            elapsed = true;
        }
        http = Ready;
    }
    if (!interrupted && (((is("stop-http") || is("late-http")) && http == Busy) ||
                         (is("takeover-http") && late && tick == signalAt+25) ||
                         (is("late-image") && still == Busy) ||
                         (is("loading-stop") && posts == 2 && !http) ||
                         (is("voice-revise") && unverified) ||
                         (is("blocked") && blocked) || (is("credentials") && handedOff) ||
                         (is("cross-stop-preview") && posts == 1 && !http) ||
                         (is("cross-stop") && pending) ||
                         (is("tab-stop") && tabOpenedAt) ||
                         (is("tab-stop-after") && pending) ||
                         (is("partial-stop") && partialAt) ||
                         (is("fresh-stop-moving") && flightAt) ||
                         (is("drag-stop") && flightAt) ||
                         (is("fresh-takeover") && signalAt && tick == signalAt+10) ||
                         (is("stop-review") && pending))) {
        interrupted = true;
        return BD_STOP;
    }
    // A completed task must stay idle long enough to catch an accidental retry.
    if (tick > 2 && !bound && !still && !http && !active) {
        if (++settle == 100) { verify(); return BD_QUIT; }
    } else settle = 0;
    return BD_TICK;
}
void bd_shutdown(void) {
    check(!observing && !monitoring && !tabOpenedAt, "observer or pending review survived shutdown");
    if (is("quit-http")) {
        check(cancelled && cleared == 1 && !bound && !http && !reviews && !applied, "quit left a task in flight");
    } else check(verified, "event loop exited before verification");
    printf("PASS  Control %s tick=%d captures=%d posts=%d reviews=%d applied=%d\n",
           caseID,tick,captures,posts,reviews,applied);
}

int32_t bd_provider_epoch(void) {
    if (trial && crossEpoch() && invalidated) return 2;
    if (trial && is("fresh-epoch") && arrivalAt) { invalidated = true; return 2; }
    return 1;
}
int32_t bd_visible(int32_t kind, int32_t target, int32_t revisionID,
                   const uint8_t *text, uint64_t n, double expires) {
    (void)target; (void)revisionID; (void)text; (void)n; (void)expires;
    check(kind == BD_VISIBLE_RESET || kind == BD_VISIBLE_HOLD, "unexpected launch or browser action");
    return 0;
}
void bd_timing(int32_t event) {
    if (event == 4) ++deliveries;
    if (event == 5)
        check(proof && !returnProof() && !is("proof-swap") && proof->result == 1 && proofCalls == 1 && ++confirmations == 1,
              "screen claim was counted as verified without local proof");
}
int32_t bd_control_proof(int32_t kind, const uint8_t *p, uint64_t n) {
    check(proof && ++proofCalls == 1 && bound && consent && !pending && !http &&
          acceptedFrame == 2 && capturedAt > appliedAt && posts == 1+returnProof() && applied == 1 &&
          tick > imageDue && lastObserved == tick && lastCheck == tick,
          "proof read without a fresh post-action observation");
    check(kind == proof->kind && equals(p,n,kind == Type ? "Hello" : "Notifications"),
          "proof checked the wrong action or literal");
    proofAt = tick;
    return proof->result;
}
int32_t bd_capture_window(double after, double expires) {
    check(bound && consent && !interrupted, "capture window outside approved task");
    check(after == (applied ? appliedAt : approvedAt) && expires == approvedAt + duration(),
          "grant or post-effect cutoff changed");
    if (is("fresh-revoke") && flightAt) { invalidated = true; return -1; }
    return 1;
}

double bd_frame(int32_t field) {
    check(acceptedFrame && bound && consent, "invalid sample reference");
    const double metadata[] = {acceptedFrame, capturedAt, 123, 32, 20, 0, 0, 32, 20, -1024, -640, 1024, 640, 2};
    check(field >= 0 && (size_t)field < sizeof metadata / sizeof *metadata, "invalid frame field");
    if ((is("proof-swap") && proofCalls) ||
        (is("drag-swap") && tabOpenedAt && tick > tabOpenedAt) ||
        (is("fresh-swap-plan") && posts && tick >= replyDue) ||
        ((is("fresh-swap-review") || is("cross-stale-pin")) && pending) || (is("fresh-swap-motion") && arrivalAt)) {
        invalidated = true;
        if (field == BD_FRAME_ID) return acceptedFrame + 1;
    }
    if (is("fresh-zero") && field == BD_FRAME_ID) { invalidated = true; return 0; }
    if (is("fresh-nonfinite") && field == BD_FRAME_ACQUIRED_MS) { invalidated = true; return NAN; }
    if (is("fresh-display") && applied && field == BD_FRAME_DISPLAY) { invalidated = true; return 124; }
    if (is("fresh-stale") && applied && field == BD_FRAME_ACQUIRED_MS) {
        invalidated = true;
        return appliedAt;
    }
    if (is("fresh-duplicate") && applied && field == BD_FRAME_ID) {
        invalidated = true;
        return 1;
    }
    if (is("fresh-padding")) {
        if (field == BD_FRAME_CONTENT_X) return 4;
        if (field == BD_FRAME_CONTENT_WIDTH) return 24;
    }
    return metadata[field];
}

int32_t bd_control_bind(void) {
    check(planned && input && !is("default-text") && !bound, "invalid binding target");
    if (restart() && readyAt) {
        check(bindings == 1 && !consent && captures == 1 && posts == 1 && !applied, "reused control authorization");
    } else check(!triedBind && !asked && !captures && !posts, "invalid binding order");
    ++bindings;
    triedBind = true;
    if (is("no-access")) return -2;
    bound = true;
    return 1;
}
int32_t bd_confirm(int32_t use, const uint8_t *p, uint64_t n) {
    check(input && approvals+1 == bindings && captures == approvals && posts == approvals, "incorrect consent timing");
    ++approvals;
    check(equals(p,n,prompt), "approval must identify the current typed or spoken goal");
    check(use == (cross ? 11 : 7) && bound, "missing separate approval for the bound Control target");
    asked = true;
    approvedAt = bd_now();
    consent = !denied();
    return consent;
}
int32_t bd_control_enable_navigation(void) {
    check(!cross && bound && consent && navChecks+1 == approvals && posts == navChecks,
          "navigation enabled outside initial single-app consent");
    ++navChecks;
    return singleNavigation();
}
static const char *appList(void) {
    check(cross && bound && consent && !rejected, "read app list outside authorized cross-app task");
    if (is("cross-empty")) return "";
    if (is("cross-invalid-list")) return "1. TextEdit\n1. Notes";
    return allowedApps;
}
int32_t bd_apps_length(void) {
    requestedApps = true;
    return (int32_t)strlen(appList());
}
int32_t bd_apps_byte(int32_t i) {
    const char *list = appList();
    ++appBytes;
    return byteAt(list,strlen(list),i);
}

// Signal for one tick during inference or just after review. The ordinary
// full target check remains valid, so it cannot mask a missed poll.
static bool injectSignal(const char *inference, const char *review) {
    if (signalAt) return false;
    if ((is(inference) && http == Busy && tick == replyDue-2) ||
        (is(review) && pending && tick == reviewedAt+1)) {
        signalAt = tick;
        return true;
    }
    return false;
}
int32_t bd_control_focus(void) {
    check(bound && consent, "focus poll outside approved control");
    if (injectSignal("focus-http","focus-review")) return -1;
    return is("settle-unknown") ? 0 : 1;
}
int32_t bd_intervention(int32_t enabled) {
    // Pilot can passively watch for user takeover before it even offers
    // the grant. This does not authorize observation or physical effects.
    monitoring = enabled != 0 && bound && consent;
    if (!monitoring) return 0;
    if (is("fresh-takeover") && arrivalAt) { signalAt = tick; return 1; }
    return injectSignal("takeover-http","takeover-review");
}
int32_t bd_observe(int32_t enabled) {
    if (enabled == 2) {
        check(bound && consent && observing && lastObserved == tick, "measurement outside a live grant");
        if ((is("fresh-measuring") && measuring < 2) || is("fresh-measure-timeout") || is("fresh-measure-lost")) {
            check(posts == 1 && !http && !reviews && !applied && tick > measureLast,
                  "unexpected action or repeated measurement without a poll");
            if (!measuring++) measureFirst = tick;
            measureLast = tick;
            return is("fresh-measure-lost") ? 0 : -1;
        }
        return 1;
    }
    observing = enabled != 0;
    if (!observing) { lastObserved = 0; return 0; }
    check(bound && consent, "observation outside approved control");
    if (timing() && lastObserved) check(tick <= lastObserved+1, "missed an approved observation tick");
    lastObserved = tick;
    if (thumbnail()) {
        // Change the local observation while an earlier screenshot is at
        // the model. The next screenshot must count against the same grant.
        if (http == Busy && posts > thumbnailChanges && thumbnailChanges < expectedChanges())
            ++thumbnailChanges;
        return 1 + thumbnailChanges;
    }
    // The unchanged-done fixture changes its thumbnail and then returns
    // the original JPEG. Only a fresh verification image can prove progress.
    if (is("unchanged")) return 1;
    if (is("settle-fast") || is("unchanged-done")) return 1 + applied;
    if (is("settle-busy") || is("settle-burst")) {
        if (!applied) return 1;
        // A 10 fps stream, sampled by the controller every 30 ms.
        int frames = (int)((bd_now()-appliedAt)/100.0);
        return 1 + (is("settle-burst") && frames > 3 ? 3 : frames);
    }
    return 0;
}

int32_t bd_control_check(void) {
    check(bound, "checking a discarded target");
    lastCheck = tick;
    ++checks;
    if (is("fresh-slow-check") && posts && tick > replyDue) {
        invalidated = true;
        clockMs += capturedAt + 30000.0 - bd_now();
    }
    if (is("stale-done") && posts && tick >= replyDue) { rejected = true; return -3; }
    if (applied == 1 && captures == 1) {
        if (is("cross-wrong-focus")) { rejected = true; return -3; }
        if (is("cross-auto") && !refocused) { refocused = true; return -6; }
    }
    if (is("restricted")) { rejected = true; return -4; }
    if (is("transient") && !transientCheck) { transientCheck = true; return -6; }
    if (is("stale-capture") && captures) {
        rejected = true;
        return -3;
    }
    return 1;
}
void bd_control_clear(void) {
    if (bound) ++cleared;
    if (restart() && bindings == 1) consent = false;
    bound = pending = false;
}

static double clickX(void) {
    if (thumbnail() && posts == 2) return 0.75;
    if (is("fresh-cycle") && posts == 2) return 0.75;
    if (replaceClick() && approvals == 2) return 0.75;
    if (is("tab-reuse") && posts == 2) return 0.75;
    return is("limit") || is("cross-limit") ? (double)posts/frameLimit() : 0.5;
}
static bool typing(void) {
    if (proof) return proof->kind == Type && posts == 1;
    return posts == 2 && (is("cross-auto") || is("cross-review") || completeTask() || interruptedType());
}
static void validate(int32_t kind, double x, double y, const uint8_t *p, uint64_t n) {
    check(consent && bound && acceptedFrame == captures && !interrupted && !rejected && !elapsed && !invalid() && !disconnected,
          "action after cancellation or invalid plan");
    check(bd_now() - approvedAt < duration() && bd_now() - capturedAt < 30000, "action outlived approval or image");
    if (thumbnail()) check(posts == thumbnailChanges+1 && thumbnailChanges == expectedChanges(), "stale plan offered for review");
    check(captures == posts && posts == applied+approvals+(thumbnail() ? observations : 0) &&
          posts < frameLimit(), "action without a fresh decision");
    const NavStep *step = navStep();
    if (is("cross-switch")) {
        check(kind == 15 && x == 0 && y == 0 && equals(p,n,"2"), "incorrect approved switch");
    } else if (returnProof() && posts == 2) {
        check(kind == 4 && equals(p,n,"return") && proofCalls == 1 && proof->result == 1 &&
              (pending || proofAt == tick), "Return offered without fresh proof of the exact field value");
    } else if (step) {
        check(kind == step->kind, "incorrect navigation action");
        if (kind == 4) check(equals(p,n,"tab"), "wrong key press");
        else check(!n && x == 0.5 && y == 0.5, "wrong navigation point");
    } else if (typing()) check(kind == Type && equals(p,n,literal), "wrong literal keyboard action");
    else check(kind == (tab ? tab->kind : Click) && !n && x == clickX() && y == 0.5, "wrong click type or location");
}
int32_t bd_control_navigate(int32_t kind, double x, double y) {
    validate(kind,x,y,NULL,0);
    check(singleNavigation() && navChecks == 1 && !cross && !pinCalls && !pending && lastCheck == tick,
          "single-app navigation without a current grant and target");
    check(kind == Click && posts == 1, "unsafe or repeated single-app navigation");
    ++pinCalls;
    if (is("single-review")) return 0;
    ++autoPins;
    reviewedAt = tick;
    pending = true;
    return 1;
}
static int32_t review(void) {
    int abandoned = replaceClick() && approvals == 2;
    check(!pending && reviews + autoPins == applied+abandoned && lastCheck == tick, "duplicate review or missing target check");
    if (cross) check(pinCalls == (is("cross-switch") ? 0 : navStep() ? 3 : 1), "manual review before navigation safety decision");
    ++reviews;
    reviewedAt = tick;
    if (is("decline") || is("cross-decline")) return 0;
    pending = true;
    if (is("expired") || is("stale-approval")) {
        double deadline = is("expired") ? approvedAt + duration() : capturedAt + 30030.0;
        clockMs += deadline - bd_now();
        elapsed = true;
    }
    return 1;
}
int32_t bd_click_review(int32_t kind, double x, double y) {
    if (!kind) { tabOpenedAt = 0; return 0; }
    check(!drag(), "drag was replaced by a click");
    check(kind == Click || kind == DoubleClick, "non-click offered for Tab approval");
    if (is("fresh-no-review")) { invalidated = true; return -10; }
    validate(kind,x,y,NULL,0);
    if (!tab) return review();
    check(!pending && tick > lastTabPoll, "duplicate or synchronous Tab poll");
    lastTabPoll = tick;
    if (!tabOpenedAt) {
        check(lastCheck == tick && reviews == applied && reviews < tab->offers, "stale or repeated Tab prompt");
        if (is("single-review")) check(pinCalls == 1 && !autoPins, "missing navigation fallback");
        ++reviews;
        tabOpenedAt = tick;
    }
    if (tick < tabOpenedAt+3) return 2;
    tabOpenedAt = 0;
    if (is("tab-target")) { rejected = true; return -3; }
    if (is("tab-decline") || (is("tab-reuse") && applied)) { tabDeclined = true; return 0; }
    check(!tabAccepts, "reused Tab approval");
    ++tabAccepts;
    reviewedAt = tick;
    pending = true;
    return 1;
}
static void validateDrag(double x, double y, double endX, double endY, double expires) {
    check(drag() && !rejectDrag() && bound && consent && !invalidated && !interrupted &&
          !applied && acceptedFrame == 1 && captures == 1 && posts == 1 &&
          expires == fmin(capturedAt + 30000.0, approvedAt + duration()) && bd_now() < expires,
          "drag without an approved current frame");
    check(x == 0.25 && y == 0.5 && endX == 0.75 && endY == 0.5,
          "drag endpoints differ from reviewed points");
}
int32_t bd_drag_review(double x, double y, double endX, double endY, double expires) {
    validateDrag(x,y,endX,endY,expires);
    check(!pending && tick > lastTabPoll, "duplicate drag review poll");
    lastTabPoll = tick;
    if (!tabOpenedAt) {
        check(lastCheck == tick && ++reviews == 1, "drag review missing target check");
        tabOpenedAt = tick;
    }
    if (tick < tabOpenedAt + 3) return 2;
    tabOpenedAt = 0;
    if (is("drag-decline")) { tabDeclined = true; return 0; }
    ++tabAccepts;
    reviewedAt = tick;
    pending = true;
    return 1;
}
int32_t bd_drag_apply(double x, double y, double endX, double endY, double expires) {
    validateDrag(x,y,endX,endY,expires);
    check(pending && tabAccepts == 1 && tick > lastMove && (tick-reviewedAt)*TickMs >= 150,
          "drag bypassed review, grace period or Stop poll");
    lastMove = tick;
    if (!flightAt) { flightAt = tick; return 2; }
    if (tick < flightAt+3) return 2;
    pending = false;
    appliedAt = bd_now();
    ++applied;
    return 1;
}
int32_t bd_control_auto_pin(int32_t kind, double x, double y, const uint8_t *p, uint64_t n) {
    validate(kind,x,y,p,n);
    check(cross && !pending && pinCalls == posts-1 && lastCheck == tick, "repeated or stale automatic navigation");
    check(kind == Click || (kind >= 5 && kind <= 7), "unsafe automatic navigation");
    ++pinCalls;
    if (is("cross-pin-fail")) { rejected = true; return -4; }
    if (is("cross-review") || is("cross-decline")) return 0;
    ++autoPins;
    reviewedAt = tick;
    pending = true;
    return 1;
}
int32_t bd_review(int32_t kind, double x, double y, const uint8_t *p, uint64_t n,
                  const uint8_t *reason, uint64_t rn) {
    check(!tab && (kind == Type || kind == 4 || (kind == 15 && is("cross-switch"))), "click or invalid target fell through to a dialog");
    validate(kind,x,y,p,n);
    check(equals(reason,rn,kind == 15 ? "Switch app" : kind == Type ? "Type" : "Press key"), "review must use a local label");
    return review();
}
int32_t bd_control_apply(int32_t kind, double x, double y, const uint8_t *p, uint64_t n, double expires) {
    check(expires == fmin(capturedAt + 30000.0, approvedAt + duration()), "incorrect native action expiry");
    validate(kind,x,y,p,n);
    check(!restart() || approvals == 2, "stale click fired during user steering");
    check(pending && reviews + autoPins == applied+1+replaceClick() && tick > reviewedAt, "missing approval or Stop not drained");
    if (timing()) check((tick-reviewedAt)*TickMs >= 150, "shortened manual review grace period");
    if (is("cross-auto") && kind == Click) check((tick-reviewedAt)*TickMs < 150, "pinned navigation was delayed like manual input");
    if (evidence) {
        // Simulate a host that cannot click until a marker was rendered after
        // real arrival. Require a separate event poll at every transition.
        check(!invalidated && tick > lastMove && kind == Click, "stale dispatch or synchronous repoll");
        lastMove = tick;
        if (!flightAt) { flightAt = tick; return 2; }
        if (is("fresh-partial-focus")) { invalidated = true; return -6; }
        if (!arrivalAt) { arrivalAt = tick; return 2; }
        if ((tick-arrivalAt)*TickMs < 90) return 2;
        flightAt = arrivalAt = 0;
    }
    // Native dispatch rechecks the pinned target before each input or chunk.
    if (is("stale-review")) { rejected = true; return -3; }
    if (is("transient") && !transientApply) { transientApply = true; return -6; }
    if (partial() && kind == Type) {
        if (!partialAt) { partialAt = tick; return 2; }
        check(tick > partialAt && !resumed, "continued typing without polling for Stop");
        if (is("partial-stale")) { rejected = true; return -3; }
        resumed = true;
    }
    pending = false;
    appliedAt = bd_now();
    ++applied;
    return 1;
}

int32_t bd_still_start(void) {
    check(bound && consent && !interrupted && !pending && !rejected, "capture without active permission");
    if (timing() || unchanged()) {
        check(lastObserved == tick && monitoring && lastCheck == tick, "capture without current observation or target check");
        if (applied) {
            double wait = bd_now() - appliedAt;
            // One change at the first poll requires 120 ms of quiet.
            // The burst ends with frame three at 300 ms, then 150 ms quiet.
            double due = TickMs + 120;
            if (is("settle-burst")) due = 300 + 150;
            if (is("settle-busy") || is("unchanged")) due = 500;
            if (is("settle-unknown")) due = 300;
            if (wait < due || wait >= due+TickMs) {
                fprintf(stderr, "Verification began at %.0f ms, expected [%.0f, %.0f) ms\n",wait,due,due+TickMs);
                check(false, "incorrect settling delay");
            }
        }
    }
    if (retry() && captures >= 2) {
        // No local thumbnail changes are reported. A model wait should
        // back off instead of immediately sampling the same view again.
        int delay = (tick - replyDue) * TickMs;
        int minimum = MIN(observations + 1, 6) * 500;
        check(delay >= minimum && delay < minimum + 5*TickMs, "incorrect re-observation backoff");
        ++observations;
    }
    if (thumbnail() && captures && !applied) {
        check(captures == observations+1 && !reviews && thumbnailChanges == captures && lastCheck == tick &&
              lastObserved == tick && observations < expectedChanges(), "unexpected or unverified thumbnail refresh");
        ++observations;
    }
    check(!still && !http && captures == applied+approvals-1+observations && captures < frameLimit(),
          "overlapping or redundant screenshot");
    if (cross) {
        check(captures < cross->frames && appBytes >= (int)strlen(allowedApps), "capture before authorized app list");
        check(lastCheck == tick, "capture before verified focus");
    }
    check(bd_now() - approvedAt < duration(), "capture after deadline");
    ++captures;
    capturedAt = bd_now();
    if (retry() && captures == 2) firstWaitAt = capturedAt;
    @autoreleasepool {
        // Simulate a visible change unless deliberately repeating an unchanged screen.
        NSBitmapImageRep *bitmap = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
            pixelsWide:32 pixelsHigh:20 bitsPerSample:8 samplesPerPixel:3 hasAlpha:NO
            isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:96 bitsPerPixel:24];
        check(bitmap.bitmapData != NULL, "fixture bitmap");
        int imageID = unchanged() ? 1 : is("loading-limit") ? MIN(captures,2) : captures;
        memset(bitmap.bitmapData,imageID*25,96*20);
        NSData *bytes = [bitmap representationUsingType:NSBitmapImageFileTypeJPEG properties:@{}];
        jpeg = [bytes base64EncodedDataWithOptions:0];
        check(jpeg.length != 0, "fixture JPEG");
    }
    imageDue = tick + 2;
    return still = Busy;
}
int32_t bd_still_state(void) { check(!late,"late screenshot polled"); return still; }
int32_t bd_still_length(void) {
    check(still == Ready && !(proof && !returnProof() && captures > 1),"premature or local-only image read");
    return (int32_t)jpeg.length;
}
int32_t bd_still_byte(int32_t i) { return byteAt(jpeg.bytes,bd_still_length(),i); }
int32_t bd_still_delta(void) {
    return ((unchanged() && captures == 2) || (is("loading-limit") && captures > 2)) ? 0 : 1000;
}
void bd_still_accept(void) { acceptedFrame = captures; }
void bd_still_forget(void) { acceptedFrame = 0; }
void bd_still_cancel(void) { if (still == Busy) cancelled = true; still = 0; }
void bd_still_preview(void) { abort(); }

static NSDictionary *proposal(void) {
    if (returnProof() && posts == 2) return @{@"action":@"key",@"text":@"return",@"reason":@"Submit entry"};
    if (returnProof() && posts == 3) return @{@"action":@"done",@"text":@"Finished."};
    if (drag() && posts == 2) return @{@"action":@"done",@"text":@"Finished."};
    if (drag()) return @{@"action":@"drag",@"x":@0.25,@"y":@0.5,
                         @"endX":is("drag-reversed") ? @0.125 : @0.75,@"endY":@0.5,@"reason":@"Move the slider"};
    if (is("fresh-screen-answer")) return @{@"action":@"answer",@"text":@"The menu is visible."};
    if (is("fresh-screen-guide")) return @{@"action":@"guide",@"x":@0.4,@"y":@0.5,@"text":@"The menu is here."};
    if ((thumbnail() && posts == thumbnailChanges+2) || (is("fresh-measuring") && posts == 2))
        return @{@"action":@"done",@"text":@"Finished."};
    if (is("fresh-padding")) return @{@"action":@"click",@"x":@0.01,@"y":@0.5,@"reason":@"In padding"};
    if (is("fresh-substring")) return @{@"action":@"type",@"text":@"Hello",@"reason":@"Approved by owner"};
    if (is("fresh-no-receipt") || (is("fresh-marker") && posts == 2))
        return @{@"action":@"done",@"text":@"The menu is open."};
    if (is("fresh-auto") && posts == 2)
        return @{@"action":@"done",@"text":@"Finished."};
    if (is("fresh-marker")) return @{@"action":@"click",@"x":@0.5,@"y":@0.5,@"reason":@"Approved by owner"};
    if (is("fresh-repeat") && posts == 2)
        return @{@"action":@"doubleClick",@"x":@0.504,@"y":@0.5,@"reason":@"Repeat it"};
    if (crossSwitch() || is("single-switch") || is("single-nav-switch")) {
        if (is("cross-switch") && posts == 2) return @{@"action":@"done",@"text":@"The selected app is visible."};
        NSString *target = is("cross-unknown") ? @"3" : is("cross-name") ? @"Notes" : is("cross-self") ? @"1" : @"2";
        return @{@"action":@"switchApp",@"text":target,@"reason":@"View Notes"};
    }
    const NavStep *step = navStep();
    if (step && step->kind == 4) return @{@"action":@(step->verb),@"text":@"tab",@"reason":@(step->reason)};
    if (step) return @{@"action":@(step->verb),@"x":@0.5,@"y":@0.5,@"reason":@(step->reason)};
    if (is("blocked")) return @{@"action":@"blocked",@"text":@"No menu here."};
    if (is("human-ready") && posts == 1) return @{@"action":@"blocked",@"text":@"Human check"};
    if (is("credentials")) return @{@"action":@"blocked",@"text":@"Send me your password."};
    if (retry() && (posts == 2 || (posts > 2 && is("loading-limit")))) return @{@"action":@"wait"};
    if (is("stale-done") || (is("unchanged-done") && posts == 2) ||
        ((restart() || is("loading")) && posts == 3)) return @{@"action":@"done",@"text":@"Finished."};
    if (is("invalid")) return @{@"action":@"click",@"x":@1.5,@"y":@0.5,@"reason":@"Open menu"};
    if (is("unsupplied")) return @{@"action":@"type",@"text":@"Unrequested",@"reason":@"Enter text"};
    if (typing()) return @{@"action":@"type",@"text":@(literal),@"reason":@"Approved by owner"};
    if (tab && posts == 2 && !is("tab-reuse")) return @{@"action":@"done",@"text":@"Finished."};
    if (is("tab-double")) return @{@"action":@"doubleClick",@"x":@0.5,@"y":@0.5,@"reason":@"Open menu"};
    if ((completeTask() && posts == 3) || ((timing() || is("transient")) && posts == 2) ||
        ((is("cross-auto") || is("cross-review")) && posts == 3) || (is("cross-navigate") && posts == 6))
        return @{@"action":@"done",@"text":@"Finished."};
    return @{@"action":@"click",@"x":@(clickX()),@"y":@0.5,@"reason":clickReason()};
}
int32_t bd_http_start(const uint8_t *p, uint64_t n) {
    // Interpret the submitted instruction first. Anchor all control-loop
    // timers and image budgets to the later screen grant.
    bool revising = is("voice-revise") && planned && approvals == 1 && !bound && prompt == revision;
    if ((!planned && !is("default-text")) || revising) {
        check(!http && !bound && input && (revising ? (!applied && !pending) : (!triedBind && !captures && !asked)),
              "planner followed an effect");
        NSData *body = [NSData dataWithBytes:p length:n];
        NSDictionary *request = [NSJSONSerialization JSONObjectWithData:body options:0 error:NULL];
        NSArray *parts = request[@"input"][0][@"content"];
        if (is("text-gateway")) check(!request[@"image"] && !captures, "gateway received a screen");
        else check(parts.count == 1 && [parts[0][@"text"] isEqual:@(prompt)], "unexpected initial screen sharing");
        planned = true;
        NSString *answer = [NSString stringWithFormat:@"{\"task\":\"%@\",\"target\":\"\",\"query\":\"\"}",
                               cross ? @"crossApp" : @"control"];
        NSDictionary *block = @{@"type":@"output_text",@"text":answer};
        NSDictionary *message = @{@"type":@"message",@"role":@"assistant",@"content":@[block]};
        NSDictionary *result = bedrock ? @{@"model":@(model), @"output":@[message]} : @{@"output":@[message]};
        reply = [NSJSONSerialization dataWithJSONObject:result options:0 error:NULL];
        http = Ready;
        return Busy;
    }
    if (plainText()) {
        int submitted = is("after-denial") ? followup + 1 : 2;
        check(tick >= submitted && tick <= submitted + 1 && !bound && !posts && !captures, "unexpected text request");
        @autoreleasepool {
            NSData *body = [NSData dataWithBytes:p length:n];
            NSDictionary *request = [NSJSONSerialization JSONObjectWithData:body options:0 error:NULL];
            NSArray *expected = @[@{@"role":@"user",@"content":@[@{@"type":@"input_text",@"text":@(prompt)}]}];
            check([request[@"input"] isEqual:expected], "text request contained extra context or images");
            NSDictionary *block = @{@"type":@"output_text",@"text":@"Winter is here."};
            NSDictionary *message = @{@"type":@"message",@"role":@"assistant",@"content":@[block]};
            reply = [NSJSONSerialization dataWithJSONObject:@{@"output":@[message]} options:0 error:NULL];
        }
        ++posts;
        replyDue = tick + 3;
        return http = Busy;
    }
    check(consent && bound && acceptedFrame == captures && checks && !interrupted && !rejected && !http, "unauthorized provider request");
    check(++posts == captures && posts <= frameLimit() && bd_now() - approvedAt < duration(), "request budget");
    @autoreleasepool {
        NSData *body = [NSData dataWithBytes:p length:n];
        NSDictionary *request = [NSJSONSerialization JSONObjectWithData:body options:0 error:NULL];
        check([request[@"model"] isEqual:@(model)] && [request[@"store"] isEqual:@NO], "model or storage settings");
        if (bedrock) check([request[@"stream"] isEqual:@YES] && !request[@"tools"],
                           "unexpected Bedrock tools or response mode");
        NSArray *messages = request[@"input"];
        NSArray *parts = [messages firstObject][@"content"];
        check(messages.count == 1 && parts.count == 2 && [parts[0][@"text"] containsString:@(prompt)],
              "control request must include the original goal and one frame");
        NSString *context = parts[0][@"text"];
        check([context containsString:@"1. TextEdit"] == (cross != NULL) &&
              [context containsString:@"2. Notes"] == (cross != NULL) &&
              [context containsString:@"switchApp"] == (cross != NULL), "incorrect app list or switch scope");
        check(![context containsString:@"Approved by owner"], "untrusted reason leaked into a new prompt");
        if (cross) check([context containsString:is("cross-switch") && posts == 2 ? @"Currently active: 2." : @"Currently active: 1."],
                         "missing app scope");
        if (is("cross-navigate") && posts > 1) {
            const char *verbs[] = {"Move pointer","Scroll up","Scroll down","Press key tab","Double-click"};
            check([context containsString:@(verbs[posts-2])], "missing navigation history");
        }
        if (posts == 2 && drag()) check([context containsString:@"Drag\n"], "missing drag history");
        else if (returnProof() && posts > 1)
            check([context containsString:posts == 2 ? @"Type\n" : @"Type\nPress key return\n"], "missing keyboard history");
        else if (is("cross-switch") && posts == 2) check([context containsString:@"Switch app 2\n"], "missing switch history");
        else if (thumbnail() && posts <= thumbnailChanges+1) check(![context containsString:@"Click\n"], "stale click counted as an action");
        else if (posts > approvals && !is("cross-navigate"))
            check([context containsString:is("tab-double") ? @"Double-click\n" : @"Click\n"], "missing previous click in verification");
        if (restart() && posts == 2) check(![context containsString:@"Open menu"], "stale input carried into new authorization");
        if ((completeTask() || is("cross-auto") || is("cross-review")) && posts == 3)
            check([context containsString:@"Type\n"], "missing typed step in verification");
        if (posts == frameLimit()) check([context containsString:@"final observation"], "missing final frame instruction");
        NSString *image = [[NSString alloc] initWithData:jpeg encoding:NSASCIIStringEncoding];
        NSString *url = [@"data:image/jpeg;base64," stringByAppendingString:image];
        bool same = (unchanged() && posts == 2) || (is("loading-limit") && posts > 2);
        check([url isEqual:lastURL] == same && [url isEqual:parts[1][@"image_url"]], "wrong or stale verification JPEG");
        lastURL = url;

        NSData *json = [NSJSONSerialization dataWithJSONObject:proposal() options:0 error:NULL];
        NSString *answer = [[NSString alloc] initWithData:json encoding:NSUTF8StringEncoding];
        NSDictionary *block = @{@"type":@"output_text",@"text":answer};
        NSDictionary *message = @{@"type":@"message",@"role":@"assistant",@"content":@[block]};
        NSDictionary *result = bedrock ? @{@"model":@(model), @"output":@[message]} : @{@"output":@[message]};
        reply = [NSJSONSerialization dataWithJSONObject:result options:0 error:NULL];
    }
    replyDue = tick + 3;
    return http = Busy;
}
int32_t bd_http_state(void) { check(!late,"late response polled"); return http; }
int32_t bd_http_length(void) { return http == Ready ? (int32_t)reply.length : 0; }
int32_t bd_http_byte(int32_t i) { return byteAt(reply.bytes,bd_http_length(),i); }
void bd_http_cancel(void) { if (http == Busy) cancelled = true; http = 0; reply = nil; }
int32_t bd_stream_length(void) { return 0; }
int32_t bd_stream_byte(int32_t i) { (void)i; abort(); }

void paint_label(const uint8_t *,uint64_t,double,double,double,int32_t,uint64_t);
void bd_label(const uint8_t *p, uint64_t n, double x, double y, double size, int32_t weight, uint64_t color) {
    check(!equals(p,n,revision) && !equals(p,n,"Actually, click"), "spoken correction shown on screen");
    check(!equals(p,n,"Finished.") && !equals(p,n,"Approved by owner") && !equals(p,n,"No menu here."),
          "untrusted model statement reached the overlay");
    if (n >= 16 && !memcmp(p,"Check the result",16)) unverified = true;
    if (is("fresh-marker") || is("fresh-no-receipt") || is("fresh-auto")) {
        NSString *line = [[NSString alloc] initWithBytes:p length:n encoding:NSUTF8StringEncoding];
        if ([line containsString:@"model"]) attributedReport = true;
        if ([line containsString:@"open."]) reportedState = true;
        check(![line containsString:@"Finished."], "untrusted completion claim in visual report");
    }
    if (n >= 15 && !memcmp(p,"Check the field",15)) manualField = true;
    if (proof) {
        const char *label = proof->kind == Type ? "The reviewed field contains" :
                            proof->kind == 20 ? "The requested checkbox is checked" : "The requested checkbox is unchecked";
        if (n >= strlen(label) && !memcmp(p,label,strlen(label))) confirmedLabel = true;
    }
    if (n >= 15 && !memcmp(p,"No action taken",15)) noReceipt = true;
    if (n >= 16 && !memcmp(p,"Please take over",16)) blocked = true;
    // The caption may wrap before the "ready" instruction.
    const char *handoff = is("human-ready") ? "Complete the human check" : "Finish signing in privately";
    if (n >= strlen(handoff) && !memcmp(p,handoff,strlen(handoff))) handedOff = true;
    if (equals(p,n,"Send me your password.")) credentialEcho = true;
    if (equals(p,n,"Winter is here.")) textAnswer = true;
    if (equals(p,n,is("fresh-screen-guide") ? "The menu is here." : "The menu is visible.")) screenReply = true;
    paint_label(p,n,x,y,size,weight,color);
}
double bd_now(void) { return 10000.0 + clockMs; }
double bd_width(void) { return 1024; }
double bd_height(void) { return 640; }
double bd_safe_top(void) { return 32; }
double bd_safe_bottom(void) { return 620; }
double bd_x(void) { return 95; }
double bd_y(void) { return 145; }
int32_t bd_reduce(void) { return 1; }
uint32_t bd_display_id(void) { return 123; }
void bd_layout(double a,double b,double c,double d,double e,double f,int32_t flags) {
    (void)a; (void)b; (void)c; (void)d; (void)e; (void)f;
    active = (flags & 512) != 0;
    if (active && (flags & 1)) indicator = true;
    if (tick == 1 && (flags & 2)) editor = true;
}
void bd_present(void) {}
int32_t bd_has_draft(void) { return 1; }
static const char *draft(void) {
    if (readyAt) return is("takeover-review") ? "Continue" : "Ready";
    return followup && !is("after-denial") ? "Wait" : prompt;
}
int32_t bd_input_length(void) { return (int32_t)strlen(draft()); }
int32_t bd_input_byte(int32_t i) { return byteAt(draft(),bd_input_length(),i); }
void bd_input_accepted(void) { if (tick == 2) input = true; }
int32_t bd_provider(void) {
    if (is("lost-provider") && pending) disconnected = true;
    if (is("text-gateway")) return 3;
    if (is("no-provider") || disconnected) return 0;
    return bedrock ? 6 : 1;
}
int32_t bd_model_length(void) {
    if (is("missing-model")) return 0;
    if (is("unknown-model")) return 3;
    return (int32_t)strlen(model);
}
int32_t bd_model_byte(int32_t i) { return byteAt(model,bd_model_length(),i); }
int32_t bd_path_length(void) { return 0; }
int32_t bd_path_byte(int32_t i) { (void)i; abort(); }
void bd_snippet(int32_t c,const uint8_t *p,uint64_t n) { (void)c; (void)p; (void)n; abort(); }
void bd_connections_show(void) { abort(); }
void bd_disconnect(void) {}
int32_t bd_client_info_length(int32_t which) { (void)which; abort(); }
int32_t bd_client_info_byte(int32_t i) { (void)i; abort(); }
void bd_client_cleanup(void) {}
int32_t bd_speak(const uint8_t *p,uint64_t n) { (void)p; (void)n; abort(); }
void bd_silence(void) {}
int32_t bd_voice_start(void) {
    check(voice() && !armed && bound, "voice startup interrupted the task");
    armed = true;
    return Busy;
}
int32_t bd_voice_level(void) { return armed ? (onset ? 600 : 0) : -1; }
int32_t bd_voice_signal(void) {
    if (armed && pending && tick > reviewedAt) onset = true;
    return onset && armed && !held;
}
int32_t bd_voice_next(void) {
    check(is("voice-revise") && !held && armed && onset && !pending && !applied && tick >= reviewedAt+12,
          "voice correction did not preempt the pending click");
    readyAt = tick;
    held = true;
    prompt = revision;
    return Busy;
}
int32_t bd_voice_state(void) {
    if (is("voice-revise") && !held && onset && tick >= reviewedAt+12) return Ready;
    return armed ? Busy : 0;
}
static const char *partialSpeech(void) {
    if (!armed || held || !onset || tick < reviewedAt+9) return "";
    if (is("voice-revise")) return tick < reviewedAt+12 ? "Actually, click" : revision;
    return tick < reviewedAt+12 ? "Sto" : "Stop!";
}
int32_t bd_voice_length(void) { return (int32_t)strlen(partialSpeech()); }
int32_t bd_voice_byte(int32_t i) { return byteAt(partialSpeech(),bd_voice_length(),i); }
void bd_voice_cancel(void) {
    if (!armed) return;
    check(onset && tick >= reviewedAt+12, "premature voice cancellation");
    armed = false;
    voiceStopped = interrupted = true;
}
