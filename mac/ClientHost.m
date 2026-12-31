// AppKit-only path lookup. Blood owns all child messages and process lifetime.
#import "Drive.h"
#import "Connections.h"
#include <unistd.h>

static NSData *clientInfo;
static NSString *workspace;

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
        if (workspace) rmdir(workspace.fileSystemRepresentation);
        workspace = nil;
        clientInfo = nil;
    }
}
