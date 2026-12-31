// Blood owns the client. OS Quit can end the process inside AppKit's event
// loop, so retain the current child identity for that synchronous exit only.
#import "Drive.h"
#import "Connections.h"
#include <unistd.h>
#include <signal.h>
#include <sys/wait.h>
#include <errno.h>

static NSData *clientInfo;
static NSString *workspace;
static pid_t clientChild;

void bd_client_watch(int32_t pid) {
    clientChild = pid > 1 ? pid : 0;
}

void bd_client_quit(void) {
    pid_t pid = clientChild;
    clientChild = 0;
    if (pid > 1 && pid != getpid()) {
        // Confirm direct parentage without reaping. The child pins the PID
        // until the app exits, even if it has already left a helper running.
        siginfo_t info = {0};
        int rc;
        do {
            rc = waitid(P_PID, (id_t)pid, &info, WEXITED | WNOHANG | WNOWAIT);
        } while (rc == -1 && errno == EINTR);
        if (rc == 0 && getpgid(pid) == pid) kill(-pid, SIGKILL);
    }
    bd_client_cleanup();
}

int32_t bd_client_info_length(int32_t which) {
    @autoreleasepool {
        NSString *path = nil;
        if (which == 0) path = NSHomeDirectory();
        else if (which == 1) {
            if (!workspace) {
                NSString *pattern = [NSTemporaryDirectory() stringByAppendingPathComponent:@"BloodDrive.XXXXXXXX"];
                char *temp = strdup(pattern.fileSystemRepresentation);
                if (temp && mkdtemp(temp)) workspace = [NSString stringWithUTF8String:temp];
                free(temp);
            }
            path = workspace;
        } else path = bd_client_binary(which);
        clientInfo = [path dataUsingEncoding:NSUTF8StringEncoding];
        return clientInfo.length <= 4096 ? (int32_t)clientInfo.length : 0;
    }
}
int32_t bd_client_info_byte(int32_t i) {
    if (i < 0 || (NSUInteger)i >= clientInfo.length) return -1;
    return ((const uint8_t *)clientInfo.bytes)[i];
}
void bd_client_cleanup(void) {
    @autoreleasepool {
        clientChild = 0;
        if (workspace) rmdir(workspace.fileSystemRepresentation);
        workspace = nil;
        clientInfo = nil;
    }
}
