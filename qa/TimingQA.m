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
    testBackPressure();
    CHECK(signals == fcntl(STDERR_FILENO, F_GETNOSIGPIPE));
    CHECK(dup2(saved, STDERR_FILENO) == STDERR_FILENO);
    close(saved);
    puts("PASS  Timings • opt-in, exact pairs, correction, Stop, reset, full and closed pipes");
}
