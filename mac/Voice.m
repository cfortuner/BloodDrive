// On-device dictation only. The main thread owns each turn and its UTF-8 draft.
// Audio goes from the input tap directly to Speech. No file or network sink.
#import "Drive.h"
#import <AVFoundation/AVFoundation.h>
#import <Speech/Speech.h>
#include <stdatomic.h>
#include <math.h>

enum {
    Idle = 0, Pending = 1, Ready = 2, Declined = -1, MicDenied = -2,
    SpeechDenied = -3, Unsupported = -4, NoInput = -5, Silent = -6,
    Failed = -7, TooLong = -8, MaxText = 4096
};
static int32_t status;
static uint64_t generation;
static SFSpeechRecognizer *recognizer;
static SFSpeechAudioBufferRecognitionRequest *request;
static SFSpeechRecognitionTask *task;
static AVAudioEngine *engine;
static AVAudioInputNode *tapped;
static void (^sealInput)(void);
static NSData *draft, *snapshot;
static NSTimer *watchdog;
static double started, changed, finishing;
static BOOL conversation;
int32_t bd_speaking(void);

// Each tap owns a distinct scalar snapshot. No audio survives the callback.
// Pack the monotonic timestamp and RMS together so a stalled input cannot
// leave the UI displaying a stale level. Zero means no valid buffer yet.
@interface BDVoiceMeter : NSObject {
@public
    _Atomic(uint64_t) sample;
    _Atomic(uint64_t) lastSignal;
}
@end
@implementation BDVoiceMeter @end
static BDVoiceMeter *meter;

static uint64_t measureVoice(AVAudioPCMBuffer *buffer) {
    // The engine's standard Float32 tap may be planar or interleaved.
    if (!buffer.frameLength || !buffer.floatChannelData) return 0;
    const AudioBufferList *list = buffer.audioBufferList;
    if (!list) return 0;
    double energy = 0;
    uint64_t count = 0;
    for (UInt32 i = 0; i < list->mNumberBuffers; ++i) {
        const AudioBuffer *channel = &list->mBuffers[i];
        const float *values = channel->mData;
        size_t n = (size_t)buffer.frameLength * channel->mNumberChannels;
        if (!values || n > channel->mDataByteSize / sizeof(float)) return 0;
        for (size_t j = 0; j < n; ++j) energy += (double)values[j] * values[j];
        count += n;
    }
    if (!count || !isfinite(energy)) return 0;
    double rms = fmin(1.0, sqrt(energy / count));
    return ((uint64_t)bd_now() << 10) | (uint64_t)(1 + lround(rms * 1000));
}

int32_t bd_voice_level(void) {
    if (status != Pending) return -1;
    if (finishing) return -2;
    if (!meter) return -1;
    uint64_t sample = atomic_load_explicit(&meter->sample, memory_order_relaxed);
    if (!sample || (uint64_t)bd_now() - (sample >> 10) > 450) return -1;
    return (int32_t)(sample & 1023) - 1;
}

// Stop and detach the microphone before waiting for a final transcription.
static void stopInput(void) {
    if (sealInput) { sealInput(); sealInput = nil; }
    meter = nil;
    [engine stop];
    [tapped removeTapOnBus:0];
    tapped = nil;
    engine = nil;
    [request endAudio];
    request = nil;
}

static int32_t endVoice(int32_t result) {
    ++generation; // Ignore late permission decisions or recognition results.
    [watchdog invalidate];
    watchdog = nil;
    stopInput();
    [task cancel];
    task = nil;
    recognizer = nil;
    if (result != Ready) draft = snapshot = nil;
    return status = result;
}

void bd_voice_cancel(void) { endVoice(Idle); }

void bd_voice_finish(void) {
    if (status != Pending || finishing) return;
    if (!task) { endVoice(Declined); return; }
    finishing = bd_now() + (conversation ? 500.0 : 1800.0);
    stopInput();
}

int32_t bd_voice_state(void) {
    if (status != Pending) return status;
    double now = bd_now();
    if (finishing) {
        if (now >= finishing) endVoice(draft.length ? Ready : Silent);
    } else if (task) {
        // A pause in recognition callbacks alone does not mean the person
        // stopped speaking. Let recent audio prolong this listening turn.
        double last = changed;
        if (conversation && meter) {
            uint64_t signal = atomic_load_explicit(&meter->lastSignal, memory_order_relaxed);
            last = fmax(last, (double)signal);
        }
        if (now - started >= 30000.0 ||
            (draft.length && now - last >= (conversation ? 650.0 : 2000.0)) ||
            (!draft.length && now - last >= (conversation ? 5000.0 : 9000.0))) bd_voice_finish();
    } else if (now - started >= 60000.0) {
        endVoice(Declined);
    }
    return status;
}

// Hold a stable snapshot for a complete Blood read, even between partials.
int32_t bd_voice_length(void) {
    snapshot = draft;
    return (int32_t)snapshot.length;
}
int32_t bd_voice_byte(int32_t i) {
    if (i < 0 || (NSUInteger)i >= snapshot.length) return -1;
    return ((const uint8_t *)snapshot.bytes)[i];
}

static BOOL current(uint64_t ticket) {
    return ticket == generation && status == Pending;
}

static void updateVoice(uint64_t ticket, NSString *text, BOOL final, BOOL error) {
    if (!current(ticket)) return;
    if (error) { endVoice(draft.length ? Failed : Silent); return; }
    if (text.length > MaxText) { endVoice(TooLong); return; }
    NSString *line = [[text componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]
                      componentsJoinedByString:@" "];
    line = [line stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSData *data = [line dataUsingEncoding:NSUTF8StringEncoding];
    if (data.length > MaxText) { endVoice(TooLong); return; }
    if (data.length && ![data isEqualToData:draft]) {
        draft = data;
        changed = bd_now();
    }
    if (final) endVoice(draft.length ? Ready : Silent);
}

static void startListening(uint64_t ticket) {
    if (!current(ticket)) return;
    if (bd_speaking()) { endVoice(Declined); return; }
    if ([AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeAudio] != AVAuthorizationStatusAuthorized) {
        endVoice(MicDenied); return;
    }
    if (SFSpeechRecognizer.authorizationStatus != SFSpeechRecognizerAuthorizationStatusAuthorized) {
        endVoice(SpeechDenied); return;
    }
    if (!recognizer.supportsOnDeviceRecognition || !recognizer.available) {
        endVoice(Unsupported); return;
    }
    request = [SFSpeechAudioBufferRecognitionRequest new];
    request.requiresOnDeviceRecognition = YES;
    if (!request.requiresOnDeviceRecognition) { endVoice(Unsupported); return; }
    request.shouldReportPartialResults = YES;
    request.taskHint = SFSpeechRecognitionTaskHintDictation;
    task = [recognizer recognitionTaskWithRequest:request resultHandler:
        ^(SFSpeechRecognitionResult *result, NSError *error) {
            NSString *line = result.bestTranscription.formattedString;
            BOOL final = result.isFinal, failed = error != nil;
            dispatch_async(dispatch_get_main_queue(), ^{
                updateVoice(ticket, line, final, failed);
            });
        }];
    if (!task) { endVoice(Failed); return; }
    // Device removal can race format negotiation. Never install a tap with
    // a stale hardware format, which can cause AVAudioEngine to raise.
    @try {
        engine = [AVAudioEngine new];
        AVAudioInputNode *node = engine.inputNode;
        AVAudioFormat *format = [node outputFormatForBus:0];
        if (!format.channelCount || !(format.sampleRate > 0)) { endVoice(NoInput); return; }
        // A tap callback can already be in flight during cancellation. Seal
        // this one request before endAudio. The audio callback never waits.
        SFSpeechAudioBufferRecognitionRequest *sink = request;
        BDVoiceMeter *reading = [BDVoiceMeter new];
        atomic_init(&reading->sample, 0);
        atomic_init(&reading->lastSignal, 0);
        __block double floorLevel = 0;
        meter = reading;
        NSLock *gate = [NSLock new];
        __block BOOL open = YES;
        sealInput = ^{ [gate lock]; open = NO; [gate unlock]; };
        [node installTapOnBus:0 bufferSize:1024 format:nil
            block:^(AVAudioPCMBuffer *buffer, AVAudioTime *when) {
                (void)when;
                if (![gate tryLock]) return;
                if (open) {
                    uint64_t sample = measureVoice(buffer);
                    atomic_store_explicit(&reading->sample, sample, memory_order_relaxed);
                    if (sample) {
                        // Estimate low background levels gradually. The tap's
                        // gate serializes this state across audio callbacks.
                        double level = (double)((sample & 1023) - 1);
                        if (level >= fmax(8, floorLevel * 2.5))
                            atomic_store_explicit(&reading->lastSignal, sample >> 10, memory_order_relaxed);
                        floorLevel += (level - floorLevel) * (level < floorLevel ? 0.35 : 0.015);
                    }
                    [sink appendAudioPCMBuffer:buffer];
                }
                [gate unlock];
            }];
        tapped = node;
        [engine prepare];
        if (![engine startAndReturnError:NULL]) { endVoice(NoInput); return; }
    } @catch (NSException *exception) {
        (void)exception;
        endVoice(NoInput); return;
    }
    started = changed = bd_now();
}

static void microphone(uint64_t ticket) {
    if (!current(ticket)) return;
    if ([AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeAudio] == AVAuthorizationStatusNotDetermined) {
        [AVCaptureDevice requestAccessForMediaType:AVMediaTypeAudio completionHandler:^(BOOL granted) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (!current(ticket)) return;
                if (granted) startListening(ticket); else endVoice(MicDenied);
            });
        }];
    } else startListening(ticket);
}

static BOOL consent(void) {
    if (!NSApp || NSApp.modalWindow) return NO;
    NSAlert *alert = [NSAlert new];
    alert.messageText = @"Dictate a question on this Mac?";
    alert.informativeText = @"BloodDrive uses on-device speech recognition and the microphone for up to 30 seconds. "
        "Audio stays on this Mac. Review the text before sending. macOS may ask for Speech Recognition and Microphone access.";
    NSButton *cancel = [alert addButtonWithTitle:@"Cancel"];
    [alert addButtonWithTitle:@"Start Dictation"].keyEquivalent = @"";
    cancel.keyEquivalent = @"\033";
    alert.window.defaultButtonCell = cancel.cell;
    alert.window.level = NSStatusWindowLevel + 4;
    [NSApp activate];
    NSModalResponse decision = [alert runModal];
    [alert.window orderOut:nil];
    return decision == NSAlertSecondButtonReturn;
}

// The Blood session controls the opt-in. Only use an installed Apple system
// voice. A custom speech provider could otherwise receive the response text.
static AVSpeechSynthesizer *speaker;
static AVSpeechUtterance *queued;

@interface BDVoicePlayback : NSObject <AVSpeechSynthesizerDelegate>
@end
@implementation BDVoicePlayback
- (void)speechSynthesizer:(AVSpeechSynthesizer *)sender didFinishSpeechUtterance:(AVSpeechUtterance *)line {
    (void)sender;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (queued == line) queued = nil;
    });
}
- (void)speechSynthesizer:(AVSpeechSynthesizer *)sender didCancelSpeechUtterance:(AVSpeechUtterance *)line {
    [self speechSynthesizer:sender didFinishSpeechUtterance:line];
}
@end
static BDVoicePlayback *playback;

int32_t bd_speaking(void) {
    // The synthesizer may take time to start. Keep the mic gated from enqueue
    // until the matching callback, including an asynchronous cancellation.
    return queued != nil || [speaker isSpeaking];
}

static AVSpeechSynthesisVoice *installedVoice(void) {
    NSString *preferred = [AVSpeechSynthesisVoice currentLanguageCode].lowercaseString;
    NSString *language = [preferred componentsSeparatedByString:@"-"].firstObject;
    if (!language.length) return nil;
    AVSpeechSynthesisVoice *fallback = nil;
    for (AVSpeechSynthesisVoice *v in [AVSpeechSynthesisVoice speechVoices]) {
        if (v.voiceTraits != AVSpeechSynthesisVoiceTraitNone) continue;
        NSString *identifier = v.identifier;
        if (![identifier hasPrefix:@"com.apple.voice.compact."] &&
            ![identifier hasPrefix:@"com.apple.voice.enhanced."] &&
            ![identifier hasPrefix:@"com.apple.voice.premium."] &&
            ![identifier hasPrefix:@"com.apple.speech.synthesis.voice."] &&
            !([identifier hasPrefix:@"com.apple.ttsbundle."] && [identifier hasSuffix:@"-compact"])) continue;
        NSString *tag = v.language.lowercaseString;
        if (![[tag componentsSeparatedByString:@"-"].firstObject isEqualToString:language]) continue;
        // Lookup by identifier returns nil for a voice that needs a download.
        AVSpeechSynthesisVoice *local = [AVSpeechSynthesisVoice voiceWithIdentifier:identifier];
        if (!local || ![local.identifier isEqualToString:identifier] || local.voiceTraits) continue;
        if ([tag isEqualToString:preferred]) return local;
        if (!fallback) fallback = local;
    }
    return fallback;
}

void bd_silence(void) {
    queued = nil;
    [speaker stopSpeakingAtBoundary:AVSpeechBoundaryImmediate];
}

int32_t bd_speak(const uint8_t *p, uint64_t n) {
    @autoreleasepool {
        if (!NSThread.isMainThread || status == Pending || !p || !n || n > MaxText) return 0;
        NSString *text = [[NSString alloc] initWithBytes:p length:n encoding:NSUTF8StringEncoding];
        text = [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (!text.length) return 0;
        AVSpeechSynthesisVoice *local = installedVoice();
        if (!local) return 0;
        // Plain text keeps model output from selecting a different voice via SSML.
        AVSpeechUtterance *line = [[AVSpeechUtterance alloc] initWithString:text];
        line.prefersAssistiveTechnologySettings = NO;
        line.voice = local;
        if (!line.voice) return 0;
        bd_silence();
        if (!speaker) speaker = [AVSpeechSynthesizer new];
        if (!speaker) return 0;
        if (!playback) playback = [BDVoicePlayback new];
        speaker.delegate = playback;
        queued = line;
        [speaker speakUtterance:line];
        return 1;
    }
}

static int32_t beginVoice(BOOL live) {
    @autoreleasepool {
        if (!NSThread.isMainThread || !NSApp || NSApp.modalWindow) return Declined;
        if (status == Pending) return conversation == live ? Pending : Declined;
        if (live && bd_speaking()) return Idle;
        if (!live) bd_silence();
        bd_voice_cancel();
        uint64_t ticket = generation;
        if (!live && (!consent() || ticket != generation)) return endVoice(Declined);
        conversation = live;
        recognizer = [SFSpeechRecognizer new];
        if (!recognizer.supportsOnDeviceRecognition) return endVoice(Unsupported);
        AVAuthorizationStatus mic = [AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeAudio];
        if (mic != AVAuthorizationStatusAuthorized && mic != AVAuthorizationStatusNotDetermined)
            return endVoice(MicDenied);
        status = Pending;
        started = bd_now();
        finishing = 0;
        watchdog = [NSTimer timerWithTimeInterval:0.2 repeats:YES block:^(NSTimer *timer) {
            (void)timer;
            if (current(ticket)) bd_voice_state();
        }];
        [NSRunLoop.mainRunLoop addTimer:watchdog forMode:NSRunLoopCommonModes];
        SFSpeechRecognizerAuthorizationStatus auth = SFSpeechRecognizer.authorizationStatus;
        if (auth == SFSpeechRecognizerAuthorizationStatusNotDetermined) {
            [SFSpeechRecognizer requestAuthorization:^(SFSpeechRecognizerAuthorizationStatus result) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (!current(ticket)) return;
                    if (result == SFSpeechRecognizerAuthorizationStatusAuthorized) microphone(ticket);
                    else endVoice(SpeechDenied);
                });
            }];
        } else if (auth == SFSpeechRecognizerAuthorizationStatusAuthorized) microphone(ticket);
        else endVoice(SpeechDenied);
        return status;
    }
}

int32_t bd_voice_start(void) { return beginVoice(NO); }

// Called only while Blood holds an explicit, time-limited conversation grant.
// Each turn still rechecks on-device support and both OS permissions.
int32_t bd_voice_next(void) { return beginVoice(YES); }
