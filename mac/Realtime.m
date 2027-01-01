// Cloud speech input for the ordinary bar. The socket knows only microphone
// audio and input transcript events. Voice.m selects the source and Blood owns
// intent, planner requests, action checks and interruption policy.
#import "VoiceStream.h"
#import "Drive.h"
#import "ProviderSettings.h"
#import "RealtimeAudio.h"
#import "RealtimeCodec.h"
#include <math.h>

enum {
    Idle = 0, Pending = 1, Ready = 2, Declined = -1, MicDenied = -2,
    NoInput = -5, Silent = -6, Failed = -7, TooLong = -8,
    BadSettings = -9, Network = -10, AccessDenied = -11, RateLimited = -12, ModelUnavailable = -13, InputLost = -14,
    MaxText = 4096, MaxFrame = 128 * 1024, MaxPending = 128 * 1024,
    PacketBytes = 960, PrefixBytes = PacketBytes * 12, MaxBuffered = PacketBytes * 75
};

#ifndef BD_TEST_REALTIME
static void interruptReview(void) {
    if (NSApp.modalWindow) [NSApp abortModal];
}
#endif

// A later phrase can begin before the service finishes the first one.
// Keep the audio order even if completion events arrive out of order.
@interface BDVoiceTurn : NSObject
@property(nonatomic) double deadline;
@property(nonatomic) BOOL sent, ended, committed, acknowledged;
@property(nonatomic, strong) NSMutableData *buffer;
@property(nonatomic, copy) NSString *itemID, *partial;
@property(nonatomic, strong) NSData *partialBytes, *final;
@end
@implementation BDVoiceTurn @end

@interface BDVoiceStream : NSObject <NSURLSessionWebSocketDelegate>
- (void)authorize;
- (void)finish:(int32_t)result;
- (BOOL)valid;
- (BOOL)supersede;
- (void)next;
- (int32_t)level;
- (BOOL)signal;
- (NSData *)text;
- (uint64_t)revision;
@end

static BDVoiceStream *stream;
static int32_t status;
static NSData *snapshot;
static uint64_t revision;

// NSURLSession completions may run off the main thread or after cancellation.
static void onMain(dispatch_block_t block) {
    if (NSThread.isMainThread) block();
    else dispatch_async(dispatch_get_main_queue(), block);
}

static int32_t connectionFailure(NSURLResponse *response) {
    NSInteger code = [response isKindOfClass:NSHTTPURLResponse.class]
        ? ((NSHTTPURLResponse *)response).statusCode : 0;
    if (code == 401 || code == 403) return AccessDenied;
    if (code == 429) return RateLimited;
    if (code == 404) return ModelUnavailable;
    return Network;
}

static int32_t serviceFailure(NSString *code) {
    if ([code isEqual:@"invalid_api_key"] || [code isEqual:@"permission_denied"]) return AccessDenied;
    if ([code isEqual:@"rate_limit_exceeded"] || [code isEqual:@"insufficient_quota"]) return RateLimited;
    if ([code isEqual:@"model_not_found"] || [code isEqual:@"DeploymentNotFound"]) return ModelUnavailable;
    if ([code isEqual:@"server_error"] || [code isEqual:@"session_expired"]) return Network;
    return Failed;
}

@implementation BDVoiceStream {
    NSURLSession *_session;
    NSURLSessionWebSocketTask *_socket;
    BDRealtimeAudio *_audio;
    NSTimer *_watchdog;
    NSString *_endpoint, *_model;
    __weak NSString *_credential;
    int32_t _epoch, _choice;
    uint64_t _connection;
    double _deadline, _openingUntil, _nextPing, _pongUntil, _resumeBy, _changed;
    NSUInteger _pending;
    double _micRetryAt;
    BOOL _retriedMic, _captured;
    BOOL _requested, _configured, _hasInput, _closing;
    NSMutableArray<BDVoiceTurn *> *_turns;
    NSMutableSet<NSString *> *_consumed;
    NSMutableData *_prefix;
}

- (void)closeSocket {
    ++_connection;
    NSURLSession *session = _session;
    NSURLSessionWebSocketTask *socket = _socket;
    _session = nil;
    _socket = nil;
    _requested = _configured = NO;
    _pending = 0;
    _pongUntil = 0;
    [socket cancel];
    [session invalidateAndCancel];
}

- (void)finish:(int32_t)result {
    if (stream != self || _closing) return;
    _closing = YES; // revoke before teardown, including synchronous callbacks
    status = result;
    snapshot = nil;
    [_watchdog invalidate];
    [_audio stop];
    [self closeSocket];
    _audio = nil;
    _turns = nil;
    _consumed = nil;
    _prefix = nil;
    stream = nil; // release the owner only after teardown
}

- (BOOL)valid {
    if (stream != self || _closing) return NO;
    double now = bd_now();
    if (_epoch <= 0 || _epoch != bd_provider_epoch() || _choice != bd_voice_provider() ||
        (_socket && (!_credential || _credential != bd_voice_key()))) [self finish:Declined];
    else if ((_deadline && now >= _deadline) || (_resumeBy && now >= _resumeBy)) [self finish:Declined];
    else if (_openingUntil && now >= _openingUntil) [self finish:_socket ? Network : MicDenied];
    else if (_pongUntil && now >= _pongUntil) [self finish:Network];
    else {
        for (BDVoiceTurn *turn in _turns) {
            if (now >= turn.deadline && !(turn.acknowledged && turn.final)) {
                [self finish:turn.ended ? Network : TooLong];
                break;
            }
        }
    }
    return stream == self;
}

- (void)tick {
    if (![self valid]) return;
    if (_micRetryAt && bd_now() >= _micRetryAt) {
        _micRetryAt = 0;
        _retriedMic = YES;
        [self startCapture];
        if (stream != self) return;
    }
    // AppKit may enter a review after onset but before Blood's next poll.
    if (_turns.count && status != Silent) interruptReview();
    if (![self valid] || !_configured || _pongUntil || bd_now() < _nextPing) return;
    _pongUntil = bd_now() + 10000;
    __weak BDVoiceStream *weak = self;
    uint64_t connection = _connection;
    [_socket sendPingWithPongReceiveHandler:^(NSError *error) {
        onMain(^{
            BDVoiceStream *owner = weak;
            if (!owner || owner->_connection != connection || ![owner valid]) return;
            if (error) { [owner finish:connectionFailure(owner->_socket.response)]; return; }
            owner->_pongUntil = 0;
            owner->_nextPing = bd_now() + 15000;
        });
    }];
}

- (void)authorize {
    _epoch = bd_provider_epoch();
    _choice = bd_voice_provider();
    _endpoint = [bd_voice_endpoint() copy];
    _model = [bd_voice_model() copy];
    if (_epoch <= 0 || !BDVoiceValidEndpoint(_choice, _endpoint) || !BDVoiceValidModel(_choice, _model)) {
        [self finish:BadSettings];
        return;
    }
    // The bar microphone is the explicit start gesture. Only macOS can request access.
    if (![self valid]) return;
    _deadline = bd_now() + 600000;
    _openingUntil = bd_now() + 60000;
    _turns = [NSMutableArray array];
    _consumed = [NSMutableSet set];
    _prefix = [NSMutableData data];
    __weak BDVoiceStream *weak = self;
    _watchdog = [NSTimer timerWithTimeInterval:0.1 repeats:YES block:^(NSTimer *timer) {
        (void)timer;
        [weak tick];
    }];
    [NSRunLoop.mainRunLoop addTimer:_watchdog forMode:NSRunLoopCommonModes];
    [BDRealtimeAudio authorize:^(BOOL granted) {
        BDVoiceStream *owner = weak;
        if (![owner valid]) return;
        if (!granted) { [owner finish:MicDenied]; return; }
        [owner connect];
    }];
}

- (void)connect {
    if (![self valid]) return;
    NSString *key = bd_voice_key();
    if (!key.length || key.length > 8192 || ![_endpoint isEqual:bd_voice_endpoint()] ||
        ![_model isEqual:bd_voice_model()]) { [self finish:BadSettings]; return; }
    for (NSUInteger i = 0; i < key.length; ++i) {
        unichar c = [key characterAtIndex:i];
        if (c < 0x21 || c > 0x7e) { [self finish:BadSettings]; return; }
    }
    _credential = key;
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:_endpoint]
        cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:20];
    request.HTTPShouldHandleCookies = NO;
    if (_choice == BDVoiceAzure) [request setValue:key forHTTPHeaderField:@"api-key"];
    else [request setValue:[@"Bearer " stringByAppendingString:key] forHTTPHeaderField:@"Authorization"];
    NSURLSessionConfiguration *config = NSURLSessionConfiguration.ephemeralSessionConfiguration;
    config.URLCache = nil;
    config.URLCredentialStorage = nil;
    config.HTTPCookieStorage = nil;
    config.HTTPShouldSetCookies = NO;
    config.timeoutIntervalForResource = 600;
    _openingUntil = bd_now() + 20000;
    _session = [NSURLSession sessionWithConfiguration:config delegate:self delegateQueue:NSOperationQueue.mainQueue];
    _socket = [_session webSocketTaskWithRequest:request];
    if (!_socket) { [self finish:Network]; return; }
    _socket.maximumMessageSize = MaxFrame;
    [_socket resume];
    [self receive];
}

- (BOOL)send:(NSString *)json {
    if (![self valid]) return NO;
    NSUInteger size = [json lengthOfBytesUsingEncoding:NSUTF8StringEncoding];
    if (!size || size > MaxPending - _pending) { [self finish:Network]; return NO; }
    _pending += size;
    __weak BDVoiceStream *weak = self;
    uint64_t connection = _connection;
    [_socket sendMessage:[[NSURLSessionWebSocketMessage alloc] initWithString:json]
        completionHandler:^(NSError *error) {
            onMain(^{
                BDVoiceStream *owner = weak;
                if (!owner || owner->_connection != connection || ![owner valid]) return;
                if (error) { [owner finish:connectionFailure(owner->_socket.response)]; return; }
                owner->_pending -= size;
            });
        }];
    return stream == self && _connection == connection;
}

- (void)receive {
    __weak BDVoiceStream *weak = self;
    uint64_t connection = _connection;
    [_socket receiveMessageWithCompletionHandler:^(NSURLSessionWebSocketMessage *message, NSError *error) {
        onMain(^{
            BDVoiceStream *owner = weak;
            if (!owner || owner->_connection != connection || ![owner valid]) return;
            if (error || !message) { [owner finish:connectionFailure(owner->_socket.response)]; return; }
            NSDictionary *event = message.string ? BDRTDecode(message.string, owner->_model) : nil;
            if (!event) { [owner finish:Failed]; return; }
            if ([owner valid]) [owner handle:event];
            if (owner->_connection == connection && [owner valid]) [owner receive];
        });
    }];
}

// Never send the next turn until the previous commit has an item ID.
// This leaves at most one possible owner for an early, as-yet unbound delta.
- (void)flush {
    if (!_configured) return;
    for (BDVoiceTurn *turn in _turns) {
        if (turn.acknowledged) continue;
        if (turn.committed) return;
        while (turn.buffer.length) {
            NSUInteger count = MIN(turn.buffer.length, 24000);
            NSData *packet = [turn.buffer subdataWithRange:NSMakeRange(0, count)];
            [turn.buffer replaceBytesInRange:NSMakeRange(0, count) withBytes:NULL length:0];
            turn.sent = YES;
            if (![self send:BDRTAppend(packet)]) return;
        }
        if (turn.ended) {
            turn.committed = YES;
            [self send:BDRTCommit()];
        }
        return;
    }
}

- (void)onset {
    if (![self valid]) return;
    if (_turns.count >= 4 || (_turns.count && !_turns.lastObject.ended)) { [self finish:Failed]; return; }
    BDVoiceTurn *turn = [BDVoiceTurn new];
    turn.buffer = _prefix;
    turn.deadline = bd_now() + 30000;
    _prefix = [NSMutableData data];
    [_turns addObject:turn];
    ++revision;
    interruptReview();
}

- (void)input:(NSData *)pcm {
    if (![self valid]) return;
    if (pcm.length != PacketBytes) { [self finish:InputLost]; return; }
    _captured = _hasInput = YES;
    BDVoiceTurn *turn = _turns.lastObject;
    if (!turn || turn.ended) {
        // Keep 240 ms locally so a soft first syllable isn't clipped. Idle
        // silence neither opens a remote turn nor produces a submission.
        if (_prefix.length >= PrefixBytes)
            [_prefix replaceBytesInRange:NSMakeRange(0, PacketBytes) withBytes:NULL length:0];
        [_prefix appendData:pcm];
        return;
    }
    if (turn.buffer.length + pcm.length > MaxBuffered) { [self finish:Network]; return; }
    [turn.buffer appendData:pcm];
    if (!_audio.talking) {
        turn.ended = YES;
        turn.deadline = bd_now() + 5000;
        ++revision; // the last partial is no longer eligible for early focus
    }
    [self flush];
}

// A revoke-only Stop gets a single terminal read through the same host
// interface even when a prior phrase is still awaiting its final.
- (void)stopHeard {
    if (![self valid]) return;
    [self finish:Ready];
    interruptReview();
}

- (void)openMic {
    _openingUntil = 0;
    _configured = YES;
    _nextPing = bd_now() + 15000;
    if (_audio) { [self flush]; return; }
    [self startCapture];
}

// A Bluetooth route can change under the initial format negotiation. Rebuild
// the input graph once after the route settles. Keep the same authorization,
// socket and absolute deadline. Never restart after actual capture or Stop.
- (void)captureFailed {
    if (![self valid]) return;
    if (_captured || _retriedMic) { [self finish:_captured ? InputLost : NoInput]; return; }
    [_audio stop];
    _audio = nil;
    _micRetryAt = bd_now() + 500;
}

- (void)startCapture {
    if (bd_speaking()) { [self finish:Declined]; return; }
    _audio = [BDRealtimeAudio new];
    _audio.expiresMS = _deadline;
    __weak BDVoiceStream *weak = self;
    __weak BDRealtimeAudio *source = _audio;
    BDRealtimeAudio *capture = _audio;
    BDVoiceStream *(^current)(void) = ^{
        BDVoiceStream *owner = weak;
        return owner && owner->_audio && owner->_audio == source ? owner : nil;
    };
    capture.onset = ^{ [current() onset]; };
    capture.localStop = ^{ [current() stopHeard]; };
    BOOL opened = [capture startWithInput:^(NSData *pcm) {
        [current() input:pcm];
    } failure:^{
        [current() captureFailed];
    }];
    if (!opened) [current() captureFailed];
}

- (void)publish {
    BDVoiceTurn *first = _turns.firstObject;
    if (first.acknowledged && first.final && status == Pending)
        status = first.final.length ? Ready : Silent;
    // A silent turn contains no instruction to expire. Bound the wait as
    // soon as there's a spoken instruction, even one queued behind silence.
    if (_resumeBy || (status != Ready && status != Silent)) return;
    for (BDVoiceTurn *turn in _turns) {
        if (turn.acknowledged && turn.final.length) {
            _resumeBy = bd_now() + 1200;
            interruptReview();
            break;
        }
    }
}

- (void)handle:(NSDictionary *)event {
    NSString *type = event[@"type"];
    if ([type isEqual:@"ignored"]) return;
    NSString *item = event[@"itemID"];
    // Ignore late per-item failures just like late deltas for a consumed
    // utterance. Unscoped and current errors must still stop the stream.
    if (item && [_consumed containsObject:item]) return;
    if ([type isEqual:@"error"]) { [self finish:serviceFailure(event[@"code"])]; return; }
    if (!_configured) {
        if (!_requested && [type isEqual:@"session.created"]) {
            _requested = YES;
            [self send:BDRTSessionUpdate(_model)];
        } else if (_requested && [type isEqual:@"session.updated"]) [self openMic];
        else [self finish:Failed];
        return;
    }
    if (!item) { [self finish:Failed]; return; }
    BDVoiceTurn *turn = nil;
    for (BDVoiceTurn *candidate in _turns) {
        if (candidate.sent && (!candidate.itemID || [candidate.itemID isEqual:item])) {
            turn = candidate;
            break;
        }
    }
    if (!turn) { [self finish:Failed]; return; }
    turn.itemID = item;
    if ([type isEqual:@"input_audio_buffer.committed"]) {
        if (!turn.committed || turn.acknowledged) { [self finish:Failed]; return; }
        turn.acknowledged = YES;
        [self flush];
        if ([self valid]) [self publish];
        return;
    }
    BOOL final = [type isEqual:@"conversation.item.input_audio_transcription.completed"];
    if (turn.final || (final && !turn.committed)) { [self finish:Failed]; return; }
    NSString *text = event[@"text"];
    if (!final && turn.partial) text = [turn.partial stringByAppendingString:text];
    if ([text lengthOfBytesUsingEncoding:NSUTF8StringEncoding] > MaxText) { [self finish:TooLong]; return; }
    if ([text containsString:_credential]) { [self finish:Failed]; return; }
    NSString *words = [text stringByTrimmingCharactersInSet:
        [NSCharacterSet characterSetWithCharactersInString:@" \t\r\n.!?…"]];
    if ([words.lowercaseString isEqual:@"stop"]) { [self stopHeard]; return; }
    if (final) {
        NSString *trimmed = [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        turn.final = [trimmed dataUsingEncoding:NSUTF8StringEncoding];
        turn.partial = nil;
        turn.partialBytes = nil;
        ++revision;
        [self publish];
    } else if (![text isEqual:turn.partial]) {
        turn.partial = text;
        turn.partialBytes = nil;
        ++revision;
        _changed = bd_now();
        if (text.length) interruptReview();
    }
}

- (void)next {
    if (![self valid] || (status != Ready && status != Silent)) return;
    // A second, already-completed empty turn never entered the listener.
    // Skip it here so next() hands off to a pending or ready utterance.
    do {
        BDVoiceTurn *first = _turns.firstObject;
        if (!first.final || !first.acknowledged || _consumed.count >= 2048) { [self finish:Failed]; return; }
        [_consumed addObject:first.itemID];
        [_turns removeObjectAtIndex:0];
        snapshot = nil;
        status = Pending;
        _resumeBy = 0;
        ++revision;
        [self publish];
    } while (status == Silent);
}

- (BOOL)supersede {
    if (![self valid]) return NO;
    ++revision;
    snapshot = nil;
    if (!_audio) return YES; // no packet has crossed the boundary
    [_audio discardBufferedInput];
    _hasInput = NO;
    [_prefix setLength:0];
    if (!_turns.count) return YES;
    status = Pending;
    _resumeBy = 0;
    [_turns removeAllObjects];
    [_consumed removeAllObjects];
    // Server cancellation cannot retract old deltas. A new socket identity
    // disowns them. Preserve the live tap and the original absolute grant.
    [self closeSocket];
    [self connect];
    return stream == self && [self valid];
}

- (BOOL)live {
    return [self valid] && [_audio refresh] && [self valid] && _hasInput;
}
- (int32_t)level {
    // A pending macOS authorization is distinct from network negotiation.
    // Neither is live audio, and Stop invalidates both callbacks.
    if (!_socket && _openingUntil && [self valid]) return -3;
    if (![self live]) return -1;
    double level = _audio.level;
    return isfinite(level) && level >= 0 ? (int32_t)lround(1000 * fmin(level, 1)) : -1;
}
- (BOOL)signal {
    BOOL live = [self live];
    return stream != self || _turns.count > 0 || (_hasInput && (!live || !_configured));
}
- (NSData *)text {
    if (![self valid]) return nil;
    BDVoiceTurn *first = _turns.firstObject;
    if (status == Ready) return first.final;
    // Polling and input guards may read the same draft many times between
    // network deltas. Keep one immutable UTF-8 snapshot per revision.
    if (first.partial && !first.partialBytes)
        first.partialBytes = [first.partial dataUsingEncoding:NSUTF8StringEncoding];
    return first.partialBytes;
}
- (uint64_t)revision {
    if (![self live] || status != Pending || !_configured || _turns.count != 1 ||
        !_audio.talking || _turns.firstObject.ended || !_turns.firstObject.partial.length ||
        bd_now() - _changed >= 1500) return 0;
    return revision;
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task
        willPerformHTTPRedirection:(NSHTTPURLResponse *)response
        newRequest:(NSURLRequest *)request completionHandler:(void (^)(NSURLRequest *))completion {
    completion(nil);
    if (session == _session && task == _socket) [self finish:connectionFailure(task.response)];
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    if (session == _session && task == _socket) [self finish:connectionFailure(task.response)];
}
- (void)URLSession:(NSURLSession *)session webSocketTask:(NSURLSessionWebSocketTask *)task
        didCloseWithCode:(NSURLSessionWebSocketCloseCode)code reason:(NSData *)reason {
    if (session == _session && task == _socket) [self finish:connectionFailure(task.response)];
}
@end

int32_t bd_voice_stream_start(void) {
    @autoreleasepool {
        if (!NSThread.isMainThread) return Declined;
        if (stream) return bd_voice_stream_state();
        snapshot = nil;
        status = Pending;
        ++revision;
        // Keep the owner alive through synchronous authorization failure.
        __attribute__((objc_precise_lifetime)) BDVoiceStream *owner = [BDVoiceStream new];
        stream = owner;
        [owner authorize];
        return status;
    }
}
void bd_voice_stream_cancel(void) { [stream finish:Idle]; status = Idle; snapshot = nil; }
int32_t bd_voice_stream_state(void) { [stream valid]; return status; }
int32_t bd_voice_stream_next(void) {
    if (stream) [stream next]; else if (status == Ready) bd_voice_stream_cancel();
    return status;
}
int32_t bd_voice_stream_supersede(void) { return [stream supersede]; }
int32_t bd_voice_stream_level(void) { return stream ? [stream level] : -1; }
int32_t bd_voice_stream_signal(void) { return [stream signal]; }
uint64_t bd_voice_stream_revision(void) { return [stream revision]; }
int32_t bd_voice_stream_length(void) {
    snapshot = !stream && status == Ready ? [@"Stop" dataUsingEncoding:NSUTF8StringEncoding] : [stream text];
    return (int32_t)snapshot.length;
}
int32_t bd_voice_stream_byte(int32_t i) {
    if (i < 0 || (NSUInteger)i >= snapshot.length) return -1;
    return ((const uint8_t *)snapshot.bytes)[i];
}
