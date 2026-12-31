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
static BOOL processing, allowStart, wrongFormat;
static NSUInteger starts, prompts, inputs, failures;
static AVAudioSinkNodeReceiverBlock capture;
static AVAudioSourceNodeRenderBlock playback;
static NSData *received;

@interface MockAudio : NSObject
@property BOOL running, voiceProcessingEnabled, voiceProcessingBypassed;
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
- (double)sampleRate { return wrongFormat ? 48000 : 24000; }
- (AVAudioCommonFormat)commonFormat { return AVAudioPCMFormatFloat32; }
- (instancetype)initWithReceiverBlock:(AVAudioSinkNodeReceiverBlock)block {
    capture = block;
    return [self init];
}
- (instancetype)initWithFormat:(id)format renderBlock:(AVAudioSourceNodeRenderBlock)block {
    assert(format);
    playback = block;
    return [self init];
}
- (MockAudio *)inputNode { return self; }
- (MockAudio *)outputNode { return self; }
- (BOOL)setVoiceProcessingEnabled:(BOOL)on error:(NSError **)error {
    assert(on && !error && !self.running);
    return self.voiceProcessingEnabled = processing;
}
- (void)attachNode:(id)node { assert(node != self); }
- (void)connect:(MockAudio *)a to:(MockAudio *)b format:(id)format {
    assert(format && a != b && (a == self || b == self));
    assert(!self.format || self.format == format);
    b.format = format;
}
- (id)inputFormatForBus:(NSUInteger)bus { assert(!bus); return self.format; }
- (void)prepare { assert(self.voiceProcessingEnabled && capture && playback); }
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
#define AVAudioOutputNode MockAudio
#define AVAudioSinkNode MockAudio
#define AVAudioSourceNode MockAudio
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

static BOOL render(AVAudioSourceNodeRenderBlock reader, float *dst, uint32_t frames) {
    BOOL silence = NO;
    AudioBufferList list = mono(dst,frames);
    AudioTimeStamp stamp = {0};
    assert(reader(&silence, &stamp, frames, &list) == noErr);
    return silence;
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
    processing = NO;
    assert(!start(audio) && !starts);
    processing = YES;
    wrongFormat = YES;
    assert(!start(audio) && !starts);
    wrongFormat = NO;
    assert(!start(audio) && starts == 1);
    allowStart = YES;
    assert(start(audio) && !start(audio) && starts == 2);
    puts("PASS  Simulated permission, voice processing required and single active engine");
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

static void checkPlayback(BDRealtimeAudio *audio) {
    float dst[Packet+1];
    for (int i = 0; i < Packet+1; ++i) dst[i] = 1;
    assert(render(playback,dst,Packet+1));
    for (int i = 0; i < Packet+1; ++i) assert(dst[i] == 0);
    assert(![audio enqueue:[NSData dataWithBytes:"x" length:1]]);
    assert(![audio enqueue:[NSMutableData dataWithLength:(OutCapacity+1)*2]]);
    assert([audio enqueue:received] && audio.pendingFrames == Packet);
    assert(!render(playback,dst,Packet+1));
    assert(dst[0] == 0 && dst[1] == -1 && dst[2] == 32767.0f/32768.0f && dst[Packet] == 0);
    assert(audio.playedFrames == Packet && audio.pendingFrames == 0);

    NSData *full = [NSMutableData dataWithLength:OutCapacity*2];
    assert([audio enqueue:full] && ![audio enqueue:received]);
    assert(render(playback,dst,Packet) && audio.playedFrames == Packet*2);
    [audio interrupt];
    assert(audio.playedFrames == 0 && audio.pendingFrames == 0);
    assert([audio enqueue:received]);
    assert(!render(playback,dst,80) && dst[5] == 0.5f);
    assert(audio.pendingFrames == Packet-80 && audio.playedFrames == 80);
    [audio interrupt];
    assert(render(playback,dst,Packet));
    for (int i = 0; i < Packet; ++i) assert(dst[i] == 0);
    assert(!audio.playedFrames && !audio.pendingFrames);
    puts("PASS  Playback, underflow, bounded queue, wrap, barge-in and response frame counters");
}

static void checkDuplex(BDRealtimeAudio *audio) {
    // The worker drives both render callbacks while the UI pushes packets and
    // interrupts playback. Every sample must be either data or explicit silence.
    dispatch_group_t work = dispatch_group_create();
    dispatch_queue_t io = dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0);
    BDVoiceRings *q = [audio valueForKey:@"rings"];
    AVAudioSinkNodeReceiverBlock reader = capture;
    AVAudioSourceNodeRenderBlock writer = playback;
    int16_t wave[Packet];
    for (int i = 0; i < Packet; ++i) wave[i] = 8192;
    NSData *pcm = [NSData dataWithBytes:wave length:sizeof(wave)];
    NSUInteger prior = inputs;
    for (int turn = 0; turn < 100; ++turn) {
        dispatch_group_async(work, io, ^{
            float mic[Packet], dst[Packet];
            for (int i = 0; i < Packet; ++i) mic[i] = 0.25f;
            for (int j = 0; j < 4; ++j) {
                record(reader,mic,Packet);
                BOOL silent = render(writer,dst,Packet);
                for (int i = 0; i < Packet; ++i) assert(dst[i] == (silent ? 0.0f : 0.25f));
            }
        });
        for (int i = 0; i < 4; ++i) {
            assert([audio enqueue:pcm]);
            if (turn % 3 == 0 && i == 2) [audio interrupt];
            [audio pump:q];
        }
        assert(!dispatch_group_wait(work,dispatch_time(DISPATCH_TIME_NOW,NSEC_PER_SEC)));
        [audio pump:q];
        assert(inputs == prior + (turn+1)*4 && [received isEqualToData:pcm] && failures == 0);
    }
    [audio interrupt];
    puts("PASS  Concurrent microphone, playback, main-thread packet delivery and interruption");
}

static void checkLifecycle(BDRealtimeAudio *audio) {
    AVAudioSinkNodeReceiverBlock oldInput = capture;
    AVAudioSourceNodeRenderBlock oldOutput = playback;
    BDVoiceRings *q = [audio valueForKey:@"rings"];
    [audio stop];
    assert(!audio.level && ![audio enqueue:received] && start(audio));
    float src[Packet] = {1.0f};
    NSUInteger before = inputs;
    record(oldInput,src,Packet);
    assert(render(oldOutput,src,Packet));
    [audio pump:q];
    [audio fail:q];
    assert(inputs == before && failures == 0 && src[0] == 0);

    q = [audio valueForKey:@"rings"];
    for (int i = 0; i <= InCapacity / Packet; ++i) record(capture,src,Packet);
    [audio pump:q];
    assert(failures == 1 && inputs == before && ![audio enqueue:received]);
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
    assert(failures == 3 && ![audio enqueue:received]);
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
    __weak BDRealtimeAudio *weak = audio;
    __block NSUInteger onsets = 0, heard = 0, stopped = 0;
    NSUInteger before = inputs;
    audio.onset = ^{
        assert(NSThread.isMainThread);
        if (!onsets) assert(inputs == before);
        ++onsets;
        heard = weak.playedFrames;
        [weak interrupt];
    };
    speechAllowed = onDevice = YES;
    audio.localStop = ^{ assert(!BDMicrophoneOwner); ++stopped; };
    assert(start(audio) && !start([BDRealtimeAudio new]));
    BDVoiceRings *q = [audio valueForKey:@"rings"];
    assert(BDMicrophoneOwner == q);
    int16_t wave[Packet];
    float src[Packet], dst[Packet];
    for (int i = 0; i < Packet; ++i) {
        src[i] = 0.25f;
        wave[i] = 8192;
    }
    NSData *packet = [NSData dataWithBytes:wave length:sizeof(wave)];
    assert([audio enqueue:packet] && !render(playback,dst,91));
    record(capture,src,Packet);
    assert(!onsets && !localPackets && inputs == before);
    [audio pump:q];
    assert(onsets == 1 && heard == 91 && render(playback,dst,Packet));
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
    }
    record(capture,src,Packet);
    [audio pump:q];
    assert(onsets == 2 && !heard);
    speechResult(first,@"Stop");
    assert(!stopped && BDMicrophoneOwner == q);
    ReportWords current = reportWords;
    speechResult(current,@" Stop! ");
    assert(stopped == 1 && ![audio enqueue:packet] && !BDMicrophoneOwner);
    assert(start(audio));
    speechResult(current,@"Stop");
    assert(stopped == 1 && BDMicrophoneOwner);
    [audio stop];
    puts("PASS  One duplex engine, local onset before transport, shared PCM, local Stop and stale callbacks");
}

static void checkRevocation(void) {
    BDRealtimeAudio *audio = [BDRealtimeAudio new];
    __weak BDRealtimeAudio *weak = audio;
    float src[Packet], dst[Packet];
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
    assert([audio enqueue:received]);
    record(capture,src,Packet);
    q->deadline = monotonicSeconds() - 1;
    assert(render(playback,dst,Packet));
    [audio pump:q];
    assert(!BDMicrophoneOwner && inputs == before && failures == 4);
    assert(!q->incoming[0] && !q->outgoing[0]);
    assert(start(audio));
    record(capture,src,Packet);
    accessState = AVAuthorizationStatusDenied;
    [audio pump:[audio valueForKey:@"rings"]];
    assert(!BDMicrophoneOwner && inputs == before && failures == 5);
    puts("PASS  Unavailable local Speech, synchronous onset cancellation, deadline and permission revocation");
}

int main(void) {
    @autoreleasepool {
        BDRealtimeAudio *audio = [BDRealtimeAudio new];
        checkPermission(audio);
        checkPackets(audio);
        checkPlayback(audio);
        checkDuplex(audio);
        checkLifecycle(audio);
        checkBargeIn();
        checkRevocation();
    }
    return 0;
}
