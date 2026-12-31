// One local microphone tap for the whole session. A pause rolls over the
// on-device Speech request, not the engine. Audio never goes to a file or
// network sink. Only the main thread owns the UTF-8 utterance and task.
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
static BOOL (^routeInput)(SFSpeechAudioBufferRecognitionRequest *, BOOL);
static NSData *draft, *snapshot;
static NSTimer *watchdog;
static double started, changed, tapStarted, finishing, resumeBy, captureDeadline, playbackDeadline;
static double quietAt;
static const double pauseMS = 650.0;
static BOOL continuous;
int32_t bd_speaking(void);
static void startListening(uint64_t ticket);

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
    if (finishing && !continuous) return -2;
    if (!meter) return -1;
    uint64_t sample = atomic_load_explicit(&meter->sample, memory_order_acquire);
    if (!sample || (uint64_t)bd_now() - (sample >> 10) > 450) return -1;
    return (int32_t)(sample & 1023) - 1;
}

// Blood can hold pending work before the first partial transcript arrives.
// Unlike the visual meter, a single quiet buffer cannot clear speech onset.
int32_t bd_voice_signal(void) {
    if (!meter) return 0;
    uint64_t signal = atomic_load_explicit(&meter->lastSignal, memory_order_relaxed);
    if (!signal) return bd_now() < quietAt;
    // A short correction can fit entirely inside the previous finalization
    // wait. Hold until its recognizer starts, then allow a first partial.
    if (continuous && (finishing || resumeBy)) return 1;
    return bd_now() - fmax((double)(signal - 1), started) < pauseMS;
}

static void stopInput(void) {
    if (routeInput) { routeInput(nil, NO); routeInput = nil; }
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
    continuous = NO;
    finishing = resumeBy = captureDeadline = playbackDeadline = quietAt = 0;
    if (result != Ready) draft = snapshot = nil;
    return status = result;
}

void bd_voice_cancel(void) { endVoice(Idle); }

static SFSpeechAudioBufferRecognitionRequest *localRequest(void) {
    SFSpeechAudioBufferRecognitionRequest *next = [SFSpeechAudioBufferRecognitionRequest new];
    next.requiresOnDeviceRecognition = YES;
    if (!next.requiresOnDeviceRecognition) return nil;
    next.shouldReportPartialResults = YES;
    next.taskHint = SFSpeechRecognitionTaskHintDictation;
    return next;
}

// Start collecting the next utterance *before* asking for the previous
// final. Only one recognition task runs at a time. Speech owns the buffers
// during this short handoff, bounded by finishing and resumeBy.
static BOOL rollover(BOOL requireQuiet) {
    SFSpeechAudioBufferRecognitionRequest *next = localRequest();
    if (!next || !routeInput) { endVoice(Unsupported); return NO; }
    if (!routeInput(next, requireQuiet)) return NO;
    [request endAudio];
    request = next;
    return YES;
}

static void completeVoice(int32_t result) {
    if (!continuous) { endVoice(result); return; }
    if (!finishing && !rollover(NO)) return;
    ++generation; // No further callbacks from the completed utterance.
    [task cancel];
    task = nil;
    if (result != Ready) draft = snapshot = nil;
    finishing = 0;
    resumeBy = bd_now() + 1200.0;
    status = result;
}

static int32_t resumeVoice(void) {
    double now = bd_now();
    if (now >= resumeBy || now >= captureDeadline) return endVoice(Declined);
    resumeBy = 0;
    status = Pending;
    draft = snapshot = nil;
    startListening(generation); // Recheck both grants at every handoff.
    return status;
}

static void finishVoice(BOOL requireQuiet) {
    if (status != Pending || finishing) return;
    if (!task) { endVoice(Declined); return; }
    if (continuous && !rollover(requireQuiet)) return;
    finishing = bd_now() + (continuous ? 1500.0 : 500.0);
    if (!continuous) stopInput();
}

void bd_voice_finish(void) { finishVoice(NO); }

int32_t bd_voice_state(void) {
    double now = bd_now();
    // A native approval dialog can keep Blood out of its poll loop.
    // Enforce the session cutoff here too. Quiet turns may advance while
    // modal, but recognized speech always interrupts the dialog first.
    if (continuous && now >= captureDeadline) return endVoice(Declined);
    if (continuous && NSApp.modalWindow && (status == Ready || bd_voice_signal()))
        [NSApp abortModal];
    if (status != Pending) {
        if (continuous && status == Silent && NSApp.modalWindow) return resumeVoice();
        if (resumeBy && now >= resumeBy) return endVoice(Declined);
        return status;
    }
    if (playbackDeadline) {
        if (now >= playbackDeadline) return endVoice(Declined);
        if (!bd_speaking()) {
            playbackDeadline = 0;
            startListening(generation);
        }
        return status;
    }
    if (continuous && meter && now - tapStarted >= 2000.0) {
        uint64_t sample = atomic_load_explicit(&meter->sample, memory_order_relaxed);
        if (!sample || now - (sample >> 10) >= 2000.0) return endVoice(NoInput);
    }
    if (finishing) {
        if (now >= finishing) {
            // An incomplete transcript must never become an executable goal.
            if (draft.length) endVoice(Failed);
            else completeVoice(Silent);
        }
    } else if (task) {
        BOOL quiet = !bd_voice_signal();
        if (draft.length && quiet && now - changed >= pauseMS) finishVoice(YES);
        else if (now - started >= 30000.0 && (draft.length || !quiet)) endVoice(TooLong);
        else if (!draft.length && quiet && now - started >= (continuous ? 15000.0 : 5000.0)) finishVoice(YES);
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
    if (ticket != generation || status != Pending) return NO;
    // A queued permission or Speech callback can run ahead of the watchdog.
    double now = bd_now();
    if ((continuous && now >= captureDeadline) || (!task && now - started >= 60000.0)) {
        endVoice(Declined);
        return NO;
    }
    return YES;
}

static void updateVoice(uint64_t ticket, NSString *text, BOOL final, BOOL error) {
    if (!current(ticket)) return;
    // The final callback can be queued ahead of the timer that would
    // have discarded this incomplete utterance.
    double now = bd_now();
    if (finishing && now >= finishing) { bd_voice_state(); return; }
    if (!finishing && now - started >= 30000.0 && (text.length || draft.length)) {
        endVoice(TooLong);
        return;
    }
    if (error) {
        if (draft.length || (!finishing && now - started < 500.0)) endVoice(Failed);
        else completeVoice(Silent);
        return;
    }
    if (text.length > MaxText) { endVoice(TooLong); return; }
    NSString *line = [[text componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]
                      componentsJoinedByString:@" "];
    line = [line stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSData *data = [line dataUsingEncoding:NSUTF8StringEncoding];
    if (data.length > MaxText) { endVoice(TooLong); return; }
    if (data.length && ![data isEqualToData:draft]) {
        draft = data;
        changed = bd_now();
        // Consent alerts pump AppKit while the Blood loop is waiting. Let
        // an interruption return a denial before handling the new request.
        if (continuous && NSApp.modalWindow) [NSApp abortModal];
    }
    if (final) completeVoice(data.length ? Ready : Silent);
}

static void startListening(uint64_t ticket) {
    if (!current(ticket)) return;
    if (bd_speaking()) {
        // A synthesizer can still be releasing its device after an
        // immediate stop. Stay pending with no tap until it is quiet.
        if (continuous && !meter) playbackDeadline = bd_now() + 1200.0;
        else endVoice(Declined);
        return;
    }
    if ([AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeAudio] != AVAuthorizationStatusAuthorized) {
        endVoice(MicDenied); return;
    }
    if (SFSpeechRecognizer.authorizationStatus != SFSpeechRecognizerAuthorizationStatusAuthorized) {
        endVoice(SpeechDenied); return;
    }
    if (!recognizer.supportsOnDeviceRecognition || !recognizer.available) {
        endVoice(Unsupported); return;
    }
    if (!request) request = localRequest();
    if (!request) { endVoice(Unsupported); return; }
    SFSpeechRecognitionTask *created = [recognizer recognitionTaskWithRequest:request resultHandler:
        ^(SFSpeechRecognitionResult *result, NSError *error) {
            NSString *line = result.bestTranscription.formattedString;
            BOOL final = result.isFinal, failed = error != nil;
            dispatch_async(dispatch_get_main_queue(), ^{
                updateVoice(ticket, line, final, failed);
            });
        }];
    // A Stop or deadline during setup must not restore a stale task.
    if (!current(ticket)) { [created cancel]; return; }
    if (!created) { endVoice(Failed); return; }
    task = created;
    if (meter) { started = changed = bd_now(); return; }
    // Device removal can race format negotiation. Never install a tap with
    // a stale hardware format, which can cause AVAudioEngine to raise.
    @try {
        engine = [AVAudioEngine new];
        AVAudioInputNode *node = engine.inputNode;
        AVAudioFormat *format = [node outputFormatForBus:0];
        if (!format.channelCount || !(format.sampleRate > 0)) { endVoice(NoInput); return; }
        // Swap the sink under the same gate used to append. Old tap
        // callbacks cannot revive a cancelled request or reach a new tap.
        // The audio callback never waits for the main thread.
        __block SFSpeechAudioBufferRecognitionRequest *sink = request;
        BDVoiceMeter *reading = [BDVoiceMeter new];
        atomic_init(&reading->sample, 0);
        atomic_init(&reading->lastSignal, 0);
        __block double floorLevel = 0;
        meter = reading;
        NSLock *gate = [NSLock new];
        routeInput = ^BOOL(SFSpeechAudioBufferRecognitionRequest *next, BOOL requireQuiet) {
            [gate lock];
            // The first buffer of a correction may have arrived while the
            // main thread was constructing the next request. Keep recording
            // it into this one instead of splitting the phrase.
            if (requireQuiet && bd_voice_signal()) { [gate unlock]; return NO; }
            sink = next;
            // Speech may issue an unsolicited final before a full pause.
            // Don't clear the outstanding quiet interval on a sink swap.
            uint64_t signal = atomic_exchange_explicit(&reading->lastSignal, 0, memory_order_relaxed);
            if (signal) quietAt = (double)(signal - 1) + pauseMS;
            [gate unlock];
            return YES;
        };
        [node installTapOnBus:0 bufferSize:512 format:nil
            block:^(AVAudioPCMBuffer *buffer, AVAudioTime *when) {
                (void)when;
                if (![gate tryLock]) return;
                if (sink) {
                    uint64_t sample = measureVoice(buffer);
                    if (sample) {
                        // Estimate low background levels gradually. The tap's
                        // gate serializes this state across audio callbacks.
                        double level = (double)((sample & 1023) - 1);
                        if (level >= fmax(8, floorLevel * 2.5))
                            atomic_store_explicit(&reading->lastSignal, (sample >> 10) + 1, memory_order_relaxed);
                        floorLevel += (level - floorLevel) * (level < floorLevel ? 0.35 : 0.04);
                    }
                    // Publish a live first buffer only after its onset flag.
                    atomic_store_explicit(&reading->sample, sample, memory_order_release);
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
    tapStarted = started = changed = bd_now();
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
        if (!NSThread.isMainThread || status == Pending || meter || !p || !n || n > MaxText) return 0;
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

static int32_t beginVoice(BOOL next) {
    @autoreleasepool {
        if (!NSThread.isMainThread || !NSApp || NSApp.modalWindow) return Declined;
        if (status == Pending) return Pending;
        if (next && continuous && resumeBy) return resumeVoice();
        if (next && bd_speaking()) return Idle;
        if (!next) bd_silence();
        bd_voice_cancel();
        uint64_t ticket = generation;
        // A mic click arms continuous capture. A standalone voice_next()
        // from the optional read-aloud path still pauses between turns.
        continuous = !next;
        recognizer = [SFSpeechRecognizer new];
        if (!recognizer.supportsOnDeviceRecognition) return endVoice(Unsupported);
        AVAuthorizationStatus mic = [AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeAudio];
        if (mic != AVAuthorizationStatusAuthorized && mic != AVAuthorizationStatusNotDetermined)
            return endVoice(MicDenied);
        status = Pending;
        started = bd_now();
        if (continuous) captureDeadline = started + 600000.0;
        finishing = 0;
        // A native approval pumps timers but blocks the Blood poll loop.
        watchdog = [NSTimer timerWithTimeInterval:0.05 repeats:YES block:^(NSTimer *timer) {
            if (timer == watchdog) bd_voice_state();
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

// Blood consumes a final or silence before advancing the active listener.
int32_t bd_voice_next(void) { return beginVoice(YES); }
