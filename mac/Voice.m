// On-device dictation only. The main thread owns each turn and its UTF-8 draft.
// Audio goes from the input tap directly to Speech. No file or network sink.
#import "Drive.h"
#import <AVFoundation/AVFoundation.h>
#import <Speech/Speech.h>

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

// Stop and detach the microphone before waiting for a final transcription.
static void stopInput(void) {
    if (sealInput) { sealInput(); sealInput = nil; }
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
    finishing = bd_now() + 1800.0;
    stopInput();
}

int32_t bd_voice_state(void) {
    if (status != Pending) return status;
    double now = bd_now();
    if (finishing) {
        if (now >= finishing) endVoice(draft.length ? Ready : Silent);
    } else if (task) {
        if (now - started >= 30000.0 || (draft.length && now - changed >= 2000.0) ||
            (!draft.length && now - started >= 9000.0)) bd_voice_finish();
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
        NSLock *gate = [NSLock new];
        __block BOOL open = YES;
        sealInput = ^{ [gate lock]; open = NO; [gate unlock]; };
        [node installTapOnBus:0 bufferSize:1024 format:nil
            block:^(AVAudioPCMBuffer *buffer, AVAudioTime *when) {
                (void)when;
                if (![gate tryLock]) return;
                if (open) [sink appendAudioPCMBuffer:buffer];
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

int32_t bd_voice_start(void) {
    @autoreleasepool {
        if (!NSThread.isMainThread) return Declined;
        if (status == Pending) return Pending;
        bd_voice_cancel();
        uint64_t ticket = generation;
        BOOL allowed = consent();
        if (!allowed || ticket != generation) return endVoice(Declined);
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
