// Only Transfer.m owns the user's approval. These operations are main-thread,
// single-use, and scoped to the focused destination pinned before review.
#pragma once
#import <Foundation/Foundation.h>

@interface BDComposer : NSObject
+ (instancetype)pinPID:(pid_t)pid error:(int32_t *)error;
@property(nonatomic, readonly, copy) NSString *destination;
// 1 after dispatch. Poll verify* to observe the effect, never retry dispatch.
// 1 while waiting, 2 verified, negative on failure or loss of the target.
- (int32_t)attach:(NSURL *)url;
- (int32_t)verifyAttachment:(NSURL *)url;
- (int32_t)draft:(NSString *)text;
- (int32_t)verifyDraft:(NSString *)text;
- (void)cancel;
@end
