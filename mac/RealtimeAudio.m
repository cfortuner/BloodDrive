#import "RealtimeAudio.h"
#import <AVFoundation/AVFoundation.h>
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
    if (!frames || !q->active || q->failed) return noErr;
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
    if (!q->active || q->failed) return noErr;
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
    if (!q->active || q->failed || floor != q->cut) {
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

static double monotonicSeconds(void) {
    return clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e9;
}

@implementation BDRealtimeAudio {
    BDVoiceRings *_rings;
    AVAudioEngine *_engine;
    NSTimer *_timer;
    id _routeObserver;
    void (^_input)(NSData *);
    void (^_failure)(void);
    double _lastPacket, _rms;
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

- (void)pump:(BDVoiceRings *)q {
    if (q != _rings) return;
    if (q->failed || !_engine.running || monotonicSeconds() - _lastPacket > 1.5) {
        [self fail:q];
        return;
    }
    // Keep actual silence in the input stream for server-side speech detection.
    // Pace bursts after missed timer ticks without monopolizing the UI thread.
    void (^deliver)(NSData *) = _input;
    for (int packet = 0; packet < 5 && q == _rings && !q->failed; ++packet) {
        uint64_t start = q->delivered;
        if (q->captured - start < Packet) break;
        // InCapacity is an exact number of packets, so none straddles the end.
        const int16_t *s = q->incoming + start % InCapacity;
        double energy = 0;
        for (int i = 0; i < Packet; ++i) energy += (double)s[i] * s[i];
        _rms = sqrt(energy / Packet) / 32768.0;
        NSData *pcm = [NSData dataWithBytes:s length:Packet*sizeof(int16_t)];
        _lastPacket = monotonicSeconds();
        q->delivered = start + Packet;
        deliver(pcm); // may synchronously stop or replace this session
    }
}

- (BOOL)startWithInput:(void (^)(NSData *))input failure:(void (^)(void))failure {
    if (!NSThread.isMainThread || !input || !failure || _rings ||
        [AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeAudio] != AVAuthorizationStatusAuthorized)
        return NO;
    _input = [input copy];
    _failure = [failure copy];
    BDVoiceRings *q = _rings = [BDVoiceRings new];
    @try {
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
            ![_engine startAndReturnError:nil]) { [self stop]; return NO; }
    } @catch (NSException *problem) {
        (void)problem; // an unavailable device or unsupported route
        [self stop];
        return NO;
    }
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
    if (!q || !q->active || q->failed || !pcm.length || pcm.length % sizeof(int16_t)) return NO;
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
    return _rings && monotonicSeconds() - _lastPacket < 0.20 ? _rms : 0;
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
    _input = nil;
    _failure = nil;
    _rings = nil;
    _rms = 0;
}

- (void)dealloc { [self stop]; }
@end
