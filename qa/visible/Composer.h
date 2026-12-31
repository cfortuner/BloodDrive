#ifndef QA_VISIBLE_COMPOSER_H
#define QA_VISIBLE_COMPOSER_H
#include <stdbool.h>
#include <stdint.h>

// In-memory target. The two synthetic clips have the same display name.
// Record what arrived, even if the Studio test meant to attach something else.
typedef struct { int chat, clip, version; } MockAttachment;
typedef enum { MOCK_EMPTY, MOCK_PENDING, MOCK_UPLOADED, MOCK_REJECTED } MockUpload;
typedef struct {
    MockAttachment attachment;
    MockUpload upload;
    char draft[512];
    uint64_t now, accepted_ms, settled_ms, drafted_ms;
    bool reject_upload, stopped, failed, secure, editing;
} MockComposer;

bool mock_attach(MockComposer *c, MockAttachment attachment);
bool mock_tick(MockComposer *c, uint64_t ms);
bool mock_draft(MockComposer *c, int chat, const char *text);
bool mock_verified(const MockComposer *c, MockAttachment expected, const char *draft);
#endif
