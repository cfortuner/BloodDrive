// Scripted transport and host for the production Blood event loop. The only
// observations are host port calls, layout flags and recorded drawing commands.
#import "Drive.h"
#include <unistd.h>

static const char *trial;
static int tick, starts, stops, stoppedAt, flags, stateAt, stems;
static double clockMs = 10000, started, right, barTop, peak;
static bool running, draft, title, notice, hint, caption, readOversize;
static const char *shown;
static int streamStarts, streamStops, captures, accepts, images, comparisons, readyAt;
static bool streaming, pending, readFrame, rejected;
static double uploads[6];

static bool is(const char *name) { return !strcmp(trial,name); }
static void check(bool ok, const char *message) {
    if (ok) return;
    fprintf(stderr,"Realtime [%s, tick %d]: %s\n",trial,tick,message);
    exit(1);
}
static bool equals(const uint8_t *p, uint64_t n, const char *text) {
    return n == strlen(text) && !memcmp(p,text,n);
}
static bool clicking(void) { return is("mic-click") || is("stop-click"); }
static bool withScreen(void) { return !strncmp(trial,"screen-",7); }
static int stopTick(void) {
    if (is("declined") || is("denied")) return 1;
    if (is("stop-opening") || is("screen-stop-opening")) return 2;
    if (is("screen-rejected")) return 3;
    if (is("screen-display")) return 5;
    if (is("screen-flow")) return 1000;
    if (is("screen-unchanged")) return 405;
    if (is("stop-click")) return 5; // Stop takes effect on mouse-down.
    if (is("flow")) return 14;
    return 6;
}
static const char *expectedNotice(void) {
    if (is("declined")) return "Live audio ended.";
    if (is("denied")) return "Microphone permission";
    if (is("network")) return "Realtime disconnected";
    if (is("provider-change")) return "Choose OpenAI";
    if (is("deadline")) return "Live audio ended after 10 minutes.";
    if (is("screen-rejected") || is("screen-revoked")) return "Live audio and screen sharing stopped.";
    return NULL;
}
static int phase(void) {
    if (tick == 1) return 1;
    if (tick < 4 || withScreen()) return 2;
    if (is("no-transcript")) return tick == 4 ? 3 : 4;
    if (!is("flow") || tick < 6 || tick == 10) return 3;
    if (tick == 6 || tick == 11) return 4;
    return tick == 13 ? 2 : 5;
}
static const char *words(void) {
    if (is("no-transcript") || is("oversize") || withScreen()) return "";
    if (tick == 4) return "/see private";
    if (!is("flow")) return tick == 5 ? "/see private" : "";
    switch (tick) {
        case 5: return "/see private 🎤";
        case 6: return "/see private 🎤 now"; // Final transcript after VAD.
        case 7: return ""; // First audio precedes the assistant transcript.
        case 8: return "Here";
        case 9: return "Here it is.";
        case 10: return "private next"; // User interrupts the previous reply.
        case 11: return "private next";
        case 12: return "/see sample";
        case 13: return "/see sample done."; // Last update after playback.
        default: return "";
    }
}

int32_t bd_open(void) {
    trial = getenv("CASE");
    if (!trial) return 0;
    alarm(10);
    return 1;
}
int32_t bd_provider(void) { return is("provider-change") && tick >= 6 ? 2 : 1; }
int32_t bd_rt_start(void) {
    check(++starts == 1 && tick == 1 && !draft,"unexpected start or prior draft");
    if (is("declined")) return 0;
    if (is("denied")) return -3;
    running = true;
    started = clockMs;
    return 1;
}
int32_t bd_rt_state(void) {
    check(running && bd_provider() == 1 && clockMs-started < 600000,"polled expired session");
    stateAt = tick;
    if (is("network") && tick == 6) return -1;
    return tick == 1 ? 1 : 2;
}
int32_t bd_rt_phase(void) { check(running && stateAt == tick,"stale phase read"); return phase(); }
int32_t bd_rt_level(void) {
    check(running && stateAt == tick,"stale level read");
    return tick == 1 ? -1 : tick == 2 ? 0 : 250;
}
int32_t bd_rt_text_length(void) {
    check(running && stateAt == tick,"stale transcript read");
    if (is("oversize") && tick == 4) { readOversize = true; return 16385; }
    return (int32_t)strlen(words());
}
int32_t bd_rt_text_byte(int32_t i) {
    check(running && i >= 0 && (size_t)i < strlen(words()),"unexpected transcript byte");
    return (uint8_t)words()[i];
}
void bd_rt_stop(void) {
    check(++stops == 1 && tick == stopTick(),"missing, premature or duplicate stop");
    stoppedAt = tick;
    running = false;
}

// No pixel data, screen APIs or transport. Each ready sample gets an opaque
// base64 token. A changed sample must reach the matching Realtime session.
int32_t bd_rt_with_screen(void) { return running && withScreen(); }
static void requireLiveScreen(void) {
    check(bd_rt_with_screen() && tick >= 2 && stateAt == tick,
          "screen access outside approved, connected session");
}
int32_t bd_stream_screen_start(void) {
    requireLiveScreen();
    check(++streamStarts == 1, "reopened screen stream");
    streaming = true;
    return 1;
}
void bd_stream_screen_stop(void) {
    if (!streaming) return;
    check(tick == stopTick(), "premature screen teardown");
    ++streamStops;
    streaming = pending = false;
}
int32_t bd_still_start(void) {
    requireLiveScreen();
    check(streaming && !pending, "missing stream or overlapping capture");
    ++captures;
    readFrame = false;
    pending = true;
    readyAt = tick + (is("screen-display") ? 10 : 1);
    return 1;
}
int32_t bd_still_state(void) {
    requireLiveScreen();
    if (is("screen-revoked") && tick >= stopTick()) return -2;
    if (!pending) return 0;
    return tick >= readyAt ? 2 : 1;
}
static bool changedFrame(void) { return !is("screen-unchanged") || !images; }
int32_t bd_still_delta(void) {
    check(bd_still_state() == 2, "premature frame comparison");
    ++comparisons;
    return changedFrame() ? 1000 : 0;
}
static const char *sample(void) {
    return is("screen-unchanged") || captures % 2 ? "/9gA/9k=" : "/9gB/9k=";
}
int32_t bd_still_length(void) {
    check(bd_still_state() == 2, "premature image read");
    return (int32_t)strlen(sample());
}
int32_t bd_still_byte(int32_t i) {
    check(i >= 0 && i < bd_still_length() && changedFrame(), "invalid or unchanged image read");
    readFrame = true;
    return (uint8_t)sample()[i];
}
void bd_still_accept(void) {
    check(bd_still_state() == 2 && readFrame, "accepted an unread frame");
    ++accepts;
}
void bd_still_cancel(void) { pending = false; }
int32_t bd_rt_image(const uint8_t *p, uint64_t n) {
    requireLiveScreen();
    check(streaming && pending && readFrame && changedFrame() && equals(p,n,sample()), "bad or duplicate image");
    if (is("screen-rejected")) { rejected = true; return 0; }
    if (images) check(clockMs - uploads[(images-1)%6] >= 11000, "images less than 11 seconds apart");
    if (images >= 6) check(clockMs - uploads[images%6] >= 60000, "seventh image inside a rolling minute");
    uploads[images % 6] = clockMs;
    ++images;
    return 1;
}

// Transcripts use only the read-only field. Return must never dispatch a
// command, including when the user or assistant actually says "/see".
void bd_set_draft(const uint8_t *p, uint64_t n) {
    check(running && (phase() == 3 || phase() == 4) && n && equals(p,n,words()),"wrong draft text or role");
    draft = true;
    shown = words();
}
void bd_input_accepted(void) { draft = false; shown = NULL; }
int32_t bd_has_draft(void) { return draft; }
int32_t bd_input_length(void) { abort(); }
int32_t bd_input_byte(int32_t i) { (void)i; abort(); }
int32_t bd_voice_start(void) { abort(); }

void paint_label(const uint8_t *,uint64_t,double,double,double,int32_t,uint64_t);
void paint_box(double,double,double,double,double,uint64_t,uint64_t,double);
void bd_label(const uint8_t *p,uint64_t n,double x,double y,double size,int32_t weight,uint64_t color) {
    check(!memmem(p,n,"private",7),"user transcript leaked into a caption");
    if (color & 255) {
        if (equals(p,n,withScreen() ? "OpenAI · Audio + Screen" : "OpenAI · Live audio")) title = true;
        const char *expected = expectedNotice();
        if (expected && memmem(p,n,expected,strlen(expected))) notice = true;
        if (equals(p,n,"Connecting…") && phase() == 1) hint = true;
        if (equals(p,n,"Listening") && (phase() == 2 || phase() == 3)) hint = true;
        if (equals(p,n,"Thinking") && phase() == 4) hint = true;
        if (equals(p,n,"Speaking") && phase() == 5) hint = true;
        if (memmem(p,n,"Here",4) || memmem(p,n,"/see sample",11)) {
            check(running && (phase() == 2 || phase() == 5) && equals(p,n,words()),"stale or incorrect reply caption");
            caption = true;
        }
    }
    paint_label(p,n,x,y,size,weight,color);
}
void bd_box(double x,double y,double w,double h,double radius,uint64_t fill,uint64_t stroke,double width) {
    if (w == 1.5 && radius == 0.75 && (fill & 255)) {
        stems++;
        if (h > peak) peak = h;
    }
    paint_box(x,y,w,h,radius,fill,stroke,width);
}
void bd_layout(double cx,double top,double width,double status,double closeX,double closeY,int32_t value) {
    (void)status; (void)closeX; (void)closeY;
    right = cx + width/2;
    barTop = top;
    flags = value;
    check(((flags & 512) != 0) == running,"incorrect Stop availability");
    check(!(flags & 16) && ((flags & 2048) != 0) == draft && ((flags & 2) != 0) == draft,
          "live transcript missing or editable");
    if (running) check((flags & 1) && (flags & 8) && title,"live session lacks visible indicator");
    else check(!draft && !title,"live field or indicator survived Stop");
}
void bd_present(void) {}
double bd_now(void) { return clockMs; }
double bd_width(void) { return 1024; }
double bd_height(void) { return 640; }
double bd_safe_top(void) { return 32; }
double bd_safe_bottom(void) { return 620; }
double bd_x(void) { return clicking() && tick >= 5 ? right-(is("mic-click") ? 48 : 18) : 40; }
double bd_y(void) { return clicking() && tick >= 5 ? barTop+20 : 110; }
int32_t bd_reduce(void) { return 1; }
uint32_t bd_display_id(void) { return is("screen-display") && tick >= stopTick() ? 456 : 123; }

static void verifyFrame(void) {
    if (tick == 0) return;
    if (tick >= stopTick()) {
        check(!running && !draft && !(flags & 512),"active session survived Stop");
        check(!streaming && !pending,"screen access survived Stop");
        if (is("suspend")) check(!(flags & 1),"bar still visible after suspension");
        return;
    }
    check(running && stateAt == tick && (flags & 512),"approved session not active");
    const bool user = phase() == 3 || phase() == 4;
    check(draft == (user && *words()),"missing or stale transcript in bar");
    if (draft) check(!strcmp(shown,words()),"draft missing latest partial or final update");
    if (withScreen() && tick > 3) return; // The listening frame may be reused.
    if (!is("flow") && tick == 5 && !is("no-transcript")) return; // Idle frame can be reused.
    if (!draft) check(hint,"wrong or missing phase label");
    if (!user && *words()) check(caption,"missing assistant caption");
    if (tick == 1) check(!stems,"animated before microphone was ready");
    if (tick == 2) check(stems == 4 && peak == 3,"incorrect meter for silence");
    if (tick == 3) check(stems == 4 && peak == 15,"meter did not respond to samples");
}
int32_t bd_poll(int32_t delay) {
    (void)delay;
    verifyFrame();
    title = hint = caption = false;
    peak = stems = 0;
    clockMs += 100;
    tick++;
    if (tick == 1) return BD_REALTIME;
    if (is("deadline") && tick == 5) clockMs = started + 599999;
    if (is("deadline") && tick == 6) clockMs = started + 600000;
    if (tick == 5) {
        if (clicking()) return BD_DOWN;
        if (is("flow")) return BD_RETURN;
        if (is("focus-loss")) return BD_FOCUS_LOST;
    }
    if (tick == 6 && clicking()) return BD_UP;
    if (tick == stopTick()) {
        if (is("screen-display")) {
            check(streaming && pending, "display change did not interrupt a pending frame");
            return BD_SCREEN;
        }
        if (is("toggle")) return BD_REALTIME;
        if (is("suspend")) return BD_SUSPEND;
        if (is("quit")) return BD_QUIT;
        if (is("flow") || is("clear")) return BD_CLEAR;
        if (!expectedNotice()) return BD_STOP;
    }
    return tick > stopTick()+3 ? BD_QUIT : BD_TICK;
}
void bd_shutdown(void) {
    check(starts == 1 && stops == 1 && stoppedAt == stopTick() && !running && !draft,"incomplete cleanup");
    check(!expectedNotice() || notice,"missing failure or termination notice");
    check(!is("oversize") || readOversize,"did not exercise transcript limit");
    check(!pending && !streaming && streamStarts == streamStops && accepts == images, "incomplete screen cleanup");
    if (is("screen-flow")) check(images >= 7, "did not exercise a rolling minute");
    else if (is("screen-unchanged")) check(images == 1 && captures > 1 && comparisons > 0, "unchanged frame not skipped");
    else if (is("screen-revoked")) check(images == 1, "did not revoke an active stream");
    else check(!images, "unexpected screen image");
    check(!is("screen-rejected") || rejected, "did not reject an image offer");
    printf("Realtime %s passed\n",trial);
}
