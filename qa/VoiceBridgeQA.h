#pragma once
// RealtimeQA supplies the fake clock, provider configuration and sockets.
// VoiceQA supplies the fake on-device recognizer and byte-by-byte reads.
// Force a native posting attempt during each phase of a spoken request.
// Journey fixtures exercise the actual planner and event loop.
extern void bridgePrepare(void), bridgeAudio(float level), bridgeWords(NSString *text, BOOL final);
extern void bridgeRead(NSString *text), bridgeResolve(void), bridgeHold(void), bridgeClick(void);

static void verifyBridge(int32_t choice, int scenario) {
    selectVoice(choice);
    BOOL local = choice == BDVoiceApple;
    NSUInteger grants = permissions, secrets = reads;
    if (local) check(bd_voice_start() == Pending, "on-device microphone");
    else live();
    check(bd_voice_state() == Pending && bd_voice_input_blocked(0), "hold until live capture");
    if (local) bridgeAudio(0.2f);
    else onset();
    check(bd_voice_signal() && bd_voice_input_blocked(0), "hold before words");
    NSString *words = @"Open Editor and go to example.org";
    if (local) bridgeWords(words, NO);
    else { delta(@"first", words); transcript(words); }
    bridgeResolve();
    now += 180;
    check(bd_voice_length() > 1 && bd_voice_byte(0) == 'O' && bd_voice_input_blocked(0), "incomplete UTF-8 read");
    bridgeRead(words);
    check(bd_voice_input_blocked(0), "reading a partial cannot allow input");
    bridgeHold();
    if (scenario == 0) {
        if (local) {
            now += 650;
            bridgeAudio(0);
            bridgeWords(words, YES);
        } else {
            quiet();
            commit(@"first");
            final(@"first", words);
        }
        check(bd_voice_state() == Ready && bd_voice_input_blocked(0), "unconsumed final blocks input");
        bridgeHold();
        bridgeRead(words);
        check(bd_voice_next() == Pending && !bd_voice_input_blocked(0), "normal quiet turn");
        bridgeClick();
    } else if (scenario == 1) {
        if (local) bridgeWords([words stringByAppendingString:@" actually wait"], NO);
        else delta(@"first", @" actually wait");
        check(bd_voice_input_blocked(0), "changed words");
        bridgeHold();
        check(bd_voice_supersede() && !bd_voice_length(), "typed correction");
    } else {
        if (local) bridgeWords(@"Stop", NO);
        else localStop();
        bridgeHold();
        bridgeRead(@"Stop");
        check(bd_voice_input_blocked(0), "Stop interrupts pending click");
    }
    bd_voice_cancel();
    check(bd_voice_next() == Idle && !bd_voice_input_blocked(0), "no restart after Stop");
    if (local) check(permissions == grants && reads == secrets, "no remote authorization or key for local speech");
    else {
        check(permissions == grants + 1 && starts == stops, "one grant, one capture");
        closed(Idle);
    }
}

int main(void) {
    @autoreleasepool {
        bridgePrepare();
        pcm = [NSMutableData dataWithLength:960];
        now = 1000;
        for (int sourceID = BDVoiceApple; sourceID <= BDVoiceOpenAI; ++sourceID) {
            for (int scenario = 0; scenario < 3; ++scenario) verifyBridge(sourceID, scenario);
        }
        puts("PASS  Native local, Azure and direct voice bridge with simulated Dock, correction and Stop before click");
    }
    return 0;
}
