// The real discovery and HTML parser run against a fake clock, interface list,
// sockets and libcurl. No system resolver, browser or network client is linked.
#import "../mac/Discovery.h"
#include <arpa/inet.h>
#include <curl/curl.h>
#include <ifaddrs.h>
#include <time.h>

#define CHECK(c) do { if (!(c)) { fprintf(stderr, "FAIL DiscoveryQA.m:%d  %s\n", __LINE__, #c); exit(1); } } while (0)

static _Atomic uint64_t milliseconds;
static uint64_t fakeClock(clockid_t source) {
    CHECK(source == CLOCK_MONOTONIC_RAW);
    return milliseconds * 1000000;
}

static struct sockaddr_in address(const char *ip) {
    struct sockaddr_in a = {.sin_len = sizeof a, .sin_family = AF_INET, .sin_port = htons(443)};
    CHECK(inet_pton(AF_INET, ip, &a.sin_addr) == 1);
    return a;
}

static BOOL unavailable;
static int interfaces(struct ifaddrs **out) {
    if (unavailable) return -1;
    static struct sockaddr_in lan, mask, peer;
    static struct ifaddrs entry;
    lan = address("9.8.7.6");
    mask = address("255.255.255.0");
    peer = address("8.8.4.4");
    entry.ifa_addr = (void *)&lan;
    entry.ifa_netmask = (void *)&mask;
    entry.ifa_dstaddr = (void *)&peer;
    *out = &entry;
    return 0;
}

static int sockets;
static int fakeSocket(int family, int type, int protocol) {
    CHECK(family == AF_INET && type == SOCK_STREAM && protocol == IPPROTO_TCP);
    ++sockets;
    return 42;
}

static CURLcode initialize(long flags) {
    CHECK(flags == CURL_GLOBAL_DEFAULT);
    return CURLE_OK;
}

static curl_version_info_data *versionInfo(CURLversion version) {
    CHECK(version == CURLVERSION_NOW);
    static curl_version_info_data info = {.features = CURL_VERSION_ASYNCHDNS};
    return &info;
}

static CURL *create(void);
static CURLcode configure(CURL *handle, CURLoption option, ...);
static CURLcode perform(CURL *handle);
static CURLcode responseCode(CURL *handle, CURLINFO info, long *code);
static CURLHcode fakeField(CURL *handle, const char *name, size_t index, unsigned origin, int request,
                       struct curl_header **out);
static void destroy(CURL *handle);

#define clock_gettime_nsec_np fakeClock
#define getifaddrs interfaces
#define freeifaddrs(list) ((void)(list))
#define socket fakeSocket
#define curl_global_init initialize
#define curl_version_info versionInfo
#define curl_easy_init create
#undef curl_easy_setopt
#define curl_easy_setopt configure
#define curl_easy_perform perform
#undef curl_easy_getinfo
#define curl_easy_getinfo responseCode
#define curl_easy_header fakeField
#define curl_easy_cleanup destroy
#import "../mac/Discovery.m"

static NSArray<NSDictionary *> *fixtures;
static NSDictionary *response;
static NSMutableArray<NSString *> *requests;
static NSMutableSet<NSNumber *> *options;
static NSString *endpoint;
static Fetch *fetch;
static long timeout;
static BOOL opened, rejectOption;
static dispatch_semaphore_t entered, releaseTransfer;

static CURL *create(void) {
    CHECK(!opened && !NSThread.isMainThread);
    opened = YES;
    options = [NSMutableSet set];
    endpoint = nil;
    response = nil;
    fetch = NULL;
    return (CURL *)&opened;
}

static void destroy(CURL *handle) {
    CHECK(handle == (CURL *)&opened && opened);
    opened = NO;
}

static CURLcode configure(CURL *handle, CURLoption option, ...) {
    CHECK(handle == (CURL *)&opened && opened);
    if (rejectOption && option == CURLOPT_OPENSOCKETFUNCTION) return CURLE_UNKNOWN_OPTION;
    [options addObject:@(option)];
    va_list args;
    va_start(args, option);
    switch (option) {
        case CURLOPT_URL: endpoint = @(va_arg(args, const char *)); break;
        case CURLOPT_PROTOCOLS_STR: CHECK(!strcmp(va_arg(args, char *), "https")); break;
        case CURLOPT_PROXY: CHECK(!strlen(va_arg(args, char *))); break;
        case CURLOPT_USERAGENT: CHECK(!strcmp(va_arg(args, char *), "BloodDrive Studio")); break;
        case CURLOPT_ACCEPT_ENCODING: CHECK(!strcmp(va_arg(args, char *), "gzip, deflate")); break;
        case CURLOPT_DISALLOW_USERNAME_IN_URL: case CURLOPT_HTTPGET:
        case CURLOPT_SSL_VERIFYPEER: case CURLOPT_NOSIGNAL: CHECK(va_arg(args, long) == 1); break;
        case CURLOPT_SSL_VERIFYHOST: CHECK(va_arg(args, long) == 2); break;
        case CURLOPT_IPRESOLVE: CHECK(va_arg(args, long) == CURL_IPRESOLVE_V4); break;
        case CURLOPT_NETRC: CHECK(va_arg(args, long) == CURL_NETRC_IGNORED); break;
        case CURLOPT_FOLLOWLOCATION: case CURLOPT_NOPROGRESS: case CURLOPT_DNS_CACHE_TIMEOUT:
        case CURLOPT_SSL_SESSIONID_CACHE: CHECK(va_arg(args, long) == 0); break;
        case CURLOPT_TIMEOUT_MS: timeout = va_arg(args, long); break;
        case CURLOPT_MAXFILESIZE_LARGE: CHECK(va_arg(args, curl_off_t) == (curl_off_t)fetch->allowance); break;
        case CURLOPT_OPENSOCKETFUNCTION: CHECK(va_arg(args, curl_opensocket_callback) == openPublic); break;
        case CURLOPT_PREREQFUNCTION: CHECK(va_arg(args, curl_prereq_callback) == beforeGET); break;
        case CURLOPT_XFERINFOFUNCTION: CHECK(va_arg(args, curl_xferinfo_callback) == progress); break;
        case CURLOPT_WRITEFUNCTION: CHECK(va_arg(args, curl_write_callback) == bodyBytes); break;
        case CURLOPT_HEADERFUNCTION: CHECK(va_arg(args, curl_write_callback) == headerBytes); break;
        case CURLOPT_OPENSOCKETDATA: fetch = va_arg(args, Fetch *); break;
        case CURLOPT_WRITEDATA: case CURLOPT_HEADERDATA: case CURLOPT_XFERINFODATA:
        case CURLOPT_PREREQDATA: CHECK(fetch && fetch == va_arg(args, Fetch *)); break;
        default: CHECK(0); // No cookies, credentials, custom headers or request body.
    }
    va_end(args);
    return CURLE_OK;
}

static struct curl_sockaddr target(const char *ip) {
    struct sockaddr_in a = address(ip);
    struct curl_sockaddr t = {.family = AF_INET, .socktype = SOCK_STREAM, .addrlen = sizeof a};
    memcpy(&t.addr, &a, sizeof a);
    return t;
}

static CURLcode perform(CURL *handle) {
    CHECK(opened && handle && fetch && !NSThread.isMainThread);
    CHECK(options.count == 28 && timeout > 0 && timeout <= TimeoutMS);
    CHECK((NSUInteger)timeout == fetch->deadline - nowMS());
    CHECK(requests.count < fixtures.count);
    response = fixtures[requests.count];
    [requests addObject:endpoint];
    if ([response[@"block"] boolValue]) {
        dispatch_semaphore_signal(entered);
        dispatch_semaphore_wait(releaseTransfer, DISPATCH_TIME_FOREVER);
        CHECK(progress(fetch, 0, 0, 0, 0) && !bodyBytes("x", 1, 1, fetch));
        CHECK(beforeGET(fetch, "8.8.8.8", NULL, 443, 0) == CURL_PREREQFUNC_ABORT);
        return CURLE_ABORTED_BY_CALLBACK;
    }
    NSString *ip = response[@"ip"] ?: @"8.8.8.8";
    struct curl_sockaddr t = target(ip.UTF8String);
    if (openPublic(fetch, CURLSOCKTYPE_IPCXN, &t) == CURL_SOCKET_BAD) return CURLE_COULDNT_CONNECT;
    NSString *peer = response[@"peer"] ?: ip;
    if (beforeGET(fetch, (char *)peer.UTF8String, NULL, 443, 0)) return CURLE_ABORTED_BY_CALLBACK;
    milliseconds += [response[@"delay"] unsignedLongLongValue];
    if ([response[@"error"] boolValue]) return CURLE_PEER_FAILED_VERIFICATION;
    if (progress(fetch, [response[@"total"] longLongValue], [response[@"received"] longLongValue], 0, 0))
        return CURLE_ABORTED_BY_CALLBACK;
    size_t headers = [response[@"headers"] unsignedIntegerValue] ?: 120;
    if (headerBytes(NULL, 1, headers, fetch) != headers) return CURLE_WRITE_ERROR;
    NSData *body = response[@"body"] ?: [@"<form action='/search'><input type='search' name='q'></form>"
        dataUsingEncoding:NSUTF8StringEncoding];
    for (size_t i = 0; i < body.length; i += 16384) {
        size_t n = MIN(16384, body.length - i);
        if (bodyBytes((char *)body.bytes + i, 1, n, fetch) != n) return CURLE_WRITE_ERROR;
    }
    return CURLE_OK;
}

static CURLcode responseCode(CURL *handle, CURLINFO info, long *code) {
    CHECK(opened && handle && info == CURLINFO_RESPONSE_CODE);
    *code = [response[@"code"] longValue] ?: 200;
    return CURLE_OK;
}

static CURLHcode fakeField(CURL *handle, const char *name, size_t index, unsigned origin, int request,
                       struct curl_header **out) {
    CHECK(opened && handle && index == 0 && origin == CURLH_HEADER && request == -1);
    static struct curl_header entry;
    NSString *value = !strcmp(name, "Content-Type") ? response[@"type"] ?: @"Text/HTML; charset=utf-8"
                                                   : response[@"location"];
    if (!value) return CURLHE_MISSING;
    entry.amount = [response[@"duplicate"] boolValue] ? 2 : 1;
    entry.value = (char *)value.UTF8String;
    *out = &entry;
    return CURLHE_OK;
}

static NSString *const base = @"https://shop.example/";
static NSString *const alias = @"https://www.shop.example/";

static void begin(NSString *site, NSArray *replies) {
    fixtures = replies;
    requests = [NSMutableArray array];
    CHECK(bd_discovery_start([NSURL URLWithString:site], @"boots & pluie") == 1);
    CHECK(!bd_discovery_result());
}

static void finish(NSArray *expected, NSString *host) {
    dispatch_sync(worker, ^{});
    while (bd_discovery_status() == 1)
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.001]];
    CHECK(!opened && [requests isEqual:expected]);
    if (!host) CHECK(bd_discovery_status() == -1 && !bd_discovery_result());
    else {
        CHECK(bd_discovery_status() == 2);
        CHECK([bd_discovery_result().absoluteString isEqual:
            [host stringByAppendingString:@"search?q=boots%20%26%20pluie"]]);
    }
}

static void addresses(void) {
    Fetch f = {.ticket = generation, .deadline = nowMS() + 100};
    for (NSString *ip in @[@"0.0.0.0", @"10.255.255.255", @"100.64.0.0", @"100.127.255.255",
            @"127.0.0.1", @"169.254.169.254", @"172.16.0.0", @"172.31.255.255", @"192.0.0.5",
            @"192.0.2.5", @"192.88.99.1", @"192.168.4.1", @"198.18.0.1", @"198.19.255.255",
            @"198.51.100.5", @"203.0.113.5", @"224.0.0.1", @"255.255.255.255", @"9.8.7.200",
            @"9.8.7.6", @"8.8.4.4"]) {
        struct curl_sockaddr t = target(ip.UTF8String);
        CHECK(openPublic(&f, CURLSOCKTYPE_IPCXN, &t) == CURL_SOCKET_BAD);
    }
    struct curl_sockaddr t = target("8.8.8.8");
    unavailable = YES;
    CHECK(openPublic(&f, CURLSOCKTYPE_IPCXN, &t) == CURL_SOCKET_BAD);
    unavailable = NO;
    t.family = AF_INET6;
    CHECK(openPublic(&f, CURLSOCKTYPE_IPCXN, &t) == CURL_SOCKET_BAD);
    t.family = AF_INET;
    ((struct sockaddr_in *)(void *)&t.addr)->sin_port = htons(80);
    CHECK(openPublic(&f, CURLSOCKTYPE_IPCXN, &t) == CURL_SOCKET_BAD && sockets == 0);
    puts("PASS  Special addresses, directly attached LAN, peer, unknown interfaces, IPv6 and ports");
}

static void origins(void) {
    for (NSString *bad in @[@"http://shop.example/", @"https://localhost", @"https://machine.local",
            @"https://127.0.0.1", @"https://[::1]", @"https://shop.example:443/",
            @"https://user@shop.example", @"https://shop.example/?q=x", @"https://shop.example/#x",
            @"https://shop.example/page", @"https://shop.example//", @"https://xn--name.example"]) {
        CHECK(bd_discovery_start([NSURL URLWithString:bad], @"boots") == -1);
    }
    CHECK(bd_discovery_start([NSURL URLWithString:base], @" ") == -1);
    CHECK(bd_discovery_start([NSURL URLWithString:base], @"one\ntwo") == -1);
    CHECK(!worker && !sockets);
    begin(@"https://SHOP.example", @[@{}]);
    finish(@[base], base);
    NSDictionary *redirect = @{@"code":@301, @"location":alias, @"delay":@300};
    begin(base, @[redirect, @{}]);
    finish(@[base, alias], alias);
    begin(alias, @[@{@"code":@308, @"location":@"https://shop.example"}, @{}]);
    finish(@[alias, base], base);
    begin(base, @[redirect, @{@"code":@302, @"location":base}]);
    finish(@[base, alias], nil);
    for (NSString *bad in @[@"https://other.example/", @"https://www.shop.example.other/",
            @"https://www.shop.example/login", @"https://www.shop.example/?next=x",
            @"http://www.shop.example/", @"//www.shop.example/", @"https://www.shop.example:443/"]) {
        begin(base, @[@{@"code":@302, @"location":bad}]);
        finish(@[base], nil);
    }
    begin(base, @[@{@"code":@307, @"location":alias, @"duplicate":@YES}]);
    finish(@[base], nil);
    int prior = sockets;
    begin(base, @[redirect, @{@"ip":@"127.0.0.1"}]);
    finish(@[base, alias], nil);
    CHECK(sockets == prior + 1);
    puts("PASS  Homepage-only GET, no query or credentials, canonical www redirects and per-hop DNS checks");
}

static void limits(void) {
    rejectOption = YES;
    begin(base, @[@{}]);
    finish(@[], nil);
    rejectOption = NO;
    NSMutableData *huge = [NSMutableData dataWithLength:MaxHTML + 1];
    memset(huge.mutableBytes, ' ', huge.length);
    for (NSDictionary *bad in @[@{@"error":@YES}, @{@"peer":@"192.168.3.4"}, @{@"delay":@(TimeoutMS)},
            @{@"headers":@(MaxHeaders + 1)}, @{@"total":@(MaxHTML + 1)}, @{@"received":@(MaxHTML + 1)},
            @{@"code":@401}, @{@"code":@404}, @{@"code":@206}, @{@"type":@"text/plain"},
            @{@"type":@"text/htmlx"}, @{@"duplicate":@YES}, @{@"body":[NSData data]},
            @{@"body":huge}, @{@"body":[@"<p>No form</p>" dataUsingEncoding:NSUTF8StringEncoding]}]) {
        begin(base, @[bad]);
        finish(@[base], nil);
    }
    begin(base, @[@{@"code":@301, @"location":alias, @"delay":@(TimeoutMS - 1)}, @{@"delay":@1}]);
    finish(@[base, alias], nil);
    begin(base, @[@{@"code":@301, @"location":alias, @"received":@(MaxHTML - 1)}, @{}]);
    finish(@[base, alias], nil);
    puts("PASS  Required options, peer, TLS, HTTP, MIME, missing form, cumulative time and byte limits");
}

static void stop(void) {
    entered = dispatch_semaphore_create(0);
    releaseTransfer = dispatch_semaphore_create(0);
    for (int i = 0; i < 2; ++i) {
        begin(base, @[@{@"block":@YES}]);
        dispatch_semaphore_wait(entered, DISPATCH_TIME_FOREVER);
        CHECK(bd_discovery_status() == 1);
        if (i == 0) bd_discovery_reset();
        else milliseconds += TimeoutMS; // The worker is still blocked.
        CHECK(bd_discovery_status() == -1 && !bd_discovery_result());
        dispatch_semaphore_signal(releaseTransfer);
        dispatch_sync(worker, ^{});
    }
    begin(base, @[@{}]);
    dispatch_sync(worker, ^{}); // The first success is queued but has not run.
    begin(alias, @[@{}]);
    finish(@[alias], alias);
    bd_discovery_reset();
    CHECK(bd_discovery_status() == -1 && !bd_discovery_result());
    puts("PASS  Stop cancels an in-flight request, stale completions cannot replace a correction");
}

int main(void) {
    @autoreleasepool {
        alarm(15);
        addresses();
        origins();
        limits();
        stop();
    }
    return 0;
}
