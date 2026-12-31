// Only Transfer.m owns the user's approval. These operations are main-thread,
// single-use, and scoped to the focused destination pinned before review.
#pragma once
#import <Foundation/Foundation.h>

// Attachment presence, destination-reported upload status and draft contents
// are independent observations. None of them is a message send receipt.
typedef NS_ENUM(NSInteger, BDUploadStatus) {
    BDUploadUnknown, BDUploadInProgress, BDUploadComplete, BDUploadRejected
};

@interface BDComposer : NSObject
+ (instancetype)pinPID:(pid_t)pid error:(int32_t *)error;
@property(nonatomic, readonly, copy) NSString *destination;
@property(nonatomic, readonly) BDUploadStatus upload;
@property(nonatomic, readonly) BOOL clipboardChanged, pasteRequested, draftRequested;
// Required at the actual clipboard, Paste and AX edit boundaries, after any
// slow inspection. Transfer owns the file identity, expiry and cancellation.
@property(nonatomic, copy) BOOL (^permit)(void);
// 1 after dispatch. Poll verify* to observe the effect, never retry dispatch.
// 1 while waiting, 2 verified, negative on failure or loss of the target.
- (int32_t)attach:(NSURL *)url;
- (int32_t)verifyAttachment:(NSURL *)url;
- (int32_t)draft:(NSString *)text;
- (int32_t)verifyDraft:(NSString *)text;
- (void)cancel;
@end
