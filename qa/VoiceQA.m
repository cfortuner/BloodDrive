// Offline doubles for every permission, audio and speech call. Voice.m still
// drives the actual lifecycle and byte bridge. No microphone framework links.
#import "Drive.h"
#import <AVFoundation/AVFoundation.h>
#import <Speech/Speech.h>
#include <assert.h>
#ifdef NDEBUG
#error "Voice QA requires assertions"
#endif

#ifndef BD_VOICE_BRIDGE_QA
static double now;
double bd_now(void) { return now; }
#endif
static BOOL supported, startedAudio, tap, canStart;
static unsigned starts, speechPrompts, micPrompts, appends;
@class FakePCM;
typedef void (^FakeTapBlock)(FakePCM *, AVAudioTime *);
#define AVAudioNodeTapBlock FakeTapBlock
static AVAudioNodeTapBlock bufferArrival;
static AVAuthorizationStatus mic;
static SFSpeechRecognizerAuthorizationStatus speech;
static void (^speechDecision)(SFSpeechRecognizerAuthorizationStatus);
static void (^micDecision)(BOOL);

@interface VoiceTestApp : NSObject
@property id modalWindow;
@property NSUInteger aborted;
- (void)abortModal;
@end
@implementation VoiceTestApp
- (void)abortModal { assert(self.modalWindow); self.modalWindow = nil; ++self.aborted; }
@end
static VoiceTestApp *app;

@interface FakeMic : NSObject @end
@implementation FakeMic
+ (AVAuthorizationStatus)authorizationStatusForMediaType:(id)type { (void)type; return mic; }
+ (void)requestAccessForMediaType:(id)type completionHandler:(void (^)(BOOL))block {
    (void)type;
    assert(supported && speech == SFSpeechRecognizerAuthorizationStatusAuthorized);
    ++micPrompts;
    micDecision = block;
}
@end

@interface FakePCM : NSObject <NSCopying> {
    AudioBufferList channels;
    float values[4];
    float *samples;
}
@property(nonatomic) AVAudioFrameCount frameLength;
- (void)fill:(float)value;
@end
@implementation FakePCM
- (instancetype)initWithPCMFormat:(id)format frameCapacity:(AVAudioFrameCount)capacity {
    assert(format && capacity >= 4);
    if ((self = [super init])) [self fill:0];
    return self;
}
- (id)copyWithZone:(NSZone *)zone {
    FakePCM *other = [[FakePCM allocWithZone:zone] init];
    [other fill:values[0]];
    return other;
}
- (AudioBufferList *)mutableAudioBufferList { return &channels; }
- (void)fill:(float)value {
    self.frameLength = 4;
    samples = values;
    values[0] = values[2] = value;
    values[1] = values[3] = -value;
    channels.mNumberBuffers = 1;
    channels.mBuffers[0] = (AudioBuffer){1, sizeof(values), values};
}

- (float *const *)floatChannelData { return &samples; }
- (const AudioBufferList *)audioBufferList { return &channels; }
@end

@interface FakeEngine : NSObject @end
@implementation FakeEngine
- (FakeEngine *)inputNode { return self; }
- (FakeEngine *)outputFormatForBus:(unsigned)bus { assert(!bus); return self; }
- (unsigned)channelCount { return 1; }
- (double)sampleRate { return 48000; }
- (AVAudioCommonFormat)commonFormat { return AVAudioPCMFormatFloat32; }
- (BOOL)running { return startedAudio; }
- (void)installTapOnBus:(unsigned)b bufferSize:(unsigned)n format:(id)f block:(AVAudioNodeTapBlock)block {
    assert(!b && n && !f && block && !tap);
    bufferArrival = block;
    tap = YES;
}
- (void)removeTapOnBus:(unsigned)b { assert(!b && tap); tap = NO; }
- (void)prepare { assert(tap && !startedAudio); }
- (BOOL)startAndReturnError:(NSError **)error {
    assert(!error && tap && supported && mic == AVAuthorizationStatusAuthorized);
    ++starts;
    return startedAudio = canStart;
}
- (void)stop { startedAudio = NO; }
@end

@interface FakeResult : NSObject
@property BOOL isFinal;
@property(copy) NSString *formattedString;
@end
@implementation FakeResult
- (FakeResult *)bestTranscription { return self; }
@end
typedef void (^ResultBlock)(FakeResult *, NSError *);
static ResultBlock deliver;

@interface FakeSpeech : NSObject
@property BOOL requiresOnDeviceRecognition, shouldReportPartialResults;
@property BOOL ended;
@property NSUInteger received;
@property SFSpeechRecognitionTaskHint taskHint;
@end
static FakeSpeech *recognized;
static void (^duringRequest)(void);
@implementation FakeSpeech
- (instancetype)init {
    if ((self = [super init]) && duringRequest) {
        void (^inject)(void) = duringRequest;
        duringRequest = nil;
        inject();
    }
    return self;
}
+ (SFSpeechRecognizerAuthorizationStatus)authorizationStatus { return speech; }
+ (void)requestAuthorization:(void (^)(SFSpeechRecognizerAuthorizationStatus))block {
    assert(supported);
    ++speechPrompts;
    speechDecision = block;
}
- (BOOL)supportsOnDeviceRecognition { return supported; }
- (BOOL)available { return supported; }
- (FakeSpeech *)recognitionTaskWithRequest:(FakeSpeech *)req resultHandler:(ResultBlock)block {
    assert(!req.ended && req.requiresOnDeviceRecognition && req.shouldReportPartialResults && block);
    assert(speech == SFSpeechRecognizerAuthorizationStatusAuthorized);
    recognized = req;
    deliver = block;
    return [FakeSpeech new];
}
- (void)cancel {}
- (void)endAudio { assert(!self.ended); self.ended = YES; }
- (void)appendAudioPCMBuffer:(FakePCM *)buf {
    (void)buf;
    assert(startedAudio && tap && self.requiresOnDeviceRecognition && !self.ended);
    ++self.received;
    ++appends;
}
@end

@interface LocalVoice : NSObject
@property NSString *language, *identifier;
@property AVSpeechSynthesisVoiceTraits voiceTraits;
@property BOOL installed;
@end
static NSArray<LocalVoice *> *voices;
@implementation LocalVoice
+ (NSString *)currentLanguageCode { return @"en-US"; }
+ (NSArray<LocalVoice *> *)speechVoices { return voices; }
+ (LocalVoice *)voiceWithIdentifier:(NSString *)identifier {
    for (LocalVoice *voice in voices)
        if (voice.installed && [voice.identifier isEqual:identifier]) return voice;
    return nil;
}
@end

@interface FakeLine : NSObject
@property LocalVoice *voice;
@property NSString *text;
@property BOOL prefersAssistiveTechnologySettings;
@end
@implementation FakeLine
- (instancetype)initWithString:(NSString *)text {
    if ((self = [super init])) _text = [text copy];
    return self;
}
@end

static FakeLine *playing;
static BOOL synthesizing, draining;
@class FakeSpeaker;
@protocol FakePlayback
- (void)speechSynthesizer:(FakeSpeaker *)s didFinishSpeechUtterance:(FakeLine *)line;
- (void)speechSynthesizer:(FakeSpeaker *)s didCancelSpeechUtterance:(FakeLine *)line;
@end
@interface FakeSpeaker : NSObject
@property(weak) id<FakePlayback> delegate;
@end
@implementation FakeSpeaker
- (BOOL)isSpeaking { return synthesizing; }
- (BOOL)stopSpeakingAtBoundary:(AVSpeechBoundary)boundary {
    assert(boundary == AVSpeechBoundaryImmediate);
    playing = nil;
    if (!draining) synthesizing = NO;
    return YES;
}
- (void)speakUtterance:(FakeLine *)line {
    assert(!playing && !startedAudio && !line.prefersAssistiveTechnologySettings);
    playing = line;
}
@end

#define AVSpeechSynthesisVoice LocalVoice
#define AVSpeechSynthesizer FakeSpeaker
#define AVSpeechSynthesizerDelegate FakePlayback
#define AVSpeechUtterance FakeLine
#define NSApp app
#define AVCaptureDevice FakeMic
#define AVMediaTypeAudio @"audio"
#define SFSpeechRecognizer FakeSpeech
#define SFSpeechAudioBufferRecognitionRequest FakeSpeech
#define SFSpeechRecognitionTask FakeSpeech
#define SFSpeechRecognitionResult FakeResult
#define AVAudioPCMBuffer FakePCM
#define AVAudioEngine FakeEngine
#define AVAudioInputNode FakeEngine
#define AVAudioFormat FakeEngine
#define dispatch_async(queue, action) (action)()
#import "../mac/Voice.m"

#ifndef BD_VOICE_BRIDGE_QA
// A second input source with the same snapshot and revision contract as
// VoiceStream. No device, provider library, settings or socket is linked.
static int32_t choice, epoch = 1;
static struct {
    unsigned starts, cancels, nexts, rotations;
    BOOL stopInConsent, denied, onset;
    int32_t state, level;
    uint64_t revision;
} remote;
static NSData *remoteText, *remoteRead;
int32_t bd_voice_provider(void) { return choice; }
int32_t bd_provider_epoch(void) { return epoch; }
int32_t bd_voice_stream_start(void) {
    assert(!tap && !playing && !BDMicrophoneOwner);
    assert(choice == BDVoiceAzure || choice == BDVoiceOpenAI);
    ++remote.starts;
    if (remote.stopInConsent) { bd_voice_cancel(); return Pending; }
    remote.level = -1;
    return remote.state = remote.denied ? Declined : Pending;
}
void bd_voice_stream_cancel(void) {
    ++remote.cancels;
    remote.state = Idle;
    remote.onset = NO;
    remoteText = remoteRead = nil;
}
int32_t bd_voice_stream_state(void) { return remote.state; }
int32_t bd_voice_stream_level(void) { return remote.level; }
int32_t bd_voice_stream_signal(void) { return remote.onset || remoteText.length; }
int32_t bd_voice_stream_length(void) {
    remoteRead = remoteText;
    return (int32_t)remoteRead.length;
}
int32_t bd_voice_stream_byte(int32_t i) {
    if (i < 0 || (NSUInteger)i >= remoteRead.length) return -1;
    return ((const uint8_t *)remoteRead.bytes)[i];
}
uint64_t bd_voice_stream_revision(void) {
    return remote.state == Pending && remoteText.length ? remote.revision : 0;
}
int32_t bd_voice_stream_supersede(void) {
    ++remote.rotations;
    ++remote.revision;
    remoteText = remoteRead = nil;
    return 1;
}
int32_t bd_voice_stream_next(void) {
    ++remote.nexts;
    ++remote.revision;
    remoteText = remoteRead = nil;
    return remote.state = Pending;
}
static void streamPartial(NSString *value) {
    ++remote.revision;
    remoteText = [value dataUsingEncoding:NSUTF8StringEncoding];
}
#endif

static void say(NSString *text, BOOL final) {
    FakeResult *r = [FakeResult new];
    r.formattedString = text;
    r.isFinal = final;
    deliver(r, nil);
}
static void audio(float amplitude) {
    FakePCM *pcm = [FakePCM new];
    [pcm fill:amplitude];
    bufferArrival((id)pcm,(id)[NSObject new]);
    drainVoice();
}
static void expect(NSString *value) {
    NSData *data = [value dataUsingEncoding:NSUTF8StringEncoding];
    assert((NSUInteger)bd_voice_length() == data.length);
    for (int32_t i = 0; i < (int32_t)data.length; ++i)
        assert(bd_voice_byte(i) == ((const uint8_t *)data.bytes)[i]);
    assert(bd_voice_byte(-1) == -1 && bd_voice_byte((int32_t)data.length) == -1);
}

#ifdef BD_VOICE_BRIDGE_QA
void bridgePrepare(void) {
    app = [VoiceTestApp new];
    supported = canStart = YES;
    mic = AVAuthorizationStatusAuthorized;
    speech = SFSpeechRecognizerAuthorizationStatusAuthorized;
}
void bridgeAudio(float level) { assert(tap); audio(level); }
void bridgeWords(NSString *text, BOOL final) { assert(tap); say(text, final); }
void bridgeRead(NSString *text) { expect(text); }
#else
static LocalVoice *fixture(NSString *identifier, NSString *language) {
    LocalVoice *v = [LocalVoice new];
    v.identifier = identifier;
    v.language = language;
    v.installed = YES;
    return v;
}

static void testOutput(void) {
    LocalVoice *remote = fixture(@"third.party.voice", @"en-US");
    LocalVoice *personal = fixture(@"com.apple.voice.compact.personal", @"en-US");
    personal.voiceTraits = AVSpeechSynthesisVoiceTraitIsPersonalVoice;
    LocalVoice *missing = fixture(@"com.apple.voice.compact.missing", @"en-US");
    missing.installed = NO;
    LocalVoice *british = fixture(@"com.apple.voice.compact.uk", @"en-GB");
    LocalVoice *american = fixture(@"com.apple.voice.compact.us", @"en-US");
    voices = @[remote, personal, missing, fixture(@"com.apple.voice.compact.fr", @"fr-FR")];
    assert(!bd_speak((const uint8_t *)"Test",4) && !playing);
    voices = @[remote, personal, missing, british, american];
    assert(!bd_speak(NULL,1) && !bd_speak((const uint8_t *)" ",1));
    assert(!bd_speak((const uint8_t *)"\xff",1) && !bd_speak((const uint8_t *)"x",4097));
    assert(bd_speak((const uint8_t *)"<speak>",7));
    assert(playing.voice == american && [playing.text isEqual:@"<speak>"]);
    FakeLine *earlier = playing;
    assert(bd_speaking() && !synthesizing);
    assert(bd_voice_next() == Idle && !startedAudio);
    voices = @[british];
    assert(bd_speak((const uint8_t *)"Next",4) && playing.voice == british);
    [speaker.delegate speechSynthesizer:speaker didCancelSpeechUtterance:earlier];
    assert(bd_speaking());
    synthesizing = YES;
    assert(bd_voice_next() == Idle && !startedAudio);
    [speaker.delegate speechSynthesizer:speaker didFinishSpeechUtterance:playing];
    playing = nil;
    assert(bd_speaking());
    synthesizing = NO;
    assert(!bd_speaking());
    bd_silence();
    assert(!playing && !bd_speaking());
    assert(bd_speak((const uint8_t *)"Stop",4));
    assert(bd_voice_start() == Pending && !playing);
    assert(!bd_speak((const uint8_t *)"While recording",15) && !playing);
    bd_voice_cancel();
    draining = synthesizing = YES;
    assert(bd_voice_start() == Pending && !startedAudio && !tap && bd_voice_level() == -1);
    now += 120;
    assert(bd_voice_state() == Pending && !startedAudio);
    synthesizing = NO;
    assert(bd_voice_state() == Pending && startedAudio && tap);
    bd_voice_cancel();
    synthesizing = YES;
    assert(bd_voice_start() == Pending && !startedAudio);
    bd_voice_cancel();
    draining = synthesizing = NO;
    assert(bd_voice_state() == Idle && !startedAudio && !tap);
    puts("PASS  Installed local voices only, plain text, interruption and dictation exclusion");
}

static void testMicEntryOnly(void) {
    unsigned baseline = starts, prompts = speechPrompts + micPrompts;
    speech = SFSpeechRecognizerAuthorizationStatusNotDetermined;
    mic = AVAuthorizationStatusNotDetermined;
    for (choice = BDVoiceApple; choice <= BDVoiceOpenAI; ++choice) {
        assert(bd_voice_next() == Idle && !bd_voice_supersede());
        assert(!bd_voice_gate(1) && !bd_voice_gate(2) && !bd_voice_input_blocked(1));
        assert(!tap && !remote.starts && starts == baseline && prompts == speechPrompts + micPrompts);
    }
    choice = BDVoiceApple;
    mic = AVAuthorizationStatusAuthorized;
    speech = SFSpeechRecognizerAuthorizationStatusAuthorized;
    assert(bd_voice_start() == Pending && bd_voice_next() == Pending);
    assert(starts == baseline + 1 && tap);
    bd_voice_cancel();
    assert(bd_voice_next() == Idle && !tap && starts == baseline + 1);
    puts("PASS  Only explicit microphone startup can request permissions or start capture");
}

static void expectEarly(NSString *text) {
    expect(text);
    assert(bd_voice_gate(1) && bd_voice_gate(2));
    assert(!bd_voice_input_blocked(1));
    assert(bd_voice_input_blocked(0) && bd_voice_input_blocked(2));
}

static void testLocalGate(void) {
    assert(bd_voice_start() == Pending && bd_voice_input_blocked(1));
    audio(0);
    assert(!bd_voice_input_blocked(0));
    audio(0.15f);
    assert(bd_voice_input_blocked(1) && !bd_voice_gate(1));
    say(@"Open Editor and", NO);
    assert(!bd_voice_gate(1)); // A callback alone cannot authorize its text.
    expectEarly(@"Open Editor and");
    now += 250;
    assert(!bd_voice_gate(2) && bd_voice_input_blocked(1) && !bd_voice_gate(1));
    expectEarly(@"Open Editor and");
    say(@"Open Notes", NO);
    say(@"Open Editor and", NO);
    assert(!bd_voice_gate(2) && !bd_voice_gate(1) && bd_voice_input_blocked(1));
    expectEarly(@"Open Editor and");
    say(@"", NO);
    assert(!bd_voice_gate(2) && !bd_voice_length());
    say(@"Open Editor", NO);
    expectEarly(@"Open Editor");
    assert(!bd_voice_gate(0) && !bd_voice_gate(2) && bd_voice_input_blocked(1));
    expectEarly(@"Open Editor");
    now += 400;
    audio(0);
    // A second onset arrives before the first quiet timer can roll over.
    assert(!bd_voice_signal() && bd_voice_input_blocked(0));
    audio(0.2f);
    expect(@"Open Editor");
    assert(!bd_voice_gate(1) && bd_voice_input_blocked(1));
    say(@"Open Editor then", NO);
    expectEarly(@"Open Editor then");
    say(@"Stop", NO);
    assert(!bd_voice_gate(2) && bd_voice_input_blocked(1));
    expect(@"Stop");
    bd_voice_cancel();
    assert(!bd_voice_gate(2) && !bd_voice_input_blocked(0) && !tap);

    assert(bd_voice_start() == Pending);
    audio(0.2f);
    say(@"Open Editor", NO);
    expectEarly(@"Open Editor");
    duringRequest = ^{
        assert(!bd_voice_gate(2) && bd_voice_input_blocked(1));
    };
    assert(bd_voice_supersede() && !duringRequest && !bd_voice_length());
    say(@"Open Notes", NO);
    expectEarly(@"Open Notes");
    now += 451;
    assert(!bd_voice_gate(2) && bd_voice_input_blocked(1));
    audio(0);
    expectEarly(@"Open Notes");
    now += 200;
    audio(0);
    assert(bd_voice_state() == Pending && finishing && bd_voice_input_blocked(1));
    expect(@"Open Notes");
    assert(!bd_voice_gate(1));
    say(@"Open Notes", YES);
    assert(bd_voice_state() == Ready && bd_voice_input_blocked(1));
    assert(bd_voice_next() == Pending && !bd_voice_gate(2));
    say(@"Open Editor", NO);
    expectEarly(@"Open Editor");
    mic = AVAuthorizationStatusDenied;
    assert(bd_voice_input_blocked(1) && !bd_voice_gate(2));
    assert(bd_voice_state() == MicDenied && bd_voice_input_blocked(1));
    mic = AVAuthorizationStatusAuthorized;
    bd_voice_cancel();
    assert(bd_voice_start() == Pending);
    audio(0.15f);
    say(@"Open Editor", NO);
    expectEarly(@"Open Editor");
    audio(NAN);
    assert(bd_voice_input_blocked(1) && !bd_voice_gate(2) && bd_voice_state() == NoInput);
    bd_voice_cancel();
    assert(bd_voice_start() == Pending);
    audio(0.2f);
    say(@"Open Editor and go to example.org", NO);
    expectEarly(@"Open Editor and go to example.org");
    for (int i = 0; i < 5; ++i) { now += 300; audio(0.2f); }
    expect(@"Open Editor and go to example.org");
    assert(!bd_voice_gate(1) && bd_voice_input_blocked(1)); // Meter is live, words have stalled.
    say(@"", NO);
    now += 650;
    audio(0);
    assert(!bd_voice_signal() && !bd_voice_length() && bd_voice_input_blocked(0));
    assert(bd_voice_state() == Pending && finishing);
    say(@"", YES);
    assert(bd_voice_state() == Silent && bd_voice_next() == Pending && !bd_voice_input_blocked(0));
    ++epoch;
    assert(bd_voice_input_blocked(1) && bd_voice_state() == Declined && !tap);
    bd_voice_cancel();
    puts("PASS  Early permission binds exact partial, fresh meter and one recognition turn");
}

static void testStreamBridge(void) {
    unsigned baseline = starts;
    for (choice = BDVoiceAzure; choice <= BDVoiceOpenAI; ++choice) {
        remote = (typeof(remote)){.denied = YES};
        assert(bd_voice_start() == Declined && !tap && remote.starts == 1);
        bd_voice_cancel();
        remote.denied = NO;
        remote.stopInConsent = YES;
        assert(bd_voice_start() == Declined && remote.cancels == 2 && bd_voice_next() == Idle);
        remote.stopInConsent = NO;
        assert(bd_voice_start() == Pending && bd_voice_start() == Pending && remote.starts == 3);
        assert(!tap && starts == baseline && bd_voice_input_blocked(1));
        assert(!bd_speak((const uint8_t *)"No", 2));
        remote.level = 0;
        assert(!bd_voice_input_blocked(0));
        remote.onset = YES;
        assert(bd_voice_input_blocked(1) && !bd_voice_gate(1));
        remote.level = 130;
        streamPartial(@"Open Café and");
        expectEarly(@"Open Café and");
        streamPartial(@"Open Notes");
        assert(bd_voice_byte(5) == 'C' && !bd_voice_gate(2) && !bd_voice_gate(1));
        expectEarly(@"Open Notes");
        assert(bd_voice_supersede() && remote.rotations == 1 && !bd_voice_gate(2));
        streamPartial(@"Open Editor");
        expectEarly(@"Open Editor");
        remote.level = -1;
        assert(bd_voice_input_blocked(1) && !bd_voice_gate(2));
        remote.level = 150;
        expectEarly(@"Open Editor");
        remote.state = Ready;
        assert(bd_voice_state() == Ready && bd_voice_input_blocked(1) && !bd_voice_gate(2));
        expect(@"Open Editor");
        assert(bd_voice_next() == Pending && remote.nexts == 1 && !bd_voice_length());
        streamPartial(@"Stop");
        expect(@"Stop");
        assert(!bd_voice_gate(2) && bd_voice_input_blocked(1));
        bd_voice_cancel();
        assert(!streaming && bd_voice_state() == Idle && bd_voice_next() == Idle && remote.cancels == 3);
        assert(bd_voice_start() == Pending);
        remote.level = 50;
        streamPartial(@"Open Editor");
        expectEarly(@"Open Editor");
        ++epoch; // Save under the same voice provider revokes the old source.
        assert(!bd_voice_gate(2) && bd_voice_input_blocked(1));
        assert(bd_voice_state() == Declined && remote.cancels == 4);
        bd_voice_cancel();
        assert(!tap && starts == baseline);
    }
    choice = BDVoiceApple;
    puts("PASS  Both streaming sources use the same consent, transcript, gate, Stop and rotation bridge");
}

static void testContinuous(void) {
    unsigned baseline = starts;
    assert(bd_voice_start() == Pending && startedAudio && tap);
    audio(0.001f);
    assert(!bd_voice_signal());
    audio(0.12f);
    assert(bd_voice_signal() && bd_voice_length() == 0);
    say(@"Find books", NO);
    now += 649;
    audio(0);
    assert(bd_voice_state() == Pending && !finishing && bd_voice_signal());
    ++now;
    FakeSpeech *first = recognized;
    ResultBlock lateResult = deliver;
    assert(bd_voice_state() == Pending && finishing && startedAudio && tap);
    assert(!bd_voice_signal() && first.ended && request != first);
    // The correction starts before Speech finishes the first utterance.
    // Its first buffer must reach the next request on the same active tap.
    now += 40;
    audio(0.2f);
    assert(request.received == 1 && bd_voice_level() == 200 && bd_voice_signal());
    now += 800;
    audio(0);
    assert(bd_voice_signal()); // The next request is buffered but cannot report a partial yet.
    say(@"Find books", YES);
    assert(bd_voice_state() == Ready && startedAudio && tap);
    assert(!bd_speak((const uint8_t *)"No", 2));
    expect(@"Find books");
    assert(bd_voice_next() == Pending && starts == baseline + 1);
    assert(recognized != first && recognized.received == 2 && bd_voice_signal());
    lateResult(nil, [NSError errorWithDomain:@"QA" code:1 userInfo:nil]);
    assert(bd_voice_state() == Pending);
    expect(@"");
    app.modalWindow = [NSObject new];
    say(@"Actually", NO);
    assert(app.aborted == 1 && !app.modalWindow);
    say(@"Actually, audiobooks", YES);
    assert(bd_voice_state() == Ready && startedAudio && tap);
    expect(@"Actually, audiobooks");
    assert(bd_voice_next() == Pending && !bd_voice_signal());
    // Persistent background sound cannot block dispatch indefinitely.
    for (int i = 0; i < 80; ++i) {
        now += 30;
        audio(0.015f);
    }
    assert(!bd_voice_signal() && bd_voice_level() == 15);
    // No-match, silence and blank finals must not submit stale partials.
    deliver(nil,[NSError errorWithDomain:@"QA" code:1 userInfo:nil]);
    assert(bd_voice_state() == Silent && startedAudio && tap);
    assert(bd_voice_next() == Pending);
    say(@"Discard", NO);
    say(@" ", YES);
    assert(bd_voice_state() == Silent);
    expect(@"");
    assert(bd_voice_next() == Pending);
    now += 15000;
    audio(0);
    assert(bd_voice_state() == Pending && finishing && startedAudio && tap);
    now += 1500;
    audio(0);
    assert(bd_voice_state() == Silent && startedAudio && tap);
    assert(bd_voice_next() == Pending && starts == baseline + 1);
    // Cancel in the handoff gap. Late audio and Speech callbacks do nothing.
    say(@"Wait", NO);
    now += 650;
    audio(0);
    assert(bd_voice_state() == Pending && finishing);
    FakeSpeech *buffered = request;
    bd_voice_cancel();
    unsigned count = appends;
    audio(0.2f);
    say(@"Wait", YES);
    assert(buffered.ended && appends == count && bd_voice_state() == Idle);
    assert(!tap && !startedAudio && !bd_voice_signal());
    expect(@"");
    puts("PASS  Single tap across silence and rapid corrections, adaptive hold, consent interruption and Stop");
}

static void testInterruptedHandoff(void) {
    unsigned baseline = starts;
    NSUInteger aborted = app.aborted;
    assert(bd_voice_start() == Pending && startedAudio);
    audio(0);
    app.modalWindow = [NSObject new];
    [watchdog fire];
    assert(app.modalWindow && !bd_voice_signal());
    audio(0.02f);
    [watchdog fire];
    assert(!app.modalWindow && app.aborted == aborted + 1 && bd_voice_length() == 0);
    say(@"Find books", NO);
    now += 650;
    audio(0);
    FakeSpeech *first = recognized;
    // A buffer arrives after the quiet check, before the sink swap.
    duringRequest = ^{ audio(0.2f); };
    assert(bd_voice_state() == Pending && !duringRequest && !finishing);
    assert(request == first && !first.ended && first.received == 4 && bd_voice_signal());
    // An unsolicited final must not clear an unexpired speech hold.
    say(@"Find audiobooks", YES);
    assert(bd_voice_state() == Ready && first.ended && bd_voice_signal());
    expect(@"Find audiobooks");
    now += 150;
    assert(bd_voice_next() == Pending && bd_voice_signal());
    now += 499;
    audio(0);
    assert(bd_voice_signal());
    ++now;
    assert(!bd_voice_signal());
    // A short interruption can also occur while a silent request is
    // being closed. Keep holding until the next recognizer has a chance.
    now += 15000;
    audio(0);
    assert(bd_voice_state() == Pending && finishing && !bd_voice_signal());
    audio(0.1f);
    now += 1499;
    audio(0);
    assert(bd_voice_state() == Pending && bd_voice_signal());
    ++now;
    assert(bd_voice_state() == Silent && bd_voice_signal());
    assert(bd_voice_next() == Pending && bd_voice_signal() && recognized.received == 2);
    now += 649;
    assert(bd_voice_signal());
    ++now;
    audio(0);
    assert(!bd_voice_signal() && starts == baseline + 1);
    bd_voice_cancel();
    assert(!bd_voice_signal() && !tap && !startedAudio);
    puts("PASS  Onset before a partial, racing and unsolicited finals, and corrections during silent rollover");
}

static void testReturnFence(void) {
    unsigned baseline = starts;
    NSObject *other = [NSObject new];
    BDMicrophoneOwner = other;
    assert(bd_voice_start() == Declined && !tap && starts == baseline);
    assert(BDMicrophoneOwner == other);
    BDMicrophoneOwner = nil;
    assert(bd_voice_start() == Pending && BDMicrophoneOwner);
    double expires = captureDeadline;
    for (int i = 0; i < 4; ++i) {
        audio(0.1f);
        if (i > 0) say(@"Earlier", NO);
        if (i == 2) {
            now += 650;
            audio(0);
            assert(bd_voice_state() == Pending && finishing);
        }
        if (i == 3) say(@"Earlier", YES);
        ResultBlock stale = deliver;
        FakeSpeech *first = recognized;
        // Old PCM queued before Return, fresh PCM concurrent with rotation.
        FakePCM *old = [FakePCM new];
        [old fill:0.5f];
        bufferArrival(old,nil);
        duringRequest = ^{ audio(0.25f); };
        assert(bd_voice_supersede() && first.ended && first != recognized);
        assert(!finishing && !resumeBy && captureDeadline == expires && starts == baseline + 1);
        assert(bd_voice_state() == Pending && bd_voice_signal() && bd_voice_level() == 250);
        assert(recognized.received == 1);
        say(@"Fresh revision", NO);
        FakeResult *late = [FakeResult new];
        late.formattedString = @"Stale final";
        late.isFinal = YES;
        stale(late,nil);
        stale(nil,[NSError errorWithDomain:@"QA" code:1 userInfo:nil]);
        assert(bd_voice_state() == Pending);
        expect(@"Fresh revision");
        say(@"New revision", YES);
        assert(bd_voice_state() == Ready);
        expect(@"New revision");
        assert(bd_voice_next() == Pending);
    }
    duringRequest = ^{ bd_voice_cancel(); };
    assert(!bd_voice_supersede() && bd_voice_state() == Idle && !tap && !BDMicrophoneOwner);
    assert(!bd_voice_supersede() && !startedAudio);
    puts("PASS  Return fences pending PCM and stale finals, fresh speech survives and Stop cannot rearm");
}

static void testQueue(void) {
    FakePCM *packet = [FakePCM new];
    [packet fill:0.3f];
    assert(bd_voice_start() == Pending);
    unsigned before = appends;
    for (int i = 0; i <= VoiceSlots; ++i) bufferArrival(packet,nil);
    assert(bd_voice_signal() && bd_voice_state() == NoInput && !tap && appends == before);
    assert(bd_voice_start() == Pending);
    bufferArrival(packet,nil);
    now += 501;
    assert(bd_voice_state() == NoInput && !BDMicrophoneOwner && appends == before);
    assert(bd_voice_start() == Pending);
    bufferArrival(packet,nil);
    mic = AVAuthorizationStatusDenied;
    assert(bd_voice_state() == MicDenied && !tap && !BDMicrophoneOwner && appends == before);
    mic = AVAuthorizationStatusAuthorized;
    assert(bd_voice_start() == Pending);
    startedAudio = NO;
    assert(bd_voice_state() == NoInput && !BDMicrophoneOwner);
    puts("PASS  Bounded tap, stale buffers, device loss and revoked grant fail closed");
}

static void testStartup(void) {
    unsigned baseline = starts, prompts = micPrompts;
    mic = AVAuthorizationStatusNotDetermined;
    speech = SFSpeechRecognizerAuthorizationStatusNotDetermined;
    assert(bd_voice_start() == Pending);
    void (^staleSpeech)(SFSpeechRecognizerAuthorizationStatus) = speechDecision;
    bd_voice_cancel();
    assert(bd_voice_start() == Pending);
    speech = SFSpeechRecognizerAuthorizationStatusAuthorized;
    staleSpeech(speech);
    assert(micPrompts == prompts && !tap);
    now += 60000; // Delayed callbacks beat the watchdog on a busy main queue.
    speechDecision(speech);
    assert(status == Declined && micPrompts == prompts && !tap);
    assert(bd_voice_start() == Pending);
    void (^staleMic)(BOOL) = micDecision;
    bd_voice_cancel();
    assert(bd_voice_start() == Pending);
    mic = AVAuthorizationStatusAuthorized;
    staleMic(YES);
    assert(status == Pending && !tap && bd_voice_level() == -1);
    now += 60000;
    micDecision(YES);
    assert(status == Declined && !tap && !startedAudio && starts == baseline);
    assert(bd_voice_start() == Pending);
    now += 1900;
    say(@"", YES);
    assert(bd_voice_state() == Silent && bd_voice_next() == Pending);
    now += 100;
    assert(bd_voice_state() == NoInput && !tap && !startedAudio);
    assert(bd_voice_start() == Pending);
    now += 600000;
    say(@"Too late", YES);
    assert(status == Declined && !tap && !startedAudio);
    expect(@"");
    assert(bd_voice_start() == Pending);
    say(@"Discard", YES);
    duringRequest = ^{ bd_voice_cancel(); };
    assert(bd_voice_next() == Idle && !task && !tap && !startedAudio);
    say(@"Stale result", YES);
    assert(bd_voice_state() == Idle);
    expect(@"");
    // Exercise the full grant on one tap. The last recognition task
    // finishes starting exactly as the original session reaches its cap.
    assert(bd_voice_start() == Pending);
    baseline = starts;
    for (unsigned i = 0; i < 39; ++i) {
        now += 15000;
        audio(0);
        say(@"", YES);
        assert(bd_voice_state() == Silent && bd_voice_next() == Pending);
    }
    now += 14950;
    audio(0);
    say(@"Discard", YES);
    assert(bd_voice_state() == Ready);
    duringRequest = ^{ now += 50; };
    assert(bd_voice_next() == Declined && starts == baseline && !task && !tap && !startedAudio);
    expect(@"");
    puts("PASS  Stop during startup, stale grants after restart, stalled tap across turns and expired finals");
}

static void testContinuousFailures(void) {
    assert(bd_voice_start() == Pending);
    say(@"Hello", YES);
    assert(bd_voice_state() == Ready);
    mic = AVAuthorizationStatusDenied;
    assert(bd_voice_next() == MicDenied && !startedAudio && !tap);
    expect(@"");
    mic = AVAuthorizationStatusAuthorized;
    assert(bd_voice_start() == Pending);
    say(@"Check", YES);
    speech = SFSpeechRecognizerAuthorizationStatusDenied;
    assert(bd_voice_next() == SpeechDenied && !startedAudio && !tap);
    speech = SFSpeechRecognizerAuthorizationStatusAuthorized;
    assert(bd_voice_start() == Pending);
    say(@"Stalled", YES);
    now += 1200;
    assert(bd_voice_state() == Declined && !startedAudio && !tap);
    assert(bd_voice_start() == Pending);
    now += 2000;
    assert(bd_voice_state() == NoInput && !startedAudio && !tap);
    assert(bd_voice_start() == Pending);
    say(@"Open something", NO);
    now += 650;
    audio(0);
    assert(bd_voice_state() == Pending && finishing);
    now += 1500;
    audio(0);
    say(@"Open something", YES); // A queued final cannot beat the timeout.
    assert(bd_voice_state() == Failed && !startedAudio && !tap);
    expect(@"");
    assert(bd_voice_start() == Pending);
    double sessionStart = now;
    app.modalWindow = [NSObject new];
    now += 15000;
    audio(0);
    [watchdog fire];
    assert(finishing);
    say(@"", YES);
    [watchdog fire];
    assert(bd_voice_state() == Pending && !finishing && startedAudio && tap && app.modalWindow);
    now = sessionStart + 600000;
    audio(0);
    [watchdog fire];
    assert(bd_voice_state() == Declined && !startedAudio && !tap);
    app.modalWindow = nil;
    puts("PASS  Permission loss, stalled tap and incomplete recognition invalidate all pending input");
    puts("PASS  Quiet modal turnover and ten-minute session cap during blocked approval");
}

static void run(void) {
    app = [VoiceTestApp new];
    app.modalWindow = [NSObject new];
    assert(bd_voice_start() == Declined);
    app.modalWindow = nil;
    assert(bd_voice_start() == Unsupported);
    supported = YES;
    mic = AVAuthorizationStatusDenied;
    assert(bd_voice_start() == MicDenied);
    mic = AVAuthorizationStatusNotDetermined;
    speech = SFSpeechRecognizerAuthorizationStatusDenied;
    assert(bd_voice_start() == SpeechDenied);
    assert(!starts && !speechPrompts && !micPrompts);
    speech = SFSpeechRecognizerAuthorizationStatusNotDetermined;
    assert(bd_voice_start() == Pending && speechPrompts == 1 && bd_voice_level() == -1);
    bd_voice_cancel();
    speechDecision(SFSpeechRecognizerAuthorizationStatusAuthorized);
    assert(!micPrompts && !starts && bd_voice_state() == Idle);
    speech = SFSpeechRecognizerAuthorizationStatusAuthorized;
    assert(bd_voice_start() == Pending && micPrompts == 1);
    bd_voice_cancel();
    micDecision(YES);
    assert(!starts && bd_voice_state() == Idle);
    puts("PASS  Direct dictation, modal exclusion, unavailable speech, denied and stale permissions");

    mic = AVAuthorizationStatusAuthorized;
    assert(bd_voice_start() == NoInput && !startedAudio && !tap);
    canStart = YES;
    assert(bd_voice_start() == Pending && startedAudio && tap);
    AVAudioNodeTapBlock late = bufferArrival;
    FakePCM *pcm = [FakePCM new];
    assert(bd_voice_level() == -1);
    [pcm fill:0];
    late((id)pcm,(id)[NSObject new]);
    assert(bd_voice_level() == 0);
    [pcm fill:0.5f];
    late((id)pcm,(id)[NSObject new]);
    assert(bd_voice_level() == 500);
    now += 451;
    assert(bd_voice_level() == -1);
    [pcm fill:1.2f];
    late((id)pcm,(id)[NSObject new]);
    assert(appends == 2); // the tap does not call Speech
    assert(bd_voice_level() == 1000 && appends == 3);
    say(@"café", NO);
    expect(@"café");
    say(@"café\n☕", NO);
    assert(bd_voice_byte(5) == -1); // previous snapshot remains stable
    expect(@"café ☕");
    now += 649;
    assert(bd_voice_state() == Pending && startedAudio);
    ++now;
    assert(bd_voice_state() == Pending && startedAudio && tap);
    assert(bd_voice_level() == -1);
    say(@"café ☕?", YES);
    assert(bd_voice_level() == -1);
    assert(bd_voice_state() == Ready);
    expect(@"café ☕?");
    bd_voice_cancel();
    expect(@"");
    ResultBlock old = deliver;
    assert(bd_voice_start() == Pending);
    late((id)pcm,(id)[NSObject new]);
    assert(appends == 3 && bd_voice_level() == -1);
    puts("PASS  Input RMS, silence, stalled input, clipping, finalization and stale meter");
    old(nil,[NSError errorWithDomain:@"QA" code:1 userInfo:nil]);
    assert(bd_voice_state() == Pending && startedAudio);
    now += 15000;
    audio(0);
    assert(bd_voice_state() == Pending && startedAudio);
    now += 1500;
    assert(bd_voice_state() == Silent);
    puts("PASS  Audio teardown, stable partials, final text, stale callbacks and silence");

    assert(bd_voice_start() == Pending);
    NSString *max = [@"" stringByPaddingToLength:2048 withString:@"é" startingAtIndex:0];
    say(max, NO);
    expect(max);
    say([max stringByAppendingString:@"1"], NO);
    assert(bd_voice_state() == TooLong && !startedAudio && !tap);
    expect(@"");
    assert(bd_voice_start() == Pending);
    for (int i = 0; i < 30; ++i) {
        now += 1000;
        audio(0.2f);
        say([@(i) stringValue], NO);
        assert(bd_voice_state() == (i == 29 ? TooLong : Pending));
    }
    assert(!startedAudio && !tap);
    expect(@"");
    bd_voice_cancel();
    assert(bd_voice_start() == Pending);
    say(@"discard", NO);
    bd_voice_cancel();
    say(@"late", YES);
    assert(bd_voice_state() == Idle && !startedAudio && !tap);
    expect(@"");
    puts("PASS  4096-byte limit, duration cap and cancellation");
    testOutput();
    testMicEntryOnly();
    testContinuous();
    testInterruptedHandoff();
    testReturnFence();
    testQueue();
    testStartup();
    testContinuousFailures();
    testLocalGate();
    testStreamBridge();
}
int main(void) { @autoreleasepool { run(); } }
#endif
