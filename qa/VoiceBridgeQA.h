#pragma once
// RealtimeQA supplies the fake clock, provider configuration and sockets.
// VoiceQA supplies the fake on-device recognizer and byte-by-byte reads.
// Only Blood's explicit acceptance of the ready app clause is simulated
// here. Journey fixtures exercise the actual parser and event loop.
extern void bridgePrepare(void), bridgeAudio(float level), bridgeWords(NSString *text, BOOL final);
extern void bridgeRead(NSString *text), bridgeResolve(void), bridgeArrive(void), bridgeHold(void), bridgeClick(void);

static void verifyBridge(int32_t choice, int scenario) {
    selectVoice(choice);
    BOOL local = choice == BDVoiceApple;
    NSUInteger grants = prompts, secrets = reads;
    if (local) check(bd_voice_start() == Pending, "on-device microphone");
    else live();
    check(bd_voice_state() == Pending && bd_voice_input_blocked(1), "hold until live capture");
    if (local) bridgeAudio(0.2f);
    else onset();
    check(bd_voice_signal() && bd_voice_input_blocked(1), "hold before words");
    NSString *words = @"Open Editor and go to example.org";
    if (local) bridgeWords(words, NO);
    else { delta(@"first", words); transcript(words); }
    bridgeResolve();
    now += 180;
    check(bd_voice_length() > 1 && bd_voice_byte(0) == 'O' && !bd_voice_gate(1), "incomplete UTF-8 read");
    bridgeRead(words);
    check(bd_voice_gate(1) && bd_voice_gate(2), "accepted current snapshot");
    check(bd_voice_input_blocked(0) && !bd_voice_input_blocked(1), "only Dock launch permitted");
    bridgeArrive();
    if (scenario == 0) {
        bridgeClick();
        if (local) {
            now += 650;
            bridgeAudio(0);
            bridgeWords(words, YES);
        } else {
            quiet();
            commit(@"first");
            final(@"first", words);
        }
        check(bd_voice_state() == Ready && !bd_voice_gate(2), "final retires early permission");
        bridgeRead(words);
        check(bd_voice_next() == Pending && !bd_voice_input_blocked(0), "normal quiet turn");
    } else if (scenario == 1) {
        if (local) bridgeWords([words stringByAppendingString:@" actually wait"], NO);
        else delta(@"first", @" actually wait");
        check(!bd_voice_gate(2), "changed words");
        bridgeHold();
        check(bd_voice_supersede() && !bd_voice_length(), "typed correction");
    } else {
        if (local) bridgeWords(@"Stop", NO);
        else localStop();
        bridgeHold();
        bridgeRead(@"Stop");
        check(!bd_voice_gate(2), "Stop interrupts pending click");
    }
    bd_voice_cancel();
    check(!bd_voice_gate(2) && bd_voice_next() == Idle, "no restart after Stop");
    if (local) check(prompts == grants && reads == secrets, "no remote consent or key for local speech");
    else {
        check(prompts == grants + 1 && starts == stops, "one grant, one capture");
        closed(Idle);
    }
}

int main(void) {
    @autoreleasepool {
        bridgePrepare();
        pcm = [NSMutableData dataWithLength:960];
        approve = YES;
        now = 1000;
        for (int sourceID = BDVoiceApple; sourceID <= BDVoiceOpenAI; ++sourceID) {
            for (int scenario = 0; scenario < 3; ++scenario) verifyBridge(sourceID, scenario);
        }
        puts("PASS  Native local, Azure and direct voice bridge with simulated Dock, correction and Stop before click");
    }
    return 0;
}
