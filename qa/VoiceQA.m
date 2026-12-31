// Offline doubles for every permission, audio and speech call. Voice.m still
// drives the actual lifecycle and byte bridge. No microphone framework links.
#import "Drive.h"
#import <AVFoundation/AVFoundation.h>
#import <Speech/Speech.h>
#include <assert.h>
#ifdef NDEBUG
#error "Voice QA requires assertions"
#endif

static double now;
double bd_now(void) { return now; }
static BOOL optIn, supported, startedAudio, tap, canStart;
static unsigned starts, speechPrompts, micPrompts, appends, dialogs;
static AVAudioNodeTapBlock bufferArrival;
static AVAuthorizationStatus mic;
static SFSpeechRecognizerAuthorizationStatus speech;
static void (^speechDecision)(SFSpeechRecognizerAuthorizationStatus);
static void (^micDecision)(BOOL);

@interface Dialog : NSObject
@property NSString *messageText, *informativeText, *keyEquivalent;
@property id modalWindow, cell, defaultButtonCell;
@property NSInteger level;
@end
@implementation Dialog
- (void)activate {}
- (void)orderOut:(id)sender { (void)sender; }
- (Dialog *)window { return self; }
- (Dialog *)addButtonWithTitle:(NSString *)title { (void)title; return [Dialog new]; }
- (NSModalResponse)runModal {
    ++dialogs;
    assert([self.informativeText containsString:@"on-device"]);
    return optIn ? NSAlertSecondButtonReturn : NSAlertFirstButtonReturn;
}
@end
static Dialog *app;

@interface FakeMic : NSObject @end
@implementation FakeMic
+ (AVAuthorizationStatus)authorizationStatusForMediaType:(id)type { (void)type; return mic; }
+ (void)requestAccessForMediaType:(id)type completionHandler:(void (^)(BOOL))block {
    (void)type;
    assert(optIn && supported && speech == SFSpeechRecognizerAuthorizationStatusAuthorized);
    ++micPrompts;
    micDecision = block;
}
@end

@interface FakePCM : NSObject {
    AudioBufferList channels;
    float values[4];
    float *samples;
}
- (void)fill:(float)value;
@end
@implementation FakePCM
- (void)fill:(float)value {
    samples = values;
    values[0] = values[2] = value;
    values[1] = values[3] = -value;
    channels.mNumberBuffers = 1;
    channels.mBuffers[0] = (AudioBuffer){1, sizeof(values), values};
}
- (AVAudioFrameCount)frameLength { return 4; }
- (float *const *)floatChannelData { return &samples; }
- (const AudioBufferList *)audioBufferList { return &channels; }
@end

@interface FakeEngine : NSObject @end
@implementation FakeEngine
- (FakeEngine *)inputNode { return self; }
- (FakeEngine *)outputFormatForBus:(unsigned)bus { assert(!bus); return self; }
- (unsigned)channelCount { return 1; }
- (double)sampleRate { return 48000; }
- (void)installTapOnBus:(unsigned)b bufferSize:(unsigned)n format:(id)f block:(AVAudioNodeTapBlock)block {
    assert(!b && n && !f && block && !tap);
    bufferArrival = block;
    tap = YES;
}
- (void)removeTapOnBus:(unsigned)b { assert(!b && tap); tap = NO; }
- (void)prepare { assert(tap && !startedAudio); }
- (BOOL)startAndReturnError:(NSError **)error {
    assert(!error && tap && optIn && supported && mic == AVAuthorizationStatusAuthorized);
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
@property SFSpeechRecognitionTaskHint taskHint;
@end
@implementation FakeSpeech
+ (SFSpeechRecognizerAuthorizationStatus)authorizationStatus { return speech; }
+ (void)requestAuthorization:(void (^)(SFSpeechRecognizerAuthorizationStatus))block {
    assert(optIn && supported);
    ++speechPrompts;
    speechDecision = block;
}
- (BOOL)supportsOnDeviceRecognition { return supported; }
- (BOOL)available { return supported; }
- (FakeSpeech *)recognitionTaskWithRequest:(FakeSpeech *)req resultHandler:(ResultBlock)block {
    assert(req.requiresOnDeviceRecognition && req.shouldReportPartialResults && block);
    assert(speech == SFSpeechRecognizerAuthorizationStatusAuthorized);
    deliver = block;
    return [FakeSpeech new];
}
- (void)cancel {}
- (void)endAudio { assert(!startedAudio && !tap); }
- (void)appendAudioPCMBuffer:(AVAudioPCMBuffer *)buf {
    (void)buf;
    assert(startedAudio && tap && self.requiresOnDeviceRecognition);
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
static BOOL synthesizing;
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
    synthesizing = NO;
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
#define NSAlert Dialog
#define NSButton Dialog
#define AVCaptureDevice FakeMic
#define AVMediaTypeAudio @"audio"
#define SFSpeechRecognizer FakeSpeech
#define SFSpeechAudioBufferRecognitionRequest FakeSpeech
#define SFSpeechRecognitionTask FakeSpeech
#define SFSpeechRecognitionResult FakeResult
#define AVAudioEngine FakeEngine
#define AVAudioInputNode FakeEngine
#define AVAudioFormat FakeEngine
#define dispatch_async(queue, action) (action)()
#import "../mac/Voice.m"

static void say(NSString *text, BOOL final) {
    FakeResult *r = [FakeResult new];
    r.formattedString = text;
    r.isFinal = final;
    deliver(r, nil);
}
static void expect(NSString *value) {
    NSData *data = [value dataUsingEncoding:NSUTF8StringEncoding];
    assert((NSUInteger)bd_voice_length() == data.length);
    for (int32_t i = 0; i < (int32_t)data.length; ++i)
        assert(bd_voice_byte(i) == ((const uint8_t *)data.bytes)[i]);
    assert(bd_voice_byte(-1) == -1 && bd_voice_byte((int32_t)data.length) == -1);
}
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
    puts("PASS  Installed local voices only, plain text, interruption and dictation exclusion");
}

static void testConversation(void) {
    unsigned shown = dialogs, previousStarts = starts;
    // A live grant avoids the redundant app dialog, never an OS denial.
    supported = NO;
    assert(bd_voice_next() == Unsupported);
    supported = YES;
    mic = AVAuthorizationStatusDenied;
    assert(bd_voice_next() == MicDenied);
    mic = AVAuthorizationStatusAuthorized;
    speech = SFSpeechRecognizerAuthorizationStatusDenied;
    assert(bd_voice_next() == SpeechDenied);
    speech = SFSpeechRecognizerAuthorizationStatusNotDetermined;
    assert(bd_voice_next() == Pending);
    bd_voice_cancel();
    speechDecision(SFSpeechRecognizerAuthorizationStatusAuthorized);
    assert(starts == previousStarts && !startedAudio && !tap);

    speech = SFSpeechRecognizerAuthorizationStatusAuthorized;
    assert(bd_voice_next() == Pending && startedAudio && tap);
    assert(bd_voice_next() == Pending && starts == previousStarts + 1);
    assert(!bd_speak((const uint8_t *)"No",2));
    FakePCM *pcm = [FakePCM new];
    [pcm fill:0.15f];
    bufferArrival((id)pcm,(id)[NSObject new]);
    say(@"Where", NO);
    now += 640;
    bufferArrival((id)pcm,(id)[NSObject new]);
    now += 500;
    [pcm fill:0];
    bufferArrival((id)pcm,(id)[NSObject new]);
    assert(bd_voice_state() == Pending && startedAudio);
    say(@"Where is Export", NO);
    now += 649;
    assert(bd_voice_state() == Pending && startedAudio);
    ++now;
    assert(bd_voice_state() == Pending && !startedAudio && bd_voice_level() == -2);
    say(@"Where is Export?", YES);
    assert(bd_voice_state() == Ready);
    expect(@"Where is Export?");
    bd_voice_cancel();
    assert(bd_voice_next() == Pending && bd_voice_level() == -1);
    now += 5000;
    assert(bd_voice_state() == Pending && !startedAudio);
    now += 500;
    assert(bd_voice_state() == Silent);
    bd_voice_cancel();
    assert(bd_voice_next() == Pending && startedAudio);
    say(@"Next question", NO);
    now += 650;
    assert(bd_voice_state() == Pending && !startedAudio);
    now += 500;
    assert(bd_voice_state() == Ready);
    expect(@"Next question");
    bd_voice_cancel();
    assert(dialogs == shown);
    assert(bd_voice_start() == Pending && dialogs == shown + 1);
    say(@"One shot", NO);
    now += 650;
    assert(bd_voice_state() == Pending && startedAudio);
    bd_voice_cancel();
    puts("PASS  Live permission checks, audio-aware 650ms turn end, silence, restart and playback exclusion");
}

static void run(void) {
    app = [Dialog new];
    assert(bd_voice_start() == Declined);
    optIn = YES;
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
    bd_voice_finish();
    micDecision(YES);
    assert(!starts && bd_voice_state() == Declined);
    puts("PASS  Opt-in, unavailable on-device speech, denied and stale permissions");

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
    assert(appends == 3 && bd_voice_level() == 1000);
    say(@"café", NO);
    expect(@"café");
    say(@"café\n☕", NO);
    assert(bd_voice_byte(5) == -1); // previous snapshot remains stable
    expect(@"café ☕");
    now += 1999;
    assert(bd_voice_state() == Pending && startedAudio);
    ++now;
    assert(bd_voice_state() == Pending && !startedAudio && !tap);
    assert(bd_voice_level() == -2);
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
    now += 9000;
    assert(bd_voice_state() == Pending && !startedAudio);
    now += 1800;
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
        say([@(i) stringValue], NO);
        assert(bd_voice_state() == Pending);
    }
    assert(!startedAudio && !tap);
    now += 1800;
    assert(bd_voice_state() == Ready);
    expect(@"29");
    bd_voice_cancel();
    assert(bd_voice_start() == Pending);
    say(@"discard", NO);
    bd_voice_cancel();
    say(@"late", YES);
    assert(bd_voice_state() == Idle && !startedAudio && !tap);
    expect(@"");
    puts("PASS  4096-byte limit, duration cap and cancellation");
    testOutput();
    testConversation();
}
int main(void) { @autoreleasepool { run(); } }
