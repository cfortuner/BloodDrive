#import "RealtimeAudio.h"
#import <AVFoundation/AVFoundation.h>
#import <Speech/Speech.h>
#include <math.h>
#include <stdatomic.h>
#include <string.h>
#include <time.h>

// Each ring has one producer and one consumer. The AVAudioEngine blocks own
// their session's memory independently of the UI. No queue dispatch, object
// allocation, locks or network work on the real-time audio callback.
enum {
    VoiceRate = 24000, Packet = VoiceRate / 50, InCapacity = VoiceRate, Taps = 48, Phases = 128
};
_Static_assert(ATOMIC_LLONG_LOCK_FREE == 2 && ATOMIC_BOOL_LOCK_FREE == 2,
               "The audio callback needs lock-free counters");
_Static_assert(__BYTE_ORDER__ == __ORDER_LITTLE_ENDIAN__, "Expected PCM16LE");

@interface BDVoiceRings : NSObject {
@public
    atomic_bool active, failed;
    double deadline;
    _Atomic(uint64_t) captured, delivered, boundary, epoch, boundaryEpoch;
    int16_t incoming[InCapacity];
    // Immutable once capture starts, except for the producer-only history.
    uint32_t rate, channels, phase, cursor;
    float kernel[Phases][Taps], history[Taps];
}
@end
@implementation BDVoiceRings
- (void)dealloc {
    memset_s(history, sizeof(history), 0, sizeof(history));
    memset_s(incoming, sizeof(incoming), 0, sizeof(incoming));
}
@end

static double monotonicSeconds(void) {
    return clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e9;
}

// Independent of the UI timers and the WebSocket. A blocked main queue
// cannot extend the grant or send a stale packet after expiry.
static BOOL activeAudio(BDVoiceRings *__unsafe_unretained q) {
    if (!q || !q->active || q->failed) return NO;
    if (monotonicSeconds() < q->deadline) return YES;
    q->failed = true;
    return NO;
}

// The input-only sink must match the device bus. Convert *after* capture,
// with no speaker reference or duplex voice unit. Precompute a low-pass
// polyphase filter off the render thread. Native 24 kHz bypasses it entirely.
static BOOL prepareInput(BDVoiceRings *q, AVAudioFormat *format) {
    double rate = format.sampleRate;
    if (!isfinite(rate) || rate != floor(rate) || rate < 8000 || rate > 192000 ||
        !format.channelCount || (format.isInterleaved && format.channelCount > 1) ||
        format.commonFormat != AVAudioPCMFormatFloat32) return NO;
    q->channels = format.channelCount;
    q->rate = (uint32_t)rate;
    if (q->rate == VoiceRate) return YES;
    double bandwidth = 0.90 * fmin(1.0, VoiceRate / rate);
    for (int p = 0; p < Phases; ++p) {
        double sum = 0;
        for (int i = 0; i < Taps; ++i) {
            double x = i - (Taps / 2 - 1) - (double)p / Phases;
            double sinc = x == 0 ? bandwidth : sin(M_PI * bandwidth * x) / (M_PI * x);
            double window = 0.5 + 0.5 * cos(M_PI * x / (Taps / 2));
            sum += (q->kernel[p][i] = (float)(sinc * window));
        }
        for (int i = 0; i < Taps; ++i) q->kernel[p][i] /= sum;
    }
    return YES;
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
    uint64_t ticket = q->epoch, write = q->captured;
    // A Return can arrive mid-copy. Let the next producer callback publish
    // the exact boundary, including any packet still in flight at Return.
    if (q->boundaryEpoch != ticket) {
        q->boundary = write;
        // No pre-correction sample may bleed into a later packet.
        memset(q->history, 0, sizeof(q->history));
        q->phase = q->cursor = 0;
        q->boundaryEpoch = ticket;
    }
    uint64_t count = (q->phase + (uint64_t)frames * VoiceRate) / q->rate;
    if (!list || list->mNumberBuffers != q->channels ||
        list->mBuffers[0].mNumberChannels != 1 || !list->mBuffers[0].mData ||
        frames > list->mBuffers[0].mDataByteSize / sizeof(float) ||
        write - q->delivered + count > InCapacity) {
        q->failed = true;
        return noErr;
    }
    // Use just the first channel of a non-interleaved device.
    const float *src = list->mBuffers[0].mData;
    if (q->rate == VoiceRate) {
        for (uint32_t i = 0; i < frames; ++i) q->incoming[write++ % InCapacity] = pcm16(src[i]);
    } else {
        for (uint32_t i = 0; i < frames; ++i) {
            q->cursor = (q->cursor + Taps - 1) % Taps;
            q->history[q->cursor] = isfinite(src[i]) ? src[i] : 0;
            q->phase += VoiceRate;
            while (q->phase >= q->rate) {
                q->phase -= q->rate;
                const float *weights = q->kernel[q->phase * Phases / VoiceRate];
                float sample = 0;
                for (unsigned j = 0; j < Taps; ++j)
                    sample += weights[j] * q->history[(q->cursor+j) % Taps];
                q->incoming[write++ % InCapacity] = pcm16(sample);
            }
        }
    }
    q->captured = write;
    return noErr;
}

@implementation BDRealtimeAudio {
    BDVoiceRings *_rings;
    AVAudioEngine *_engine;
    NSTimer *_timer;
    id _routeObserver;
    void (^_input)(NSData *);
    void (^_failure)(void);
    double _lastPacket, _rms, _floor;
    BOOL _talking, _pumping;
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
    // Recover from a steady background without adapting to loud speech.
    BOOL signal = _rms >= fmax(0.008, _floor * 2.5);
    if (_rms < 0.03) _floor += (_rms - _floor) * (_rms < _floor ? 0.35 : 0.04);
    if (signal) {
        _quiet = 0;
        if (!_talking) {
            _talking = YES;
            // The transport can revoke the entire session synchronously.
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
    if (!q || q != _rings) return;
    // Bluetooth may still be changing profiles after the engine opens.
    // Once the first packet arrives, keep the tighter live stall limit.
    double stallLimit = q->delivered ? 1.5 : 4.0;
    if (!activeAudio(q) || !_engine.running || monotonicSeconds() - _lastPacket > stallLimit ||
        [AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeAudio] != AVAuthorizationStatusAuthorized) {
        [self fail:q];
        return;
    }
    if (q->epoch != q->boundaryEpoch) return;
    if (q->boundary > q->delivered) {
        uint64_t boundary = q->boundary;
        for (uint64_t i = q->delivered; i < boundary; ++i) q->incoming[i % InCapacity] = 0;
        q->delivered = boundary;
    }
    // Pace bursts after missed timer ticks without monopolizing the UI thread.
    void (^deliver)(NSData *) = _input;
    for (int packet = 0; packet < 5 && q == _rings && activeAudio(q); ++packet) {
        uint64_t start = q->delivered;
        if (q->captured - start < Packet) break;
        // A discarded partial packet may move the boundary off alignment.
        int16_t s[Packet];
        for (NSUInteger i = 0; i < Packet; ++i) {
            s[i] = q->incoming[(start+i) % InCapacity];
            q->incoming[(start+i) % InCapacity] = 0;
        }
        double energy = 0;
        for (int i = 0; i < Packet; ++i) energy += (double)s[i] * s[i];
        _rms = sqrt(energy / Packet) / 32768.0;
        NSData *pcm = [NSData dataWithBytes:s length:Packet*sizeof(int16_t)];
        memset_s(s, sizeof(s), 0, sizeof(s));
        _lastPacket = monotonicSeconds();
        q->delivered = start + Packet;
        [self localInput:pcm session:q];
        if (q != _rings || !activeAudio(q)) return;
        deliver(pcm); // may synchronously stop or replace this session
        if (q->epoch != q->boundaryEpoch) return;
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
        AVAudioFormat *format = [mic outputFormatForBus:0];
        if (!prepareInput(q,format)) { [self stop]; return NO; }
        AVAudioSinkNode *sink = [[AVAudioSinkNode alloc] initWithReceiverBlock:
            ^OSStatus(const AudioTimeStamp *stamp, AVAudioFrameCount n, const AudioBufferList *data) {
                (void)stamp;
                return takeInput(q,n,data);
            }];
        [_engine attachNode:sink];
        [_engine connect:mic to:sink format:format];
        [_engine prepare];
        if (![format isEqual:[sink inputFormatForBus:0]] ||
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
        BDRealtimeAudio *audio = owner;
        if (audio && audio->_rings == q) [audio refresh];
    }];
    _lastPacket = monotonicSeconds();
    q->active = true;
    [NSRunLoop.mainRunLoop addTimer:_timer forMode:NSRunLoopCommonModes];
    return YES;
}

- (BOOL)refresh {
    BDVoiceRings *q = _rings;
    if (!q || _pumping) return NO;
    _pumping = YES;
    [self pump:q];
    _pumping = NO;
    return q == _rings && activeAudio(q) && q->epoch == q->boundaryEpoch &&
           q->captured - q->delivered < Packet && monotonicSeconds() - _lastPacket < 0.20;
}

- (void)discardBufferedInput {
    if (!_rings) return;
    ++_rings->epoch;
    [self clearRecognition];
    _talking = NO;
    _quiet = 0;
    _rms = 0;
}

- (BOOL)talking { return _talking; }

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
    _input = nil;
    _failure = nil;
    _rings = nil;
    _rms = 0;
}

- (void)dealloc { [self stop]; }
@end
