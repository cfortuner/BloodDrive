// One explicitly approved voice call, optionally scoped to a single display.
// The server handles VAD and generation cancellation. This client owns playback
// and truncates the remote turn at the number of PCM frames actually consumed.
#import "Drive.h"
#import "Connections.h"
#import "RealtimeAudio.h"
#import "RealtimeCodec.h"
#include <math.h>

enum {
    Starting = 1, Live = 2, Network = -1, NoKey = -2, MicDenied = -3,
    AudioFailure = -4, ProtocolFailure = -5, Expired = -6, BadKey = -7,
    RateLimited = -8, ModelUnavailable = -9,
    MaxFrame = 1024 * 1024, MaxCaption = 16384, MaxPending = 128 * 1024,
    MaxImage = 6 * 1024 * 1024, MaxScreenFrame = 8 * 1024 * 1024, ImagesPerMinute = 6
};
enum { Connecting = 1, Listening, Speaking, Thinking, Replying };

#ifndef BD_TEST_REALTIME
static NSModalResponse approveCall(uint32_t display) {
    if (!NSApp || NSApp.modalWindow) return NSModalResponseCancel;
    NSString *name = nil;
    for (NSScreen *screen in NSScreen.screens) {
        if (display && [screen.deviceDescription[@"NSScreenNumber"] unsignedIntValue] == display &&
            CGDisplayIsActive(display)) {
            name = [[screen.localizedName componentsSeparatedByCharactersInSet:NSCharacterSet.controlCharacterSet]
                componentsJoinedByString:@" "];
            break;
        }
    }
    NSAlert *alert = [NSAlert new];
    alert.messageText = @"Start a live voice conversation with OpenAI?";
    NSString *sharing = name.length ? [NSString stringWithFormat:
        @"Start with Screen also sends OpenAI images of the entire display “%@”, including other windows "
         "and notifications. It sends the first image, then changes only, up to 6 images per minute "
         "for up to 10 minutes. Additional image charges apply.\n\n", name] : @"";
    alert.informativeText = [NSString stringWithFormat:
        @"For up to 10 minutes, BloodDrive streams your microphone, including nearby speech, "
         "to OpenAI (gpt-realtime-2.1 and gpt-transcribe). AI-generated replies play aloud. "
         "Your OpenAI API account is billed for voice and transcription.\n\n"
         "Start Live Voice keeps your screen private.\n\n%@"
         "No previous chats or computer control. macOS may ask for access. "
         "Say “Stop” to end the call when recognized. If authorized and available, "
         "on-device speech recognition also listens for Stop. "
         "Press the square or use the BloodDrive shortcut to stop immediately.", sharing];
    NSButton *cancel = [alert addButtonWithTitle:@"Cancel"];
    NSButton *start = [alert addButtonWithTitle:@"Start Live Voice"];
    if (name.length) [alert addButtonWithTitle:@"Start with Screen"].keyEquivalent = @"";
    cancel.keyEquivalent = @"\033";
    start.keyEquivalent = @"";
    start.bezelColor = [NSColor colorWithSRGBRed:0.75 green:0.067 blue:0.20 alpha:1];
    NSWindow *window = alert.window;
    window.defaultButtonCell = cancel.cell;
    window.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    window.level = NSStatusWindowLevel + 4;
    window.collectionBehavior = NSWindowCollectionBehaviorMoveToActiveSpace |
                                NSWindowCollectionBehaviorFullScreenAuxiliary;
    [NSApp activate];
    NSModalResponse action = [alert runModal];
    [window orderOut:nil];
    return action == NSAlertThirdButtonReturn && !name.length ? NSModalResponseCancel : action;
}
#endif

@interface BDRealtimeCall : NSObject <NSURLSessionWebSocketDelegate>
- (void)authorize;
- (void)finish:(int32_t)result;
- (BOOL)valid;
- (BOOL)withScreen;
- (BOOL)image:(const uint8_t *)jpeg64 length:(uint64_t)n;
- (int32_t)phase;
- (int32_t)level;
- (NSData *)caption;
@end

static BDRealtimeCall *call;
static int32_t status;
static NSData *snapshot;

// Foundation completion blocks can arrive after Stop or on another queue.
static void onMain(dispatch_block_t block) {
    if (NSThread.isMainThread) block();
    else dispatch_async(dispatch_get_main_queue(), block);
}

static int32_t connectionFailure(NSURLResponse *response) {
    NSInteger code = [response isKindOfClass:NSHTTPURLResponse.class]
        ? ((NSHTTPURLResponse *)response).statusCode : 0;
    if (code == 401 || code == 403) return BadKey;
    if (code == 429) return RateLimited;
    if (code == 404) return ModelUnavailable;
    return Network;
}

static int32_t providerFailure(NSString *code) {
    if ([code isEqual:@"invalid_api_key"] || [code isEqual:@"permission_denied"]) return BadKey;
    if ([code isEqual:@"rate_limit_exceeded"] || [code isEqual:@"insufficient_quota"]) return RateLimited;
    if ([code isEqual:@"model_not_found"]) return ModelUnavailable;
    return ProtocolFailure;
}

@implementation BDRealtimeCall {
    NSURLSession *_session;
    NSURLSessionWebSocketTask *_socket;
    BDRealtimeAudio *_audio;
    NSTimer *_watchdog;
    double _deadline, _openingDeadline, _nextPing, _pongDeadline, _captionUntil;
    NSUInteger _pending;
    BOOL _configured, _hasInput, _closing;
    uint32_t _display;
    int32_t _providerEpoch;
    BOOL _imagePending;
    NSUInteger _imageCount;
    double _sentAt[ImagesPerMinute];
    __weak NSString *_credential;
    int32_t _phase;
    NSString *_inputItem, *_response, *_outputItem, *_answer;
    NSMutableSet<NSString *> *_inputIDs, *_responseIDs, *_outputIDs;
    BOOL _awaitingReply;
    NSInteger _contentIndex;
}

- (void)finish:(int32_t)result {
    if (call != self || _closing) return;
    _closing = YES; // Block even synchronous callbacks during teardown.
    status = result;
    snapshot = nil;
    [_watchdog invalidate];
    [_audio stop];
    [_socket cancel];
    [_session invalidateAndCancel];
    _session = nil;
    _socket = nil;
    _audio = nil;
    _answer = _inputItem = _response = _outputItem = nil;
    _inputIDs = _responseIDs = _outputIDs = nil;
    call = nil;
}

- (BOOL)valid {
    if (call != self || _closing) return NO;
    double now = bd_now();
    if (bd_provider() != BDOpenAI || _providerEpoch <= 0 || _providerEpoch != bd_provider_epoch() ||
        (_socket && (!_credential || _credential != bd_realtime_key())))
        [self finish:NoKey];
    else if (_display && (_display != bd_display_id() || !CGDisplayIsActive(_display))) [self finish:0];
    else if (_deadline && now >= _deadline) [self finish:Expired];
    else if ((_openingDeadline && now >= _openingDeadline) ||
             (_pongDeadline && now >= _pongDeadline)) [self finish:Network];
    return call == self;
}

- (void)tick {
    if (![self valid] || status != Live || _pongDeadline || bd_now() < _nextPing) return;
    _pongDeadline = bd_now() + 10000;
    __weak BDRealtimeCall *weak = self;
    [_socket sendPingWithPongReceiveHandler:^(NSError *error) {
        onMain(^{
            BDRealtimeCall *owner = weak;
            if (![owner valid]) return;
            if (error) { [owner finish:Network]; return; }
            owner->_pongDeadline = 0;
            owner->_nextPing = bd_now() + 15000;
        });
    }];
}

- (void)authorize {
    _phase = Connecting;
    _providerEpoch = bd_provider_epoch();
    if (_providerEpoch <= 0) { [self finish:NoKey]; return; }
    uint32_t display = bd_display_id();
    NSModalResponse choice = approveCall(display);
    if (choice == NSAlertThirdButtonReturn && display) _display = display;
    else if (choice != NSAlertSecondButtonReturn) { [self finish:0]; return; }
    if (![self valid]) return;
    _deadline = bd_now() + 600000;
    _openingDeadline = bd_now() + 60000;
    __weak BDRealtimeCall *weak = self;
    _watchdog = [NSTimer timerWithTimeInterval:0.25 repeats:YES block:^(NSTimer *timer) {
        (void)timer;
        [weak tick];
    }];
    [NSRunLoop.mainRunLoop addTimer:_watchdog forMode:NSRunLoopCommonModes];
    [BDRealtimeAudio authorize:^(BOOL granted) {
        BDRealtimeCall *owner = weak;
        if (![owner valid]) return;
        if (!granted) { [owner finish:MicDenied]; return; }
        [owner connect];
    }];
}

- (void)connect {
    NSString *key = bd_realtime_key();
    if (!key.length || key.length > 8192) { [self finish:NoKey]; return; }
    for (NSUInteger i = 0; i < key.length; ++i) {
        unichar c = [key characterAtIndex:i];
        if (c < 0x21 || c > 0x7e) { [self finish:NoKey]; return; }
    }
    NSURL *url = [NSURL URLWithString:@"wss://api.openai.com/v1/realtime?model=gpt-realtime-2.1"];
    _credential = key;
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url
        cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:20];
    request.HTTPShouldHandleCookies = NO;
    [request setValue:[@"Bearer " stringByAppendingString:key] forHTTPHeaderField:@"Authorization"];
    NSURLSessionConfiguration *config = NSURLSessionConfiguration.ephemeralSessionConfiguration;
    config.URLCache = nil;
    config.URLCredentialStorage = nil;
    config.HTTPCookieStorage = nil;
    config.HTTPShouldSetCookies = NO;
    config.timeoutIntervalForResource = 600;
    _openingDeadline = bd_now() + 20000;
    _session = [NSURLSession sessionWithConfiguration:config delegate:self
                                      delegateQueue:NSOperationQueue.mainQueue];
    _socket = [_session webSocketTaskWithRequest:request];
    // The server can echo an image inside conversation.item.added.
    _socket.maximumMessageSize = _display ? MaxScreenFrame : MaxFrame;
    [_socket resume];
    [self receive];
}

- (void)send:(NSString *)json {
    if (![self valid]) return;
    NSUInteger size = [json lengthOfBytesUsingEncoding:NSUTF8StringEncoding];
    if (!size) { [self finish:ProtocolFailure]; return; }
    // Fail closed under backpressure instead of retaining a growing audio queue.
    if (size > MaxPending - _pending) { [self finish:Network]; return; }
    _pending += size;
    __weak BDRealtimeCall *weak = self;
    [_socket sendMessage:[[NSURLSessionWebSocketMessage alloc] initWithString:json]
        completionHandler:^(NSError *error) {
            onMain(^{
                BDRealtimeCall *owner = weak;
                if (![owner valid]) return;
                if (error) { [owner finish:Network]; return; }
                owner->_pending -= size;
            });
        }];
}

- (BOOL)withScreen {
    return _display && [self valid] && (status == Starting || status == Live);
}

// Blood owns capture and change detection. Never queue or retry a rejected
// image. Keep this budget separate from the continuous PCM/control budget.
- (BOOL)image:(const uint8_t *)jpeg64 length:(uint64_t)n {
    if (![self withScreen] || status != Live || !jpeg64 || !n || n > MaxImage ||
        _imagePending || _pending > MaxPending / 4) return NO;
    NSUInteger slot = _imageCount % ImagesPerMinute;
    if (_imageCount >= ImagesPerMinute && bd_now() - _sentAt[slot] < 60000) return NO;
    NSString *json = BDRTImage(jpeg64, n);
    if (!json.length || json.length > MaxScreenFrame || ![self valid]) return NO;
    _imagePending = YES;
    _sentAt[slot] = bd_now();
    ++_imageCount;
    __weak BDRealtimeCall *weak = self;
    [_socket sendMessage:[[NSURLSessionWebSocketMessage alloc] initWithString:json]
        completionHandler:^(NSError *error) {
            onMain(^{
                BDRealtimeCall *owner = weak;
                if (![owner valid]) return;
                if (error) { [owner finish:Network]; return; }
                owner->_imagePending = NO;
            });
        }];
    return [self valid];
}

- (void)receive {
    __weak BDRealtimeCall *weak = self;
    [_socket receiveMessageWithCompletionHandler:^(NSURLSessionWebSocketMessage *message, NSError *error) {
        onMain(^{
            BDRealtimeCall *owner = weak;
            if (![owner valid]) return;
            if (error || !message) { [owner finish:connectionFailure(owner->_socket.response)]; return; }
            NSDictionary *event = message.string ? BDRTDecode(message.string) : nil;
            if (!event) { [owner finish:ProtocolFailure]; return; }
            // Decoding a large echoed frame may outlast the call's deadline.
            if (![owner valid]) return;
            [owner handle:event];
            if ([owner valid]) [owner receive];
        });
    }];
}

- (void)openMic {
    _openingDeadline = 0;
    _nextPing = bd_now() + 15000;
    _audio = [BDRealtimeAudio new];
    _inputIDs = [NSMutableSet set];
    _responseIDs = [NSMutableSet set];
    _outputIDs = [NSMutableSet set];
    __weak BDRealtimeCall *weak = self;
#ifdef BD_REALTIME_LOCAL_INPUT
    _audio.expiresMS = _deadline;
    _audio.onset = ^{ [weak localOnset]; };
    _audio.localStop = ^{ [weak finish:0]; };
#endif
    BOOL opened = [_audio startWithInput:^(NSData *pcm) {
        BDRealtimeCall *owner = weak;
        if (![owner valid] || status != Live) return;
        owner->_hasInput = YES;
        [owner send:BDRTAppend(pcm)];
    } failure:^{
        BDRealtimeCall *owner = weak;
        if ([owner valid]) [owner finish:AudioFailure];
    }];
    if (!opened) { [self finish:AudioFailure]; return; }
    if (![self valid]) return;
    status = Live;
    _phase = Listening;
}

- (void)interrupt {
    NSUInteger played = _audio.playedFrames;
    BOOL truncate = _outputItem && (_response || _audio.pendingFrames);
    [_audio interrupt];
    if (truncate) [self send:BDRTTruncate(_outputItem, _contentIndex, (NSInteger)(played / 24))];
    // server_vad already cancels generation. Ignore late deltas and response.done.
    _response = _outputItem = _answer = nil;
    snapshot = nil;
    _captionUntil = 0;
}

- (void)localOnset {
    if (![self valid] || status != Live || _phase == Speaking) return;
    // Stop the local player before another packet or a delayed server VAD.
    // The service still owns speech item IDs and automatic cancellation.
    [self interrupt];
    _inputItem = nil;
    _phase = Speaking;
}

- (void)showReply:(NSString *)text append:(BOOL)append {
    NSString *next = append && _answer ? [_answer stringByAppendingString:text] : text;
    if ([next lengthOfBytesUsingEncoding:NSUTF8StringEncoding] > MaxCaption ||
        [next containsString:_credential]) {
        [self finish:ProtocolFailure];
        return;
    }
    _answer = next;
}

- (void)beginReply {
    if (_phase == Replying) return;
    _phase = Replying;
    snapshot = nil;
}

- (void)handle:(NSDictionary *)event {
    NSString *type = event[@"type"];
    if ([type isEqual:@"ignored"]) return;
    if ([type isEqual:@"error"]) {
        [self finish:providerFailure(event[@"code"])];
        return;
    }
    if (status == Starting) {
        if (!_configured && [type isEqual:@"session.created"]) {
            _configured = YES;
            [self send:BDRTSessionUpdateWithScreen(_display != 0)];
        } else if (_configured && [type isEqual:@"session.updated"]) [self openMic];
        else [self finish:ProtocolFailure];
        return;
    }
    if ([type hasPrefix:@"session."]) { [self finish:ProtocolFailure]; return; }
    if ([type isEqual:@"input_audio_buffer.speech_started"]) {
        if ([_inputIDs containsObject:event[@"itemID"]]) return;
        if (_inputIDs.count >= 1024) { [self finish:ProtocolFailure]; return; }
        [_inputIDs addObject:event[@"itemID"]];
        if (_phase != Speaking) [self interrupt];
        _inputItem = event[@"itemID"];
        _phase = Speaking;
    } else if ([type isEqual:@"input_audio_buffer.speech_stopped"]) {
        if (_phase == Speaking && [_inputItem isEqual:event[@"itemID"]]) {
            // With automatic replies there is no local request ID. Never
            // guess which turn a delayed response.created belongs to.
            if (_awaitingReply) { [self finish:ProtocolFailure]; return; }
            _awaitingReply = YES;
            _phase = Thinking;
        }
    } else if ([type hasPrefix:@"conversation.item.input_audio_transcription."]) {
        // This isolated channel has no automation tools. A final Stop may
        // only revoke its own call. Never retain or render the transcript.
        if ([type isEqual:@"conversation.item.input_audio_transcription.completed"] &&
            [_inputItem isEqual:event[@"itemID"]] && [event[@"contentIndex"] isEqual:@0]) {
            NSString *words = [event[@"text"] stringByTrimmingCharactersInSet:
                [NSCharacterSet characterSetWithCharactersInString:@" \t\r\n.!?…"]];
            if ([words.lowercaseString isEqual:@"stop"]) [self finish:0];
        }
        return;
    } else if ([type isEqual:@"response.created"]) {
        // Only a speech turn in this session can authorize audio playback.
        if ([_responseIDs containsObject:event[@"responseID"]]) return;
        if (_responseIDs.count >= 1024) { [self finish:ProtocolFailure]; return; }
        [_responseIDs addObject:event[@"responseID"]];
        if (!_awaitingReply) return;
        _awaitingReply = NO;
        if (_phase != Thinking || _response || !_inputItem) return;
        _response = event[@"responseID"];
    } else if ([_response isEqual:event[@"responseID"]]) {
        if ([type isEqual:@"response.done"]) {
            NSString *result = event[@"status"];
            if ([result isEqual:@"cancelled"]) [self interrupt];
            else if (![result isEqual:@"completed"]) { [self finish:providerFailure(event[@"code"])]; return; }
            _response = nil;
            // Let Blood poll a final transcript even if playback drained first.
            if (_answer.length) _captionUntil = bd_now() + 250;
            _phase = Listening;
        } else if ([type isEqual:@"response.output_audio.delta"]) {
            NSString *item = event[@"itemID"];
            NSInteger index = [event[@"contentIndex"] integerValue];
            if (index != 0 || (_outputItem ? ![_outputItem isEqual:item] : [_outputIDs containsObject:item])) {
                [self finish:ProtocolFailure]; return;
            }
            if (!_outputItem) [_outputIDs addObject:item];
            _outputItem = item;
            _contentIndex = index;
            if (![_audio enqueue:event[@"audio"]]) { [self finish:AudioFailure]; return; }
            [self beginReply];
        } else if ([type hasPrefix:@"response.output_audio_transcript."] ||
                   [type hasPrefix:@"response.output_text."]) {
            [self beginReply];
            [self showReply:event[@"text"] append:[type hasSuffix:@".delta"]];
        }
    }
}

- (int32_t)phase {
    if (_phase == Listening && (_audio.pendingFrames || bd_now() < _captionUntil)) return Replying;
    return _phase;
}
- (int32_t)level {
    double level = _audio.level;
    return _hasInput && isfinite(level) && level >= 0 ? (int32_t)lround(1000 * fmin(level, 1)) : -1;
}
- (NSData *)caption {
    if (_phase != Replying && _phase != Listening) return nil;
    return [_answer dataUsingEncoding:NSUTF8StringEncoding];
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task
        willPerformHTTPRedirection:(NSHTTPURLResponse *)response
        newRequest:(NSURLRequest *)request completionHandler:(void (^)(NSURLRequest *))completion {
    completion(nil);
    [self finish:Network];
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    [self finish:connectionFailure(task.response)];
}
- (void)URLSession:(NSURLSession *)session webSocketTask:(NSURLSessionWebSocketTask *)task
        didCloseWithCode:(NSURLSessionWebSocketCloseCode)code reason:(NSData *)reason {
    [self finish:connectionFailure(task.response)];
}
@end

int32_t bd_rt_start(void) {
    @autoreleasepool {
        if (call) return status;
        if (bd_provider() != BDOpenAI) return status = NoKey;
        status = Starting;
        // A modal dialog pumps Stop events. Retain this particular call until
        // the dialog returns, even when Stop has cleared the active identity.
        __attribute__((objc_precise_lifetime)) BDRealtimeCall *pending = [BDRealtimeCall new];
        call = pending;
        [pending authorize];
        return status;
    }
}
void bd_rt_stop(void) { [call finish:0]; status = 0; snapshot = nil; }
int32_t bd_rt_state(void) { [call valid]; return status; }
int32_t bd_rt_with_screen(void) { return [call withScreen] ? 1 : 0; }
int32_t bd_rt_image(const uint8_t *jpeg64, uint64_t n) {
    @autoreleasepool { return [call image:jpeg64 length:n] ? 1 : 0; }
}
int32_t bd_rt_phase(void) { return [call phase]; }
int32_t bd_rt_level(void) { return call ? [call level] : -1; }
int32_t bd_rt_text_length(void) {
    @autoreleasepool {
        snapshot = [call valid] ? [call caption] : nil;
        return (int32_t)snapshot.length;
    }
}
int32_t bd_rt_text_byte(int32_t i) {
    if (i < 0 || (NSUInteger)i >= snapshot.length) return -1;
    return ((const uint8_t *)snapshot.bytes)[i];
}
