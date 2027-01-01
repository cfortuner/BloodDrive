// Actual stream and codec, synthetic microphone, clock, credentials and
// WebSocket callbacks. No AppKit, network, audio device or account access.
#import "../mac/Drive.h"
#import "../mac/ProviderSettings.h"
#import "../mac/RealtimeAudio.h"
#import "../mac/RealtimeCodec.h"
#import "../mac/VoiceStream.h"

static void check(BOOL ok, const char *what) {
    if (!ok) { fprintf(stderr, "FAIL  %s\n", what); exit(1); }
}

static double now;
static int32_t source, providerEpoch = 1;
static NSString *key, *endpoint, *model;
static NSUInteger reads, permissions, starts, stops, resets, interruptions;
static BOOL talking, stalled, failToStart;
static void (^permission)(BOOL), (^input)(NSData *), (^failure)(void), (^localSpeech)(void), (^localStop)(void);
static NSData *pcm;
double bd_now(void) { return now; }
int32_t bd_provider_epoch(void) { return providerEpoch; }
#ifndef BD_VOICE_BRIDGE_QA
static BOOL speaking;
int32_t bd_speaking(void) { return speaking; }
#endif
int32_t bd_voice_provider(void) { return source; }
NSString *bd_voice_model(void) { return model; }
NSString *bd_voice_endpoint(void) { return endpoint; }
NSString *bd_voice_key(void) { ++reads; return key; }
static void interruptReview(void) { ++interruptions; }

static void selectVoice(int32_t choice) {
    ++providerEpoch;
    source = choice;
    key = choice == BDVoiceAzure ? @"azure-fixture" : @"direct-fixture";
    model = choice == BDVoiceAzure ? @"private-asr-01" : @"gpt-live-transcribe";
    endpoint = choice == BDVoiceAzure ? @"wss://resource-one.openai.azure.com/openai/v1/realtime?intent=transcription"
                                      : @"wss://api.openai.com/v1/realtime?intent=transcription";
}

@implementation BDRealtimeAudio
+ (void)authorize:(void (^)(BOOL))completion { ++permissions; permission = completion; }
- (BOOL)startWithInput:(void (^)(NSData *))send failure:(void (^)(void))fail {
    ++starts;
    check(self.expiresMS > now && self.expiresMS <= now + 600000, "audio shares the consent deadline");
    localSpeech = self.onset;
    localStop = self.localStop;
    input = send;
    failure = fail;
    talking = NO;
    return !failToStart;
}
- (void)stop { ++stops; }
- (BOOL)talking { return talking; }
- (BOOL)refresh { return !stalled; }
- (void)discardBufferedInput { ++resets; talking = NO; }
- (double)level { return talking ? 0.42 : 0; }
@end

@interface QAFrame : NSObject
@property(copy) NSString *string;
@end
@implementation QAFrame
- (instancetype)initWithString:(NSString *)text {
    if ((self = [super init])) self.string = text;
    return self;
}
@end

@interface QASocket : NSObject
@property NSInteger maximumMessageSize;
@property BOOL started, cancelled, blocked;
@property(strong) NSURLResponse *response;
@property(strong) NSMutableArray<NSDictionary *> *sent;
@property(copy) void (^receive)(QAFrame *, NSError *);
@property(copy) void (^pong)(NSError *), (^sendDone)(NSError *);
@end
@implementation QASocket
- (void)resume { self.started = YES; }
- (void)cancel { self.cancelled = YES; }
- (void)sendMessage:(QAFrame *)frame completionHandler:(void (^)(NSError *))completion {
    check(!self.cancelled && ![frame.string containsString:key], "no send after cancellation or key in body");
    NSData *bytes = [frame.string dataUsingEncoding:NSUTF8StringEncoding];
    [self.sent addObject:[NSJSONSerialization JSONObjectWithData:bytes options:0 error:nil]];
    check([@[@"session.update", @"input_audio_buffer.append", @"input_audio_buffer.commit"]
           containsObject:self.sent.lastObject[@"type"]], "only transcription, microphone and commit events");
    if (self.blocked) self.sendDone = completion;
    else completion(nil);
}
- (void)receiveMessageWithCompletionHandler:(void (^)(QAFrame *, NSError *))completion {
    check(!self.receive, "one pending receive");
    self.receive = completion;
}
- (void)sendPingWithPongReceiveHandler:(void (^)(NSError *))completion { self.pong = completion; }
@end

@interface QASession : NSObject
@property(strong) id delegate;
@property BOOL invalidated;
@end
static QASession *session;
static QASocket *socketTask;
@implementation QASession
+ (instancetype)sessionWithConfiguration:(NSURLSessionConfiguration *)config
        delegate:(id)delegate delegateQueue:(NSOperationQueue *)queue {
    check(!config.URLCache && !config.URLCredentialStorage && !config.HTTPCookieStorage &&
          !config.HTTPShouldSetCookies && config.timeoutIntervalForResource <= 600 &&
          queue == NSOperationQueue.mainQueue, "isolated, main-thread session");
    session = [self new];
    session.delegate = delegate;
    return session;
}
- (QASocket *)webSocketTaskWithRequest:(NSURLRequest *)request {
    check([request.URL.absoluteString isEqual:endpoint] && !request.HTTPShouldHandleCookies &&
          request.timeoutInterval <= 20 && ![request.URL.absoluteString containsString:key],
          "fixed, secret-free transcription endpoint");
    NSString *auth = [request valueForHTTPHeaderField:@"Authorization"];
    NSString *api = [request valueForHTTPHeaderField:@"api-key"];
    if (source == BDVoiceAzure) check(!auth && [api isEqual:key], "Azure API key header only");
    else check(!api && [auth isEqual:[@"Bearer " stringByAppendingString:key]], "direct bearer header only");
    socketTask = [QASocket new];
    socketTask.sent = [NSMutableArray array];
    return socketTask;
}
- (void)invalidateAndCancel { self.invalidated = YES; self.delegate = nil; }
@end

#define BD_TEST_REALTIME
#define NSURLSession QASession
#define NSURLSessionTask QASocket
#define NSURLSessionWebSocketTask QASocket
#define NSURLSessionWebSocketMessage QAFrame
#define NSURLSessionWebSocketDelegate NSObject
#import "../mac/Realtime.m"
#undef NSURLSessionWebSocketDelegate
#undef NSURLSessionWebSocketMessage
#undef NSURLSessionWebSocketTask
#undef NSURLSessionTask
#undef NSURLSession

static void deliver(NSDictionary *value) {
    NSData *bytes = [NSJSONSerialization dataWithJSONObject:value options:0 error:nil];
    NSString *text = [[NSString alloc] initWithData:bytes encoding:NSUTF8StringEncoding];
    void (^callback)(QAFrame *, NSError *) = socketTask.receive;
    socketTask.receive = nil;
    check(callback != nil, "receive loop armed");
    callback([[QAFrame alloc] initWithString:text], nil);
}

static void closed(int32_t expected) {
    check(bd_voice_stream_state() == expected && !bd_voice_stream_revision() && bd_voice_stream_level() == -1 &&
          bd_voice_stream_byte(0) == -1 && !bd_voice_stream_length() &&
          session.invalidated && socketTask.cancelled, "closed stream clears resources and transcript");
}

static void begin(void) {
    NSUInteger before = permissions;
#ifdef BD_VOICE_BRIDGE_QA
    int32_t state = bd_voice_start(); // ordinary mic, including source selection
#else
    int32_t state = bd_voice_stream_start();
#endif
    check(state == Pending && permissions == before + 1, "permission pending");
    permission(YES);
    check(socketTask.started && !socketTask.cancelled && socketTask.maximumMessageSize == 128*1024 &&
          !socketTask.sent.count && bd_voice_stream_level() == -1, "no audio before configuration");
}

static void configure(void) {
    NSUInteger before = starts;
    deliver(@{@"type":@"session.created", @"session":@{@"type":@"transcription"}});
    NSDictionary *update = socketTask.sent.lastObject;
    NSDictionary *settings = update[@"session"];
    check([update[@"type"] isEqual:@"session.update"] && starts == before &&
          [settings[@"type"] isEqual:@"transcription"] && !settings[@"tools"] && !settings[@"audio"][@"output"] &&
          [settings[@"audio"][@"input"][@"transcription"][@"model"] isEqual:model],
          "transcription only, selected model or deployment");
    deliver(@{@"type":@"session.updated", @"session":settings});
}

static void live(void) {
    NSUInteger before = starts;
    begin();
    configure();
    check(bd_voice_stream_state() == Pending && starts == before + 1 && bd_voice_stream_level() == -1,
          "one active capture after acknowledged settings");
}

static void transcript(NSString *expected) {
    NSData *bytes = [expected dataUsingEncoding:NSUTF8StringEncoding];
    int32_t n = bd_voice_stream_length();
    check(n == (int32_t)bytes.length && bd_voice_stream_byte(-1) == -1 && bd_voice_stream_byte(n) == -1,
          "UTF-8 snapshot bounds");
    for (int32_t i = 0; i < n; ++i)
        check(bd_voice_stream_byte(i) == ((const uint8_t *)bytes.bytes)[i], "UTF-8 snapshot");
}

static void onset(void) { talking = YES; localSpeech(); input(pcm); }
static void quiet(void) { talking = NO; input(pcm); }
static void commit(NSString *item) {
    deliver(@{@"type":@"input_audio_buffer.committed", @"item_id":item});
}
static void delta(NSString *item, NSString *text) {
    deliver(@{@"type":@"conversation.item.input_audio_transcription.delta",
              @"item_id":item, @"content_index":@0, @"delta":text});
}
static void final(NSString *item, NSString *text) {
    deliver(@{@"type":@"conversation.item.input_audio_transcription.completed",
              @"item_id":item, @"content_index":@0, @"transcript":text});
}

#ifdef BD_VOICE_BRIDGE_QA
#import "VoiceBridgeQA.h"
#else
static void consentTests(void) {
    selectVoice(BDVoiceApple);
    check(bd_voice_stream_start() == BadSettings && !permissions, "local provider cannot stream");
    selectVoice(BDVoiceAzure);
    endpoint = @"wss://resource.openai.azure.com.invalid/openai/v1/realtime?intent=transcription";
    check(bd_voice_stream_start() == BadSettings && !permissions, "no arbitrary WebSocket host");
    selectVoice(BDVoiceOpenAI);
    model = @"gpt-realtime";
    check(bd_voice_stream_start() == BadSettings && !permissions, "no voice-response model");
    selectVoice(BDVoiceOpenAI);
    check(bd_voice_stream_start() == Pending && !reads, "mic click goes directly to system authorization");
    ++providerEpoch;
    permission(YES);
    check(bd_voice_stream_state() == Declined && !reads && !session, "provider change cancels pending mic");
    check(bd_voice_stream_start() == Pending && bd_voice_stream_start() == Pending && permissions == 2,
          "single pending stream");
    bd_voice_stream_cancel();
    permission(YES);
    check(!reads && !session, "late mic permission cannot connect");
    bd_voice_stream_start();
    permission(NO);
    check(bd_voice_stream_state() == MicDenied && !reads && !session, "permission before key or network");
    key = @"bad\nheader";
    bd_voice_stream_start();
    permission(YES);
    check(bd_voice_stream_state() == BadSettings && !session, "invalid credential rejected locally");
    selectVoice(BDVoiceOpenAI);
    begin();
    deliver(@{@"type":@"session.created", @"session":@{@"type":@"realtime"}});
    closed(Failed);
    begin();
    deliver(@{@"type":@"session.created", @"session":@{@"type":@"transcription"}});
    deliver(@{@"type":@"session.updated", @"session":@{@"type":@"transcription"}});
    closed(Failed);
    begin();
    speaking = YES;
    configure();
    speaking = NO;
    closed(Declined);
    check(!starts, "unsafe or competing input cannot open mic");
    puts("PASS  Direct mic start, cancellation, authorization order and session isolation");
}

static void turnTests(void) {
    uint64_t priorRevision = 0;
    for (source = BDVoiceAzure; source <= BDVoiceOpenAI; ++source) {
        selectVoice(source);
        live();
        for (int i = 0; i < 40; ++i) input(pcm);
        check(socketTask.sent.count == 1 && bd_voice_stream_level() == 0 && !bd_voice_stream_signal(),
              "no idle submission or unbounded silence");
        NSUInteger reviews = interruptions;
        talking = YES;
        localSpeech();
        check(interruptions == reviews+1 && bd_voice_stream_signal() && !bd_voice_stream_revision() &&
              !bd_voice_stream_length(), "onset holds before first word");
        input(pcm);
        NSData *raw = [[NSData alloc] initWithBase64EncodedString:socketTask.sent.lastObject[@"audio"] options:0];
        check(raw.length == 13*960 && bd_voice_stream_level() == 420, "bounded pre-roll and live RMS");
        delta(@"one", @"Open");
        transcript(@"Open");
        uint64_t rev = bd_voice_stream_revision();
        check(rev > priorRevision && bd_voice_stream_state() == Pending, "pre-commit partial revision");
        delta(@"one", @" Notes");
        check(bd_voice_stream_byte(4) == -1 && bd_voice_stream_revision() > rev, "stable snapshot across deltas");
        transcript(@"Open Notes");
        priorRevision = bd_voice_stream_revision();
        stalled = YES;
        check(!bd_voice_stream_revision() && bd_voice_stream_level() < 0 && bd_voice_stream_signal(), "stalled tap");
        stalled = NO;
        quiet();
        check(!bd_voice_stream_revision() && bd_voice_stream_signal() &&
              [socketTask.sent.lastObject[@"type"] isEqual:@"input_audio_buffer.commit"], "quiet ends early focus");
        final(@"one", @"  Open Notes for café 🍎.  ");
        check(bd_voice_stream_state() == Pending && bd_voice_stream_signal(), "no final without matching commit");
        commit(@"one");
        check(bd_voice_stream_state() == Ready && !bd_voice_stream_revision(), "final replaces partial");
        transcript(@"Open Notes for café 🍎.");
        check(bd_voice_stream_next() == Pending && !bd_voice_stream_signal(), "continuous capture between turns");
        final(@"one", @"Stop");
        check(bd_voice_stream_state() == Pending && bd_voice_stream_byte(0) == -1, "ignore consumed item");
        onset();
        quiet();
        commit(@"two");
        final(@"two", @"  ");
        check(bd_voice_stream_state() == Silent && !bd_voice_stream_length() && bd_voice_stream_next() == Pending,
              "empty transcript cannot submit");
        bd_voice_stream_cancel();
        closed(Idle);
    }
    puts("PASS  Azure and direct auth, onset, pre-commit deltas, revision, silence and UTF-8 finals");
}

static void orderTests(void) {
    selectVoice(BDVoiceAzure);
    live();
    onset();
    delta(@"a", @"old");
    quiet();
    NSUInteger sent = socketTask.sent.count;
    onset();
    check(!bd_voice_stream_revision() && socketTask.sent.count == sent, "new audio waits for previous item ID");
    commit(@"a");
    check(socketTask.sent.count == sent + 1, "next speech starts before earlier final arrives");
    delta(@"b", @"new");
    quiet();
    commit(@"b");
    final(@"b", @"new final");
    check(bd_voice_stream_state() == Pending && bd_voice_stream_signal(), "do not publish out of order");
    transcript(@"old");
    final(@"a", @"first final");
    transcript(@"first final");
    check(bd_voice_stream_next() == Ready, "retain second final until first consumed");
    transcript(@"new final");
    check(bd_voice_stream_next() == Pending, "one delivery per turn");
    onset();
    quiet();
    commit(@"c");
    onset();
    quiet();
    commit(@"d");
    final(@"d", @"");
    final(@"c", @"another final");
    transcript(@"another final");
    check(bd_voice_stream_next() == Pending && !bd_voice_stream_signal(), "queued silence cannot end the listener");
    bd_voice_stream_cancel();
    live();
    onset();
    delta(@"first", @"Open");
    quiet();
    commit(@"different");
    closed(Failed);
    live();
    onset();
    final(@"a", @"Open Notes");
    closed(Failed);
    live();
    delta(@"a", @"Open Notes");
    closed(Failed);
    puts("PASS  Out-of-order completions, early buffered correction and mismatched or unsolicited frames");
}

static void stopTests(void) {
    live();
    onset();
    delta(@"one", @"Stop by the store");
    check(bd_voice_stream_state() == Pending && bd_voice_stream_signal(), "longer phrase is not Stop");
    quiet();
    commit(@"one");
    onset();
    delta(@"two", @" STOP! ");
    check(bd_voice_stream_state() == Ready && socketTask.cancelled && session.invalidated &&
          !bd_voice_stream_revision() && bd_voice_stream_level() < 0, "Stop bypasses delayed older final");
    transcript(@"Stop");
    bd_voice_stream_cancel();
    closed(Idle);
    live();
    onset();
    quiet();
    commit(@"a");
    final(@"a", @"Stop.");
    transcript(@"Stop");
    check(bd_voice_stream_next() == Idle, "Stop read once");
    live();
    void (^staleInput)(NSData *) = input;
    void (^stalePermission)(BOOL) = permission;
    void (^staleFailure)(void) = failure;
    void (^staleStop)(void) = localStop;
    QASocket *old = socketTask;
    localStop();
    transcript(@"Stop");
    check(socketTask.cancelled && !bd_voice_stream_signal(), "optional on-device Stop revokes streaming");
    bd_voice_stream_cancel();
    live();
    staleInput(pcm);
    stalePermission(YES);
    staleFailure();
    staleStop();
    old.receive(nil, nil);
    check(bd_voice_stream_state() == Pending && socketTask.sent.count == 1, "stale callbacks fenced after restart");
    bd_voice_stream_cancel();
    puts("PASS  Local and remote Stop, pending correction priority and callbacks after cancellation");
}

static void supersedeTests(void) {
    live();
    onset();
    delta(@"old", @"Open Notes");
    transcript(@"Open Notes");
    uint64_t before = bd_voice_stream_revision();
    NSUInteger grants = permissions, captures = starts, discards = resets;
    QASession *retired = session;
    QASocket *old = socketTask;
    old.blocked = YES;
    input(pcm);
    now += 15000;
    [stream tick];
    check(old.pong != nil && old.sendDone != nil, "send and ping pending");
    check(bd_voice_stream_supersede() && resets == discards+1 && !bd_voice_stream_revision() &&
          !bd_voice_stream_length() && bd_voice_stream_byte(0) == -1, "typed correction invalidates prior text");
    check(old.cancelled && retired.invalidated && socketTask != old && starts == captures &&
          permissions == grants && bd_voice_stream_level() == -1, "new socket, same tap and consent");
    NSError *error = [NSError errorWithDomain:@"test" code:1 userInfo:nil];
    old.pong(error);
    old.sendDone(error);
    old.receive(nil, error);
    [stream URLSession:retired task:old didCompleteWithError:error];
    onset();
    check(bd_voice_stream_signal() && !socketTask.sent.count, "fresh correction waits for new handshake");
    configure();
    check(starts == captures && socketTask.sent.count == 2, "speech buffered under original consent");
    delta(@"new", @"Open Mail");
    transcript(@"Open Mail");
    check(bd_voice_stream_revision() > before, "new socket cannot revive previous gate");
    now += 585000;
    input(pcm);
    closed(Declined);
    puts("PASS  Typed interruption preserves tap and absolute grant, retires prior socket and partial");
}

static void captureStartupTests(void) {
    selectVoice(BDVoiceOpenAI);
    NSUInteger prior = starts, grants = permissions;
    failToStart = YES;
    live();
    QASocket *original = socketTask;
    void (^stale)(void) = failure;
    void (^oldInput)(NSData *) = input;
    failToStart = NO;
    now += 499;
    [stream tick];
    check(starts == prior + 1 && bd_voice_stream_level() == -1, "wait for route without claiming capture");
    now += 1;
    [stream tick];
    check(starts == prior + 2 && permissions == grants + 1 && original == socketTask, "one retry in original session");
    stale();
    oldInput(pcm);
    check(bd_voice_stream_level() == -1, "old source retired");
    input(pcm);
    check(bd_voice_stream_level() == 0, "first packet enables the live level");
    failure();
    closed(InputLost);

    live();
    failure(); // route changed before first packet
    now += 500;
    [stream tick];
    failure();
    closed(NoInput);

    live();
    failure();
    prior = starts;
    BDVoiceStream *retired = stream;
    bd_voice_stream_cancel();
    now += 500;
    [retired tick];
    check(starts == prior, "Stop cancels pending microphone retry");
    closed(Idle);

    failToStart = YES;
    live();
    now += 500;
    [stream tick];
    closed(NoInput);
    failToStart = NO;
    puts("PASS  Recover once before first packet, ignore abandoned input and leave Stop and live loss terminal");
}

static void failureTests(void) {
    live();
    onset();
    transcript(@"");
    NSUInteger sent = socketTask.sent.count;
    ++providerEpoch;
    input(pcm);
    check(socketTask.sent.count == sent, "no send after same-provider save");
    closed(Declined);
    live();
    key = @"changed";
    input(pcm);
    closed(Declined);
    live();
    input(pcm);
    failure();
    closed(InputLost);
    live();
    onset();
    delta(@"x", key);
    closed(Failed);
    live();
    onset();
    delta(@"x", [@"" stringByPaddingToLength:4096 withString:@"x" startingAtIndex:0]);
    delta(@"x", @"x");
    closed(TooLong);
    live();
    deliver(@{@"type":@"response.output_audio.delta", @"delta":@"AAAA"});
    closed(Failed);
    live();
    deliver(@{@"type":@"error", @"error":@{@"message":@"private"}});
    closed(Failed);
    live();
    __block BOOL denied = NO;
    [stream URLSession:session task:socketTask willPerformHTTPRedirection:nil
        newRequest:nil completionHandler:^(NSURLRequest *redirect) { denied = redirect == nil; }];
    check(denied, "redirect refused");
    closed(Network);
    live();
    socketTask.blocked = YES;
    onset();
    for (int i = 0; i < 200 && !socketTask.cancelled; ++i) input(pcm);
    closed(Network);
    live();
    onset();
    quiet();
    onset();
    for (int i = 0; i < 80 && !socketTask.cancelled; ++i) input(pcm);
    closed(Network);
    puts("PASS  Settings changes, stale credentials, failures, redirect refusal and backpressure");
}

static void serviceTests(void) {
    NSDictionary *http = @{@401:@(AccessDenied), @403:@(AccessDenied), @404:@(ModelUnavailable),
                           @429:@(RateLimited), @500:@(Network)};
    for (NSNumber *code in http) {
        begin();
        socketTask.response = [[NSHTTPURLResponse alloc] initWithURL:[NSURL URLWithString:endpoint]
            statusCode:code.intValue HTTPVersion:nil headerFields:nil];
        socketTask.receive(nil, [NSError errorWithDomain:@"fixture" code:1 userInfo:nil]);
        closed([http[code] intValue]);
    }
    NSDictionary *service = @{@"permission_denied":@(AccessDenied), @"model_not_found":@(ModelUnavailable),
                              @"DeploymentNotFound":@(ModelUnavailable), @"insufficient_quota":@(RateLimited),
                              @"server_error":@(Network), @"private":@(Failed)};
    for (NSString *code in service) {
        live();
        onset();
        delta(@"one", @"Open");
        deliver(@{@"type":@"conversation.item.input_audio_transcription.failed",
                  @"error":@{@"code":code, @"message":key}});
        closed([service[code] intValue]);
    }
    puts("PASS  Redacted voice access, model, quota and connection failures");
}

static void deadlineTests(void) {
    begin();
    now += 20000;
    closed(Network);
    live();
    now += 15000;
    [stream tick];
    check(socketTask.pong != nil, "idle ping");
    socketTask.pong(nil);
    now += 15000;
    [stream tick];
    now += 10000;
    closed(Network);
    live();
    onset();
    delta(@"one", @"Open Notes");
    NSUInteger reviews = interruptions;
    now += 1500;
    [stream tick];
    check(interruptions == reviews + 1 && !bd_voice_stream_revision() && bd_voice_stream_signal(),
          "stale text holds work, interrupts modal review and revokes early focus");
    now += 28500;
    closed(TooLong);
    live();
    onset();
    delta(@"one", @"Do not submit");
    quiet();
    now += 5000;
    commit(@"one");
    closed(Network);
    live();
    onset();
    quiet();
    commit(@"one");
    final(@"one", @"unconsumed");
    now += 1200;
    closed(Declined);
    live();
    now += 600000;
    closed(Declined);
    puts("PASS  Setup, ping, long speech, missing final, abandoned handoff and ten-minute deadlines");
}

int main(void) {
    @autoreleasepool {
        pcm = [NSMutableData dataWithLength:960];
        consentTests();
        turnTests();
        orderTests();
        stopTests();
        supersedeTests();
        captureStartupTests();
        failureTests();
        serviceTests();
        deadlineTests();
        check(starts == stops, "every synthetic capture closed exactly once");
    }
    return 0;
}
#endif
