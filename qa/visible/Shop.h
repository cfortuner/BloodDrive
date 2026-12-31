// Offline target only. No Studio headers, callbacks, UI automation or I/O.
// All times are run-relative milliseconds. Treat the exposed view as read-only.
#ifndef QA_VISIBLE_SHOP_H
#define QA_VISIBLE_SHOP_H
#include <stdbool.h>
#include <stdint.h>

enum { SHOP_NONE, SHOP_ADDRESS, SHOP_SEARCH, SHOP_DECOY };
enum { SHOP_TEXT = 512, SHOP_LOG = 512 };
typedef struct { int x, y; } ShopPoint;
typedef enum {
    SHOP_POINTER, SHOP_CLICK, SHOP_FOCUS, SHOP_KEY, SHOP_INPUT, SHOP_CLEAR,
    SHOP_NAVIGATE, SHOP_READY, SHOP_RELOCATE, SHOP_SUBMIT, SHOP_RENDER,
    SHOP_STOP, SHOP_BYPASS, SHOP_INVALID
} ShopKind;

// Receipts contain only run-local IDs, geometry and timing. No field text.
typedef struct {
    uint64_t ms;
    ShopKind kind;
    int field, ordinal, result;
    ShopPoint point;
} ShopEvent;

typedef struct {
    unsigned seed;
    char homepage[SHOP_TEXT], address[SHOP_TEXT], query[SHOP_TEXT];
    char submitted[SHOP_TEXT], rendered[SHOP_TEXT], first[SHOP_TEXT];
    const char *label;
    int focus, submits, result;
    bool ready, stopped, failed;
    int count;
    ShopEvent events[SHOP_LOG];

    // Internal target state. The independent keyboard buffer catches prefills.
    char keys[SHOP_TEXT];
    ShopPoint location[4], pointer;
    int hover;
    uint64_t now, ready_at, render_at;
    bool edited;
} Shop;

bool shop_init(Shop *shop, unsigned seed, const char *homepage);
bool shop_tick(Shop *shop, uint64_t now_ms);
ShopPoint shop_point(const Shop *shop, int field); // x < 0 while unavailable
bool shop_relocate(Shop *shop); // exchange search and decoy during review
bool shop_move(Shop *shop, int x, int y);
bool shop_click(Shop *shop);
bool shop_type(Shop *shop, const char *utf8);
bool shop_clear(Shop *shop); // selected draft replaced via keyboard
bool shop_return(Shop *shop);
void shop_bypass(Shop *shop); // any direct URL, AX write, paste or hidden action
void shop_stop(Shop *shop);
bool shop_stopped_clean(const Shop *shop);
bool shop_verified(const Shop *shop, const char *query); // exactly one submit
bool shop_revised(const Shop *shop, const char *first, const char *latest); // exactly two
const char *shop_event_name(ShopKind kind);

#endif
