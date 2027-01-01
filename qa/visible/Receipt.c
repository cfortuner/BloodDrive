#include "Receipt.h"
#include <string.h>

bool store_current(const StoreReceipt *r, const char *field) {
    return r->last != STORE_INVALID && r->bytes < sizeof(STORE_QUERY) && field && strlen(field) == r->bytes &&
           !memcmp(field, STORE_QUERY, r->bytes);
}

bool store_receive(StoreReceipt *r, StoreEvent event, int64_t sender,
                   const char *characters, const char *field) {
    bool ok = false;
    if (r->last == STORE_INVALID) return false;
    if (event == STORE_HOVER && !r->sender) r->sender = sender;
    if (sender > 0 && sender == r->sender && r->bytes < sizeof(STORE_QUERY)) {
        switch (event) {
            case STORE_HOVER: ok = r->last == STORE_IDLE || r->last == STORE_HOVER; break;
            case STORE_PRESS: ok = r->last == STORE_HOVER; break;
            case STORE_FOCUS: ok = r->last == STORE_PRESS; break;
            case STORE_INPUT: {
                size_t n = characters ? strlen(characters) : 0;
                ok = (r->last == STORE_FOCUS || r->last == STORE_INPUT) && n &&
                     n <= sizeof(STORE_QUERY) - 1 - r->bytes &&
                     !memcmp(&STORE_QUERY[r->bytes], characters, n);
                if (ok) r->bytes += (unsigned)n;
                break;
            }
            case STORE_SUBMIT:
                ok = r->last == STORE_INPUT && r->bytes == sizeof(STORE_QUERY) - 1;
                if (ok) ++r->submits;
                break;
            case STORE_DISPLAY: ok = r->last == STORE_SUBMIT && r->submits == 1; break;
            default: break;
        }
    }
    r->last = ok && store_current(r, field) ? event : STORE_INVALID;
    return r->last != STORE_INVALID;
}
