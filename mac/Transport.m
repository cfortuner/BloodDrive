// One approved, in-memory HTTPS POST at a time. Blood owns the JSON and
// decides when to ask for a request. Only the native adapter sees credentials.
#import <Foundation/Foundation.h>
#import "Connections.h"

enum { MaxRequest = 8 * 1024 * 1024, MaxReply = 1024 * 1024 };

// The FFI and delegate callbacks all run on the main thread. Session identity
// protects a newer request from queued callbacks after Stop or disconnect.
static NSURLSession *activeSession;
static NSMutableData *reply;
// 0 idle, 1 active, 2 ready. Errors return -1 (invalid), -2 (unconfigured),
// -3 (timed out or cancelled), or the negated HTTP status. Discard error bodies.
static int32_t httpState;

static int32_t endRequest(int32_t state) {
    NSURLSession *session = activeSession;
    activeSession = nil;
    httpState = state;
    if (state != 2) reply = nil;
    [session invalidateAndCancel];
    return state;
}

void bd_http_cancel(void) { endRequest(0); }
int32_t bd_http_state(void) { return httpState; }
int32_t bd_http_length(void) { return httpState == 2 ? (int32_t)reply.length : 0; }
int32_t bd_http_byte(int32_t index) {
    if (index < 0 || index >= bd_http_length()) return -1;
    return ((const uint8_t *)reply.bytes)[index];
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
    if (session != activeSession) {
        completion(NSURLSessionResponseCancel);
        return;
    }
    NSInteger status = [response isKindOfClass:NSHTTPURLResponse.class]
        ? ((NSHTTPURLResponse *)response).statusCode : 0;
    if (status < 200 || status >= 300 || response.expectedContentLength > MaxReply) {
        completion(NSURLSessionResponseCancel);
        endRequest(status >= 300 && status <= 599 ? -(int32_t)status : -1);
        return;
    }
    reply = [NSMutableData data];
    completion(NSURLSessionResponseAllow);
}

- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task
        didReceiveData:(NSData *)data {
    if (session != activeSession) return;
    // Check the decoded size even for chunked or compressed responses.
    if (!reply || data.length > MaxReply - reply.length) {
        endRequest(-1);
        return;
    }
    [reply appendData:data];
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task
        didCompleteWithError:(NSError *)error {
    if (session != activeSession) return;
    if (error) {
        BOOL stopped = [error.domain isEqual:NSURLErrorDomain] &&
            (error.code == NSURLErrorTimedOut || error.code == NSURLErrorCancelled);
        endRequest(stopped ? -3 : -1);
        return;
    }
    if (!reply.length || ![[NSString alloc] initWithData:reply encoding:NSUTF8StringEncoding]) {
        endRequest(-1);
        return;
    }
    // A misconfigured gateway might echo the client's request headers.
    NSString *token = [task.originalRequest valueForHTTPHeaderField:@"x-api-key"];
    if (!token) {
        NSString *auth = [task.originalRequest valueForHTTPHeaderField:@"Authorization"];
        if ([auth hasPrefix:@"Bearer "]) token = [auth substringFromIndex:7];
    }
    NSData *secret = [token dataUsingEncoding:NSUTF8StringEncoding];
    if (secret.length && [reply rangeOfData:secret options:0
                                   range:NSMakeRange(0, reply.length)].location != NSNotFound) {
        endRequest(-1);
        return;
    }
    endRequest(2);
}
@end

static NSURL *destination(int32_t provider, NSString *endpoint) {
    if (provider < BDOpenAI || provider > BDCustom || !endpoint.length) return nil;
    if (provider == BDOpenAI && ![endpoint isEqual:@"https://api.openai.com/v1/responses"]) return nil;
    if (provider == BDAnthropic && ![endpoint isEqual:@"https://api.anthropic.com/v1/messages"]) return nil;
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
        int32_t provider = bd_provider();
        NSURL *url = destination(provider, bd_endpoint());
        NSString *key = bd_api_key();
        if (!url || !key.length || key.length > 8192) return endRequest(-2);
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
        [request setValue:@"application/json" forHTTPHeaderField:@"Accept"];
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
        activeSession = [NSURLSession sessionWithConfiguration:config
            delegate:[BDTransport new] delegateQueue:NSOperationQueue.mainQueue];
        httpState = 1;
        [[activeSession dataTaskWithRequest:request] resume];
        return 1;
    }
}
