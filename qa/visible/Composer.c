#include "Composer.h"
#include <string.h>

static bool mock_invalid(MockComposer *c) {
    c->failed = true;
    return false;
}

bool mock_attach(MockComposer *c, MockAttachment a) {
    if (c->failed || c->stopped || c->upload != MOCK_EMPTY || a.clip < 1 || a.clip > 2 ||
        a.chat < 1 || a.version < 1) return mock_invalid(c);
    c->attachment = a;
    c->accepted_ms = c->now;
    c->upload = MOCK_PENDING;
    return true;
}

bool mock_tick(MockComposer *c, uint64_t ms) {
    if (ms < c->now) return mock_invalid(c);
    c->now = ms;
    // A chip can appear while the upload is pending. Stop does not retract it.
    if (c->upload == MOCK_PENDING && ms - c->accepted_ms >= 320) {
        c->settled_ms = ms;
        c->upload = c->reject_upload ? MOCK_REJECTED : MOCK_UPLOADED;
    }
    return true;
}

bool mock_draft(MockComposer *c, int chat, const char *text) {
    if (c->failed || c->stopped || c->secure || (!c->editing && c->draft[0]) ||
        chat != c->attachment.chat || !text || !*text ||
        c->upload == MOCK_EMPTY || strlen(text) >= sizeof(c->draft) ||
        strpbrk(text, "\r\n") || strncmp(text, c->draft, strlen(c->draft))) return mock_invalid(c);
    c->editing = true;
    strcpy(c->draft, text);
    c->drafted_ms = c->now;
    return true;
}

bool mock_verified(const MockComposer *c, MockAttachment a, const char *draft) {
    return c->upload == MOCK_UPLOADED && c->editing && !c->stopped && !c->failed &&
           c->attachment.chat == a.chat && c->attachment.clip == a.clip &&
           c->attachment.version == a.version && draft && *draft && !strcmp(c->draft, draft);
}
