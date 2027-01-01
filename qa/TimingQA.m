// Deterministic event replay. No app, provider or live device is needed.
#import "../mac/Drive.h"
#include <errno.h>
#include <time.h>

static uint64_t fixtureClock(clockid_t source);
#define clock_gettime_nsec_np fixtureClock
#import "../mac/Timing.m"
#undef clock_gettime_nsec_np

// stderr itself is the test subject. Send failures to the original descriptor.
static int diagnostic = STDERR_FILENO;
#define CHECK(c) do { if (!(c)) { dprintf(diagnostic, "FAIL TimingQA.m:%d  %s\n", __LINE__, #c); exit(1); } } while (0)

static uint64_t ticks;
static uint64_t fixtureClock(clockid_t source) {
    CHECK(source == CLOCK_UPTIME_RAW);
    return ticks;
}

static void emit(int event, uint64_t elapsedUs) {
    ticks += elapsedUs * 1000;
    bd_timing(event);
}

static void drain(void) {
    if (writer) dispatch_sync(writer, ^{});
}

static int reader;
static void expect(const char *lines) {
    drain();
    char buf[2048];
    ssize_t n = read(reader, buf, sizeof buf);
    if (!*lines) {
        CHECK(n == -1 && errno == EAGAIN);
        return;
    }
    CHECK(n == (ssize_t)strlen(lines) && !memcmp(buf, lines, (size_t)n));
}

static void testPairs(void) {
    unsetenv("BLOODDRIVE_TIMINGS");
    emit(1, 10); emit(2, 10); emit(3, 10);
    const char *disabled[] = {"", "0", "true", "01", "1 ", "1\n", NULL};
    for (const char **s = disabled; *s; ++s) {
        CHECK(!setenv("BLOODDRIVE_TIMINGS", *s, 1));
        emit(1, 10); emit(2, 10); emit(3, 10); emit(6, 10); emit(7, 10);
        emit(1, 10);
        for (int event = 11; event <= 17; ++event) emit(event, 10);
    }
    CHECK(!writer);
    CHECK(!setenv("BLOODDRIVE_TIMINGS", "1", 1));
    emit(INT32_MIN, 100); emit(INT32_MAX, 200);
    emit(3, 50); emit(5, 50); emit(7, 50); emit(9, 50);
    expect("");

    emit(1, 100); emit(2, 1234); emit(9, 120456); emit(9, 10); emit(3, 5000);
    emit(3, 1); emit(9, 1);
    emit(2, 200); emit(3, 1000000);
    expect("bd_timing submit_to_request 1.234 ms\n"
           "bd_timing request_to_first_delta 120.456 ms\n"
           "bd_timing submit_to_first_delta 121.690 ms\n"
           "bd_timing request_to_response 125.466 ms\n"
           "bd_timing submit_to_response 126.700 ms\n"
           "bd_timing request_to_response 1000.000 ms\n");

    emit(1, 1); emit(2, 70); emit(9, 100); emit(2, 10); emit(9, 200); emit(3, 400);
    expect("bd_timing submit_to_request 0.070 ms\n"
           "bd_timing request_to_first_delta 0.100 ms\n"
           "bd_timing submit_to_first_delta 0.170 ms\n"
           "bd_timing request_to_first_delta 0.200 ms\n"
           "bd_timing request_to_response 0.600 ms\n"
           "bd_timing submit_to_response 0.780 ms\n");

    emit(1, 1); emit(4, 10); emit(8, 2000); emit(5, 5000); emit(5, 10);
    emit(8, 100); emit(8, 100); emit(4, 20000); emit(5, 3456);
    emit(4, 100); emit(5, 0);
    expect("bd_timing submit_to_dispatch 0.010 ms\n"
           "bd_timing dispatch_to_verified 7.000 ms\n"
           "bd_timing submit_to_verified 7.010 ms\n"
           "bd_timing correction_to_dispatch 20.000 ms\n"
           "bd_timing dispatch_to_verified 3.456 ms\n"
           "bd_timing correction_to_verified 23.456 ms\n"
           "bd_timing dispatch_to_verified 0.000 ms\n");

    emit(1, 100); emit(2, 30); emit(4, 20); emit(6, 100); emit(7, 540);
    emit(5, 30); emit(3, 30); emit(7, 100); emit(9, 5);
    expect("bd_timing submit_to_request 0.030 ms\n"
           "bd_timing submit_to_dispatch 0.050 ms\n"
           "bd_timing stop_to_cleared 0.540 ms\n");

    emit(2, 50); emit(4, 30); emit(10, 50); emit(9, 100); emit(3, 100); emit(5, 100);
    emit(2, 50); emit(1, 50); emit(3, 50); emit(10, 50);
    expect("");
}

static void testVisiblePairs(void) {
    for (int event = 11; event <= 17; ++event) emit(event, 10);
    expect("");

    // The first dispatch starts an operation. The later click is the actual
    // send. A duplicate callback must not move either side of the interval.
    emit(1, 1); emit(11, 20); emit(11, 1); emit(4, 9);
    emit(12, 90); emit(12, 1); emit(13, 99); emit(13, 1);
    emit(5, 9); emit(14, 10); emit(14, 1);
    expect("bd_timing submit_to_partial 0.020 ms\n"
           "bd_timing submit_to_dispatch 0.030 ms\n"
           "bd_timing partial_to_launch 0.100 ms\n"
           "bd_timing partial_to_final 0.200 ms\n"
           "bd_timing launch_before_final 0.100 ms\n"
           "bd_timing dispatch_to_verified 0.200 ms\n"
           "bd_timing submit_to_verified 0.230 ms\n"
           "bd_timing submit_to_launch_verified 0.240 ms\n");
    emit(4, 9); emit(15, 100); emit(15, 1);
    emit(4, 9); emit(16, 40); emit(16, 1); emit(17, 199); emit(17, 1);
    expect("bd_timing submit_to_page_verified 0.350 ms\n"
           "bd_timing submit_to_search_return 0.400 ms\n"
           "bd_timing submit_to_search_verified 0.600 ms\n"
           "bd_timing return_to_search_verified 0.200 ms\n");

    // A final before the click, or in the same clock tick, has no lead.
    emit(1, 1); emit(11, 0); emit(13, 10); emit(12, 10);
    emit(1, 1); emit(11, 0); emit(12, 10); emit(13, 0);
    expect("bd_timing submit_to_partial 0.000 ms\n"
           "bd_timing partial_to_final 0.010 ms\n"
           "bd_timing submit_to_partial 0.000 ms\n"
           "bd_timing partial_to_launch 0.010 ms\n"
           "bd_timing partial_to_final 0.010 ms\n");

    // An earlier send can finish after another submit, but its timing
    // cannot be paired with a different utterance or search.
    emit(1, 1); emit(11, 1); emit(12, 2); emit(1, 5); emit(13, 1);
    emit(14, 9); emit(15, 10); emit(16, 10); emit(1, 50); emit(17, 20);
    expect("bd_timing submit_to_partial 0.001 ms\n"
           "bd_timing partial_to_launch 0.002 ms\n"
           "bd_timing submit_to_launch_verified 0.010 ms\n"
           "bd_timing submit_to_page_verified 0.020 ms\n"
           "bd_timing submit_to_search_return 0.030 ms\n"
           "bd_timing submit_to_search_verified 0.020 ms\n");
    emit(1, 1); emit(11, 10); emit(8, 10); emit(12, 10); emit(13, 10);
    emit(16, 10); emit(8, 10); emit(17, 10);
    expect("bd_timing submit_to_partial 0.010 ms\n"
           "bd_timing submit_to_search_return 0.050 ms\n"
           "bd_timing submit_to_search_verified 0.070 ms\n");
    emit(1, 1); emit(11, 10); emit(12, 10); emit(6, 1); emit(13, 10); emit(14, 10); emit(7, 30);
    emit(1, 1); emit(16, 10); emit(10, 1); emit(17, 10);
    expect("bd_timing submit_to_partial 0.010 ms\n"
           "bd_timing partial_to_launch 0.010 ms\n"
           "bd_timing stop_to_cleared 0.050 ms\n"
           "bd_timing submit_to_search_return 0.010 ms\n");
}

static void testBackPressure(void) {
    int fd = STDERR_FILENO;
    int flags = fcntl(fd, F_GETFL);
    CHECK(!(flags & O_NONBLOCK));
    CHECK(!fcntl(fd, F_SETFL, flags | O_NONBLOCK));
    char padding[512] = {0};
    while (write(fd, padding, sizeof padding) > 0) {}
    CHECK(errno == EAGAIN && !fcntl(fd, F_SETFL, flags));
    // Exercise a blocking descriptor with no space. A synchronous write
    // would hang the event loop and cause the alarm to terminate the test.
    for (int i = 0; i < 5000; ++i) { emit(6, 1); emit(7, 10); }
    drain();
    CHECK(flags == fcntl(fd, F_GETFL));
    while (read(reader, padding, sizeof padding) > 0) {}
    CHECK(errno == EAGAIN);
    emit(6, 1); emit(7, 230);
    expect("bd_timing_dropped 5000\nbd_timing stop_to_cleared 0.230 ms\n");
    CHECK(atomic_load(&dropped) == 0);
    close(reader);
    emit(6, 1); emit(7, 10);
    drain();
    CHECK(atomic_load(&dropped) == 1);
}

int main(void) {
    alarm(5);
    ticks = 987654321000;
    int saved = dup(STDERR_FILENO), channel[2];
    CHECK(saved >= 0 && !pipe(channel));
    diagnostic = saved;
    reader = channel[0];
    CHECK(!fcntl(reader, F_SETFL, O_NONBLOCK));
    CHECK(dup2(channel[1], STDERR_FILENO) == STDERR_FILENO);
    close(channel[1]);
    int signals = fcntl(STDERR_FILENO, F_GETNOSIGPIPE);
    testPairs();
    testVisiblePairs();
    testBackPressure();
    CHECK(signals == fcntl(STDERR_FILENO, F_GETNOSIGPIPE));
    CHECK(dup2(saved, STDERR_FILENO) == STDERR_FILENO);
    close(saved);
    puts("PASS  Timings • opt-in, early launch, verified steps, correction, Stop, reset, full and closed pipes");
}
