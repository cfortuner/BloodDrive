// Offline Journey only. The test runner opts in with a trial ordinal and a
// dedicated descriptor. Never serialize the command, field contents or trace.
#ifndef BD_QA_JOURNEY_SCORE_H
#define BD_QA_JOURNEY_SCORE_H

#include <stdio.h>
#include <stdlib.h>
#include "../visible/Shop.h"

static struct {
    unsigned run, tick_ms, step, seq;
} score;

static inline void score_row(uint64_t ms, int event, int revision, unsigned step,
                             int target, int status, int receipt, unsigned result) {
    if (!score.run) return;
    if (dprintf(4, "%u %u %llu %d %d %u %d %d %d %u\n",
                score.run, ++score.seq, (unsigned long long)ms, event, revision,
                step, target, status, receipt, result) < 0) {
        // Report loss through the runner's missing-terminal check, even if
        // the descriptor recovers. A partial trial cannot earn a pass.
        score.run = 0;
    }
}

static inline void score_begin(unsigned seed, int tickMs) {
    const char *id = getenv("JOURNEY_SCORE");
    if (!id || !*id) return;
    char *end;
    unsigned long run = strtoul(id, &end, 10);
    if (*end || !run || run > 100000 || tickMs <= 0) return;
    score.run = (unsigned)run;
    score.tick_ms = (unsigned)tickMs;
    score_row(0, 0, 0, 0, 0, tickMs, 0, seed);
}

static inline void score_mark(int tick, int event) {
    score_row(tick * score.tick_ms, event, 0, 0, 0, 0, 0, 0);
}

static inline void score_input(int tick, bool spoken, bool correction) {
    score_mark(tick, 1 + spoken + 2 * correction);
}
static inline void score_onset(int tick)   { score_mark(tick, 5); }
static inline void score_hold(int tick)    { score_mark(tick, 6); }
static inline void score_stop(int tick)    { score_mark(tick, 7); }
static inline void score_cleared(int tick) { score_mark(tick, 8); }
static inline void score_end(int tick)     { score_mark(tick, 9); }
static inline void score_fail(int tick)    { score_mark(tick, 10); }

static inline void score_step(int tick, int kind, int target, int revision, int status) {
    if (!score.run) return;
    // Keep pending polls and terminal failures. These are port observations,
    // never proof that a target received the requested effect.
    score_row(tick * score.tick_ms, kind >= 0 && kind <= 10 ? 20 + kind : 11,
              revision, ++score.step, target, status, 0, 0);
}

static inline void score_target(const Shop *shop) {
    if (!score.run) return;
    for (int i = 0; i < shop->count; ++i) {
        ShopEvent e = shop->events[i];
        score_row(e.ms, 40 + e.kind, 0, 0, e.field, 0, e.ordinal, e.result);
    }
}
#endif
