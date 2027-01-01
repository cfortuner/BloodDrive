// Optional local diagnostics. Only the Blood event loop calls this port.
// It accepts no strings, identifiers, provider data or wall-clock timestamps.
#import "Drive.h"
#include <fcntl.h>
#include <poll.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

static dispatch_queue_t writer;
static dispatch_semaphore_t slots;
// Count both queue overflow on the loop and I/O loss on the serial writer.
// Report on the next writable sample. Never block shutdown to flush telemetry.
static _Atomic(uint64_t) dropped;

static void sample(const char *pair, uint64_t start, uint64_t end) {
    if (!start || end < start) return;
    if (!writer) {
        writer = dispatch_queue_create("app.blooddrive.timing", DISPATCH_QUEUE_SERIAL);
        slots = dispatch_semaphore_create(64);
    }
    // A stalled reader must never hold up Stop or grow an unbounded backlog.
    if (dispatch_semaphore_wait(slots, DISPATCH_TIME_NOW)) {
        atomic_fetch_add(&dropped, 1);
        return;
    }
    uint64_t us = (end - start) / 1000;
    dispatch_async(writer, ^{
        uint64_t lost = atomic_exchange(&dropped, 0);
        bool written = false;
        struct pollfd out = { .fd = STDERR_FILENO, .events = POLLOUT };
        if (poll(&out, 1, 0) == 1 && out.revents == POLLOUT) {
            char line[128];
            int n = lost ? snprintf(line, sizeof line, "bd_timing_dropped %llu\nbd_timing %s %llu.%03llu ms\n",
                                    lost, pair, us / 1000, us % 1000)
                         : snprintf(line, sizeof line, "bd_timing %s %llu.%03llu ms\n", pair, us / 1000, us % 1000);
            // The reader can disconnect between poll and write. Avoid a
            // process-wide signal handler or changing stderr's blocking mode.
            int noSignal = fcntl(out.fd, F_GETNOSIGPIPE);
            if (noSignal == 1 || (noSignal == 0 && fcntl(out.fd, F_SETNOSIGPIPE, 1) == 0)) {
                if (n > 0 && n < (int)sizeof line) written = write(out.fd, line, (size_t)n) == n;
                if (noSignal == 0) (void)fcntl(out.fd, F_SETNOSIGPIPE, 0);
            }
        }
        if (!written) atomic_fetch_add(&dropped, lost + 1);
        dispatch_semaphore_signal(slots);
    });
}

typedef struct {
    uint64_t submit, request, dispatch, stop, correction;
    bool requested, responded, streamed, firstDelta, dispatched, verified, revised;
    uint64_t partial, launch, searchReturn;
    bool launchVerified, pageVerified, returned, searchVerified;
} Timings;

void bd_timing(int32_t event) {
    static Timings t;
    const char *enabled = getenv("BLOODDRIVE_TIMINGS");
    if (!enabled || strcmp(enabled, "1") != 0 || event == 10) {
        t = (Timings){0};
        return;
    }
    uint64_t now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    // A submission can involve multiple model calls and native operations.
    // Count its first milestones once and each request or step independently.
    switch (event) {
        case 1:
            t = (Timings){ .submit = now };
            break;
        case 2:
            if (!t.requested) sample("submit_to_request", t.submit, now);
            t.requested = true;
            t.request = now;
            t.streamed = false;
            break;
        case 3:
            if (!t.request) break;
            sample("request_to_response", t.request, now);
            if (!t.responded) sample("submit_to_response", t.submit, now);
            t.responded = true;
            t.request = 0;
            break;
        case 4:
            if (!t.dispatched) sample("submit_to_dispatch", t.submit, now);
            if (!t.revised) sample("correction_to_dispatch", t.correction, now);
            t.dispatched = true;
            t.revised = t.correction != 0;
            t.dispatch = now;
            t.launchVerified = t.pageVerified = t.returned = t.searchVerified = false;
            t.searchReturn = 0;
            break;
        case 5:
            if (!t.dispatch) break;
            sample("dispatch_to_verified", t.dispatch, now);
            if (!t.verified) sample("submit_to_verified", t.submit, now);
            t.verified = true;
            t.dispatch = 0;
            if (t.revised) {
                sample("correction_to_verified", t.correction, now);
                t.correction = 0;
            }
            break;
        case 6:
            t = (Timings){ .stop = now };
            break;
        case 7:
            sample("stop_to_cleared", t.stop, now);
            t = (Timings){0};
            break;
        case 8:
            // A pending prerequisite can finish after a correction. Only
            // credit a correction for work dispatched after the revision.
            t.request = 0;
            t.correction = now;
            t.revised = false;
            t.partial = t.launch = t.searchReturn = 0;
            break;
        case 9:
            if (!t.request || t.streamed) break;
            sample("request_to_first_delta", t.request, now);
            if (!t.firstDelta) sample("submit_to_first_delta", t.submit, now);
            t.firstDelta = true;
            t.streamed = true;
            break;
        // A partial can be accepted without sending a click. Only event 12
        // records a send, and only its own later final yields a lead time.
        case 11:
            if (!t.submit || t.partial) break;
            t.partial = now;
            sample("submit_to_partial", t.submit, now);
            break;
        case 12:
            if (!t.partial || t.launch) break;
            t.launch = now;
            sample("partial_to_launch", t.partial, now);
            break;
        case 13:
            if (!t.partial) break;
            sample("partial_to_final", t.partial, now);
            if (t.launch && now > t.launch) sample("launch_before_final", t.launch, now);
            t.partial = t.launch = 0;
            break;
        // A confirmed prerequisite can arrive after the next instruction,
        // even if its dispatch preceded the most recent submit. Count each
        // receipt once per operation, independently of generic event 5.
        case 14:
            if (!t.launchVerified) sample("submit_to_launch_verified", t.submit, now);
            t.launchVerified = true;
            break;
        case 15:
            if (!t.pageVerified) sample("submit_to_page_verified", t.submit, now);
            t.pageVerified = true;
            break;
        case 16:
            if (!t.submit || t.returned || t.searchVerified) break;
            t.returned = true;
            t.searchReturn = now;
            sample("submit_to_search_return", t.submit, now);
            break;
        case 17:
            if (t.searchVerified) break;
            t.searchVerified = true;
            sample("submit_to_search_verified", t.submit, now);
            sample("return_to_search_verified", t.searchReturn, now);
            t.searchReturn = 0;
            break;
    }
}
