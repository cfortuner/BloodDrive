#pragma once
#import "Connections.h"

// Transcription only. Construct the entire WebSocket address from the selected
// provider and (for Azure) a single DNS label. The deployment belongs in the
// session, never in a URL supplied by the user.
static inline NSString *BDVoiceEndpoint(int32_t choice, NSString *resource) {
    if (choice == BDVoiceOpenAI) return @"wss://api.openai.com/v1/realtime?intent=transcription";
    if (choice != BDVoiceAzure || resource.length < 2 || resource.length > 63 ||
        [resource hasPrefix:@"-"] || [resource hasSuffix:@"-"]) return nil;
    NSCharacterSet *allowed = [NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyz0123456789-"];
    if ([resource rangeOfCharacterFromSet:allowed.invertedSet].length) return nil;
    return [NSString stringWithFormat:@"wss://%@.openai.azure.com/openai/v1/realtime?intent=transcription", resource];
}

static inline BOOL BDVoiceValidEndpoint(int32_t choice, NSString *endpoint) {
    if (!endpoint.length) return NO;
    NSString *resource = nil;
    if (choice == BDVoiceAzure) {
        NSString *prefix = @"wss://";
        NSRange dot = [endpoint rangeOfString:@"."];
        if (![endpoint hasPrefix:prefix] || !dot.length || dot.location <= prefix.length) return NO;
        resource = [endpoint substringWithRange:NSMakeRange(prefix.length, dot.location - prefix.length)];
    }
    return [endpoint isEqual:BDVoiceEndpoint(choice, resource)];
}

static inline BOOL BDVoiceValidModel(int32_t choice, NSString *model) {
    if (choice == BDVoiceOpenAI) return [model isEqual:@"gpt-live-transcribe"];
    if (choice != BDVoiceAzure || !model.length || model.length > 64) return NO;
    if (![NSCharacterSet.alphanumericCharacterSet characterIsMember:[model characterAtIndex:0]]) return NO;
    NSCharacterSet *allowed = [NSCharacterSet characterSetWithCharactersInString:
        @"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._"];
    return ![model rangeOfCharacterFromSet:allowed.invertedSet].length;
}
