#pragma once
#import <Foundation/Foundation.h>
#include <stdint.h>

// Main thread. The caller owns the focused field, instruction revision and
// dispatch fence. Dismiss on any change, even when the new text is identical.
// Poll with the original monotonic deadline (ms). 1 pending, 2 approved once,
// -8 cancelled or no longer safe to review. Neither call dispatches input.
int32_t bd_visible_review(NSString *literal, BOOL address, double expires);
void bd_visible_dismiss(void);

// Both local review surfaces must be able to show the entire literal as data.
// Never strip controls, ellipsize or otherwise approve a different string.
static inline BOOL bd_reviewable_literal(NSString *value, NSUInteger limit) {
    if (!value.length || value.length > limit) return NO;
    NSUInteger bytes = [value lengthOfBytesUsingEncoding:NSUTF8StringEncoding];
    if (!bytes || bytes > limit) return NO;
    NSMutableCharacterSet *unsafe = [NSCharacterSet.controlCharacterSet mutableCopy];
    [unsafe formUnionWithCharacterSet:NSCharacterSet.newlineCharacterSet];
    [unsafe addCharactersInRange:NSMakeRange(0xf700,0x200)];
    [unsafe addCharactersInString:@"\ufffd"];
    return [value rangeOfCharacterFromSet:unsafe].location == NSNotFound &&
           [value stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet].length > 0;
}
