// A signed-out, read-only homepage request. No browser session, page scripts,
// ambient proxy, cookies or credentials. Only the local parser sees the query.
#import "Discovery.h"
#include <arpa/inet.h>
#include <curl/curl.h>
#include <ifaddrs.h>
#include <time.h>

enum { MaxHTML = 2 * 1024 * 1024, MaxHeaders = 64 * 1024, TimeoutMS = 7000 };

// Start, reset and polling belong to the main thread. The worker only reads
// the generation and owns its transport handles until cleanup.
static _Atomic uint64_t generation;
static dispatch_queue_t worker;
static NSURL *result;
static uint64_t expires;
static int32_t state = -1;

typedef struct {
    uint64_t ticket, deadline;
    size_t allowance, headers, received;
    NSMutableData *body;
} Fetch;

static uint64_t nowMS(void) { return clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) / 1000000; }

static BOOL active(Fetch *f) { return f->ticket == generation && nowMS() < f->deadline; }

static NSURL *homepage(NSURL *url) {
    // Blood checks destinations. Also require an unambiguous ASCII homepage
    // here, including when validating a server-provided www alias.
    NSString *host = url.host.lowercaseString;
    if (!host.length || host.length > 253 || url.baseURL ||
        [url.absoluteString rangeOfString:
            @"^https://(?:(?!xn--)[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\\.)+[a-z]{2,63}/?\\z"
            options:NSRegularExpressionSearch | NSCaseInsensitiveSearch].location == NSNotFound ||
        [@[@"local", @"localhost", @"lan", @"home", @"corp", @"internal", @"arpa", @"onion"]
            containsObject:[host componentsSeparatedByString:@"."].lastObject]) return nil;
    return [NSURL URLWithString:[NSString stringWithFormat:@"https://%@/", host]];
}

static BOOL publicAddress(struct in_addr address) {
    // Restrict discovery to ordinary public IPv4 unicast. This deliberately
    // declines IPv6-only sites, including translated and scoped addresses.
    static const struct { const char *network; unsigned bits; } special[] = {
        {"0.0.0.0", 8}, {"10.0.0.0", 8}, {"100.64.0.0", 10}, {"127.0.0.0", 8},
        {"169.254.0.0", 16}, {"172.16.0.0", 12}, {"192.0.0.0", 24}, {"192.0.2.0", 24},
        {"192.31.196.0", 24}, {"192.52.193.0", 24}, {"192.88.99.0", 24}, {"192.168.0.0", 16},
        {"192.175.48.0", 24}, {"198.18.0.0", 15}, {"198.51.100.0", 24}, {"203.0.113.0", 24},
        {"224.0.0.0", 3}
    };
    for (size_t i = 0; i < sizeof special / sizeof *special; ++i) {
        struct in_addr prefix;
        if (inet_pton(AF_INET, special[i].network, &prefix) != 1 ||
            !(ntohl(address.s_addr ^ prefix.s_addr) >> (32 - special[i].bits))) return NO;
    }
    // A LAN can use public address space. Decline directly attached subnets
    // and point-to-point peers, and fail closed if we cannot inspect them.
    struct ifaddrs *list = NULL;
    if (getifaddrs(&list) || !list) return NO;
    BOOL remote = NO;
    for (struct ifaddrs *item = list; item; item = item->ifa_next) {
        if (!item->ifa_addr || item->ifa_addr->sa_family != AF_INET) continue;
        const struct sockaddr_in *local = (const void *)item->ifa_addr;
        const struct sockaddr_in *mask = (const void *)item->ifa_netmask;
        const struct sockaddr_in *peer = (const void *)item->ifa_dstaddr;
        if (!mask || !((local->sin_addr.s_addr ^ address.s_addr) & mask->sin_addr.s_addr) ||
            (peer && peer->sin_family == AF_INET && peer->sin_addr.s_addr == address.s_addr)) {
            remote = NO;
            break;
        }
        remote = YES;
    }
    freeifaddrs(list);
    return remote;
}

// Inspect every address *at socket creation*, including retries. There is no
// preliminary hostname check followed by a second, unguarded DNS lookup.
static curl_socket_t openPublic(void *context, curlsocktype purpose, struct curl_sockaddr *target) {
    if (!active(context) || purpose != CURLSOCKTYPE_IPCXN || target->family != AF_INET ||
        target->socktype != SOCK_STREAM || target->addrlen != sizeof(struct sockaddr_in))
        return CURL_SOCKET_BAD;
    struct sockaddr_in address;
    memcpy(&address, &target->addr, sizeof address);
    if (address.sin_family != AF_INET || ntohs(address.sin_port) != 443 ||
        !publicAddress(address.sin_addr) || !active(context)) return CURL_SOCKET_BAD;
    return socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
}

static int beforeGET(void *context, char *peer, char *local, int port, int localPort) {
    (void)local; (void)localPort;
    struct in_addr address;
    return active(context) && port == 443 && peer && inet_pton(AF_INET, peer, &address) == 1 &&
        publicAddress(address) && active(context) ? CURL_PREREQFUNC_OK : CURL_PREREQFUNC_ABORT;
}

static int progress(void *context, curl_off_t total, curl_off_t received,
                    curl_off_t sending, curl_off_t sent) {
    (void)sending; (void)sent;
    Fetch *f = context;
    if (!active(f) || total > (curl_off_t)f->allowance || received > (curl_off_t)f->allowance)
        return 1;
    if (received > (curl_off_t)f->received) f->received = (size_t)received;
    return 0;
}

static size_t headerBytes(char *bytes, size_t size, size_t count, void *context) {
    (void)bytes;
    Fetch *f = context;
    if (!active(f) || size != 1 || count > MaxHeaders - f->headers) return 0;
    f->headers += count;
    return count;
}

static size_t bodyBytes(char *bytes, size_t size, size_t count, void *context) {
    Fetch *f = context;
    // Enforce the limit on decoded bytes even if the server omits the length.
    if (!active(f) || size != 1 || count > f->allowance - f->body.length) return 0;
    [f->body appendBytes:bytes length:count];
    return count;
}

static NSString *singleHeader(CURL *handle, const char *name) {
    struct curl_header *field = NULL;
    if (curl_easy_header(handle, name, 0, CURLH_HEADER, -1, &field) != CURLHE_OK ||
        !field || field->amount != 1 || !field->value) return nil;
    return [NSString stringWithCString:field->value encoding:NSASCIIStringEncoding];
}

static long request(CURL *handle, NSURL *source, Fetch *f) {
    // A fresh easy handle per hop has no shared connection, cookie engine or
    // persistent storage. Refuse the request if any option is unsupported.
    uint64_t now = nowMS();
    if (now >= f->deadline || f->ticket != generation || !f->allowance) return 0;
#define SET(option, value) if (curl_easy_setopt(handle, CURLOPT_##option, value) != CURLE_OK) return 0
    SET(URL, source.absoluteString.UTF8String);
    SET(PROTOCOLS_STR, "https");
    SET(HTTPGET, 1L);
    SET(USERAGENT, "BloodDrive Studio");
    SET(PROXY, "");
    SET(NETRC, (long)CURL_NETRC_IGNORED);
    SET(DISALLOW_USERNAME_IN_URL, 1L);
    SET(FOLLOWLOCATION, 0L);
    SET(SSL_VERIFYHOST, 2L);
    SET(SSL_VERIFYPEER, 1L);
    SET(SSL_SESSIONID_CACHE, 0L);
    SET(DNS_CACHE_TIMEOUT, 0L);
    SET(IPRESOLVE, (long)CURL_IPRESOLVE_V4);
    SET(OPENSOCKETFUNCTION, openPublic);
    SET(OPENSOCKETDATA, f);
    SET(PREREQFUNCTION, beforeGET);
    SET(PREREQDATA, f);
    SET(NOSIGNAL, 1L);
    SET(TIMEOUT_MS, (long)(f->deadline - now));
    SET(NOPROGRESS, 0L);
    SET(XFERINFOFUNCTION, progress);
    SET(XFERINFODATA, f);
    SET(MAXFILESIZE_LARGE, (curl_off_t)f->allowance);
    SET(ACCEPT_ENCODING, "gzip, deflate");
    SET(HEADERFUNCTION, headerBytes);
    SET(HEADERDATA, f);
    SET(WRITEFUNCTION, bodyBytes);
    SET(WRITEDATA, f);
#undef SET
    long status = 0;
    if (!active(f) || curl_easy_perform(handle) != CURLE_OK || !active(f) ||
        curl_easy_getinfo(handle, CURLINFO_RESPONSE_CODE, &status) != CURLE_OK) return 0;
    return status;
}

static NSURL *discover(NSURL *source, NSString *query, uint64_t ticket, uint64_t deadline) {
    Fetch f = { .ticket = ticket, .deadline = deadline, .allowance = MaxHTML };
    for (int hop = 0; hop <= 1 && active(&f); ++hop) {
        CURL *handle = curl_easy_init();
        if (!handle) return nil;
        f.body = [NSMutableData data];
        long code = request(handle, source, &f);
        NSString *field = code ? singleHeader(handle, code == 200 ? "Content-Type" : "Location") : nil;
        curl_easy_cleanup(handle);
        if (!field.length || !active(&f)) return nil;
        if (code == 200) {
            NSString *type = [[field componentsSeparatedByString:@";"].firstObject
                stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
            if (![type.lowercaseString isEqual:@"text/html"] || !f.body.length) return nil;
            NSURL *url = bd_search_url(f.body, source, query);
            return [url.absoluteString hasPrefix:source.absoluteString] && !url.baseURL &&
                [url.host isEqual:source.host] && !url.user && !url.password && !url.port &&
                !url.fragment && url.query.length ? url : nil;
        }
        if (hop || (code != 301 && code != 302 && code != 303 && code != 307 && code != 308)) return nil;
        NSURL *next = homepage([NSURL URLWithString:field encodingInvalidCharacters:NO]);
        NSString *alias = [source.host hasPrefix:@"www."] ? [source.host substringFromIndex:4]
            : [@"www." stringByAppendingString:source.host];
        if (![next.host isEqual:alias]) return nil;
        source = next;
        f.allowance -= MAX(f.body.length, f.received);
        f.received = 0;
    }
    return nil;
}

void bd_discovery_reset(void) {
    ++generation;
    state = -1;
    expires = 0;
    result = nil;
}

int32_t bd_discovery_status(void) {
    // Stop waiting even if an OS callback has not yet returned to libcurl.
    if (state == 1 && nowMS() >= expires) bd_discovery_reset();
    return state;
}
NSURL *bd_discovery_result(void) { return result; }

int32_t bd_discovery_start(NSURL *destination, NSString *query) {
    bd_discovery_reset();
    NSURL *source = homepage(destination);
    if (!source || !query.length || [query lengthOfBytesUsingEncoding:NSUTF8StringEncoding] > 300 ||
        ![query stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length ||
        [query rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].length ||
        [query rangeOfCharacterFromSet:NSCharacterSet.newlineCharacterSet].length) return -1;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        if (curl_global_init(CURL_GLOBAL_DEFAULT) != CURLE_OK) return;
        curl_version_info_data *info = curl_version_info(CURLVERSION_NOW);
        if (info && (info->features & CURL_VERSION_ASYNCHDNS))
            worker = dispatch_queue_create("app.blooddrive.studio.discovery", DISPATCH_QUEUE_SERIAL);
    });
    if (!worker) return -1;
    uint64_t ticket = generation, deadline = nowMS() + TimeoutMS;
    NSString *literal = [query copy];
    expires = deadline;
    state = 1;
    dispatch_async(worker, ^{
        @autoreleasepool {
            NSURL *url = discover(source, literal, ticket, deadline);
            dispatch_async(dispatch_get_main_queue(), ^{
                if (ticket != generation) return;
                result = nowMS() < deadline ? url : nil;
                state = result ? 2 : -1;
            });
        }
    });
    return 1;
}
