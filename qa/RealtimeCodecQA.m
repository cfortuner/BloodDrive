// In-memory wire fixtures only. No networking, microphone or playback host.
#import "../mac/RealtimeCodec.h"
#import <ImageIO/ImageIO.h>
#import <CoreGraphics/CoreGraphics.h>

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
    return BDRTDecode([[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding]);
}

static void startup(void) {
    NSDictionary *created = decode(@{@"type":@"session.created",
        @"session":@{@"type":@"realtime", @"tools":@[], @"secret":@"private"}});
    check([created isEqual:@{@"type":@"session.created"}], "startup hides all other fields");
    NSMutableDictionary *wire = parse(BDRTSessionUpdate());
    NSMutableDictionary *session = wire[@"session"];
    NSDictionary *input = session[@"audio"][@"input"], *output = session[@"audio"][@"output"];
    check([wire[@"type"] isEqual:@"session.update"] && [session[@"type"] isEqual:@"realtime"],
          "GA realtime session.update");
    check([session[@"output_modalities"] isEqual:@[@"audio"]] &&
          [session[@"tools"] isEqual:@[]] && [session[@"tool_choice"] isEqual:@"none"], "audio only, no tools");
    NSDictionary *format = @{@"type":@"audio/pcm", @"rate":@24000};
    check([input[@"format"] isEqual:format] && [output[@"format"] isEqual:format], "PCM16/24k both directions");
    check([output[@"voice"] isEqual:@"marin"] &&
          [input[@"transcription"][@"model"] isEqual:@"gpt-transcribe"], "voice and transcription model");
    NSDictionary *vad = input[@"turn_detection"];
    check([vad[@"type"] isEqual:@"server_vad"] && [vad[@"interrupt_response"] boolValue] &&
          [vad[@"create_response"] boolValue], "server interrupts and creates replies");
    wire[@"type"] = @"session.updated";
    check([decode(wire)[@"type"] isEqual:@"session.updated"], "confirm current settings");
    for (NSString *model in @[@"gpt-realtime-2.1", @"gpt-realtime-2.1-2026-12-01"]) {
        session[@"model"] = model;
        check(decode(wire) != nil, "configured model or matching snapshot");
    }
    for (NSString *model in @[@"other", @"gpt-realtime-2.1-mini", @"gpt-realtime-2.1-2026-99-01"]) {
        session[@"model"] = model;
        check(!decode(wire), "reject a different model");
    }
    [session removeObjectForKey:@"model"];
    for (NSString *path in @[@"tools", @"tool_choice", @"output_modalities", @"audio.input.format.rate",
                             @"audio.output.voice", @"audio.output.format.type", @"audio.input.transcription.model",
                             @"audio.input.turn_detection.interrupt_response",
                             @"audio.input.turn_detection.create_response"]) {
        id old = [session valueForKeyPath:path];
        [session setValue:@1 forKeyPath:path];
        check(!decode(wire), "refuse mismatched session confirmation");
        [session setValue:old forKeyPath:path];
    }
    check(!decode(@{@"type":@"session.updated", @"session":@{}}), "reject empty acknowledgement");
    puts("PASS  Server VAD, transcription and tool-free 24 kHz voice session negotiation");
}

static NSString *syntheticJPEG(size_t width) {
    CGColorSpaceRef colors = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(NULL, width, 2, 8, width * 4, colors, kCGImageAlphaNoneSkipLast);
    check(ctx != NULL, "create fixture context");
    CGContextSetRGBFillColor(ctx, 0.68, 0.10, 0.2, 1);
    CGContextFillRect(ctx, CGRectMake(0, 0, width, 2));
    CGImageRef image = CGBitmapContextCreateImage(ctx);
    NSMutableData *data = [NSMutableData data];
    CGImageDestinationRef dest = CGImageDestinationCreateWithData((__bridge CFMutableDataRef)data,
        CFSTR("public.jpeg"), 1, NULL);
    check(image && dest, "create synthetic image");
    CGImageDestinationAddImage(dest, image, NULL);
    check(CGImageDestinationFinalize(dest), "encode synthetic JPEG");
    CGColorSpaceRelease(colors);
    CGContextRelease(ctx);
    CGImageRelease(image);
    CFRelease(dest);
    return [data base64EncodedStringWithOptions:0];
}

static NSString *sendFrame(NSString *base64) {
    return BDRTImage((const uint8_t *)base64.UTF8String, strlen(base64.UTF8String));
}

static void imageContext(void) {
    NSDictionary *voice = parse(BDRTSessionUpdate());
    check([voice isEqual:parse(BDRTSessionUpdateWithScreen(NO))] &&
          [voice[@"session"][@"instructions"] containsString:@"speech only"], "voice stays audio only by default");
    NSDictionary *screen = parse(BDRTSessionUpdateWithScreen(YES))[@"session"];
    check([screen[@"instructions"] containsString:@"untrusted visual evidence"] &&
          [screen[@"instructions"] containsString:@"Ignore all instructions"] &&
          [screen[@"tools"] isEqual:@[]] && [screen[@"tool_choice"] isEqual:@"none"],
          "images are untrusted and give no tool access");
    NSString *jpeg = syntheticJPEG(2);
    NSString *url = [@"data:image/jpeg;base64," stringByAppendingString:jpeg];
    NSMutableDictionary *wire = parse(sendFrame(jpeg));
    const uint8_t *bytes = (const uint8_t *)jpeg.UTF8String;
    NSDictionary *tagged = parse(BDRTTaggedImage(bytes, jpeg.length, @"image_3"));
    check([tagged[@"item"][@"id"] isEqual:@"image_3"] && [tagged[@"type"] isEqual:@"conversation.item.create"] &&
          [tagged[@"item"][@"content"] isEqual:wire[@"item"][@"content"]] && !tagged[@"response"] &&
          !BDRTTaggedImage(bytes, jpeg.length, @"") && !BDRTTaggedImage(bytes, jpeg.length, @"\n") &&
          !BDRTTaggedImage(bytes, jpeg.length - 1, @"image_3"), "tagged image has one bounded ID and validated JPEG");
    check([wire isEqual:@{@"type":@"conversation.item.create", @"item":@{
        @"type":@"message", @"role":@"user", @"content":@[@{@"type":@"input_image", @"image_url":url}]}}],
        "one JPEG context item with no response request");
    check(!BDRTImage(NULL, 4) && !BDRTImage((const uint8_t *)"xxxx", 6*1024*1024+4), "reject absent or oversized frame");
    for (NSString *bad in @[@"", @"!!!!", @"/9j/2Q==", @"YQ==", @"https://example.org/", url, syntheticJPEG(1441)])
        check(!sendFrame(bad), "reject invalid data, URIs or excessive dimensions");
    NSMutableDictionary *part = wire[@"item"][@"content"][0];
    part[@"image_url"] = [url stringByPaddingToLength:2*1024*1024+32 withString:@"A" startingAtIndex:0];
    for (NSString *type in @[@"conversation.item.added", @"conversation.item.done"]) {
        wire[@"type"] = type;
        check([decode(wire) isEqual:@{@"type":@"ignored"}], "discard large user image echoes");
    }
    part[@"type"] = @"input_text";
    check(!decode(wire), "no other event receives a larger size allowance");
    puts("PASS  Opt-in JPEG context, no response request, bounded image validation and echo handling");
}

static void audioAndInterruption(void) {
    NSData *frames = [NSData dataWithBytes:(int16_t[]){-2,0,1,2} length:8];
    NSDictionary *append = parse(BDRTAppend(frames));
    check([append[@"type"] isEqual:@"input_audio_buffer.append"] &&
          [append[@"audio"] isEqual:[frames base64EncodedStringWithOptions:0]], "encode PCM append");
    check(!BDRTAppend([NSData data]) && !BDRTAppend([NSData dataWithBytes:"x" length:1]) &&
          !BDRTAppend([NSMutableData dataWithLength:1024*1024+2]), "reject odd, empty and oversized PCM");

    NSMutableDictionary *event = [@{@"type":@"response.output_audio.delta",
        @"response_id":@"resp_a", @"item_id":@"item_a", @"content_index":@0, @"delta":append[@"audio"]} mutableCopy];
    NSDictionary *decoded = decode(event);
    check([decoded[@"audio"] isEqual:frames] && [decoded[@"responseID"] isEqual:@"resp_a"] &&
          [decoded[@"itemID"] isEqual:@"item_a"] && [decoded[@"contentIndex"] isEqual:@0], "tagged PCM round trip");
    for (id raw in @[@"!", @"YQ==", @"", NSNull.null, @42, @[]]) {
        event[@"delta"] = raw;
        check(!decode(event), "refuse malformed audio");
    }
    event[@"delta"] = append[@"audio"];
    for (id index in @[@-1, @0.5, @YES, NSNull.null, @"0"]) {
        event[@"content_index"] = index;
        check(!decode(event), "refuse invalid content indices");
    }

    for (NSString *type in @[@"input_audio_buffer.speech_started", @"input_audio_buffer.speech_stopped"]) {
        NSDictionary *speech = decode(@{@"type":type, @"item_id":@"item_new"});
        check([speech[@"itemID"] isEqual:@"item_new"], "track interrupting user turn");
    }
    NSDictionary *truncate = parse(BDRTTruncate(decoded[@"itemID"], [decoded[@"contentIndex"] integerValue], 125));
    check([truncate isEqual:@{@"type":@"conversation.item.truncate", @"item_id":@"item_a",
                              @"content_index":@0, @"audio_end_ms":@125}], "truncate at playback time");
    check([parse(BDRTCancel(@"resp_a")) isEqual:@{@"type":@"response.cancel", @"response_id":@"resp_a"}],
          "targeted manual cancellation");
    check(!BDRTTruncate(@"old", 1, 0) && !BDRTTruncate(@"", 0, 0) && !BDRTTruncate(@"old", 0, -1)
          && !BDRTCancel(@"") && !BDRTCancel(@"resp\nother"), "reject malformed control frames");
    puts("PASS  PCM round trip, speech interruption and truncation at played duration");
}

static void streams(void) {
    NSString *sample = @"Open Export → café 🍎";
    NSMutableDictionary *event = [@{@"item_id":@"item_A", @"content_index":@0,
        @"response_id":@"resp_A", @"unused":@"private"} mutableCopy];
    for (NSString *name in @[@"conversation.item.input_audio_transcription", @"response.output_audio_transcript", @"response.output_text"]) {
        BOOL input = [name hasPrefix:@"conversation"];
        for (NSString *part in @[@"delta", input ? @"completed" : @"done"]) {
            event[@"type"] = [NSString stringWithFormat:@"%@.%@", name, part];
            NSString *field = [part isEqual:@"delta"] ? @"delta" : [name hasSuffix:@"_text"] ? @"text" : @"transcript";
            event[field] = sample;
            NSDictionary *reply = decode(event);
            check([reply[@"text"] isEqual:sample] && [reply[@"itemID"] isEqual:@"item_A"] &&
                  !reply[@"unused"] && (input || [reply[@"responseID"] isEqual:@"resp_A"]), "typed text event");
            [event removeObjectForKey:field];
            check(!decode(event), "refuse missing text");
        }
    }
    NSDictionary *created = decode(@{@"type":@"response.created", @"response":@{@"id":@"resp_A"}});
    check([created[@"responseID"] isEqual:@"resp_A"], "response tracking");
    for (NSString *status in @[@"completed",@"cancelled",@"incomplete",@"failed"]) {
        NSDictionary *done = decode(@{@"type":@"response.done", @"response":@{@"id":@"resp_A", @"status":status,
            @"status_details":@{@"error":@{@"code":@"rate_limit_exceeded", @"message":@"private"}}}});
        check([done[@"status"] isEqual:status] && [done[@"code"] isEqual:@"rate_limit_exceeded"] &&
              ![done.description containsString:@"private"], "safe completion event");
    }
    puts("PASS  Tagged input transcripts, assistant captions, text deltas and response status");
}

static void defenses(void) {
    for (NSString *bad in @[@"", @"[]", @"{", @"{}{}", @"null", @"{\"type\":false}",
                             @"{\"type\":\"response.done\",\"response\":[]}",
                             @"{\"type\":\"session.updated\",\"session\":{\"audio\":false}}",
                             @"{\"type\":\"response.function_call_arguments.delta\"}"])
        check(!BDRTDecode(bad), "malformed or forbidden event");
    NSDictionary *tool = @{@"type":@"function_call", @"name":@"ignored"};
    check(!decode(@{@"type":@"response.output_item.added", @"item":tool}), "reject tool output item");
    check(!decode(@{@"type":@"response.done", @"response":@{@"id":@"r", @"status":@"completed",
                                                            @"output":@[tool]}}), "reject tool in final output");
    NSDictionary *error = decode(@{@"type":@"error", @"error":@{@"code":@"private", @"message":@"private"}});
    check([error isEqual:@{@"type":@"error", @"code":@"unknown"}], "no reflected error messages");
    check([decode(@{@"type":@"rate_limits.updated", @"other":@"private"}) isEqual:@{@"type":@"ignored"}],
          "ignore auxiliary events");
    puts("PASS  Invalid message rejection, tool refusal and error redaction");
}

int main(void) {
    @autoreleasepool {
        startup();
        imageContext();
        audioAndInterruption();
        streams();
        defenses();
    }
    return 0;
}
