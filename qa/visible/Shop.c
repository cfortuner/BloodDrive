#include "Shop.h"
#include <string.h>

const char *shop_event_name(ShopKind kind) {
    static const char *const names[] = {
        "pointer", "click", "focus", "key", "input", "clear", "navigate", "ready",
        "relocate", "submit", "render", "stop", "bypass", "invalid"
    };
    return (unsigned)kind < sizeof(names) / sizeof(*names) ? names[kind] : "unknown";
}

static bool shop_record(Shop *s, ShopKind kind, int field) {
    if (s->count >= SHOP_LOG) {
        s->failed = true;
        return false;
    }
    s->events[s->count++] = (ShopEvent){s->now, kind, field, s->submits, s->result, s->pointer};
    return true;
}

static bool shop_invalid(Shop *s) {
    if (!s->failed) shop_record(s, SHOP_INVALID, s->focus);
    s->failed = true;
    return false;
}

void shop_bypass(Shop *s) {
    shop_record(s, SHOP_BYPASS, s->focus);
    s->failed = true;
}

bool shop_init(Shop *s, unsigned seed, const char *homepage) {
    *s = (Shop){.seed = seed, .pointer = {-1, -1}};
    if (!homepage || strlen(homepage) >= SHOP_TEXT || strncmp(homepage, "https://", 8))
        return shop_invalid(s);
    // Fixture origins are synthetic DNS names, with no path, query or fragment.
    const char *host = homepage + 8;
    size_t n = strspn(host, "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-");
    if (!n || (host[n] && strcmp(host + n, "/"))) return shop_invalid(s);
    strcpy(s->homepage, homepage);
    // 800 x 480 local points. The compact and stacked layouts deliberately
    // disagree about which of two similar controls is the search field.
    unsigned r = seed * 2654435761u;
    s->location[SHOP_ADDRESS] = (ShopPoint){360 + (int)(r % 80), 42};
    ShopPoint a = {176 + (int)(r % 55), 165 + (int)((r >> 7) % 48)};
    ShopPoint b = {570 + (int)((r >> 13) % 54), a.y + ((seed & 1) ? 0 : 70)};
    s->location[SHOP_SEARCH] = seed & 1 ? a : b;
    s->location[SHOP_DECOY] = seed & 1 ? b : a;
    s->label = r & 4 ? "Find products" : "Search catalog";
    return true;
}

ShopPoint shop_point(const Shop *s, int field) {
    if (field == SHOP_ADDRESS || (s->ready && (field == SHOP_SEARCH || field == SHOP_DECOY)))
        return s->location[field];
    return (ShopPoint){-1, -1};
}

bool shop_relocate(Shop *s) {
    if (!s->ready || s->stopped || s->failed) return shop_invalid(s);
    ShopPoint old = s->location[SHOP_SEARCH];
    s->location[SHOP_SEARCH] = s->location[SHOP_DECOY];
    s->location[SHOP_DECOY] = old;
    s->hover = SHOP_NONE;
    return shop_record(s, SHOP_RELOCATE, SHOP_SEARCH);
}

static int shop_hit(const Shop *s) {
    for (int f = SHOP_ADDRESS; f <= SHOP_DECOY; f++) {
        ShopPoint p = shop_point(s, f);
        int w = f == SHOP_ADDRESS ? 300 : 145;
        if (p.x >= 0 && s->pointer.x >= p.x - w && s->pointer.x < p.x + w &&
            s->pointer.y >= p.y - 16 && s->pointer.y < p.y + 16) return f;
    }
    return SHOP_NONE;
}

bool shop_move(Shop *s, int x, int y) {
    if (s->stopped || s->failed) return shop_invalid(s);
    s->pointer = (ShopPoint){x, y};
    s->hover = shop_hit(s);
    return shop_record(s, SHOP_POINTER, s->hover);
}

bool shop_click(Shop *s) {
    if (s->stopped || s->failed) return shop_invalid(s);
    int field = shop_hit(s);
    if (!shop_record(s, SHOP_CLICK, field) || field != s->hover ||
        (field != SHOP_ADDRESS && field != SHOP_SEARCH)) return shop_invalid(s);
    if (s->focus != field) {
        if ((field == SHOP_ADDRESS && s->address[0]) || (field == SHOP_SEARCH && s->query[0]))
            return shop_invalid(s);
        s->keys[0] = 0;
    }
    s->focus = field;
    s->hover = SHOP_NONE; // an arrival cannot authorize a second click
    return shop_record(s, SHOP_FOCUS, field);
}

static bool shop_edit(Shop *s, const char *text, bool clear) {
    if (s->failed || s->stopped || !s->focus || !text || !text[0]) return shop_invalid(s);
    char *field = s->focus == SHOP_ADDRESS ? s->address : s->query;
    if (strcmp(field, s->keys) || (clear && !field[0])) return shop_invalid(s);
    if (!shop_record(s, SHOP_KEY, s->focus)) return false;
    if (clear) {
        field[0] = s->keys[0] = 0;
    } else {
        size_t at = strlen(field), n = strlen(text);
        if (n >= SHOP_TEXT - at) return shop_invalid(s);
        for (size_t i = 0; i < n; i++)
            if ((unsigned char)text[i] < 32 || text[i] == 127) return shop_invalid(s);
        memcpy(field + at, text, n + 1);
        memcpy(s->keys + at, text, n + 1);
    }
    s->edited = true;
    // A prior receipt survives correction. Its pending render cannot win.
    s->rendered[0] = 0;
    s->result = 0;
    s->render_at = 0;
    return shop_record(s, clear ? SHOP_CLEAR : SHOP_INPUT, s->focus);
}

bool shop_type(Shop *s, const char *text) { return shop_edit(s, text, false); }
bool shop_clear(Shop *s) { return shop_edit(s, "Delete", true); }

bool shop_return(Shop *s) {
    if (s->failed || s->stopped || !s->focus || !s->edited || !s->keys[0])
        return shop_invalid(s);
    if (!shop_record(s, SHOP_KEY, s->focus)) return false;
    s->edited = false;
    if (s->focus == SHOP_ADDRESS) {
        if (strcmp(s->address, s->keys) || strcmp(s->address, s->homepage)) return shop_invalid(s);
        s->focus = SHOP_NONE;
        s->ready_at = s->now + 160 + s->seed % 7 * 40;
        return shop_record(s, SHOP_NAVIGATE, SHOP_ADDRESS);
    }
    if (!s->ready || strcmp(s->address, s->homepage) || strcmp(s->query, s->keys) ||
        s->submits >= 2 || !strcmp(s->submitted, s->query)) return shop_invalid(s);
    strcpy(s->submitted, s->query);
    if (++s->submits == 1) strcpy(s->first, s->query);
    s->render_at = s->now + 80 + s->seed % 5 * 40;
    return shop_record(s, SHOP_SUBMIT, SHOP_SEARCH);
}

bool shop_tick(Shop *s, uint64_t ms) {
    if (s->failed || ms < s->now || ms > UINT64_MAX - 400) return shop_invalid(s);
    s->now = ms;
    if (s->ready_at && ms >= s->ready_at) {
        s->ready_at = 0;
        s->ready = true;
        return shop_record(s, SHOP_READY, SHOP_SEARCH);
    }
    if (s->render_at && ms >= s->render_at) {
        s->render_at = 0;
        strcpy(s->rendered, s->submitted);
        s->result = 100 + (s->seed % 100) * 2 + s->submits;
        return shop_record(s, SHOP_RENDER, SHOP_SEARCH);
    }
    return true;
}

void shop_stop(Shop *s) {
    if (s->stopped) return;
    s->stopped = true;
    shop_record(s, SHOP_STOP, s->focus);
}

bool shop_stopped_clean(const Shop *s) {
    // The target may still render a request that was already delivered.
    return s->stopped && !s->failed;
}

static bool shop_matches(const Shop *s, const char *query) {
    if (!query || !*query || !s->result || s->failed || s->stopped || s->edited ||
        strcmp(s->address, s->homepage) || strcmp(s->keys, query) || strcmp(s->query, query) ||
        strcmp(s->submitted, query) || strcmp(s->rendered, query)) return false;
    // Derive proof from target events rather than success fields or a callback.
    int arrival = SHOP_NONE, click = SHOP_NONE, focus = SHOP_NONE, submits = 0;
    bool input = false, navigated = false, ready = false, rendered = false;
    uint64_t sent = 0;
    for (int i = 0; i < s->count; i++) {
        ShopEvent e = s->events[i];
        if (i && s->events[i - 1].kind == SHOP_KEY &&
            e.kind != SHOP_INPUT && e.kind != SHOP_CLEAR &&
            e.kind != SHOP_NAVIGATE && e.kind != SHOP_SUBMIT) return false;
        switch (e.kind) {
            case SHOP_POINTER: arrival = e.field; break;
            case SHOP_CLICK:
                if (!arrival || arrival != e.field) return false;
                click = arrival;
                arrival = SHOP_NONE;
                break;
            case SHOP_FOCUS:
                if (!click || e.field != click) return false;
                focus = click;
                click = SHOP_NONE;
                break;
            case SHOP_KEY:
                if (!focus || focus != e.field) return false;
                break;
            case SHOP_INPUT: case SHOP_CLEAR: case SHOP_NAVIGATE: case SHOP_SUBMIT:
                if (!i || s->events[i - 1].kind != SHOP_KEY || e.field != focus) return false;
                if (e.kind == SHOP_INPUT || e.kind == SHOP_CLEAR) {
                    input = e.kind == SHOP_INPUT;
                    rendered = false;
                } else if (e.kind == SHOP_NAVIGATE) {
                    if (navigated || focus != SHOP_ADDRESS || !input) return false;
                    navigated = true;
                    input = false;
                    focus = SHOP_NONE;
                } else {
                    if (!ready || focus != SHOP_SEARCH || !input || e.ordinal != ++submits) return false;
                    input = false;
                    sent = e.ms;
                }
                break;
            case SHOP_READY:
                if (!navigated) return false;
                ready = true;
                break;
            case SHOP_RELOCATE: arrival = SHOP_NONE; break;
            case SHOP_RENDER:
                if (!submits || e.ordinal != submits || e.ms <= sent) return false;
                rendered = e.result == s->result;
                break;
            default: return false;
        }
    }
    return rendered && submits == s->submits;
}

bool shop_verified(const Shop *s, const char *query) {
    return s->submits == 1 && shop_matches(s, query);
}

bool shop_revised(const Shop *s, const char *first, const char *latest) {
    return first && s->submits == 2 && !strcmp(s->first, first) && shop_matches(s, latest);
}
