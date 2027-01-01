// One approved, in-memory HTTPS POST at a time. Blood owns the JSON and
// decides when to ask for a request. Only the native adapter sees credentials.
#import <Foundation/Foundation.h>
#import "Bedrock.h"
#import "Connections.h"
#import "Drive.h"

enum { MaxRequest = 8 * 1024 * 1024, MaxReply = 1024 * 1024 };

// The FFI and delegate callbacks all run on the main thread. Session identity
// protects a newer request from queued callbacks after Stop or disconnect.
static NSURLSession *activeSession;
static NSMutableData *reply;
static NSData *requestSecret;
static BOOL eventStream;
static int32_t requestEpoch, requestProvider;
// Offsets into reply, never pointers into mutable storage. The last snapshot
// remains stable across callbacks until the next drain, failure or Stop.
static NSUInteger snapshotStart, drained, available;
// 0 idle, 1 active, 2 ready. Errors return -1 (invalid), -2 (unconfigured),
// -3 (timed out or cancelled), or the negated HTTP status. Discard error bodies.
static int32_t httpState;

static int32_t endRequest(int32_t state) {
    NSURLSession *session = activeSession;
    activeSession = nil;
    httpState = state;
    requestSecret = nil;
    if (state != 2) {
        requestEpoch = requestProvider = 0;
        reply = nil;
        eventStream = NO;
        snapshotStart = drained = available = 0;
    }
    [session invalidateAndCancel];
    return state;
}

// A replacement key or endpoint can keep the same adapter and model.
// Revoke the whole request, including already buffered bytes at EOF.
static BOOL currentRoute(void) {
    if (requestEpoch > 0 && bd_provider_epoch() == requestEpoch &&
        bd_provider() == requestProvider) return YES;
    if (httpState > 0) endRequest(-2);
    return NO;
}

void bd_http_cancel(void) { endRequest(0); }
int32_t bd_http_state(void) { currentRoute(); return httpState; }
int32_t bd_http_length(void) { return bd_http_state() == 2 ? (int32_t)reply.length : 0; }
int32_t bd_http_byte(int32_t index) {
    // Poll and drain occur in a single main-thread turn.
    if (httpState != 2 || index < 0 || (NSUInteger)index >= reply.length) return -1;
    return ((const uint8_t *)reply.bytes)[index];
}

// Call length once per poll, including after success. The snapshot contains
// only newly validated SSE bytes. Blood handles framing and provider formats.
int32_t bd_stream_length(void) {
    if (!currentRoute()) return 0;
    snapshotStart = drained;
    drained = available;
    return (int32_t)(drained - snapshotStart);
}

int32_t bd_stream_byte(int32_t index) {
    if (index < 0 || (NSUInteger)index >= drained - snapshotStart) return -1;
    return ((const uint8_t *)reply.bytes)[snapshotStart + (NSUInteger)index];
}

// API keys are restricted to visible ASCII. Neither an echoed credential nor
// a UTF-8 sequence can cross a line break, even when callbacks split a line.
static BOOL validateThrough(NSUInteger end) {
    if (end == available) return YES;
    NSRange range = NSMakeRange(available, end - available);
    const uint8_t *bytes = reply.bytes;
    if (!requestSecret.length ||
        [reply rangeOfData:requestSecret options:0 range:range].location != NSNotFound ||
        ![[NSString alloc] initWithBytes:bytes + range.location
                                 length:range.length encoding:NSUTF8StringEncoding]) return NO;
    if (eventStream) available = end;
    return YES;
}

@interface BDTransport : NSObject <NSURLSessionDataDelegate>
@end

@implementation BDTransport
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task
        willPerformHTTPRedirection:(NSHTTPURLResponse *)response
        newRequest:(NSURLRequest *)request
        completionHandler:(void (^)(NSURLRequest *))completion {
    // Never forward a prompt, screenshot or authentication header.
    completion(nil);
    if (session == activeSession) endRequest(-(int32_t)response.statusCode);
}

- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task
        didReceiveResponse:(NSURLResponse *)response
        completionHandler:(void (^)(NSURLSessionResponseDisposition))completion {
    if (session != activeSession || !currentRoute()) {
        completion(NSURLSessionResponseCancel);
        return;
    }
    NSInteger status = [response isKindOfClass:NSHTTPURLResponse.class]
        ? ((NSHTTPURLResponse *)response).statusCode : 0;
    if (reply || status != 200 || response.expectedContentLength > MaxReply ||
        ![response.URL isEqual:task.originalRequest.URL]) {
        completion(NSURLSessionResponseCancel);
        endRequest(status >= 300 && status <= 599 ? -(int32_t)status : -1);
        return;
    }
    eventStream = [response.MIMEType.lowercaseString isEqual:@"text/event-stream"];
    reply = [NSMutableData data];
    completion(NSURLSessionResponseAllow);
}

- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task
        didReceiveData:(NSData *)data {
    if (session != activeSession || !currentRoute()) return;
    // Check the decoded size even for chunked or compressed responses.
    if (!reply || data.length > MaxReply - reply.length) {
        endRequest(-1);
        return;
    }
    NSUInteger prior = reply.length;
    [reply appendData:data];
    if (!eventStream) return;
    // Search only the new bytes, keeping incomplete lines private without
    // repeatedly scanning a long line that arrives in tiny fragments.
    const uint8_t *bytes = reply.bytes;
    for (NSUInteger i = reply.length; i > prior; --i) {
        if (bytes[i - 1] == '\n' || bytes[i - 1] == '\r') {
            if (!validateThrough(i)) endRequest(-1);
            break;
        }
    }
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task
        didCompleteWithError:(NSError *)error {
    if (session != activeSession || !currentRoute()) return;
    if (error) {
        BOOL stopped = [error.domain isEqual:NSURLErrorDomain] &&
            (error.code == NSURLErrorTimedOut || error.code == NSURLErrorCancelled);
        endRequest(stopped ? -3 : -1);
        return;
    }
    // Validate the whole JSON body or the final, possibly unterminated SSE line.
    endRequest(reply.length && validateThrough(reply.length) ? 2 : -1);
}
@end

static NSURL *destination(int32_t provider, NSString *endpoint) {
    if (!endpoint.length) return nil;
    switch (provider) {
        case BDOpenAI:
            if (![endpoint isEqual:@"https://api.openai.com/v1/responses"]) return nil;
            break;
        case BDAnthropic:
            if (![endpoint isEqual:@"https://api.anthropic.com/v1/messages"]) return nil;
            break;
        case BDBedrock:
            if (!BDBedrockValidEndpoint(endpoint, bd_bedrock_model())) return nil;
            break;
        case BDCustom: break;
        default: return nil;
    }
    NSURL *url = [NSURL URLWithString:endpoint encodingInvalidCharacters:NO];
    if (![url.scheme.lowercaseString isEqual:@"https"] || !url.host.length ||
        url.user || url.password || url.query || url.fragment ||
        (url.port && (url.port.integerValue < 1 || url.port.integerValue > 65535))) return nil;
    return url;
}

int32_t bd_http_start(const uint8_t *body, uint64_t n) {
    @autoreleasepool {
        if (activeSession) return -2;
        endRequest(0);
        int32_t epoch = bd_provider_epoch();
        if (epoch <= 0) return endRequest(-2);
        int32_t provider = bd_provider();
        NSURL *url = destination(provider, bd_endpoint());
        if (!url) return endRequest(-2);
        NSString *key = bd_api_key();
        if (!key.length || key.length > 8192) return endRequest(-2);
        for (NSUInteger i = 0; i < key.length; ++i) {
            unichar c = [key characterAtIndex:i];
            if (c < 0x21 || c > 0x7e) return endRequest(-2);
        }
        if (!body || !n || n > MaxRequest ||
            ![[NSString alloc] initWithBytes:body length:n encoding:NSUTF8StringEncoding])
            return endRequest(-1);

        NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url
            cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:30];
        request.HTTPMethod = @"POST";
        request.HTTPBody = [NSData dataWithBytes:body length:n];
        request.HTTPShouldHandleCookies = NO;
        [request setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
        [request setValue:@"text/event-stream, application/json" forHTTPHeaderField:@"Accept"];
        requestSecret = [key dataUsingEncoding:NSUTF8StringEncoding];
        if (provider == BDAnthropic) {
            [request setValue:key forHTTPHeaderField:@"x-api-key"];
            [request setValue:@"2023-06-01" forHTTPHeaderField:@"anthropic-version"];
        } else {
            [request setValue:[@"Bearer " stringByAppendingString:key] forHTTPHeaderField:@"Authorization"];
        }
        NSURLSessionConfiguration *config = NSURLSessionConfiguration.ephemeralSessionConfiguration;
        config.URLCache = nil;
        config.URLCredentialStorage = nil;
        config.HTTPCookieStorage = nil;
        config.HTTPShouldSetCookies = NO;
        config.timeoutIntervalForResource = 90;
        if (epoch != bd_provider_epoch() || provider != bd_provider()) return endRequest(-2);
        requestEpoch = epoch;
        requestProvider = provider;
        activeSession = [NSURLSession sessionWithConfiguration:config
            delegate:[BDTransport new] delegateQueue:NSOperationQueue.mainQueue];
        httpState = 1;
        [[activeSession dataTaskWithRequest:request] resume];
        return 1;
    }
}
