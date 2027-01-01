#pragma once
#import <Foundation/Foundation.h>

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
