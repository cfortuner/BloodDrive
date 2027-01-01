// One listener contract for on-device Speech and approved streaming
// transcription. Only a mic click selects a source. The local tap copies
// into a bounded ring, with recognition and metering on the main thread.
#import "Drive.h"
#import "Connections.h"
#import "RealtimeAudio.h"
#import "VoiceStream.h"
#import <AVFoundation/AVFoundation.h>
#import <Speech/Speech.h>
#include <stdatomic.h>
#include <math.h>
#include <string.h>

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
__weak id BDMicrophoneOwner;
static NSObject *localLease;
static NSData *draft, *snapshot;
static NSTimer *watchdog;
static double started, changed, tapStarted, finishing, resumeBy, captureDeadline, playbackDeadline;
static double quietAt;
static const double pauseMS = 650.0;
static BOOL streaming, heardDraft;
static int32_t sourceEpoch;
static int32_t readLength, readCount;
static uint64_t textRevision, readRevision, gateRevision;
static double readAt, gateUntil;
int32_t bd_speaking(void);
static void startListening(uint64_t ticket);

static void revokeGate(void) {
    readRevision = gateRevision = 0;
    readLength = readCount = 0;
    readAt = gateUntil = 0;
}

// Each tap owns its queue. A typed submission changes epoch even without
// a transcript. Old audio already in flight cannot reach a new request.
enum { VoiceSlots = 8, MaxTapFrames = 16384 };
@interface BDVoiceMeter : NSObject {
@public
    atomic_bool active, failed;
    _Atomic(uint64_t) written, consumed, epoch;
    AVAudioPCMBuffer *buffers[VoiceSlots];
    uint64_t epochs[VoiceSlots];
    double stamps[VoiceSlots], deadline, floorLevel;
    uint64_t sample, lastSignal;
    BOOL rotating, interrupted;
}
@end
@implementation BDVoiceMeter @end
static BDVoiceMeter *meter;

// A single writer publishes each complete buffer with its acquisition time.
// Never wait for Speech, a modal dialog or a lock on this audio callback.
static void queueVoice(BDVoiceMeter *__unsafe_unretained q, AVAudioPCMBuffer *buffer) {
    if (!q->active || q->failed || !buffer.frameLength) return;
    uint64_t epoch = q->epoch, write = q->written;
    double now = bd_now();
    if (now >= q->deadline || write - q->consumed >= VoiceSlots ||
        buffer.frameLength > MaxTapFrames) { q->failed = true; return; }
    size_t slot = write % VoiceSlots;
    AVAudioPCMBuffer *dest = q->buffers[slot];
    dest.frameLength = buffer.frameLength;
    const AudioBufferList *src = buffer.audioBufferList;
    AudioBufferList *out = dest.mutableAudioBufferList;
    if (!src || !out || !src->mNumberBuffers || src->mNumberBuffers != out->mNumberBuffers) {
        q->failed = true;
        return;
    }
    for (UInt32 i = 0; i < src->mNumberBuffers; ++i) {
        AudioBuffer a = src->mBuffers[i], b = out->mBuffers[i];
        if (!a.mData || !b.mData || a.mNumberChannels != b.mNumberChannels ||
            a.mDataByteSize < b.mDataByteSize) { q->failed = true; return; }
        memcpy(b.mData, a.mData, b.mDataByteSize);
    }
    q->epochs[slot] = epoch;
    q->stamps[slot] = now;
    q->written = write + 1;
}

static uint64_t measureVoice(AVAudioPCMBuffer *buffer, double stamp) {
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
    return ((uint64_t)stamp << 10) | (uint64_t)(1 + lround(rms * 1000));
}

static void discardSamples(AVAudioPCMBuffer *packet) {
    AudioBufferList *audio = packet.mutableAudioBufferList;
    for (UInt32 i = 0; audio && i < audio->mNumberBuffers; ++i) {
        AudioBuffer b = audio->mBuffers[i];
        if (b.mData && b.mDataByteSize) memset_s(b.mData, b.mDataByteSize, 0, b.mDataByteSize);
    }
}

static void drainVoice(void) {
    BDVoiceMeter *q = meter;
    if (!q || !q->active || q->failed || q->rotating) return;
    uint64_t end = q->written;
    if (q->consumed == end) return;
    if (!engine.running ||
        [AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeAudio] != AVAuthorizationStatusAuthorized ||
        SFSpeechRecognizer.authorizationStatus != SFSpeechRecognizerAuthorizationStatusAuthorized) {
        q->failed = true;
        return;
    }
    while (meter == q && q->consumed < end) {
        size_t slot = q->consumed % VoiceSlots;
        double now = bd_now(), stamp = q->stamps[slot];
        if (now >= q->deadline || now < stamp || now - stamp > 500.0) {
            q->failed = true;
            return;
        }
        BOOL fresh = q->epochs[slot] == q->epoch;
        AVAudioPCMBuffer *packet = q->buffers[slot];
        AVAudioPCMBuffer *pcm = fresh ? [packet copy] : nil;
        discardSamples(packet);
        ++q->consumed;
        if (!fresh) continue;
        uint64_t sample = measureVoice(pcm,stamp);
        if (!sample) { q->failed = true; return; }
        double level = (double)((sample & 1023) - 1);
        if (level >= fmax(8, q->floorLevel * 2.5)) {
            // A new onset can precede both the next partial and the timer
            // which would normally have closed the previous utterance.
            double last = q->lastSignal ? (double)(q->lastSignal - 1) : changed;
            if (draft.length && stamp - last >= pauseMS) {
                q->interrupted = YES;
                revokeGate();
            }
            q->lastSignal = (sample >> 10) + 1;
        }
        q->floorLevel += (level - q->floorLevel) * (level < q->floorLevel ? 0.35 : 0.04);
        q->sample = sample;
        [request appendAudioPCMBuffer:pcm];
    }
}

int32_t bd_voice_level(void) {
    if (streaming) return bd_voice_stream_level();
    if (status != Pending) return -1;
    drainVoice();
    if (!meter || meter->failed) return -1;
    uint64_t sample = meter->sample;
    if (!sample || (uint64_t)bd_now() - (sample >> 10) > 450) return -1;
    return (int32_t)(sample & 1023) - 1;
}

// Blood can hold pending work before the first partial transcript arrives.
// Unlike the visual meter, a single quiet buffer cannot clear speech onset.
int32_t bd_voice_signal(void) {
    if (streaming) return bd_voice_stream_signal();
    drainVoice();
    if (!meter) return 0;
    if (meter->failed || meter->rotating) return 1;
    uint64_t signal = meter->lastSignal;
    if (!signal) return bd_now() < quietAt;
    // A short correction can fit entirely inside the previous finalization
    // wait. Hold until its recognizer starts, then allow a first partial.
    if (finishing || resumeBy) return 1;
    return bd_now() - fmax((double)(signal - 1), started) < pauseMS;
}

static void stopInput(void) {
    if (meter) meter->active = false;
    [engine stop];
    [tapped removeTapOnBus:0];
    tapped = nil;
    engine = nil;
    if (meter) {
        for (int i = 0; i < VoiceSlots; ++i) discardSamples(meter->buffers[i]);
        meter = nil;
    }
    if (BDMicrophoneOwner == localLease) BDMicrophoneOwner = nil;
    localLease = nil;
    [request endAudio];
    request = nil;
}

static int32_t endVoice(int32_t result) {
    revokeGate();
    ++generation; // Ignore late permission decisions or recognition results.
    if (streaming) {
        streaming = NO;
        bd_voice_stream_cancel();
    }
    [watchdog invalidate];
    watchdog = nil;
    stopInput();
    [task cancel];
    task = nil;
    recognizer = nil;
    finishing = resumeBy = captureDeadline = playbackDeadline = quietAt = 0;
    heardDraft = NO;
    draft = snapshot = nil;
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
    revokeGate();
    uint64_t ticket = generation;
    SFSpeechAudioBufferRecognitionRequest *next = localRequest();
    if (generation != ticket) return NO;
    if (!next || !meter) { endVoice(Unsupported); return NO; }
    // Only drain into the old request when confirming a quiet boundary.
    // A spontaneous final already closed that sink. Queued audio belongs
    // to the new recognizer, including a correction during its creation.
    if (requireQuiet && bd_voice_signal()) return NO;
    if (generation != ticket) return NO;
    if (meter->failed) { endVoice(NoInput); return NO; }
    // A spontaneous final cannot erase an outstanding quiet interval.
    if (meter->lastSignal) quietAt = (double)(meter->lastSignal - 1) + pauseMS;
    meter->lastSignal = 0;
    meter->interrupted = NO;
    [request endAudio];
    request = next;
    return YES;
}

static void completeVoice(int32_t result) {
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
    heardDraft = NO;
    draft = snapshot = nil;
    startListening(generation); // Recheck both grants at every handoff.
    return status;
}

static void finishVoice(void) {
    if (status != Pending || finishing) return;
    if (!task) { endVoice(Declined); return; }
    if (!rollover(YES)) return;
    finishing = bd_now() + 1500.0;
}

int32_t bd_voice_state(void) {
    if (!streaming && !localLease) return status;
    if (sourceEpoch != bd_provider_epoch()) return endVoice(Declined);
    if (streaming) return bd_voice_stream_state();
    double now = bd_now();
    // A native approval dialog can keep Blood out of its poll loop.
    // Enforce the session cutoff here too. Quiet turns may advance while
    // modal, but recognized speech always interrupts the dialog first.
    if (now >= captureDeadline) return endVoice(Declined);
    if (meter) {
        if ([AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeAudio] != AVAuthorizationStatusAuthorized)
            return endVoice(MicDenied);
        if (SFSpeechRecognizer.authorizationStatus != SFSpeechRecognizerAuthorizationStatusAuthorized)
            return endVoice(SpeechDenied);
        drainVoice();
        if (meter && (meter->failed || !engine.running)) return endVoice(NoInput);
    }
    if (NSApp.modalWindow && (status == Ready || bd_voice_signal()))
        [NSApp abortModal];
    if (status != Pending) {
        if (status == Silent && NSApp.modalWindow) return resumeVoice();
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
    if (meter && now - tapStarted >= 2000.0) {
        uint64_t sample = meter->sample;
        if (!sample || now - (sample >> 10) >= 2000.0) return endVoice(NoInput);
    }
    if (finishing) {
        if (now >= finishing) {
            // An incomplete transcript must never become an executable goal.
            if (heardDraft) endVoice(Failed);
            else completeVoice(Silent);
        }
    } else if (task) {
        BOOL quiet = !bd_voice_signal();
        if (heardDraft && quiet && now - changed >= pauseMS) finishVoice();
        else if (now - started >= 30000.0 && (heardDraft || !quiet)) endVoice(TooLong);
        else if (!heardDraft && quiet && now - started >= 15000.0) finishVoice();
    } else if (now - started >= 60000.0) {
        endVoice(Declined);
    }
    return status;
}

// Hold a stable snapshot for a complete Blood read, even between partials.
int32_t bd_voice_length(void) {
    if (streaming) {
        // Refresh the live meter before acquiring the immutable snapshot.
        // A local Stop discovered during that refresh must still be read.
        readRevision = bd_voice_stream_revision();
        readLength = bd_voice_stream_length();
    } else {
        snapshot = draft;
        readRevision = textRevision;
        readLength = (int32_t)snapshot.length;
    }
    if (readLength < 1 || readLength > MaxText) readRevision = 0;
    readCount = 0;
    readAt = bd_now();
    return readLength;
}
int32_t bd_voice_byte(int32_t i) {
    int32_t byte = -1;
    if (streaming) byte = bd_voice_stream_byte(i);
    else if (i >= 0 && (NSUInteger)i < snapshot.length) byte = ((const uint8_t *)snapshot.bytes)[i];
    if (byte >= 0 && i == readCount && readCount < readLength) ++readCount;
    return byte;
}

// Capture must still be healthy at the posting boundary, even if Speech or
// the provider has not delivered another callback since the previous poll.
static BOOL liveInput(void) {
    if (sourceEpoch != bd_provider_epoch() || bd_voice_level() < 0) return NO;
    if (streaming) return bd_voice_stream_state() == Pending;
    return status == Pending && localLease && task && !finishing && !resumeBy &&
        bd_now() < captureDeadline && meter && meter->active && !meter->failed &&
        !meter->rotating && engine.running &&
        [AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeAudio] == AVAuthorizationStatusAuthorized &&
        SFSpeechRecognizer.authorizationStatus == SFSpeechRecognizerAuthorizationStatusAuthorized;
}

// Blood recognizes an explicit app clause and rechecks it on each poll.
// Its permission is tied to the exact UTF-8 snapshot it read. Never use a
// stability timer alone as evidence, even when the text changes back.
int32_t bd_voice_gate(int32_t mode) {
    if (mode == 2 && !gateRevision) return 0;
    if ((mode == 1 || mode == 2) && liveInput()) {
        uint64_t revision = streaming ? bd_voice_stream_revision() :
            (draft.length && !meter->interrupted && bd_now() - changed < 1500.0 ? textRevision : 0);
        double now = bd_now();
        if (mode == 1 && revision && revision == readRevision && readCount == readLength &&
            now >= readAt && now - readAt < 250.0) {
            gateRevision = revision;
            gateUntil = readAt + 250.0;
            return 1;
        }
        if (mode == 2 && revision && revision == gateRevision && now < gateUntil) return 1;
    }
    revokeGate();
    return 0;
}

int32_t bd_voice_input_blocked(int32_t dock) {
    if (!streaming && status == Idle) return 0;
    if (dock == 1 && gateRevision) return !bd_voice_gate(2);
    if (!liveInput()) { revokeGate(); return 1; }
    // A quiet meter alone cannot release a pending transcript. The stream
    // holds its signal through finalization. Local Speech can temporarily
    // withdraw the text during a correction, so hold until a final arrives.
    if (bd_voice_signal()) return 1;
    return streaming ? bd_voice_stream_state() != Pending : heardDraft;
}

static BOOL current(uint64_t ticket) {
    if (ticket != generation || status != Pending) return NO;
    // A queued permission or Speech callback can run ahead of the watchdog.
    double now = bd_now();
    if (sourceEpoch != bd_provider_epoch() || now >= captureDeadline || (!task && now - started >= 60000.0)) {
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
    if (!finishing && now - started >= 30000.0 && (text.length || heardDraft)) {
        endVoice(TooLong);
        return;
    }
    if (error) {
        if (heardDraft || (!finishing && now - started < 500.0)) endVoice(Failed);
        else completeVoice(Silent);
        return;
    }
    if (text.length > MaxText) { endVoice(TooLong); return; }
    NSString *line = [[text componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]
                      componentsJoinedByString:@" "];
    line = [line stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSData *data = [line dataUsingEncoding:NSUTF8StringEncoding];
    if (data.length > MaxText) { endVoice(TooLong); return; }
    if (!data && text.length) { endVoice(Failed); return; }
    if ((data.length || draft.length) && ![data isEqualToData:draft]) {
        revokeGate();
        ++textRevision;
        if (meter) meter->interrupted = NO;
        if (data.length) heardDraft = YES;
        draft = data;
        changed = bd_now();
        // Consent alerts pump AppKit while the Blood loop is waiting. Let
        // an interruption return a denial before handling the new request.
        if (NSApp.modalWindow) [NSApp abortModal];
    }
    if (final) completeVoice(data.length ? Ready : Silent);
}

static void startListening(uint64_t ticket) {
    if (!current(ticket)) return;
    if (bd_speaking()) {
        // A synthesizer can still be releasing its device after an
        // immediate stop. Stay pending with no tap until it is quiet.
        if (!meter) playbackDeadline = bd_now() + 1200.0;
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
        if (!format.channelCount || format.channelCount > 8 || !(format.sampleRate > 0) ||
            format.commonFormat != AVAudioPCMFormatFloat32) { endVoice(NoInput); return; }
        BDVoiceMeter *reading = [BDVoiceMeter new];
        reading->deadline = captureDeadline;
        for (int i = 0; i < VoiceSlots; ++i) {
            reading->buffers[i] = [[AVAudioPCMBuffer alloc] initWithPCMFormat:format frameCapacity:MaxTapFrames];
            if (!reading->buffers[i]) { endVoice(NoInput); return; }
        }
        meter = reading;
        reading->active = true;
        [node installTapOnBus:0 bufferSize:512 format:nil
            block:^(AVAudioPCMBuffer *buffer, AVAudioTime *when) {
                (void)when;
                queueVoice(reading,buffer);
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
        if (!NSThread.isMainThread || streaming || status == Pending || BDMicrophoneOwner || !p || !n || n > MaxText) return 0;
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

static int32_t beginLocalVoice(void) {
    @autoreleasepool {
        localLease = [NSObject new];
        BDMicrophoneOwner = localLease;
        uint64_t ticket = generation;
        recognizer = [SFSpeechRecognizer new];
        if (!recognizer.supportsOnDeviceRecognition) return endVoice(Unsupported);
        AVAuthorizationStatus mic = [AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeAudio];
        if (mic != AVAuthorizationStatusAuthorized && mic != AVAuthorizationStatusNotDetermined)
            return endVoice(MicDenied);
        status = Pending;
        started = bd_now();
        captureDeadline = started + 600000.0;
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

int32_t bd_voice_start(void) {
    if (!NSThread.isMainThread || !NSApp || NSApp.modalWindow) return Declined;
    if (streaming || status == Pending) return bd_voice_state();
    bd_silence();
    bd_voice_cancel();
    if (BDMicrophoneOwner) return Declined;
    int32_t source = bd_voice_provider();
    sourceEpoch = bd_provider_epoch();
    if (source == BDVoiceApple) return beginLocalVoice();
    if (source != BDVoiceAzure && source != BDVoiceOpenAI) return Unsupported;
    // Consent can pump AppKit. Latch before asking so even a nested Stop
    // cancels the right source. Never fall back to another provider.
    streaming = YES;
    int32_t result = bd_voice_stream_start();
    return streaming ? result : Declined;
}

// A next-phrase request can advance an existing grant, never start capture.
int32_t bd_voice_next(void) {
    if (!NSThread.isMainThread || !NSApp || NSApp.modalWindow) return Declined;
    revokeGate();
    if (!streaming && !localLease) return status;
    if (sourceEpoch != bd_provider_epoch()) return endVoice(Declined);
    if (streaming) return bd_voice_stream_next();
    return resumeBy ? resumeVoice() : status;
}

// Return supersedes recognized text, buffered speech and delayed callbacks,
// but retains the live tap and the absolute deadline of the original grant.
int32_t bd_voice_supersede(void) {
    if (!NSThread.isMainThread) return 0;
    revokeGate();
    if (!streaming && !localLease) return 0;
    if (sourceEpoch != bd_provider_epoch()) { endVoice(Declined); return 0; }
    if (streaming) return bd_voice_stream_supersede();
    if (!meter || meter->rotating || !localLease) return 0;
    if (bd_now() >= captureDeadline) { endVoice(Declined); return 0; }
    uint64_t ticket = ++generation;
    meter->rotating = YES;
    ++meter->epoch;
    heardDraft = NO;
    draft = snapshot = nil;
    finishing = resumeBy = 0;
    status = Pending;
    [task cancel];
    task = nil;
    if (!rollover(NO) || generation != ticket) return 0;
    meter->rotating = NO;
    startListening(ticket);
    return generation == ticket && status == Pending;
}
