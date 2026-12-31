// Exercise the native quit path with a private, short-lived process group.
#import "Drive.h"
#import "Connections.h"
#include <errno.h>
#include <signal.h>
#include <spawn.h>
#include <sys/wait.h>
#include <unistd.h>

static pid_t child;
static int signals;

static void check(bool ok, const char *message) {
    if (ok) return;
    fprintf(stderr, "client-quit: %s\n", message);
    exit(1);
}

NSString *bd_client_binary(int32_t choice) { (void)choice; abort(); }

// Even an incorrect sentinel check must never signal the test runner's group
// or an unrelated process. Forward only the real fixture group's SIGKILL.
static int fixtureSignal(pid_t target, int sig) {
    check(child > 1 && target == -child && getpgid(child) == child && sig == SIGKILL,
          "unexpected signal or target");
    ++signals;
    return kill(target, sig);
}
#define kill fixtureSignal
#define killpg(group, sig) fixtureSignal(-(group), (sig))
#import "ClientHost.m"
#undef killpg
#undef kill

static pid_t reap(int flags, int *status) {
    pid_t result;
    do { result = waitpid(child, status, flags); } while (result < 0 && errno == EINTR);
    if (result > 0 || (result < 0 && errno == ECHILD)) child = 0;
    return result;
}

static void cleanup(void) {
    if (child > 1 && reap(WNOHANG, NULL) == 0) {
        kill(child, SIGKILL);
        reap(0, NULL);
    }
}

static void startFixture(void) {
    posix_spawnattr_t attr;
    check(posix_spawnattr_init(&attr) == 0 &&
          posix_spawnattr_setpgroup(&attr, 0) == 0 &&
          posix_spawnattr_setflags(&attr, POSIX_SPAWN_SETPGROUP) == 0, "spawn attributes");
    char *argv[] = { "sleep", "5", NULL };
    char *env[] = { NULL };
    pid_t pid;
    int error = posix_spawn(&pid, "/bin/sleep", NULL, &attr, argv, env);
    posix_spawnattr_destroy(&attr);
    check(!error && pid > 1, "could not spawn fixture");
    child = pid;
    check(getpgid(child) == child && child != getpgrp(), "missing private process group");
}

int main(void) {
    check(atexit(cleanup) == 0, "cleanup registration");
    bd_client_quit();
    startFixture();
    bd_client_watch(child);
    bd_client_watch(-1);
    bd_client_quit();
    check(!signals && reap(WNOHANG, NULL) == 0, "invalid watch retained a stale child");
    bd_client_watch(child);
    bd_client_watch(0);
    bd_client_quit();
    check(!signals && reap(WNOHANG, NULL) == 0, "quit signalled an unwatched process");
    puts("PASS  Empty, invalid and cleared client watches leave the fixture running");

    bd_client_watch(child);
    bd_client_quit();
    bd_client_quit(); // Repeat while waitpid still pins the fixture PID.
    int status = 0;
    check(signals == 1 && reap(0, &status) > 0 && WIFSIGNALED(status) &&
          WTERMSIG(status) == SIGKILL, "quit did not terminate the watched group");
    puts("PASS  Native quit terminated the watched process group exactly once");
    return 0;
}
