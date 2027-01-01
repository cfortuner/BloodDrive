// All OS audio, permission and engine objects are replaced at compile time.
// Exercise the production ring buffers and callbacks with in-memory PCM only.
#import <AVFoundation/AVFoundation.h>
#import <Speech/Speech.h>
#include <assert.h>
#ifdef NDEBUG
#error "Realtime audio QA requires assertions"
#endif

__weak id BDMicrophoneOwner;
static AVAuthorizationStatus accessState;
static BOOL allowStart, wrongFormat, monoInterleaved;
static double inputRate = 24000;
static NSUInteger starts, prompts, inputs, failures;
static AVAudioSinkNodeReceiverBlock capture;
static NSData *received;

@interface MockAudio : NSObject
@property BOOL running;
@property(nonatomic, strong) id format;
@end
@implementation MockAudio
+ (AVAuthorizationStatus)authorizationStatusForMediaType:(id)type {
    assert([type isEqual:@"test audio"]);
    return accessState;
}
+ (void)requestAccessForMediaType:(id)type completionHandler:(void (^)(BOOL))reply {
    assert([type isEqual:@"test audio"] && accessState == AVAuthorizationStatusNotDetermined);
    ++prompts;
    reply(NO);
}
- (instancetype)initStandardFormatWithSampleRate:(double)rate channels:(unsigned)channels {
    assert(rate == 24000 && channels == 1);
    return [self init];
}
- (instancetype)initWithCommonFormat:(AVAudioCommonFormat)format sampleRate:(double)rate
    channels:(unsigned)channels interleaved:(BOOL)interleaved {
    assert(format == AVAudioPCMFormatInt16 && !interleaved);
    return [self initStandardFormatWithSampleRate:rate channels:channels];
}
- (unsigned)channelCount { return 1; }
- (double)sampleRate { return wrongFormat ? 0 : inputRate; }
- (BOOL)isInterleaved { return monoInterleaved; }
- (AVAudioCommonFormat)commonFormat { return AVAudioPCMFormatFloat32; }
- (instancetype)initWithReceiverBlock:(AVAudioSinkNodeReceiverBlock)block {
    capture = block;
    return [self init];
}
- (MockAudio *)inputNode { return self; }
// No speaker or duplex unit. Requesting either fails this fixture.
- (MockAudio *)outputFormatForBus:(NSUInteger)bus { assert(!bus); return [MockAudio new]; }
- (void)attachNode:(id)node { assert(node != self); }
- (void)connect:(MockAudio *)a to:(MockAudio *)b format:(id)format {
    assert(format && a != b && (a == self || b == self));
    assert(!self.format || self.format == format);
    b.format = format;
}
- (id)inputFormatForBus:(NSUInteger)bus { assert(!bus); return self.format; }
- (void)prepare { assert(capture); }
- (BOOL)startAndReturnError:(NSError **)error {
    assert(!error && accessState == AVAuthorizationStatusAuthorized);
    ++starts;
    return self.running = allowStart;
}
- (void)stop { self.running = NO; }
@end

@interface MockPacket : NSObject {
    int16_t _samples[480], *_channel;
}
@property AVAudioFrameCount frameLength;
@end
@implementation MockPacket
- (instancetype)initWithPCMFormat:(id)format frameCapacity:(AVAudioFrameCount)capacity {
    assert(format && capacity == 480);
    if ((self = [super init])) _channel = _samples;
    return self;
}
- (int16_t *const *)int16ChannelData { return &_channel; }
@end

@interface MockWords : NSObject
@property BOOL requiresOnDeviceRecognition, shouldReportPartialResults, ended, isFinal;
@property(nonatomic, copy) NSString *formattedString;
@end
typedef void (^ReportWords)(MockWords *, NSError *);
static ReportWords reportWords;
static NSUInteger localPackets;
static int16_t lastSample;
static BOOL speechAllowed, onDevice;
@implementation MockWords
+ (SFSpeechRecognizerAuthorizationStatus)authorizationStatus {
    return speechAllowed ? SFSpeechRecognizerAuthorizationStatusAuthorized : SFSpeechRecognizerAuthorizationStatusDenied;
}
- (BOOL)supportsOnDeviceRecognition { return onDevice; }
- (BOOL)available { return YES; }
- (void)endAudio { assert(!self.ended); self.ended = YES; }
- (void)cancel {}
- (MockWords *)recognitionTaskWithRequest:(MockWords *)request resultHandler:(ReportWords)block {
    assert(request.requiresOnDeviceRecognition && request.shouldReportPartialResults);
    assert(speechAllowed && onDevice && block && BDMicrophoneOwner);
    reportWords = block;
    return [MockWords new];
}
- (void)appendAudioPCMBuffer:(MockPacket *)buffer {
    assert(!self.ended && buffer.frameLength == 480 && NSThread.isMainThread);
    ++localPackets;
    lastSample = buffer.int16ChannelData[0][0];
}
- (MockWords *)bestTranscription { return self; }
@end

#define AVAudioPCMBuffer MockPacket
#define SFSpeechRecognizer MockWords
#define SFSpeechAudioBufferRecognitionRequest MockWords
#define SFSpeechRecognitionTask MockWords
#define SFSpeechRecognitionResult MockWords
#define AVAudioEngine MockAudio
#define AVAudioInputNode MockAudio
#define AVAudioSinkNode MockAudio
#define AVAudioFormat MockAudio
#define AVCaptureDevice MockAudio
#define AVMediaTypeAudio @"test audio"
#define AVAudioEngineConfigurationChangeNotification @"fixture route change"
#import "../mac/RealtimeAudio.m"

static BOOL start(BDRealtimeAudio *audio) {
    return [audio startWithInput:^(NSData *data) {
        ++inputs;
        received = data;
    } failure:^{ ++failures; }];
}

static AudioBufferList mono(float *samples, uint32_t frames) {
    AudioBufferList list = {1, {{1, frames * (uint32_t)sizeof(float), samples}}};
    return list;
}

static void record(AVAudioSinkNodeReceiverBlock writer, float *src, uint32_t frames) {
    AudioBufferList list = mono(src,frames);
    AudioTimeStamp stamp = {0};
    assert(writer(&stamp, frames, &list) == noErr);
}

static void checkPermission(BDRealtimeAudio *audio) {
    __block BOOL called = NO;
    accessState = AVAuthorizationStatusNotDetermined;
    assert(!start(audio) && !starts && !prompts);
    [BDRealtimeAudio authorize:^(BOOL allowed) { assert(!allowed && NSThread.isMainThread); called = YES; }];
    assert(prompts == 1 && !called);
    [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.03]];
    assert(called);
    accessState = AVAuthorizationStatusDenied;
    assert(!start(audio) && !starts && prompts == 1);
    accessState = AVAuthorizationStatusAuthorized;
    wrongFormat = YES;
    assert(!start(audio) && !starts);
    wrongFormat = NO;
    assert(!start(audio) && starts == 1);
    allowStart = YES;
    assert(start(audio) && !start(audio) && starts == 2);
    puts("PASS  Simulated permission, native input only and single active engine");
}

static void checkPackets(BDRealtimeAudio *audio) {
    BDVoiceRings *q = [audio valueForKey:@"rings"];
    float src[Packet] = {0};
    record(capture, src, 111);
    [audio pump:q];
    assert(!inputs);
    record(capture, src, Packet-111);
    [audio pump:q];
    assert(inputs == 1 && received.length == 960 && audio.level == 0);
    for (int i = 0; i < Packet; ++i) src[i] = i % 2 ? 0.5f : -0.5f;
    for (int i = 0; i < 60; ++i) {
        record(capture, src, Packet);
        [audio pump:q];
    }
    assert(inputs == 61 && audio.level == 0.5);
    src[0] = NAN; src[1] = -1.0f; src[2] = 1.0f; src[3] = 3.0f; src[4] = -4.0f;
    record(capture, src, Packet);
    [audio pump:q];
    const int16_t expected[] = {0, INT16_MIN, INT16_MAX, INT16_MAX, INT16_MIN, 16384, -16384};
    assert(!memcmp(received.bytes,expected,sizeof(expected)));
    puts("PASS  20 ms packets, ring wrap, real silence, clipping, finite samples and measured RMS");
}

static void checkDiscard(BDRealtimeAudio *audio) {
    NSUInteger before = inputs;
    float old[Packet], fresh[Packet];
    for (int i = 0; i < Packet; ++i) { old[i] = 0.50f; fresh[i] = 0.125f; }
    record(capture,old,Packet);
    record(capture,old,123);
    [audio discardBufferedInput];
    [audio discardBufferedInput];
    assert(![audio refresh] && !audio.talking && inputs == before);
    for (int turn = 0; turn < 60; ++turn) {
        record(capture,fresh,Packet);
        assert([audio refresh] && audio.talking && inputs == ++before);
        const int16_t *samples = received.bytes;
        for (int i = 0; i < Packet; ++i) assert(samples[i] == 4096);
    }
    puts("PASS  Typed correction discards partial and queued audio, including across ring wrap");
}

static void checkConcurrent(BDRealtimeAudio *audio) {
    dispatch_group_t work = dispatch_group_create();
    dispatch_queue_t io = dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0);
    BDVoiceRings *q = [audio valueForKey:@"rings"];
    AVAudioSinkNodeReceiverBlock reader = capture;
    int16_t wave[Packet];
    for (int i = 0; i < Packet; ++i) wave[i] = 8192;
    NSData *pcm = [NSData dataWithBytes:wave length:sizeof(wave)];
    NSUInteger prior = inputs;
    for (int turn = 0; turn < 100; ++turn) {
        dispatch_group_async(work, io, ^{
            float mic[Packet];
            for (int i = 0; i < Packet; ++i) mic[i] = 0.25f;
            for (int j = 0; j < 4; ++j) {
                record(reader,mic,Packet);
            }
        });
        for (int i = 0; i < 4; ++i) {
            [audio pump:q];
        }
        assert(!dispatch_group_wait(work,dispatch_time(DISPATCH_TIME_NOW,NSEC_PER_SEC)));
        [audio pump:q];
        assert(inputs == prior + (turn+1)*4 && [received isEqualToData:pcm] && failures == 0);
    }
    puts("PASS  Concurrent microphone and main-thread packet delivery");
}

static void checkLifecycle(BDRealtimeAudio *audio) {
    AVAudioSinkNodeReceiverBlock oldInput = capture;
    BDVoiceRings *q = [audio valueForKey:@"rings"];
    [audio stop];
    assert(!audio.level && ![audio refresh] && start(audio));
    float src[Packet] = {1.0f};
    NSUInteger before = inputs;
    record(oldInput,src,Packet);
    [audio pump:q];
    [audio fail:q];
    assert(inputs == before && failures == 0 && src[0] == 1);

    q = [audio valueForKey:@"rings"];
    for (int i = 0; i <= InCapacity / Packet; ++i) record(capture,src,Packet);
    [audio pump:q];
    assert(failures == 1 && inputs == before && ![audio refresh]);
    assert(start(audio));
    AudioBufferList invalid = mono(src,Packet);
    invalid.mBuffers[0].mDataByteSize = 1;
    AudioTimeStamp stamp = {0};
    assert(capture(&stamp,Packet,&invalid) == noErr);
    [audio pump:[audio valueForKey:@"rings"]];
    assert(failures == 2 && inputs == before);
    assert(start(audio));
    [NSNotificationCenter.defaultCenter postNotificationName:AVAudioEngineConfigurationChangeNotification
        object:[audio valueForKey:@"engine"]];
    [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.03]];
    assert(failures == 3 && ![audio refresh]);
    [audio stop];
    puts("PASS  Stop, late callbacks, device changes, malformed input and overflow discard pending data");
}

static void speechResult(ReportWords report, NSString *text) {
    MockWords *result = [MockWords new];
    result.formattedString = text;
    report(result,nil);
    [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.025]];
}

static void checkBargeIn(void) {
    BDRealtimeAudio *audio = [BDRealtimeAudio new];
    __block NSUInteger onsets = 0, stopped = 0;
    NSUInteger before = inputs;
    audio.onset = ^{
        assert(NSThread.isMainThread);
        if (!onsets) assert(inputs == before);
        ++onsets;
    };
    speechAllowed = onDevice = YES;
    audio.localStop = ^{ assert(!BDMicrophoneOwner); ++stopped; };
    assert(start(audio) && !start([BDRealtimeAudio new]));
    BDVoiceRings *q = [audio valueForKey:@"rings"];
    assert(BDMicrophoneOwner == q);
    int16_t wave[Packet];
    float src[Packet];
    for (int i = 0; i < Packet; ++i) {
        src[i] = 0.25f;
        wave[i] = 8192;
    }
    NSData *packet = [NSData dataWithBytes:wave length:sizeof(wave)];
    record(capture,src,Packet);
    assert(!onsets && !localPackets && inputs == before);
    [audio pump:q];
    assert(onsets == 1 && audio.talking);
    assert(localPackets == 1 && lastSample == 8192 && [received isEqual:packet]);
    ReportWords first = reportWords;
    speechResult(first,@"Please describe the stop sign");
    assert(!stopped && BDMicrophoneOwner == q);
    record(capture,src,Packet);
    [audio pump:q];
    assert(onsets == 1 && localPackets == 2);
    float silence[Packet] = {0};
    for (int i = 0; i < 26; ++i) {
        record(capture,silence,Packet);
        [audio pump:q];
        assert(audio.talking == (i < 24));
    }
    record(capture,src,Packet);
    [audio pump:q];
    assert(onsets == 2 && audio.talking);
    speechResult(first,@"Stop");
    assert(!stopped && BDMicrophoneOwner == q);
    ReportWords current = reportWords;
    speechResult(current,@" Stop! ");
    assert(stopped == 1 && ![audio refresh] && !BDMicrophoneOwner);
    assert(start(audio));
    speechResult(current,@"Stop");
    assert(stopped == 1 && BDMicrophoneOwner);
    [audio stop];
    puts("PASS  Single capture, onset before transport, 500 ms quiet, local Stop and stale callbacks");
}

static void checkRevocation(void) {
    BDRealtimeAudio *audio = [BDRealtimeAudio new];
    __weak BDRealtimeAudio *weak = audio;
    float src[Packet];
    for (int i = 0; i < Packet; ++i) src[i] = 0.25f;
    NSUInteger before = inputs, beforeLocal = localPackets;
    // Already denied recognition or no on-device support never triggers a
    // permission prompt, server speech fallback, or a second source.
    for (int i = 0; i < 2; ++i) {
        speechAllowed = i == 1;
        onDevice = !speechAllowed;
        audio.localStop = ^{ assert(0); };
        assert(start(audio));
        record(capture,src,Packet);
        [audio pump:[audio valueForKey:@"rings"]];
        ++before;
        assert(inputs == before && localPackets == beforeLocal);
        [audio stop];
    }
    speechAllowed = onDevice = YES;
    __block NSUInteger interruptions = 0;
    audio.onset = ^{ ++interruptions; };
    assert(start(audio));
    float room[Packet];
    for (int i = 0; i < Packet; ++i) room[i] = 0.015f;
    for (int i = 0; i < 70; ++i) {
        record(capture,room,Packet);
        [audio pump:[audio valueForKey:@"rings"]];
    }
    assert(interruptions == 1);
    record(capture,src,Packet);
    [audio pump:[audio valueForKey:@"rings"]];
    assert(interruptions == 2);
    [audio stop];
    before = inputs;
    audio.onset = ^{ [weak stop]; };
    assert(start(audio));
    record(capture,src,Packet);
    [audio pump:[audio valueForKey:@"rings"]];
    assert(!BDMicrophoneOwner && inputs == before);
    audio.expiresMS = monotonicSeconds()*1000 - 1;
    assert(!start(audio) && !BDMicrophoneOwner);
    audio.expiresMS += 10000;
    assert(start(audio));
    BDVoiceRings *q = [audio valueForKey:@"rings"];
    record(capture,src,Packet);
    q->deadline = monotonicSeconds() - 1;
    [audio pump:q];
    assert(!BDMicrophoneOwner && inputs == before && failures == 4);
    assert(!q->incoming[0]);
    assert(start(audio));
    record(capture,src,Packet);
    accessState = AVAuthorizationStatusDenied;
    [audio pump:[audio valueForKey:@"rings"]];
    assert(!BDMicrophoneOwner && inputs == before && failures == 5);
    puts("PASS  Unavailable local Speech, synchronous onset cancellation, deadline and permission revocation");
}

static void checkStartupAndStall(void) {
    accessState = AVAuthorizationStatusAuthorized;
    BDRealtimeAudio *audio = [BDRealtimeAudio new];
    NSUInteger prior = failures, packets = inputs;
    monoInterleaved = YES; // equivalent one-channel layout
    assert(start(audio));
    [audio setValue:@(monotonicSeconds()-2) forKey:@"lastPacket"];
    assert(![audio refresh] && BDMicrophoneOwner && failures == prior && inputs == packets);
    float silence[Packet] = {0};
    record(capture,silence,Packet);
    assert([audio refresh] && inputs == packets + 1);
    [audio setValue:@(monotonicSeconds()-2) forKey:@"lastPacket"];
    assert(![audio refresh] && !BDMicrophoneOwner && failures == prior + 1);
    assert(start(audio));
    [audio setValue:@(monotonicSeconds()-5) forKey:@"lastPacket"];
    assert(![audio refresh] && !BDMicrophoneOwner && failures == prior + 2);
    monoInterleaved = NO;
    puts("PASS  Slow first packet, mono layout equivalence, startup timeout and active stall");
}

static void checkNativeRates(void) {
    accessState = AVAuthorizationStatusAuthorized;
    double rates[] = {24000,48000,44100,16000,96000};
    for (int route = 0; route < 5; ++route) {
        inputRate = rates[route];
        BDRealtimeAudio *audio = [BDRealtimeAudio new];
        assert(start(audio));
        NSUInteger prior = inputs;
        unsigned n = (unsigned)inputRate/50;
        float src[1920];
        for (unsigned i = 0; i < n; ++i) src[i] = 0.5f;
        for (int j = 0; j < 60; ++j) {
            record(capture,src,73);
            record(capture,src+73,n-73);
            assert([audio refresh] && inputs == prior+j+1 && received.length == 960);
            if (j > 0) assert(fabs(audio.level - 0.5) < 0.0001);
        }
        [audio discardBufferedInput];
        memset(src,0,sizeof(src));
        record(capture,src,n);
        assert([audio refresh] && audio.level == 0);
        if (inputRate == 48000) {
            for (unsigned i = 0; i < n; ++i) src[i] = sin(i*2*M_PI*18000/inputRate);
            for (int j = 0; j < 2; ++j) { record(capture,src,n); assert([audio refresh]); }
            assert(audio.level < 0.001); // no alias at 6 kHz
        }
        [audio stop];
    }
    puts("PASS  Input-only 24/48/44.1/16/96 kHz, packet timing, anti-alias and correction boundaries");
}

int main(void) {
    @autoreleasepool {
        BDRealtimeAudio *audio = [BDRealtimeAudio new];
        checkPermission(audio);
        checkPackets(audio);
        checkDiscard(audio);
        checkConcurrent(audio);
        checkLifecycle(audio);
        checkBargeIn();
        checkRevocation();
        checkStartupAndStall();
        checkNativeRates();
    }
    return 0;
}
