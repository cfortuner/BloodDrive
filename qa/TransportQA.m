// Exercise the real request builder and callback logic without a network stack.
// Only this test translation unit replaces the session and task classes.
#import <Foundation/Foundation.h>
#import "../mac/Connections.h"

static void check(BOOL condition, const char *what) {
    if (!condition) { fprintf(stderr, "FAIL  %s\n", what); exit(1); }
}

static NSString *address, *credential, *bedrockModel;
static int32_t provider, epoch = 1;
int32_t bd_provider_epoch(void) { return epoch; }
int32_t bd_provider(void) { return provider; }
NSString *bd_endpoint(void) { return address; }
NSString *bd_api_key(void) { return credential; }
NSString *bd_bedrock_model(void) { return provider == BDBedrock ? bedrockModel : nil; }

@interface QATask : NSObject
@property (copy) NSURLRequest *originalRequest;
@property BOOL resumed;
- (void)resume;
@end
@implementation QATask
- (void)resume { self.resumed = YES; }
@end

@interface QASession : NSObject
@property (strong) id delegate;
@property (strong) QATask *task;
@property BOOL invalidated;
@end
static QASession *latest;
@implementation QASession
+ (instancetype)sessionWithConfiguration:(NSURLSessionConfiguration *)config
        delegate:(id)delegate delegateQueue:(NSOperationQueue *)queue {
    check(queue == NSOperationQueue.mainQueue, "serialized delegate callbacks");
    check(!config.URLCache && !config.URLCredentialStorage &&
          !config.HTTPCookieStorage && !config.HTTPShouldSetCookies, "session isolation");
    check(config.timeoutIntervalForResource > 0 && config.timeoutIntervalForResource <= 90,
          "bounded resource timeout");
    latest = [self new];
    latest.delegate = delegate;
    return latest;
}
- (QATask *)dataTaskWithRequest:(NSURLRequest *)request {
    check(!self.task, "one request per session");
    self.task = [QATask new];
    self.task.originalRequest = request;
    return self.task;
}
- (void)invalidateAndCancel { self.invalidated = YES; }
@end

#define NSURLSession QASession
#define NSURLSessionTask QATask
#define NSURLSessionDataTask QATask
#define NSURLSessionDataDelegate NSObject
#import "../mac/Transport.m"
#undef NSURLSessionDataDelegate
#undef NSURLSessionDataTask
#undef NSURLSessionTask
#undef NSURLSession

static int32_t start(void) {
    uint8_t input[] = "{}";
    int32_t state = bd_http_start(input, 2);
    input[0] = 'x'; // The FFI caller can release or reuse its memory immediately.
    return state;
}

static void begin(void) {
    check(start() == 1 && bd_http_state() == 1 && !bd_http_length(), "new request state");
    check(bd_stream_byte(0) == -1 && !bd_stream_length(), "new request clears stream");
    NSURLRequest *r = latest.task.originalRequest;
    check(latest.task.resumed && !latest.invalidated, "task scheduled");
    check([r.HTTPMethod isEqual:@"POST"] && [r.URL.absoluteString isEqual:address], "POST endpoint");
    check(!r.HTTPShouldHandleCookies && r.timeoutInterval > 0 && r.timeoutInterval <= 30, "POST options");
    check([[r valueForHTTPHeaderField:@"Content-Type"] isEqual:@"application/json"] &&
          [[r valueForHTTPHeaderField:@"Accept"] isEqual:@"text/event-stream, application/json"],
          "JSON input, streaming or regular output");
    check([r.HTTPBody isEqual:[NSData dataWithBytes:"{}" length:2]], "request body ownership");
    if (provider == BDAnthropic) {
        check([[r valueForHTTPHeaderField:@"anthropic-version"] isEqual:@"2023-06-01"] &&
              [[r valueForHTTPHeaderField:@"x-api-key"] isEqual:credential] &&
              ![r valueForHTTPHeaderField:@"Authorization"], "Anthropic authentication");
    } else {
        check([[r valueForHTTPHeaderField:@"Authorization"] isEqual:[@"Bearer " stringByAppendingString:credential]] &&
              ![r valueForHTTPHeaderField:@"x-api-key"], "bearer authentication");
    }
}

static void receive(NSInteger status, NSDictionary *headers, BOOL allowed) {
    NSHTTPURLResponse *r = [[NSHTTPURLResponse alloc] initWithURL:latest.task.originalRequest.URL
        statusCode:status HTTPVersion:@"HTTP/1.1" headerFields:headers];
    __block NSInteger disposition = -1;
    [(BDTransport *)latest.delegate URLSession:latest dataTask:latest.task didReceiveResponse:r
        completionHandler:^(NSURLSessionResponseDisposition result) { disposition = result; }];
    check(disposition == (allowed ? NSURLSessionResponseAllow : NSURLSessionResponseCancel), "response policy");
}

static void append(QASession *session, NSData *bytes) {
    [(BDTransport *)session.delegate URLSession:session dataTask:session.task didReceiveData:bytes];
}

static void finish(QASession *session, NSError *error) {
    [(BDTransport *)session.delegate URLSession:session task:session.task didCompleteWithError:error];
}

static void expectFailure(int32_t status) {
    check(latest.invalidated && bd_http_state() == status, "request invalidated with expected status");
    check(!bd_http_length() && bd_http_byte(0) == -1, "no error response data exposed");
    check(bd_stream_byte(0) == -1 && !bd_stream_length(), "no stale or unread stream after error");
}

static void validateInput(void) {
    address = @"https://gateway.invalid/v1/chat/completions";
    credential = @"fixture";
    check(start() == -2, "offline");
    provider = BDOpenAI;
    check(start() == -2, "fixed OpenAI destination");
    provider = BDAnthropic;
    check(start() == -2, "fixed Anthropic destination");
    for (NSNumber *choice in @[@(BDCodex), @(BDClaude), @99]) {
        provider = choice.intValue;
        check(start() == -2, "only direct providers can use HTTP");
    }
    provider = BDCustom;
    for (NSString *bad in @[@"", @"http://gateway.invalid/path", @"https://name@host.invalid/x",
                             @"https://host.invalid?x", @"https://host.invalid/abc#fragment",
                             @"https://:8080", @"https://host.invalid:65536/x",
                             @"https://host.invalid:0", @"https://host.invalid/x y"]) {
        address = bad;
        check(start() == -2, "invalid URL");
    }
    address = @"https://gateway.invalid/v1/chat/completions";
    for (NSString *bad in @[@"", @"contains whitespace", @"bad\nx", @"☠"]) {
        credential = bad;
        check(start() == -2, "invalid credential");
    }
    credential = @"fixture";
    uint8_t bad[] = {0xff};
    check(bd_http_start(NULL, 0) == -1, "empty request");
    check(bd_http_start(bad, 1) == -1, "invalid UTF-8 request");
    check(bd_http_start(bad, 8 * 1024 * 1024 + 1) == -1, "oversized request");
    check(!latest, "no session created for invalid input");
    puts("PASS  Disabled mode, endpoint, credential and input validation");
}

static void beginStream(void) {
    begin();
    receive(200, @{@"content-type":@"Text/Event-Stream; charset=UTF-8"}, YES);
}

static void expectSnapshot(NSData *bytes) {
    int32_t count = bd_stream_length();
    check(count == (int32_t)bytes.length, "stream snapshot length");
    check(bd_stream_byte(-1) == -1 && bd_stream_byte(count) == -1, "stream bounds");
    for (int32_t i = 0; i < count; ++i)
        check(bd_stream_byte(i) == ((const uint8_t *)bytes.bytes)[i], "stream snapshot bytes");
}

static void verifyStream(void) {
    beginStream();
    NSData *line = [@"data: {\"delta\":\"Café 👋\"}\r" dataUsingEncoding:NSUTF8StringEncoding];
    for (NSUInteger i = 0; i < line.length; ++i) {
        append(latest, [line subdataWithRange:NSMakeRange(i, 1)]);
        if (i + 1 < line.length) check(!bd_stream_length(), "no partial lines or split UTF-8");
    }
    check(bd_http_state() == 1 && !bd_http_length(), "streaming before HTTP completion");
    expectSnapshot(line);
    NSData *next = [@"\n\r\ndata: {}\n\n" dataUsingEncoding:NSUTF8StringEncoding];
    append(latest, next);
    check(bd_stream_byte(0) == 'd', "active snapshot remains stable after another callback");
    expectSnapshot(next);
    check(!bd_stream_length() && bd_stream_byte(0) == -1, "each fragment drains once");
    NSData *last = [@"data: [DONE]" dataUsingEncoding:NSUTF8StringEncoding];
    append(latest, last);
    check(!bd_stream_length(), "unterminated line waits for EOF");
    finish(latest, nil);
    check(bd_http_state() == 2 && bd_http_length() == (int32_t)(line.length + next.length + last.length),
          "complete raw reply retained at EOF");
    expectSnapshot(last);
    check(!bd_stream_length(), "final snapshot drains once");

    beginStream();
    append(latest, [@"data: " dataUsingEncoding:NSUTF8StringEncoding]);
    for (NSUInteger i = 0; i < credential.length; ++i) {
        append(latest, [[credential substringWithRange:NSMakeRange(i, 1)]
            dataUsingEncoding:NSUTF8StringEncoding]);
        check(!bd_stream_length(), "fragmented credential echo stays private");
    }
    append(latest, [NSData dataWithBytes:"\n" length:1]);
    expectFailure(-1);
}

static void verifyProviders(void) {
    NSArray *targets = @[@"https://api.openai.com/v1/responses", @"https://api.anthropic.com/v1/messages",
                         @"https://gateway.invalid/v1/chat/completions"];
    NSData *body = [@"{\"answer\":\"Café 👋\"}\n" dataUsingEncoding:NSUTF8StringEncoding];
    for (provider = BDOpenAI; provider <= BDCustom; ++provider) {
        address = targets[provider - 1];
        begin();
        receive(200, @{@"Content-Type":@"application/json"}, YES);
        for (NSUInteger i = 0; i < body.length; ++i) append(latest, [body subdataWithRange:NSMakeRange(i,1)]);
        check(!bd_http_length() && !bd_stream_length(), "incomplete JSON remains private");
        finish(latest, nil);
        check(!bd_stream_length(), "JSON response bypasses SSE");
        check(bd_http_state() == 2 && bd_http_length() == (int32_t)body.length, "response length");
        for (int32_t i = 0; i < bd_http_length(); ++i)
            check(bd_http_byte(i) == ((const uint8_t *)body.bytes)[i], "fragmented UTF-8 response");
        check(bd_http_byte(-1) == -1 && bd_http_byte(bd_http_length()) == -1, "response bounds");
        bd_http_cancel();
        check(!bd_http_state() && !bd_http_length(), "cancel releases data");
        verifyStream();
    }
    provider = BDCustom;
    puts("PASS  Three providers, JSON fallback, SSE drains, split UTF-8 and echoed credentials");
}

static void verifyBedrock(void) {
    provider = BDBedrock;
    bedrockModel = BDBedrockTerraUS;
    NSString *us = @"https://bedrock-runtime.us-east-1.amazonaws.com/openai/v1/responses";
    NSString *eu = @"https://bedrock-runtime.eu-west-1.amazonaws.com/openai/v1/responses";
    check([BDBedrockEndpoint(@"us-east-1", bedrockModel) isEqual:us], "US inference endpoint");
    check([BDBedrockEndpoint(@"eu-west-1", BDBedrockTerraGlobal) isEqual:eu], "global inference endpoint");
    check(!BDBedrockEndpoint(@"eu-west-1", bedrockModel) && !BDBedrockEndpoint(@"us-east-1", @"gpt-6.1-terra"),
          "reject unsupported profile and source region pairs");
    for (NSString *region in @[@"", @"us-east-1.invalid", @"us-east-1/", @"us-east-1:443", @"US-EAST-1"]) {
        check(!BDBedrockEndpoint(region, bedrockModel), "no user supplied URL components");
    }
    QASession *prior = latest;
    for (NSString *bad in @[eu, @"https://api.openai.com/v1/responses",
            @"https://bedrock-runtime.us-east-1.amazonaws.com.invalid/openai/v1/responses",
            @"https://bedrock-runtime.us-east-1.amazonaws.com@other.invalid/openai/v1/responses",
            @"https://bedrock-runtime.us-east-1.amazonaws.com/openai/v1/chat/completions",
            [us stringByAppendingString:@"?extra=1"], [us stringByAppendingString:@"#x"]]) {
        address = bad;
        check(start() == -2 && latest == prior, "reject unapproved Bedrock endpoint before POST");
    }
    address = us;
    bedrockModel = @"openai.gpt-6.1-terra";
    check(start() == -2 && latest == prior, "no foundation model without inference profile");
    for (NSString *profile in @[BDBedrockTerraUS, BDBedrockTerraGlobal]) {
        bedrockModel = profile;
        address = [profile isEqual:BDBedrockTerraUS] ? us : eu;
        NSDictionary *input = @{@"role":@"user", @"content":@[
            @{@"type":@"input_text", @"text":@"Where is Save?"},
            @{@"type":@"input_image", @"image_url":@"data:image/jpeg;base64,/9j/2Q==", @"detail":@"high"}
        ]};
        NSData *payload = [NSJSONSerialization dataWithJSONObject:@{
            @"model":profile, @"stream":@YES, @"store":@NO, @"input":@[input]
        } options:0 error:nil];
        check(bd_http_start(payload.bytes, payload.length) == 1, "Bedrock POST scheduled");
        NSURLRequest *r = latest.task.originalRequest;
        check([r.HTTPMethod isEqual:@"POST"] && [r.URL.absoluteString isEqual:address] &&
              [r.HTTPBody isEqual:payload], "Bedrock Responses body and profile forwarded intact");
        check([[r valueForHTTPHeaderField:@"Authorization"] isEqual:[@"Bearer " stringByAppendingString:credential]] &&
              ![r valueForHTTPHeaderField:@"x-api-key"], "Bedrock bearer key stays in authorization header");
        receive(200, @{@"Content-Type":@"text/event-stream"}, YES);
        NSData *event = [@"data: {\"type\":\"response.output_text.delta\",\"delta\":\"Save\"}\n\n"
            dataUsingEncoding:NSUTF8StringEncoding];
        append(latest, event);
        expectSnapshot(event);
        append(latest, event);
        address = BDBedrockEndpoint(@"us-west-2", profile);
        ++epoch;
        check(!bd_stream_length(), "region change revokes pending Bedrock bytes");
        expectFailure(-2);
        check(bd_http_start(payload.bytes, payload.length) == 1, "fresh Bedrock request after route change");
        receive(403, nil, NO);
        append(latest, [credential dataUsingEncoding:NSUTF8StringEncoding]);
        expectFailure(-403);
    }
    provider = BDCustom;
    address = @"https://gateway.invalid/v1/chat/completions";
    bedrockModel = nil;
    puts("PASS  Bedrock profile/region pairing, exact endpoint, bearer POST, SSE, revocation and access denial");
}

static void verifyLimits(void) {
    begin();
    receive(200, @{@"Content-Length":@"1048577"}, NO);
    expectFailure(-1);
    NSMutableData *limit = [NSMutableData dataWithLength:1024 * 1024];
    memset(limit.mutableBytes, 'a', limit.length);
    begin();
    receive(200, nil, YES);
    append(latest, limit);
    finish(latest, nil);
    check(bd_http_state() == 2 && bd_http_length() == 1048576, "exact response limit");
    begin();
    receive(200, nil, YES);
    append(latest, limit);
    append(latest, [NSData dataWithBytes:"x" length:1]);
    expectFailure(-1);
    for (NSData *invalid in @[[NSData data], [NSData dataWithBytes:"\xff" length:1],
                              [credential dataUsingEncoding:NSUTF8StringEncoding]]) {
        begin();
        receive(200, nil, YES);
        append(latest, invalid);
        finish(latest, nil);
        expectFailure(-1);
    }
    beginStream();
    append(latest, [NSData dataWithBytes:"\n" length:1]);
    check(bd_stream_length() == 1, "initial SSE payload");
    append(latest, limit);
    expectFailure(-1);
    beginStream();
    append(latest, [NSData dataWithBytes:"\xf0\x9f" length:2]);
    check(!bd_stream_length(), "incomplete code point withheld");
    append(latest, [NSData dataWithBytes:"\n" length:1]);
    expectFailure(-1);
    beginStream();
    append(latest, [NSData dataWithBytes:"\xf0\x9f" length:2]);
    finish(latest, nil);
    expectFailure(-1);
    puts("PASS  Empty replies, invalid UTF-8, echoed credentials, declared and chunked size limits");
}

static void verifyFailures(void) {
    for (NSNumber *code in @[@302, @401, @429, @503]) {
        begin();
        receive(code.integerValue, nil, NO);
        append(latest, [credential dataUsingEncoding:NSUTF8StringEncoding]);
        finish(latest, nil);
        expectFailure(-code.intValue);
    }
    for (NSNumber *code in @[@(NSURLErrorTimedOut), @(NSURLErrorCancelled), @(NSURLErrorSecureConnectionFailed)]) {
        begin();
        finish(latest, [NSError errorWithDomain:NSURLErrorDomain code:code.integerValue userInfo:nil]);
        expectFailure(code.integerValue == NSURLErrorSecureConnectionFailed ? -1 : -3);
    }
    begin();
    NSHTTPURLResponse *redirect = [[NSHTTPURLResponse alloc] initWithURL:latest.task.originalRequest.URL
        statusCode:307 HTTPVersion:@"HTTP/1.1" headerFields:nil];
    NSURLRequest *target = [NSURLRequest requestWithURL:[NSURL URLWithString:@"https://other.invalid"]];
    __block BOOL refused = NO;
    [(BDTransport *)latest.delegate URLSession:latest task:latest.task willPerformHTTPRedirection:redirect
        newRequest:target completionHandler:^(NSURLRequest *next) { refused = next == nil; }];
    check(refused, "decline redirects");
    expectFailure(-307);
    puts("PASS  No redirect forwarding and no HTTP, timeout or TLS error bodies");
}

static void verifyCancellation(void) {
    beginStream();
    NSData *event = [@"data: {}\n\n" dataUsingEncoding:NSUTF8StringEncoding];
    append(latest, event);
    expectSnapshot(event);
    append(latest, event);
    QASession *prior = latest;
    check(start() == -2 && bd_http_state() == 1 && latest == prior, "busy preserves original task");
    bd_http_cancel();
    check(prior.invalidated && !bd_http_state() && !bd_http_length(), "cancel invalidates");
    check(bd_stream_byte(0) == -1 && !bd_stream_length(), "cancel clears snapshot and unread bytes");
    beginStream();
    append(prior, event);
    finish(prior, nil);
    check(bd_http_state() == 1 && !bd_http_length() && !bd_stream_length(), "stale callbacks ignored");
    append(latest, event);
    finish(latest, nil);
    check(bd_http_state() == 2 && bd_http_length() == (int32_t)event.length, "only current response returned");
    expectSnapshot(event);
    bd_http_cancel();
    puts("PASS  Concurrent start, Stop, restart and stale callbacks");
}

// HTTP has no in-flight image insertion or item ACK. Simulate an approved
// target moving before inference returns. Exercise both the busy rejection
// and an explicit cancellation followed by a fresh request. These are
// transport receipts only, never evidence of live model perception.
static void verifyMovingTarget(void) {
    provider = BDOpenAI;
    address = @"https://api.openai.com/v1/responses";
    NSData *frameA = [@"{\"input\":\"synthetic-A\"}" dataUsingEncoding:NSUTF8StringEncoding];
    NSData *frameB = [@"{\"input\":\"synthetic-B\"}" dataUsingEncoding:NSUTF8StringEncoding];
    NSData *old = [@"data: {\"type\":\"response.output_text.delta\",\"delta\":\"left\"}\n\n"
        dataUsingEncoding:NSUTF8StringEncoding];
    NSData *fresh = [@"data: {\"type\":\"response.output_text.delta\",\"delta\":\"right\"}\n\n"
        "data: {\"type\":\"response.completed\"}\n\n" dataUsingEncoding:NSUTF8StringEncoding];
    NSDictionary *sse = @{@"Content-Type":@"text/event-stream"};
    for (int restart = 0; restart <= 1; ++restart) {
        NSTimeInterval started = NSProcessInfo.processInfo.systemUptime;
        check(bd_http_start(frameA.bytes,frameA.length) == 1, "first frame in flight");
        receive(200,sse,YES);
        QASession *obsolete = latest;
        // The target has changed. A new frame cannot silently mutate the POST.
        check(bd_http_start(frameB.bytes,frameB.length) == -2 && latest == obsolete &&
            [obsolete.task.originalRequest.HTTPBody isEqual:frameA], "no passive insertion");
        bd_http_cancel();
        if (restart) {
            check(bd_http_start(frameB.bytes,frameB.length) == 1 && latest != obsolete &&
                [latest.task.originalRequest.HTTPBody isEqual:frameB], "new frame uses a fresh request");
            receive(200,sse,YES);
        }
        append(obsolete,old);
        finish(obsolete,nil);
        check(obsolete.invalidated && !bd_stream_length() && !bd_http_length(),
            "stale left target rejected before any drain");
        if (restart) {
            check(bd_http_state() == 1, "HTTP success alone is not a fresh output");
            append(latest,fresh);
            finish(latest,nil);
            expectSnapshot(fresh);
            check(bd_http_state() == 2 && !bd_stream_length(), "fresh right target delivered once");
        } else {
            check(!bd_http_state() && latest == obsolete, "no automatic replay after cancellation");
        }
        double elapsed = (NSProcessInfo.processInfo.systemUptime - started) * 1000;
        printf("PASS  Q21 synthetic HTTP %s item_ack=unsupported first_fresh_reply=%s stale_rejected=1 wall_ms=%.3f\n",
            restart ? "restart" : "passive-refused", restart ? "1" : "none", elapsed);
        bd_http_cancel();
    }
    provider = BDCustom;
    address = @"https://gateway.invalid/v1/chat/completions";
}

static void verifyScope(void) {
    NSData *event = [@"data: {}\n\n" dataUsingEncoding:NSUTF8StringEncoding];
    beginStream();
    append(latest, event);
    // A different tenant can use the same URL and model.
    ++epoch;
    check(!bd_stream_length(), "do not drain across a same-provider credential change");
    expectFailure(-2);
    begin();
    receive(200, nil, YES);
    append(latest, event);
    finish(latest, nil);
    ++epoch;
    check(!bd_http_length(), "invalidate unread completed data");
    expectFailure(-2);
    beginStream();
    provider = BDOpenAI;
    append(latest, event);
    expectFailure(-2);
    provider = BDCustom;
    begin();
    ++epoch;
    receive(200, nil, NO);
    expectFailure(-2);
    begin();
    receive(206, nil, NO);
    expectFailure(-1);
    begin();
    NSHTTPURLResponse *other = [[NSHTTPURLResponse alloc]
        initWithURL:[NSURL URLWithString:@"https://other.invalid/v1/chat/completions"]
        statusCode:200 HTTPVersion:@"HTTP/1.1" headerFields:nil];
    [(BDTransport *)latest.delegate URLSession:latest dataTask:latest.task didReceiveResponse:other
        completionHandler:^(NSURLSessionResponseDisposition d) {
            check(d == NSURLSessionResponseCancel, "wrong response destination");
        }];
    expectFailure(-1);
    epoch = 0;
    check(start() == -2, "no usable provider generation");
    puts("PASS  Stale tenant, provider drift, generation exhaustion and partial replies");
}

int main(void) {
    @autoreleasepool {
        validateInput();
        verifyProviders();
        verifyBedrock();
        verifyLimits();
        verifyFailures();
        verifyCancellation();
        verifyMovingTarget();
        verifyScope();
    }
    return 0;
}
