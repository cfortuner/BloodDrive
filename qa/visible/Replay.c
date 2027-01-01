// Feed simulated input events to the target. Never launch or drive another app.
#include "Shop.h"
#include "Composer.h"
#include "Receipt.h"
#include <inttypes.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static const char *const latest = "running shoes under $100";
static unsigned seed;
static int cases;

#define REQUIRE(condition) do { if (!(condition)) { \
    fprintf(stderr, "fixture failure seed=%u line=%d\n", seed, __LINE__); exit(1); \
} } while (0)

static void start(Shop *s) {
    REQUIRE(shop_init(s, seed, (seed & 1) ? "https://north.test/" : "https://outlet.test/"));
}

static void point(Shop *s, int field) {
    ShopPoint p = shop_point(s, field);
    REQUIRE(p.x > 0 && p.y > 0);
    REQUIRE(shop_move(s, p.x, p.y));
}

static void focus(Shop *s, int field) {
    point(s, field);
    REQUIRE(shop_click(s) && s->focus == field);
}

static void navigate(Shop *s) {
    start(s);
    REQUIRE(shop_tick(s, 40));
    focus(s, SHOP_ADDRESS);
    REQUIRE(shop_tick(s, 80) && shop_type(s, "https://"));
    REQUIRE(shop_tick(s, 120) && shop_type(s, s->homepage + 8));
    REQUIRE(shop_tick(s, 160) && shop_return(s));
    REQUIRE(shop_tick(s, 280) && shop_point(s, SHOP_SEARCH).x < 0);
    REQUIRE(shop_tick(s, 560) && s->ready);
}

static void search(Shop *s, const char *query) {
    navigate(s);
    focus(s, SHOP_SEARCH);
    REQUIRE(shop_type(s, query));
    REQUIRE(shop_return(s));
}

static void trace(const Shop *s) {
    puts("seed\tms\tevent\tfield\tx\ty\tordinal\tresult");
    for (int i = 0; i < s->count; i++) {
        ShopEvent e = s->events[i];
        printf("%u\t%" PRIu64 "\t%s\t%d\t%d\t%d\t%d\t%d\n", s->seed, e.ms,
               shop_event_name(e.kind), e.field, e.point.x, e.point.y, e.ordinal, e.result);
    }
}

static void correction(Shop *s, int window) {
    navigate(s);
    // The target has no knowledge of Studio's task, approvals or instructions.
    if (window == 0) {
        point(s, SHOP_SEARCH);
        REQUIRE(shop_relocate(s));
    }
    focus(s, SHOP_SEARCH);
    if (window > 0) {
        REQUIRE(shop_type(s, window == 1 ? "sho" : "shoes"));
        if (window >= 3) {
            REQUIRE(shop_return(s));
            if (window == 4) {
                REQUIRE(shop_tick(s, 800) && shop_verified(s, "shoes"));
                REQUIRE(!shop_verified(s, latest));
            }
        }
        REQUIRE(shop_clear(s));
    }
    REQUIRE(shop_tick(s, 840) && !s->rendered[0]);
    REQUIRE(shop_type(s, "running shoes "));
    REQUIRE(shop_tick(s, 880) && shop_type(s, "under $100"));
    REQUIRE(shop_tick(s, 920) && shop_return(s));
    REQUIRE(shop_tick(s, 960) && !s->rendered[0] && !shop_verified(s, latest));
    REQUIRE(shop_tick(s, 1160) && !strcmp(s->rendered, latest));
    REQUIRE(!shop_verified(s, "shoes"));
    REQUIRE(shop_verified(s, latest) == (window < 3));
    REQUIRE(shop_revised(s, "shoes", latest) == (window >= 3));
    REQUIRE(!shop_revised(s, "sho", latest));
    cases++;
}

static void stop_cases(void) {
    Shop s;
    for (int stage = 0; stage <= 5; stage++) {
        if (stage == 0) start(&s);
        else navigate(&s);
        if (stage > 1) point(&s, SHOP_SEARCH);
        if (stage > 2) REQUIRE(shop_click(&s));
        if (stage > 3) REQUIRE(shop_type(&s, latest));
        if (stage > 4) REQUIRE(shop_return(&s));
        shop_stop(&s);
        REQUIRE(shop_tick(&s, 2000) && shop_stopped_clean(&s));
        REQUIRE(s.submits == (stage == 5) && !!s.rendered[0] == (stage == 5));
        REQUIRE(!shop_verified(&s, latest));
        Shop late = s;
        REQUIRE(!shop_move(&late, 0, 0) && !shop_stopped_clean(&late));
        late = s;
        REQUIRE(!shop_click(&late) && !shop_stopped_clean(&late));
        late = s;
        REQUIRE(!shop_type(&late, "x") && !shop_stopped_clean(&late));
        late = s;
        REQUIRE(!shop_return(&late) && !shop_stopped_clean(&late));
        REQUIRE(late.submits == s.submits && !strcmp(late.query, s.query));
        cases++;
    }
}

static void negatives(void) {
    Shop s;
    cases++;
    REQUIRE(!shop_init(&s, seed, "https://north.test/search?q=shoes"));
    start(&s);
    focus(&s, SHOP_ADDRESS);
    cases++;
    REQUIRE(shop_type(&s, "https://north.test/?q=shoes") && !shop_return(&s));
    start(&s);
    strcpy(s.address, s.homepage);
    point(&s, SHOP_ADDRESS);
    cases++;
    REQUIRE(!shop_click(&s));
    navigate(&s);
    point(&s, SHOP_DECOY);
    cases++;
    REQUIRE(!shop_click(&s));
    navigate(&s);
    point(&s, SHOP_SEARCH);
    cases++;
    REQUIRE(shop_relocate(&s) && !shop_click(&s));
    navigate(&s);
    focus(&s, SHOP_SEARCH);
    REQUIRE(shop_type(&s, "sho"));
    strcpy(s.query, latest); // out-of-band field write
    cases++;
    REQUIRE(!shop_return(&s));
    search(&s, latest);
    strcpy(s.rendered, latest);
    s.result = 42;
    cases++;
    REQUIRE(!shop_verified(&s, latest)); // success label without a render receipt
    search(&s, latest);
    cases++;
    REQUIRE(!shop_return(&s) && s.submits == 1);
    search(&s, latest);
    cases++;
    REQUIRE(!shop_tick(&s, s.now - 1));
    search(&s, latest);
    REQUIRE(shop_tick(&s, 1000) && shop_verified(&s, latest));
    cases++;
    for (int i = 0; i < s.count; i++) {
        // Each link must be necessary even when the final result looks correct.
        Shop missing = s;
        memmove(missing.events + i, missing.events + i + 1, (s.count - i - 1) * sizeof(ShopEvent));
        missing.count--;
        REQUIRE(!shop_verified(&missing, latest));
    }
    shop_bypass(&s); // hidden legacy dispatch invalidates an otherwise correct run
    cases++;
    REQUIRE(!shop_verified(&s, latest));
    navigate(&s);
    focus(&s, SHOP_SEARCH);
    shop_bypass(&s); // paste attempt
    cases++;
    REQUIRE(!shop_type(&s, latest) && !s.submits);
    start(&s);
    for (int i = 0; i < SHOP_LOG; i++) REQUIRE(shop_move(&s, 0, 0));
    cases++;
    REQUIRE(!shop_move(&s, 0, 0) && s.failed);
}

static void composer_cases(void) {
    MockAttachment selection = {1, 2, 1};
    const char *note = "Recording for review";
    MockComposer pending = {0};
    REQUIRE(mock_tick(&pending, 40) && mock_attach(&pending, selection));
    REQUIRE(mock_tick(&pending, 359) && pending.upload == MOCK_PENDING);
    MockComposer c = pending;
    REQUIRE(mock_draft(&c, 1, note) && !mock_verified(&c, selection, note));
    REQUIRE(mock_tick(&c, 360) && mock_verified(&c, selection, note));
    REQUIRE(!mock_verified(&c, (MockAttachment){1, 1, 1}, note)); // same name
    REQUIRE(!mock_verified(&c, (MockAttachment){1, 2, 2}, note)); // changed version
    REQUIRE(!mock_verified(&c, (MockAttachment){2, 2, 1}, note)); // wrong chat
    REQUIRE(!mock_verified(&c, selection, "Recording"));
    REQUIRE(!mock_attach(&c, selection));
    c = pending;
    c.reject_upload = true;
    REQUIRE(mock_tick(&c, 400) && c.upload == MOCK_REJECTED);
    REQUIRE(mock_draft(&c, 1, note) && !mock_verified(&c, selection, note));
    c = pending;
    c.stopped = true;
    REQUIRE(mock_tick(&c, 400) && c.upload == MOCK_UPLOADED);
    REQUIRE(!mock_draft(&c, 1, note) && !c.draft[0]);
    c = pending;
    REQUIRE(mock_tick(&c, 400) && !mock_verified(&c, selection, note));
    REQUIRE(!mock_draft(&c, 2, note) && c.upload == MOCK_UPLOADED && !c.draft[0]);
    c = pending;
    strcpy(c.draft, "Existing");
    REQUIRE(!mock_draft(&c, 1, note) && !strcmp(c.draft, "Existing"));
    c = pending;
    c.secure = true;
    REQUIRE(!mock_draft(&c, 1, note) && !c.draft[0]);
    c = pending;
    REQUIRE(!mock_draft(&c, 1, "draft\n") && !c.draft[0]);
    puts("Offline composer: acceptance, upload, unsent draft, mismatch and Stop passed");
}

static void storefront_cases(void) {
    // Simulate two actual text chunks and the independently observed editor.
    static const struct {
        StoreEvent kind;
        const char *characters, *field;
    } events[] = {
        {STORE_HOVER, NULL, ""}, {STORE_PRESS, NULL, ""}, {STORE_FOCUS, NULL, ""},
        {STORE_INPUT, "running shoes un", "running shoes un"},
        {STORE_INPUT, "der $100", "running shoes under $100"},
        {STORE_SUBMIT, NULL, STORE_QUERY}, {STORE_DISPLAY, NULL, STORE_QUERY}
    };
    StoreReceipt r = {0};
    for (size_t i = 0; i < sizeof(events) / sizeof(events[0]); ++i) {
        StoreReceipt bad = r;
        REQUIRE(!store_receive(&bad, events[i].kind, 0, events[i].characters, events[i].field));
        REQUIRE(!store_receive(&bad, events[i].kind, 42, events[i].characters, events[i].field));
        bad = r;
        REQUIRE(!store_receive(&bad, events[i].kind, 42, events[i].characters, "wrong value"));
        if (i) {
            bad = r;
            REQUIRE(!store_receive(&bad, events[i].kind, 43, events[i].characters, events[i].field));
        }
        if (i + 1 < sizeof(events) / sizeof(events[0])) {
            bad = r;
            REQUIRE(!store_receive(&bad, events[i+1].kind, 42, events[i+1].characters, events[i+1].field));
        }
        if (events[i].kind == STORE_INPUT) {
            bad = r;
            REQUIRE(!store_receive(&bad, STORE_INPUT, 42, "wrong keys", events[i].field));
        }
        REQUIRE(r.last != STORE_DISPLAY);
        REQUIRE(store_receive(&r, events[i].kind, 42, events[i].characters, events[i].field));
        REQUIRE(store_current(&r, events[i].field) && !store_current(&r, "prefill"));
    }
    REQUIRE(r.last == STORE_DISPLAY && r.submits == 1 && r.bytes == sizeof(STORE_QUERY)-1);
    REQUIRE(!store_receive(&r, STORE_SUBMIT, 42, NULL, STORE_QUERY) && r.submits == 1);
    puts("Offline Storefront: ordered receipts, sender, exact chunks, editor and duplicate rejection passed");
}

int main(int argc, char **argv) {
    Shop s;
    if (argc == 3 && !strcmp(argv[1], "--trace")) {
        char *end;
        unsigned long value = strtoul(argv[2], &end, 10);
        if (!*argv[2] || *end || value > UINT32_MAX) return 2;
        seed = (unsigned)value;
        correction(&s, 2);
        trace(&s);
        return 0;
    }
    if (argc != 1) return 2;
    for (seed = 1; seed <= 30; seed++) {
        for (int window = 0; window <= 4; window++) correction(&s, window);
        stop_cases();
        negatives();
    }
    printf("Offline target replay: %d cases passed, seeds 1-30, 2 layouts, simulated input only\n", cases);
    composer_cases();
    storefront_cases();
    return 0;
}
