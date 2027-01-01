// In-memory WebSocket frames only. No network, microphone or device access.
#import "../mac/RealtimeCodec.h"

static NSString *model = @"gpt-live-transcribe";

static void check(BOOL ok, const char *name) {
    if (!ok) { fprintf(stderr, "FAIL  %s\n", name); exit(1); }
}

static NSMutableDictionary *parse(NSString *line) {
    check(line.length > 0, "encoded event");
    NSData *data = [line dataUsingEncoding:NSUTF8StringEncoding];
    NSMutableDictionary *result = [NSJSONSerialization JSONObjectWithData:data
        options:NSJSONReadingMutableContainers error:nil];
    check([result isKindOfClass:NSDictionary.class], "single JSON event");
    return result;
}

static NSDictionary *decode(NSDictionary *event) {
    NSData *data = [NSJSONSerialization dataWithJSONObject:event options:0 error:nil];
    return BDRTDecode([[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding], model);
}

static void startup(void) {
    NSDictionary *created = decode(@{@"type":@"session.created",
        @"session":@{@"type":@"transcription", @"secret":@"private"}});
    check([created isEqual:@{@"type":@"session.created"}], "startup hides all other fields");
    NSMutableDictionary *wire = parse(BDRTSessionUpdate(model));
    NSMutableDictionary *session = wire[@"session"];
    NSMutableDictionary *input = session[@"audio"][@"input"];
    check([wire[@"type"] isEqual:@"session.update"] && [session[@"type"] isEqual:@"transcription"] &&
          session.count == 2 && [session[@"audio"] count] == 1, "input transcription only");
    check([input[@"format"] isEqual:@{@"type":@"audio/pcm", @"rate":@24000}] &&
          input[@"turn_detection"] == NSNull.null &&
          [input[@"transcription"] isEqual:@{@"model":model, @"delay":@"low"}],
          "24 kHz, manual VAD, selected live ASR model");
    wire[@"type"] = @"session.updated";
    check([decode(wire)[@"type"] isEqual:@"session.updated"], "confirmed session");
    input[@"transcription"][@"model"] = @"gpt-live-transcribe-2026-07-29";
    check(decode(wire) != nil, "matching model snapshot");
    input[@"transcription"][@"model"] = model;
    for (NSString *path in @[@"type", @"audio.input.format.rate", @"audio.input.format.type",
                             @"audio.input.transcription.model", @"audio.input.turn_detection"]) {
        id old = [session valueForKeyPath:path];
        [session setValue:@1 forKeyPath:path];
        check(!decode(wire), "mismatched confirmation rejected");
        [session setValue:old forKeyPath:path];
    }
    for (NSString *path in @[@"tools", @"tool_choice", @"output_modalities", @"audio.output"]) {
        [session setValue:@[@"unsafe"] forKeyPath:path];
        check(!decode(wire), "no tools or playback");
        [session setValue:nil forKeyPath:path];
    }
    check(!decode(@{@"type":@"session.updated", @"session":@{}}), "reject empty acknowledgment");
    check(!decode(@{@"type":@"session.created", @"session":@{@"type":@"realtime"}}),
          "reject conversation session");
    NSString *deployment = @"Azure_ASR.02";
    check([parse(BDRTSessionUpdate(deployment))[@"session"][@"audio"][@"input"][@"transcription"][@"model"]
           isEqual:deployment], "custom Azure deployment");
    check(!BDRTSessionUpdate(@"") && !BDRTSessionUpdate(@"model\n") && !BDRTSessionUpdate(@"x?key=1"),
          "invalid deployment rejected");
    puts("PASS  Transcription session, deployment binding, manual VAD and 24 kHz PCM");
}

static void audio(void) {
    NSData *frames = [NSData dataWithBytes:(int16_t[]){-2,0,1,2} length:8];
    NSDictionary *append = parse(BDRTAppend(frames));
    check([append isEqual:@{@"type":@"input_audio_buffer.append",
                            @"audio":[frames base64EncodedStringWithOptions:0]}], "PCM append only");
    check(!BDRTAppend([NSData data]) && !BDRTAppend([NSData dataWithBytes:"x" length:1]) &&
          !BDRTAppend([NSMutableData dataWithLength:48002]), "reject odd, empty and oversized PCM");
    check([parse(BDRTCommit()) isEqual:@{@"type":@"input_audio_buffer.commit"}], "manual end of turn");
    NSDictionary *ack = decode(@{@"type":@"input_audio_buffer.committed", @"item_id":@"item_003",
                                  @"previous_item_id":NSNull.null, @"extra":@"private"});
    check([ack isEqual:@{@"type":@"input_audio_buffer.committed", @"itemID":@"item_003"}],
          "bind the acknowledgment to one item");
    puts("PASS  PCM, explicit commit and bounded acknowledgment");
}

static void streams(void) {
    NSString *sample = @"Open Export → café 🍎";
    for (NSString *part in @[@"delta", @"completed"]) {
        NSString *type = [@"conversation.item.input_audio_transcription." stringByAppendingString:part];
        NSString *field = [part isEqual:@"delta"] ? @"delta" : @"transcript";
        NSMutableDictionary *event = [@{@"type":type, @"item_id":@"item_A", @"content_index":@0,
            field:sample, @"other":@"private"} mutableCopy];
        check([decode(event) isEqual:@{@"type":type, @"itemID":@"item_A", @"text":sample}],
              "UTF-8 input only, private metadata removed");
        for (id index in @[@1, @-1, @NO, @0.5, NSNull.null, @"0"]) {
            event[@"content_index"] = index;
            check(!decode(event), "refuse invalid content indices");
        }
        event[@"content_index"] = @0;
        for (id item in @[@"", @"line\nbreak", @"a/b", @2, NSNull.null]) {
            event[@"item_id"] = item;
            check(!decode(event), "refuse unsafe item IDs");
        }
        event[@"item_id"] = @"item_A";
        event[field] = @" more\ntext ";
        check([decode(event)[@"text"] isEqual:@" more text "], "preserve delta spacing, remove line breaks");
        for (id text in @[@[], @3, NSNull.null, @"do\tthis",
                           [@"" stringByPaddingToLength:2049 withString:@"é" startingAtIndex:0]]) {
            event[field] = text;
            check(!decode(event), "malformed, control or oversized payload");
        }
        [event removeObjectForKey:field];
        check(!decode(event), "refuse missing text");
    }
    puts("PASS  Exact input deltas and finals, bounded UTF-8 and defensive item parsing");
}

static void defenses(void) {
    for (NSString *bad in @[@"", @"[]", @"{", @"{}{}", @"null", @"{\"type\":false}",
                             @"{\"type\":\"session.updated\",\"session\":{\"audio\":false}}",
                             [@"" stringByPaddingToLength:131073 withString:@"a" startingAtIndex:0]])
        check(!BDRTDecode(bad, model), "malformed or oversized event");
    for (NSString *type in @[@"response.created", @"response.output_audio.delta", @"response.output_text.delta",
                             @"response.output_audio_transcript.done", @"response.function_call_arguments.delta",
                             @"response.done",
                             @"conversation.item.input_audio_transcription.completed.fake",
                             @"input_audio_buffer.speech_started", @"input_audio_buffer.speech_stopped"]) {
        check(!decode(@{@"type":type, @"item_id":@"a", @"content_index":@0, @"delta":@"private",
                        @"transcript":@"private", @"error":@{@"message":@"private"}}),
              "no reflected error, assistant output, server VAD or tool events");
    }
    for (NSString *name in @[@"error", @"conversation.item.input_audio_transcription.failed"]) {
        for (NSString *code in @[@"private", @"invalid_api_key", @"rate_limit_exceeded", @"DeploymentNotFound"]) {
            NSDictionary *error = decode(@{@"type":name, @"error":@{@"code":code, @"message":@"private"}});
            NSString *safe = [code isEqual:@"private"] ? @"unknown" : code;
            check([error isEqual:@{@"type":@"error", @"code":safe}], "only known codes, no provider diagnostics");
        }
    }
    for (NSString *name in @[@"conversation.item.added", @"conversation.item.done"]) {
        check(!decode(@{@"type":name, @"item":@{@"type":@"function_call"}}), "no function call");
        check(!decode(@{@"type":name, @"item":@{@"type":@"message", @"role":@"assistant"}}), "no answers");
        check([decode(@{@"type":name, @"item":@{@"type":@"message", @"role":@"user", @"text":@"private"}})
               isEqual:@{@"type":@"ignored"}], "ignore echoed user content");
    }
    check([decode(@{@"type":@"rate_limits.updated", @"other":@"private"}) isEqual:@{@"type":@"ignored"}],
          "ignore auxiliary events");
    puts("PASS  Malformed input, error redaction and rejection of assistant or tool frames");
}

int main(void) {
    @autoreleasepool {
        startup();
        audio();
        streams();
        defenses();
    }
    return 0;
}
