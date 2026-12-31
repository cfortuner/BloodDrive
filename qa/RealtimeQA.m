// No UI, OS permissions, devices or sockets. Run the production call state
// machine and JSON codec against synthetic, manually delivered callbacks.
#import "../mac/Drive.h"
#import "../mac/Connections.h"
#import "../mac/RealtimeAudio.h"
#import "../mac/RealtimeCodec.h"
#import <ImageIO/ImageIO.h>

static void check(BOOL ok, const char *what) {
    if (!ok) { fprintf(stderr, "FAIL  %s\n", what); exit(1); }
}

static double now;
static int32_t provider;
static int32_t providerEpoch = 1;
static NSString *key;
static NSUInteger prompts, reads, permissions, starts, stops, played, pending;
static BOOL approve, stopDuringPrompt;
static BOOL screenChoice, changeDisplay, changeProvider, inactive;
static uint32_t display = 7;
static void (^permission)(BOOL), (^input)(NSData *), (^failure)(void);
#ifdef BD_REALTIME_LOCAL_INPUT
static void (^localSpeech)(void), (^localStop)(void);
#endif
double bd_now(void) { return now; }
uint32_t bd_display_id(void) { return display; }
int32_t bd_provider(void) { return provider; }
int32_t bd_provider_epoch(void) { return providerEpoch; }
NSString *bd_realtime_key(void) { ++reads; return key; }
static NSModalResponse approveCall(uint32_t selected) {
    check(selected == display, "prompt bound to selected display");
    ++prompts;
    if (stopDuringPrompt) bd_rt_stop();
    if (changeDisplay) ++display;
    if (changeProvider) provider = BDClaude;
    if (!approve) return NSAlertFirstButtonReturn;
    return screenChoice ? NSAlertThirdButtonReturn : NSAlertSecondButtonReturn;
}

@implementation BDRealtimeAudio
+ (void)authorize:(void (^)(BOOL))completion { ++permissions; permission = completion; }
- (BOOL)startWithInput:(void (^)(NSData *))send failure:(void (^)(void))fail {
    ++starts;
#ifdef BD_REALTIME_LOCAL_INPUT
    check(self.expiresMS > now && self.expiresMS <= now + 600000, "audio shares the consent deadline");
    localSpeech = self.onset;
    localStop = self.localStop;
#endif
    input = send;
    failure = fail;
    return YES;
}
- (BOOL)enqueue:(NSData *)pcm { pending += pcm.length / 2; return YES; }
- (void)interrupt { played = pending = 0; }
- (void)stop { ++stops; [self interrupt]; }
- (double)level { return 0.42; }
- (NSUInteger)playedFrames { return played; }
- (NSUInteger)pendingFrames { return pending; }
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
@property(copy) void (^pong)(NSError *);
@property BOOL delayImage;
@property(copy) void (^imageSent)(NSError *);
@end
@implementation QASocket
- (void)resume { self.started = YES; }
- (void)cancel { self.cancelled = YES; }
- (void)sendMessage:(QAFrame *)frame completionHandler:(void (^)(NSError *))completion {
    NSData *bytes = [frame.string dataUsingEncoding:NSUTF8StringEncoding];
    [self.sent addObject:[NSJSONSerialization JSONObjectWithData:bytes options:0 error:nil]];
    if (self.delayImage && [self.sent.lastObject[@"type"] isEqual:@"conversation.item.create"])
        self.imageSent = completion;
    else if (!self.blocked) completion(nil);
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
    check([request.URL.absoluteString isEqual:@"wss://api.openai.com/v1/realtime?model=gpt-realtime-2.1"] &&
          !request.HTTPShouldHandleCookies && request.timeoutInterval <= 20 &&
          [[request valueForHTTPHeaderField:@"Authorization"] isEqual:[@"Bearer " stringByAppendingString:key]],
          "fixed WebSocket endpoint and authorization");
    socketTask = [QASocket new];
    socketTask.sent = [NSMutableArray array];
    return socketTask;
}
- (void)invalidateAndCancel { self.invalidated = YES; }
@end

#define BD_TEST_REALTIME
#define CGDisplayIsActive(value) ((value) == display && !inactive)
#define NSURLSession QASession
#define NSURLSessionTask QASocket
#define NSURLSessionWebSocketTask QASocket
#define NSURLSessionWebSocketMessage QAFrame
#define NSURLSessionWebSocketDelegate NSObject
#import "../mac/Realtime.m"
#undef CGDisplayIsActive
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
    check(bd_rt_state() == expected && bd_rt_phase() == 0 && bd_rt_level() == -1 &&
          bd_rt_text_byte(0) == -1 && !bd_rt_text_length() && !pending && !bd_rt_with_screen() &&
          session.invalidated && socketTask.cancelled, "closed call clears resources and transcript");
}

static void begin(void) {
    check(bd_rt_start() == 1 && bd_rt_phase() == 1, "permission pending");
    check(bd_rt_with_screen() == screenChoice, "only explicit screen scope is visible during startup");
    permission(YES);
    check(socketTask.started && !socketTask.cancelled &&
          socketTask.maximumMessageSize == (screenChoice ? 8 : 1) * 1024 * 1024 &&
          !socketTask.sent.count && bd_rt_level() == -1, "bounded WebSocket before configuration");
}

static void live(void) {
    NSUInteger before = starts;
    begin();
    deliver(@{@"type":@"session.created", @"session":@{@"type":@"realtime"}});
    NSDictionary *update = socketTask.sent.lastObject;
    check([update[@"type"] isEqual:@"session.update"] && starts == before, "configure before opening mic");
    deliver(@{@"type":@"session.updated", @"session":update[@"session"]});
    check(bd_rt_state() == 2 && bd_rt_phase() == 2 && starts == before + 1, "live after approved settings");
    check(bd_rt_with_screen() == screenChoice, "live scope matches approval");
}

static void caption(NSString *expected) {
    NSData *bytes = [expected dataUsingEncoding:NSUTF8StringEncoding];
    int32_t n = bd_rt_text_length();
    check(n == (int32_t)bytes.length && bd_rt_text_byte(-1) == -1 && bd_rt_text_byte(n) == -1,
          "UTF-8 snapshot bounds");
    for (int32_t i = 0; i < n; ++i)
        check(bd_rt_text_byte(i) == ((const uint8_t *)bytes.bytes)[i], "UTF-8 snapshot");
}

static void consentTests(void) {
    key = @"fixture";
    for (provider = BDOffline; provider <= BDClaude; ++provider)
        if (provider != BDOpenAI) check(bd_rt_start() == -2 && !prompts, "manual OpenAI only");
    provider = BDOpenAI;
    check(!bd_rt_start() && prompts == 1, "explicit consent required");
    approve = YES;
    stopDuringPrompt = YES;
    check(!bd_rt_start() && !reads && !permissions && !session, "Stop during alert wins over consent");
    stopDuringPrompt = NO;
    check(bd_rt_start() == 1 && bd_rt_start() == 1 && permissions == 1, "single pending call");
    bd_rt_stop();
    permission(YES);
    check(!reads && !session, "late mic approval ignored");
    bd_rt_start();
    permission(NO);
    check(bd_rt_state() == -3 && !reads && !session, "mic denial before key or network");
    key = @"bad\nvalue";
    bd_rt_start();
    permission(YES);
    check(bd_rt_state() == -2 && !session, "invalid credential rejected before request");
    key = @"fixture";
    begin();
    deliver(@{@"type":@"session.updated", @"session":@{@"type":@"realtime"}});
    closed(-5);
    check(!starts, "unsafe settings cannot open mic");
    puts("PASS  Per-call approval, modal Stop, late permission, provider and credential isolation");
}

static void turn(void) {
    deliver(@{@"type":@"input_audio_buffer.speech_started", @"item_id":@"u1"});
    check(bd_rt_phase() == 3, "speech starts");
    deliver(@{@"type":@"conversation.item.input_audio_transcription.delta",
              @"item_id":@"u1", @"content_index":@0, @"delta":@"private spoken words"});
    check(!bd_rt_text_length() && bd_rt_text_byte(0) == -1, "partial input stays out of captions");
    deliver(@{@"type":@"input_audio_buffer.speech_stopped", @"item_id":@"u1"});
    check(bd_rt_phase() == 4, "speech ends");
    deliver(@{@"type":@"response.created", @"response":@{@"id":@"r1"}});
}

static NSDictionary *output(NSString *suffix, NSString *text) {
    return @{@"type":[@"response.output_audio" stringByAppendingString:suffix],
             @"response_id":@"r1", @"item_id":@"a1", @"content_index":@0, @"delta":text};
}

static void duplexTests(void) {
    live();
    NSData *pcm = [NSMutableData dataWithLength:960];
    input(pcm);
    check(bd_rt_level() == 420 && [socketTask.sent.lastObject[@"type"] isEqual:@"input_audio_buffer.append"],
          "PCM append and RMS");
    NSDictionary *audio = output(@".delta", [pcm base64EncodedStringWithOptions:0]);
    deliver(audio);
    check(!pending, "unattributed audio ignored");
    turn();
    NSDictionary *question = @{@"type":@"conversation.item.input_audio_transcription.completed",
                                @"item_id":@"u1", @"content_index":@0, @"transcript":@"Café?"};
    deliver(question);
    check(bd_rt_phase() == 4 && !bd_rt_text_length() && bd_rt_text_byte(0) == -1,
          "final input stays out of captions while thinking");
    deliver(audio);
    check(bd_rt_phase() == 5 && bd_rt_text_byte(0) == -1 && !bd_rt_text_length(),
          "PCM first cannot relabel user speech as a reply");
    deliver(question);
    check(!bd_rt_text_length(), "late input cannot fill an empty output transcript");
    deliver(output(@"_transcript.delta", @"Yes "));
    deliver(output(@"_transcript.delta", @"👋"));
    deliver(question);
    caption(@"Yes 👋");
    check(pending == 480 && bd_rt_phase() == 5, "assistant playback queued");
    input(pcm);
    check([socketTask.sent.lastObject[@"type"] isEqual:@"input_audio_buffer.append"], "duplex while playing");
    played = 240;
    pending = 240;
    deliver(@{@"type":@"response.done", @"response":@{@"id":@"r1", @"status":@"completed"}});
    check(bd_rt_phase() == 5, "queued sound outlives generation");
    deliver(@{@"type":@"input_audio_buffer.speech_started", @"item_id":@"u2"});
    check(bd_rt_text_byte(0) == -1, "interruption invalidates prior assistant caption snapshot");
    deliver(@{@"type":@"conversation.item.input_audio_transcription.completed",
              @"item_id":@"u2", @"content_index":@0, @"transcript":@"second private question"});
    check(!bd_rt_text_length() && bd_rt_text_byte(0) == -1, "interruption never reveals new input");
    NSDictionary *truncate = socketTask.sent.lastObject;
    check(!pending && [truncate[@"type"] isEqual:@"conversation.item.truncate"] &&
          [truncate[@"audio_end_ms"] isEqual:@10] && [truncate[@"item_id"] isEqual:@"a1"],
          "truncate at played duration on interruption");
    deliver(audio);
    deliver(question);
    deliver(output(@"_transcript.delta", @"late"));
    check(!bd_rt_text_length() && !pending && bd_rt_phase() == 3, "old turn callbacks ignored");
    QASocket *old = socketTask;
    void (^prior)(NSData *) = input;
    bd_rt_stop();
    closed(0);
    live();
    prior(pcm);
    old.receive(nil, nil);
    check(bd_rt_state() == 2 && socketTask.sent.count == 1, "stale callbacks cannot affect next call");
    turn();
    deliver(audio);
    deliver(@{@"type":@"input_audio_buffer.speech_started", @"item_id":@"u2"});
    deliver(@{@"type":@"response.done", @"response":@{@"id":@"r1", @"status":@"cancelled"}});
    check(!pending && bd_rt_phase() == 3 && [socketTask.sent.lastObject[@"audio_end_ms"] isEqual:@0],
          "interrupt generation immediately, no duplicate cancellation");
    deliver(@{@"type":@"input_audio_buffer.speech_stopped", @"item_id":@"u2"});
    deliver(@{@"type":@"response.created", @"response":@{@"id":@"r1"}});
    deliver(audio);
    deliver(output(@"_transcript.delta", @"Stale"));
    check(!pending && !bd_rt_text_length() && bd_rt_phase() == 4, "duplicate response cannot claim new turn");
    deliver(@{@"type":@"response.created", @"response":@{@"id":@"r2"}});
    deliver(@{@"type":@"response.output_audio_transcript.delta", @"response_id":@"r2",
              @"item_id":@"a2", @"content_index":@0, @"delta":@"Finished"});
    deliver(@{@"type":@"response.done", @"response":@{@"id":@"r2", @"status":@"completed"}});
    check(bd_rt_phase() == 5, "last transcript survives a render poll");
    caption(@"Finished");
    now += 300;
    check(bd_rt_phase() == 2, "listening resumes after final poll");
    bd_rt_stop();
    closed(0);
    puts("PASS  Assistant-only captions, private partial and final input, duplex PCM, interruption and Stop");
}

static void interruptionTests(void) {
    live();
    deliver(@{@"type":@"input_audio_buffer.speech_started", @"item_id":@"u1"});
    deliver(@{@"type":@"input_audio_buffer.speech_stopped", @"item_id":@"u1"});
    deliver(@{@"type":@"input_audio_buffer.speech_started", @"item_id":@"u2"});
    deliver(@{@"type":@"input_audio_buffer.speech_stopped", @"item_id":@"u2"});
    closed(-5); // Cannot attribute the first response.created to either speaker turn.
    live();
    turn();
    deliver(output(@".delta", @"AAAAAA=="));
    deliver(@{@"type":@"input_audio_buffer.speech_started", @"item_id":@"u2"});
    deliver(@{@"type":@"input_audio_buffer.speech_stopped", @"item_id":@"u2"});
    deliver(@{@"type":@"response.created", @"response":@{@"id":@"r2"}});
    NSMutableDictionary *reused = [output(@".delta", @"AAAAAA==") mutableCopy];
    reused[@"response_id"] = @"r2";
    deliver(reused);
    closed(-5); // Another response cannot replay or truncate an old audio item.
#ifdef BD_REALTIME_LOCAL_INPUT
    for (int localFirst = 0; localFirst < 2; ++localFirst) {
        live();
        turn();
        NSString *encoded = [[NSMutableData dataWithLength:960] base64EncodedStringWithOptions:0];
        deliver(output(@".delta", encoded));
        deliver(output(@"_transcript.delta", @"Prior answer"));
        caption(@"Prior answer");
        played = pending = 240;
        NSUInteger before = socketTask.sent.count;
        NSDictionary *vad = @{@"type":@"input_audio_buffer.speech_started", @"item_id":@"u2"};
        if (localFirst) localSpeech(); else deliver(vad);
        check(!pending && !bd_rt_text_length() && bd_rt_phase() == 3,
              "first onset stops playback before remote confirmation");
        deliver(output(@".delta", encoded));
        deliver(output(@"_transcript.delta", @"Late"));
        if (localFirst) deliver(vad); else localSpeech();
        deliver(vad);
        check(socketTask.sent.count == before + 1 && [socketTask.sent.lastObject[@"audio_end_ms"] isEqual:@10] &&
              !bd_rt_text_length() && !pending, "local and server onset truncate exactly once at rendered time");
        void (^staleStop)(void) = localStop;
        void (^staleOnset)(void) = localSpeech;
        localStop();
        closed(0);
        live();
        staleOnset();
        staleStop();
        check(bd_rt_state() == 2 && bd_rt_phase() == 2, "old audio callbacks fenced after reconnect");
        bd_rt_stop();
    }
    puts("PASS  Local Stop, local and server speech ordering, one truncation, late callbacks");
#endif
    live();
    turn();
    deliver(@{@"type":@"conversation.item.input_audio_transcription.delta",
              @"item_id":@"u1", @"content_index":@0, @"delta":@"Stop"});
    deliver(@{@"type":@"conversation.item.input_audio_transcription.completed",
              @"item_id":@"u1", @"content_index":@0, @"transcript":@"Stop by the store."});
    deliver(@{@"type":@"input_audio_buffer.speech_started", @"item_id":@"u2"});
    deliver(@{@"type":@"conversation.item.input_audio_transcription.completed",
              @"item_id":@"u1", @"content_index":@0, @"transcript":@"Stop."});
    check(bd_rt_state() == 2 && bd_rt_phase() == 3 && !bd_rt_text_length(),
          "partial, longer and previous utterances cannot revoke the current call");
    deliver(@{@"type":@"conversation.item.input_audio_transcription.completed",
              @"item_id":@"u2", @"content_index":@0, @"transcript":@" STOP! "});
    closed(0);

    NSData *pcm = [NSMutableData dataWithLength:960];
    for (int change = 0; change < 2; ++change) {
        screenChoice = YES;
        live();
        turn();
        deliver(output(@".delta", [pcm base64EncodedStringWithOptions:0]));
        deliver(output(@"_transcript.delta", @"Prior answer"));
        caption(@"Prior answer");
        check(pending && bd_rt_phase() == 5, "revocation during playback");
        QASession *old = session;
        QASocket *prior = socketTask;
        void (^oldInput)(NSData *) = input;
        void (^oldFailure)(void) = failure;
        if (change) ++display;
        else provider = BDClaude;
        check(!bd_rt_text_length(), "caption read revalidates provider and display");
        closed(change ? 0 : -2);
        provider = BDOpenAI;
        screenChoice = NO;
        live();
        oldInput(pcm);
        oldFailure();
        prior.receive(nil, nil);
        [(BDRealtimeCall *)old.delegate URLSession:old task:prior didCompleteWithError:nil];
        check(bd_rt_state() == 2 && bd_rt_phase() == 2 && !bd_rt_with_screen() &&
              !pending && !bd_rt_text_length() && socketTask.sent.count == 1,
              "late device and socket callbacks cannot cross calls after revocation");
        bd_rt_stop();
    }
    puts("PASS  Spoken Stop, provider and display revocation during playback, late callbacks after restart");
}

// A two-pixel-wide red square. This fixture has no display or capture source.
static NSData *screenFixture(void) {
    CGColorSpaceRef colors = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(NULL, 2, 2, 8, 8, colors, kCGImageAlphaNoneSkipLast);
    CGContextSetRGBFillColor(ctx, 0.68, 0.10, 0.2, 1);
    CGContextFillRect(ctx, CGRectMake(0, 0, 2, 2));
    CGImageRef image = CGBitmapContextCreateImage(ctx);
    NSMutableData *data = [NSMutableData data];
    CGImageDestinationRef dest = CGImageDestinationCreateWithData((__bridge CFMutableDataRef)data,
        CFSTR("public.jpeg"), 1, NULL);
    CGImageDestinationAddImage(dest, image, NULL);
    check(CGImageDestinationFinalize(dest), "encode synthetic JPEG");
    CGColorSpaceRelease(colors);
    CGContextRelease(ctx);
    CGImageRelease(image);
    CFRelease(dest);
    return [data base64EncodedDataWithOptions:0];
}

static void screenTests(void) {
    NSData *jpeg = screenFixture();
    const uint8_t *bytes = jpeg.bytes;
    NSUInteger n = jpeg.length;
    live();
    check(!bd_rt_image(bytes, n) && socketTask.sent.count == 1, "voice-only rejects screen bytes");
    bd_rt_stop();
    screenChoice = YES;
    NSUInteger before = permissions;
    display = 0;
    check(!bd_rt_start() && !bd_rt_with_screen(), "no scope without display");
    display = 7;
    changeDisplay = YES;
    check(!bd_rt_start() && !bd_rt_with_screen(), "display changed during alert");
    changeDisplay = NO;
    changeProvider = YES;
    check(bd_rt_start() == -2 && permissions == before, "provider changed before authorization");
    changeProvider = NO;
    provider = BDOpenAI;
    check(bd_rt_start() == 1 && bd_rt_with_screen() && !bd_rt_image(bytes, n), "no image before mic consent");
    ++display;
    permission(YES);
    check(!bd_rt_state() && !bd_rt_with_screen(), "display changed during mic permission");
    begin();
    check(!bd_rt_image(bytes, n) && !socketTask.sent.count, "no image before session.updated");
    bd_rt_stop();
    live();
    check(!bd_rt_image(NULL, n) && !bd_rt_image(bytes, 0) && !bd_rt_image(bytes, 6 * 1024 * 1024 + 1) &&
          !bd_rt_image((const uint8_t *)"ZmFrZQ==", 8) && socketTask.sent.count == 1,
          "malformed, oversized and non-JPEG frames rejected");
    socketTask.delayImage = YES;
    check(bd_rt_image(bytes, n) && !bd_rt_image(bytes, n), "at most one image in flight");
    NSDictionary *item = socketTask.sent.lastObject;
    NSArray *parts = item[@"item"][@"content"];
    check(socketTask.sent.count == 2 && [item[@"type"] isEqual:@"conversation.item.create"] &&
          [item[@"item"][@"role"] isEqual:@"user"] && parts.count == 1 &&
          [parts[0][@"type"] isEqual:@"input_image"] &&
          [parts[0][@"image_url"] hasPrefix:@"data:image/jpeg;base64,"], "one image item with no response request");
    input([NSMutableData dataWithLength:960]);
    check([socketTask.sent.lastObject[@"type"] isEqual:@"input_audio_buffer.append"], "PCM independent of frame budget");
    socketTask.delayImage = NO;
    socketTask.imageSent(nil);
    for (int i = 1; i < 6; ++i) check(bd_rt_image(bytes, n), "first six authorized frames accepted");
    now += 59999;
    check(!bd_rt_image(bytes, n), "rolling minute blocks seventh image");
    now += 1;
    check(bd_rt_image(bytes, n), "rolling minute releases capacity");
    ++display;
    check(!bd_rt_image(bytes, n), "wrong display rejected");
    closed(0);
    live();
    inactive = YES;
    check(!bd_rt_with_screen(), "inactive display revokes scope");
    closed(0);
    inactive = NO;
    live();
    now += 600000;
    check(!bd_rt_image(bytes, n) && socketTask.sent.count == 1, "no screen bytes after ten minutes");
    closed(-6);
    live();
    socketTask.delayImage = YES;
    check(bd_rt_image(bytes, n), "one image submitted before simulated failure");
    socketTask.imageSent([NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorTimedOut userInfo:nil]);
    closed(-1);
    check(!bd_rt_image(bytes, n) && socketTask.sent.count == 2, "failed upload is never retried");
    live();
    socketTask.blocked = YES;
    for (int i = 0; i < 30; ++i) input([NSMutableData dataWithLength:960]);
    check(!bd_rt_image(bytes, n) && bd_rt_state() == 2, "drop image when audio is backlogged");
    bd_rt_stop();
    live();
    socketTask.delayImage = YES;
    check(bd_rt_image(bytes, n), "new approved session resets limits");
    QASocket *prior = socketTask;
    bd_rt_stop();
    screenChoice = NO;
    live();
    prior.imageSent([NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorCancelled userInfo:nil]);
    check(!bd_rt_image(bytes, n) && bd_rt_state() == 2 && socketTask.sent.count == 1,
          "stale image callback cannot affect a new voice-only call");
    bd_rt_stop();
    puts("PASS  Optional screen scope, display continuity, validated JPEG, no backlog and rolling image limit");
}

static void failureTests(void) {
    begin();
    __block BOOL refused = NO;
    [(BDRealtimeCall *)session.delegate URLSession:session task:socketTask willPerformHTTPRedirection:nil
        newRequest:nil completionHandler:^(NSURLRequest *redirect) { refused = !redirect; }];
    check(refused, "no redirects");
    closed(-1);
    begin();
    now += 20001;
    closed(-1);
    live();
    now += 15000;
    [call tick];
    check(socketTask.pong != nil, "heartbeat sent");
    now += 10000;
    closed(-1);
    live();
    now += 600000;
    input([NSMutableData dataWithLength:960]);
    closed(-6);
    live();
    socketTask.blocked = YES;
    for (int i = 0; i < 120; ++i) input([NSMutableData dataWithLength:960]);
    closed(-1);
    live();
    failure();
    closed(-4);
    live();
    provider = BDOffline;
    closed(-2);
    provider = BDOpenAI;
    live();
    ++providerEpoch;
    input([NSMutableData dataWithLength:960]);
    check(socketTask.sent.count == 1, "no packet after a same-provider account change");
    closed(-2);
    live();
    key = @"changed";
    closed(-2);
    key = @"fixture";
    live();
    [(BDRealtimeCall *)session.delegate URLSession:session webSocketTask:socketTask
        didCloseWithCode:NSURLSessionWebSocketCloseCodeNormalClosure reason:nil];
    closed(-1);
    begin();
    socketTask.response = [[NSHTTPURLResponse alloc] initWithURL:[NSURL URLWithString:@"https://example.invalid"]
        statusCode:401 HTTPVersion:@"HTTP/1.1" headerFields:nil];
    socketTask.receive(nil, nil);
    closed(-7);
    live();
    turn();
    deliver(output(@"_transcript.delta", key));
    closed(-5);
    NSDictionary *codes = @{@"invalid_api_key":@(-7), @"insufficient_quota":@(-8), @"model_not_found":@(-9)};
    for (NSString *code in codes) {
        begin();
        deliver(@{@"type":@"error", @"error":@{@"code":code, @"message":key}});
        closed([codes[code] intValue]);
    }
    check(starts == stops, "every mic start stopped");
    puts("PASS  Redirect refusal, liveness, 10-minute limit, backpressure, audio and service failures");
}

int main(void) {
    @autoreleasepool {
        consentTests();
        duplexTests();
        interruptionTests();
        screenTests();
        failureTests();
    }
    return 0;
}
