// https://developers.openai.com/api/docs/guides/realtime-transcription
// https://learn.microsoft.com/azure/foundry/openai/how-to/realtime-audio-websockets
#import "RealtimeCodec.h"

enum { MaxEvent = 128 * 1024, MaxPCM = 24000 * 2, MaxText = 4096 };

static NSDictionary *object(id v) {
    return [v isKindOfClass:NSDictionary.class] ? v : nil;
}

static NSString *string(id v, NSUInteger limit) {
    return [v isKindOfClass:NSString.class] && [v length] <= limit ? v : nil;
}

static NSString *identifier(id value) {
    NSString *s = string(value, 256);
    if (!s.length) return nil;
    for (NSUInteger i = 0; i < s.length; ++i) {
        unichar c = [s characterAtIndex:i];
        if ((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') ||
            (c >= '0' && c <= '9') || c == '_' || c == '-' || c == '.') continue;
        return nil;
    }
    return s;
}

static BOOL number(id v, NSNumber *expected) {
    return [v isKindOfClass:NSNumber.class] && CFGetTypeID((__bridge CFTypeRef)v) != CFBooleanGetTypeID() &&
           [v isEqual:expected];
}

static NSString *encode(NSDictionary *event) {
    NSData *data = [NSJSONSerialization dataWithJSONObject:event options:0 error:nil];
    if (!data || data.length > MaxEvent) return nil;
    return [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
}

NSString *BDRTSessionUpdate(NSString *model) {
    if (!identifier(model)) return nil;
    // Live transcription streams deltas before a manual commit. It does
    // not support server VAD. No response, tool, image or text input path.
    NSDictionary *input = @{@"format":@{@"type":@"audio/pcm", @"rate":@24000},
        @"turn_detection":NSNull.null, @"transcription":@{@"model":model, @"delay":@"low"}};
    return encode(@{@"type":@"session.update", @"session":@{
        @"type":@"transcription", @"audio":@{@"input":input}
    }});
}

NSString *BDRTAppend(NSData *pcm) {
    if (![pcm isKindOfClass:NSData.class] || !pcm.length || pcm.length > MaxPCM || pcm.length % 2) return nil;
    return encode(@{@"type":@"input_audio_buffer.append", @"audio":[pcm base64EncodedStringWithOptions:0]});
}

NSString *BDRTCommit(void) { return @"{\"type\":\"input_audio_buffer.commit\"}"; }

// Direct OpenAI may resolve a model alias to its dated snapshot.
static BOOL matchesModel(id value, NSString *alias) {
    NSString *name = identifier(value);
    if (!name || !identifier(alias)) return NO;
    if ([name isEqual:alias]) return YES;
    if (name.length != alias.length + 11 || ![name hasPrefix:alias]) return NO;
    NSString *suffix = [name substringFromIndex:alias.length];
    return [suffix rangeOfString:@"^-[0-9]{4}-(0[1-9]|1[012])-(0[1-9]|[12][0-9]|3[01])$"
                         options:NSRegularExpressionSearch].location == 0;
}

static BOOL safeSession(NSDictionary *session, NSString *model, BOOL updated) {
    NSDictionary *audio = object(session[@"audio"]);
    if (![session[@"type"] isEqual:@"transcription"] ||
        (session[@"tools"] && ![session[@"tools"] isEqual:@[]]) ||
        session[@"tool_choice"] || session[@"output_modalities"] ||
        (audio[@"output"] && audio[@"output"] != NSNull.null)) return NO;
    if (!updated) return YES;
    NSDictionary *input = object(audio[@"input"]), *format = object(input[@"format"]);
    return [format[@"type"] isEqual:@"audio/pcm"] && number(format[@"rate"], @24000) &&
           (!input[@"turn_detection"] || input[@"turn_detection"] == NSNull.null) &&
           matchesModel(object(input[@"transcription"])[@"model"], model);
}

NSDictionary<NSString *, id> *BDRTDecode(NSString *json, NSString *model) {
    if (!string(json, MaxEvent)) return nil;
    NSData *data = [json dataUsingEncoding:NSUTF8StringEncoding];
    if (!data.length || data.length > MaxEvent) return nil;
    NSDictionary *event = object([NSJSONSerialization JSONObjectWithData:data options:0 error:nil]);
    NSString *type = string(event[@"type"], 128);
    if ([type isEqual:@"session.created"] || [type isEqual:@"session.updated"]) {
        return safeSession(object(event[@"session"]), model, [type isEqual:@"session.updated"]) ?
            @{@"type":type} : nil;
    }
    if ([type isEqual:@"rate_limits.updated"]) return @{@"type":@"ignored"};
    if ([type isEqual:@"error"] || [type isEqual:@"conversation.item.input_audio_transcription.failed"]) {
        // Only a fixed local vocabulary may leave this boundary. Never
        // relay raw messages, event details or unknown diagnostic codes.
        NSString *code = string(object(event[@"error"])[@"code"], 64);
        NSString *safeCode = @"unknown";
        for (NSString *known in @[@"invalid_api_key", @"permission_denied", @"insufficient_quota",
                                  @"rate_limit_exceeded", @"model_not_found", @"DeploymentNotFound",
                                  @"server_error", @"session_expired"]) {
            if ([known isEqual:code]) { safeCode = known; break; }
        }
        // Only transcription failures are scoped to an utterance. A socket
        // error always applies to the session, even if it includes an ID.
        NSString *item = [type isEqual:@"conversation.item.input_audio_transcription.failed"]
            ? identifier(event[@"item_id"]) : nil;
        if (item) return @{@"type":@"error", @"code":safeCode, @"itemID":item};
        return @{@"type":@"error", @"code":safeCode};
    }
    if ([type isEqual:@"conversation.item.added"] || [type isEqual:@"conversation.item.done"]) {
        NSDictionary *item = object(event[@"item"]);
        return [item[@"type"] isEqual:@"message"] && [item[@"role"] isEqual:@"user"] ?
            @{@"type":@"ignored"} : nil;
    }
    // Nothing from a diagnostic, failed transcription or unrecognized event
    // can become a draft. In particular, never relay raw provider errors.
    NSString *itemID = identifier(event[@"item_id"]);
    if (!itemID) return nil;
    if ([type isEqual:@"input_audio_buffer.committed"]) return @{@"type":type, @"itemID":itemID};
    BOOL delta = [type isEqual:@"conversation.item.input_audio_transcription.delta"];
    if (!delta && ![type isEqual:@"conversation.item.input_audio_transcription.completed"]) return nil;
    if (!number(event[@"content_index"], @0)) return nil;
    NSString *text = string(event[delta ? @"delta" : @"transcript"], MaxText);
    if (!text || [text lengthOfBytesUsingEncoding:NSUTF8StringEncoding] > MaxText) return nil;
    // Preserve whitespace between deltas, but never accept control input.
    text = [[text componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]
            componentsJoinedByString:@" "];
    if ([text rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location != NSNotFound) return nil;
    return @{@"type":type, @"itemID":itemID, @"text":text};
}
