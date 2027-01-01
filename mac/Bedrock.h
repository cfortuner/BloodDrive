#pragma once
#import <Foundation/Foundation.h>

// Runtime requires a system inference profile on every Responses request.
// Source regions and profiles are paired per the GPT-6.1 Terra model card.
// https://docs.aws.amazon.com/bedrock/latest/userguide/model-card-openai-gpt-6-1-terra.html
static NSString *const BDBedrockTerraUS = @"us.openai.gpt-6.1-terra";
static NSString *const BDBedrockTerraGlobal = @"global.openai.gpt-6.1-terra";

static inline NSArray<NSString *> *BDBedrockRegions(NSString *model) {
    NSArray *geo = @[@"us-east-1", @"us-east-2", @"us-west-1", @"us-west-2",
                     @"ca-central-1", @"ca-west-1"];
    if ([model isEqual:BDBedrockTerraUS]) return geo;
    if (![model isEqual:BDBedrockTerraGlobal]) return @[];
    return [geo arrayByAddingObjectsFromArray:@[
        @"eu-central-1", @"eu-central-2", @"eu-north-1", @"eu-south-1", @"eu-south-2",
        @"eu-west-1", @"eu-west-2", @"eu-west-3", @"ap-east-2", @"ap-northeast-1",
        @"ap-northeast-2", @"ap-northeast-3", @"ap-south-1", @"ap-south-2",
        @"ap-southeast-1", @"ap-southeast-2", @"ap-southeast-3", @"ap-southeast-4",
        @"ap-southeast-5", @"ap-southeast-6", @"ap-southeast-7", @"il-central-1",
        @"mx-central-1", @"af-south-1", @"sa-east-1"
    ]];
}

static inline NSString *BDBedrockEndpoint(NSString *region, NSString *model) {
    if (!region.length || ![BDBedrockRegions(model) containsObject:region]) return nil;
    return [NSString stringWithFormat:@"https://bedrock-runtime.%@.amazonaws.com/openai/v1/responses", region];
}

static inline BOOL BDBedrockValidEndpoint(NSString *endpoint, NSString *model) {
    // Reconstruct the entire URL from the allowlist to reject userinfo,
    // alternate hosts, path escapes, queries, ports and fragments.
    NSArray<NSString *> *parts = [endpoint componentsSeparatedByString:@"."];
    return parts.count == 4 && [endpoint isEqual:BDBedrockEndpoint(parts[1], model)];
}
