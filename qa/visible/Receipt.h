// Local Storefront only. No Studio code or operating system calls.
#ifndef QA_STOREFRONT_RECEIPT_H
#define QA_STOREFRONT_RECEIPT_H
#include <stdbool.h>
#include <stdint.h>

#define STORE_QUERY "running shoes under $100"

typedef enum {
    STORE_IDLE, STORE_HOVER, STORE_PRESS, STORE_FOCUS, STORE_INPUT, STORE_SUBMIT,
    STORE_DISPLAY, STORE_INVALID
} StoreEvent;

typedef struct {
    StoreEvent last;
    int64_t sender;
    unsigned bytes, submits;
} StoreReceipt;

// 'field' is the actual editor value, separate from delivered key characters.
// The caller supplies zero for untagged events and excludes non-catalog hits.
bool store_receive(StoreReceipt *r, StoreEvent event, int64_t sender,
                   const char *characters, const char *field);
bool store_current(const StoreReceipt *r, const char *field);
#endif
