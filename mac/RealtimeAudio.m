#import "RealtimeAudio.h"
#import <AVFoundation/AVFoundation.h>
#import <Speech/Speech.h>
#include <math.h>
#include <stdatomic.h>
#include <string.h>
#include <time.h>

// Each ring has one producer and one consumer. The AVAudioEngine blocks own
// their session's memory independently of the UI. No queue dispatch, object
// allocation, locks or network work on either real-time audio callback.
enum {
    VoiceRate = 24000, Packet = VoiceRate / 50, InCapacity = VoiceRate,
    OutCapacity = VoiceRate * 30
};
_Static_assert(ATOMIC_LLONG_LOCK_FREE == 2 && ATOMIC_BOOL_LOCK_FREE == 2,
               "The audio callback needs lock-free counters");
_Static_assert(__BYTE_ORDER__ == __ORDER_LITTLE_ENDIAN__, "Expected PCM16LE");

@interface BDVoiceRings : NSObject {
@public
    atomic_bool active, failed;
    double deadline;
    _Atomic(uint64_t) captured, delivered, queued, rendered, cut;
    int16_t incoming[InCapacity], outgoing[OutCapacity];
}
@end
@implementation BDVoiceRings
- (void)dealloc {
    memset_s(incoming, sizeof(incoming), 0, sizeof(incoming));
    memset_s(outgoing, sizeof(outgoing), 0, sizeof(outgoing));
}
@end

static double monotonicSeconds(void) {
    return clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e9;
}

// Independent of the UI timers and the WebSocket. A blocked main queue
// cannot extend the grant or keep playing a queued reply after expiry.
static BOOL activeAudio(BDVoiceRings *__unsafe_unretained q) {
    if (!q || !q->active || q->failed) return NO;
    if (monotonicSeconds() < q->deadline) return YES;
    q->failed = true;
    return NO;
}

static BOOL validMono(const AudioBufferList *list, uint32_t frames) {
    return list && list->mNumberBuffers == 1 && list->mBuffers[0].mNumberChannels == 1 &&
        list->mBuffers[0].mData && frames <= list->mBuffers[0].mDataByteSize / sizeof(float);
}

static int16_t pcm16(float sample) {
    if (!isfinite(sample)) return 0;
    if (sample <= -1.0f) return INT16_MIN;
    if (sample >= 32767.0f / 32768.0f) return INT16_MAX;
    return (int16_t)(sample * 32768.0f + (sample >= 0 ? 0.5f : -0.5f));
}

static OSStatus takeInput(BDVoiceRings *__unsafe_unretained q, uint32_t frames,
                          const AudioBufferList *list) {
    if (!frames || !activeAudio(q)) return noErr;
    uint64_t write = q->captured;
    if (!validMono(list,frames) || write - q->delivered + frames > InCapacity) {
        q->failed = true; // do not leak stale microphone data after a long UI stall
        return noErr;
    }
    const float *src = list->mBuffers[0].mData;
    for (uint32_t i = 0; i < frames; ++i) q->incoming[(write+i) % InCapacity] = pcm16(src[i]);
    q->captured = write + frames;
    return noErr;
}

static OSStatus giveOutput(BDVoiceRings *__unsafe_unretained q, BOOL *silent,
                           uint32_t frames, AudioBufferList *list) {
    *silent = YES;
    if (!frames) return noErr;
    if (!validMono(list, frames)) {
        q->failed = true;
        return kAudio_ParamError;
    }
    float *dst = list->mBuffers[0].mData;
    memset(dst, 0, frames * sizeof(float));
    if (!activeAudio(q)) return noErr;
    uint64_t floor = q->cut;
    uint64_t read = q->rendered;
    if (read < floor) read = floor;
    size_t n = MIN((uint64_t)frames, q->queued - read);
    BOOL zero = YES;
    for (size_t i = 0; i < n; ++i) {
        int16_t sample = q->outgoing[(read+i) % OutCapacity];
        dst[i] = sample * (1.0f / 32768.0f);
        zero &= sample == 0;
    }
    // If a barge-in raced this render, silence the entire old buffer. Only
    // the consumer advances 'rendered', so the writer cannot reuse it early.
    if (!activeAudio(q) || floor != q->cut) {
        memset(dst, 0, n * sizeof(float));
        q->rendered = q->cut;
    } else {
        q->rendered = read + n;
        *silent = zero;
    }
    return noErr;
}

static BOOL expectedBus(AVAudioFormat *format) {
    return format.channelCount == 1 && format.sampleRate == VoiceRate &&
           format.commonFormat == AVAudioPCMFormatFloat32;
}

@implementation BDRealtimeAudio {
    BDVoiceRings *_rings;
    AVAudioEngine *_engine;
    NSTimer *_timer;
    id _routeObserver;
    void (^_input)(NSData *);
    void (^_failure)(void);
    double _lastPacket, _rms, _floor;
    BOOL _talking;
    NSUInteger _quiet, _speechPackets;
    AVAudioFormat *_pcmFormat;
    SFSpeechRecognizer *_recognizer;
    SFSpeechAudioBufferRecognitionRequest *_request;
    SFSpeechRecognitionTask *_task;
    uint64_t _utterance;
}

+ (void)authorize:(void (^)(BOOL))completion {
    if (!completion) return;
    void (^reply)(BOOL) = ^(BOOL allowed) {
        dispatch_async(dispatch_get_main_queue(), ^{ completion(allowed); });
    };
    if (!NSThread.isMainThread) { reply(NO); return; }
    AVAuthorizationStatus status = [AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeAudio];
    if (status == AVAuthorizationStatusNotDetermined)
        [AVCaptureDevice requestAccessForMediaType:AVMediaTypeAudio completionHandler:reply];
    else reply(status == AVAuthorizationStatusAuthorized);
}

- (void)fail:(BDVoiceRings *)session {
    if (session != _rings) return;
    void (^notify)(void) = _failure;
    [self stop];
    if (notify) notify();
}

- (void)clearRecognition {
    ++_utterance;
    [_task cancel];
    [_request endAudio];
    _task = nil;
    _request = nil;
    _speechPackets = 0;
}

// A revoke-only local channel. Never request another permission or allow
// network recognition. Only a boolean leaves the Speech result handler.
- (void)listenForStop:(BDVoiceRings *)q {
    [self clearRecognition];
    if (!_localStop || !_recognizer ||
        SFSpeechRecognizer.authorizationStatus != SFSpeechRecognizerAuthorizationStatusAuthorized ||
        !_recognizer.supportsOnDeviceRecognition || !_recognizer.available) return;
    _request = [SFSpeechAudioBufferRecognitionRequest new];
    _request.requiresOnDeviceRecognition = YES;
    if (!_request.requiresOnDeviceRecognition) { _request = nil; return; }
    _request.shouldReportPartialResults = YES;
    __weak BDRealtimeAudio *owner = self;
    uint64_t ticket = _utterance;
    SFSpeechRecognitionTask *created = [_recognizer recognitionTaskWithRequest:_request
        resultHandler:^(SFSpeechRecognitionResult *result, NSError *error) {
            NSString *text = result.bestTranscription.formattedString;
            BOOL stop = !error && text.length <= 96 && [[[text stringByTrimmingCharactersInSet:
                [NSCharacterSet characterSetWithCharactersInString:@" \t\r\n.!?…"]] lowercaseString] isEqual:@"stop"];
            if (!stop && !error && !result.isFinal) return;
            dispatch_async(dispatch_get_main_queue(), ^{
                BDRealtimeAudio *audio = owner;
                if (!audio || audio->_rings != q || audio->_utterance != ticket || !activeAudio(q)) return;
                if (!stop) { [audio clearRecognition]; return; }
                void (^revoke)(void) = audio.localStop;
                [audio stop];
                if (revoke) revoke();
            });
        }];
    if (_rings != q || ticket != _utterance || !activeAudio(q)) { [created cancel]; return; }
    _task = created;
    if (!created) [self clearRecognition];
}

- (void)localInput:(NSData *)pcm session:(BDVoiceRings *)q {
    // Voice Processing I/O uses the speaker reference to suppress echo.
    // Recover from a steady background without adapting to loud speech.
    BOOL signal = _rms >= fmax(0.008, _floor * 2.5);
    if (_rms < 0.03) _floor += (_rms - _floor) * (_rms < _floor ? 0.35 : 0.04);
    if (signal) {
        _quiet = 0;
        if (!_talking) {
            _talking = YES;
            // The transport must snapshot playedFrames before discarding
            // pending output. It can revoke the entire session synchronously.
            if (_onset) _onset();
            if (_rings != q || !activeAudio(q)) return;
            [self listenForStop:q];
        }
    } else if (_talking || _task) {
        ++_quiet;
        if (_talking && _quiet >= 25) {
            _talking = NO;
            [_request endAudio];
            _request = nil;
        }
    }
    if (!_task) return;
    if (++_speechPackets > 1500 || _quiet >= 100) {
        [self clearRecognition];
        return;
    }
    if (!_request) return;
    if (SFSpeechRecognizer.authorizationStatus != SFSpeechRecognizerAuthorizationStatusAuthorized) {
        [self fail:q];
        return;
    }
    AVAudioPCMBuffer *buffer = [[AVAudioPCMBuffer alloc] initWithPCMFormat:_pcmFormat frameCapacity:Packet];
    buffer.frameLength = Packet;
    if (!buffer.int16ChannelData || !buffer.int16ChannelData[0]) { [self fail:q]; return; }
    memcpy(buffer.int16ChannelData[0], pcm.bytes, pcm.length);
    [_request appendAudioPCMBuffer:buffer];
}

- (void)pump:(BDVoiceRings *)q {
    if (q != _rings) return;
    if (!activeAudio(q) || !_engine.running || monotonicSeconds() - _lastPacket > 1.5 ||
        [AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeAudio] != AVAuthorizationStatusAuthorized) {
        [self fail:q];
        return;
    }
    // Keep actual silence in the input stream for server-side speech detection.
    // Pace bursts after missed timer ticks without monopolizing the UI thread.
    void (^deliver)(NSData *) = _input;
    for (int packet = 0; packet < 5 && q == _rings && activeAudio(q); ++packet) {
        uint64_t start = q->delivered;
        if (q->captured - start < Packet) break;
        // InCapacity is an exact number of packets, so none straddles the end.
        const int16_t *s = q->incoming + start % InCapacity;
        double energy = 0;
        for (int i = 0; i < Packet; ++i) energy += (double)s[i] * s[i];
        _rms = sqrt(energy / Packet) / 32768.0;
        NSData *pcm = [NSData dataWithBytes:s length:Packet*sizeof(int16_t)];
        memset(q->incoming + start % InCapacity, 0, Packet*sizeof(int16_t));
        _lastPacket = monotonicSeconds();
        q->delivered = start + Packet;
        [self localInput:pcm session:q];
        if (q != _rings || !activeAudio(q)) return;
        deliver(pcm); // may synchronously stop or replace this session
    }
}

- (BOOL)startWithInput:(void (^)(NSData *))input failure:(void (^)(void))failure {
    double now = monotonicSeconds();
    if (!NSThread.isMainThread || !input || !failure || _rings || BDMicrophoneOwner ||
        !isfinite(_expiresMS) || (_expiresMS && _expiresMS <= now * 1000) ||
        [AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeAudio] != AVAuthorizationStatusAuthorized)
        return NO;
    _input = [input copy];
    _failure = [failure copy];
    BDVoiceRings *q = _rings = [BDVoiceRings new];
    BDMicrophoneOwner = q;
    q->deadline = _expiresMS ? fmin(_expiresMS / 1000, now + 600) : now + 600;
    @try {
        if (_localStop && SFSpeechRecognizer.authorizationStatus == SFSpeechRecognizerAuthorizationStatusAuthorized) {
            _recognizer = [SFSpeechRecognizer new];
            _pcmFormat = [[AVAudioFormat alloc] initWithCommonFormat:AVAudioPCMFormatInt16
                sampleRate:VoiceRate channels:1 interleaved:NO];
            if (!_pcmFormat) _recognizer = nil;
        }
        _engine = [AVAudioEngine new];
        AVAudioInputNode *mic = _engine.inputNode;
        // Voice Processing I/O provides sample-rate conversion and a shared
        // echo reference. Never fall back to full-duplex unprocessed audio.
        if (![mic setVoiceProcessingEnabled:YES error:nil]) { [self stop]; return NO; }
        AVAudioOutputNode *speaker = _engine.outputNode;
        if (!mic.voiceProcessingEnabled || !speaker.voiceProcessingEnabled ||
            mic.voiceProcessingBypassed) { [self stop]; return NO; }
        AVAudioFormat *format = [[AVAudioFormat alloc] initStandardFormatWithSampleRate:VoiceRate channels:1];
        AVAudioSinkNode *sink = [[AVAudioSinkNode alloc] initWithReceiverBlock:
            ^OSStatus(const AudioTimeStamp *stamp, AVAudioFrameCount n, const AudioBufferList *data) {
                (void)stamp;
                return takeInput(q,n,data);
            }];
        AVAudioSourceNode *source = [[AVAudioSourceNode alloc] initWithFormat:format renderBlock:
            ^OSStatus(BOOL *silent, const AudioTimeStamp *stamp, AVAudioFrameCount n, AudioBufferList *data) {
                (void)stamp;
                return giveOutput(q,silent,n,data);
            }];
        [_engine attachNode:sink];
        [_engine attachNode:source];
        [_engine connect:mic to:sink format:format];
        [_engine connect:source to:speaker format:format];
        [_engine prepare];
        if (!expectedBus([sink inputFormatForBus:0]) ||
            !expectedBus([speaker inputFormatForBus:0]) ||
            monotonicSeconds() >= q->deadline || ![_engine startAndReturnError:nil] ||
            monotonicSeconds() >= q->deadline) { [self stop]; return NO; }
    } @catch (NSException *problem) {
        (void)problem; // an unavailable device or unsupported route
        [self stop];
        return NO;
    }
    if (_rings != q || BDMicrophoneOwner != q) return NO;
    __weak BDRealtimeAudio *owner = self;
    _routeObserver = [NSNotificationCenter.defaultCenter addObserverForName:AVAudioEngineConfigurationChangeNotification
        object:_engine queue:nil usingBlock:^(NSNotification *note) {
            (void)note;
            dispatch_async(dispatch_get_main_queue(), ^{ [owner fail:q]; });
        }];
    _timer = [NSTimer timerWithTimeInterval:0.01 repeats:YES block:^(NSTimer *timer) {
        (void)timer;
        [owner pump:q];
    }];
    _lastPacket = monotonicSeconds();
    q->active = true;
    [NSRunLoop.mainRunLoop addTimer:_timer forMode:NSRunLoopCommonModes];
    return YES;
}

- (BOOL)enqueue:(NSData *)pcm {
    BDVoiceRings *q = _rings;
    if (!activeAudio(q) || !pcm.length || pcm.length % sizeof(int16_t)) return NO;
    size_t n = pcm.length / sizeof(int16_t);
    uint64_t write = q->queued;
    if (n > OutCapacity - (write - q->rendered)) return NO;
    size_t first = MIN(n, OutCapacity - write % OutCapacity);
    memcpy(q->outgoing + write % OutCapacity, pcm.bytes, first*sizeof(int16_t));
    if (first < n) memcpy(q->outgoing, (const uint8_t *)pcm.bytes + first*sizeof(int16_t),
                          (n-first)*sizeof(int16_t));
    q->queued = write + n;
    return YES;
}

- (void)interrupt {
    if (_rings) _rings->cut = _rings->queued;
}

- (NSUInteger)playedFrames {
    if (!_rings) return 0;
    uint64_t read = _rings->rendered, floor = _rings->cut;
    return read > floor ? read - floor : 0;
}

- (NSUInteger)pendingFrames {
    if (!_rings) return 0;
    uint64_t read = _rings->rendered, floor = _rings->cut;
    return _rings->queued - MAX(read, floor);
}

- (double)level {
    return activeAudio(_rings) && monotonicSeconds() - _lastPacket < 0.20 ? _rms : 0;
}

- (void)stop {
    if (!_rings) return;
    _rings->active = false;
    [_timer invalidate];
    _timer = nil;
    if (_routeObserver) [NSNotificationCenter.defaultCenter removeObserver:_routeObserver];
    _routeObserver = nil;
    [_engine stop];
    _engine = nil;
    [self clearRecognition];
    _recognizer = nil;
    _pcmFormat = nil;
    _onset = nil;
    _localStop = nil;
    _talking = NO;
    _floor = 0;
    _quiet = 0;
    if (BDMicrophoneOwner == _rings) BDMicrophoneOwner = nil;
    memset_s(_rings->incoming, sizeof(_rings->incoming), 0, sizeof(_rings->incoming));
    memset_s(_rings->outgoing, sizeof(_rings->outgoing), 0, sizeof(_rings->outgoing));
    _input = nil;
    _failure = nil;
    _rings = nil;
    _rms = 0;
}

- (void)dealloc { [self stop]; }
@end
