// Scripted responses at the HTTP boundary, never direct calls to a tool.
// Any unlisted instruction must be handled by its own scenario or fail.
#pragma once
#import <Foundation/Foundation.h>

static NSString *fixtureTask(NSString *task, NSString *target) {
    NSDictionary *tool = @{@"task":task, @"target":target};
    NSData *bytes = [NSJSONSerialization dataWithJSONObject:tool options:0 error:NULL];
    return [[NSString alloc] initWithData:bytes encoding:NSUTF8StringEncoding];
}

static NSString *fixturePlan(NSString *goal) {
    if ([goal isEqual:@"Open Chrome"] || [goal isEqual:@"Open Notes"])
        return fixtureTask(@"open",[goal substringFromIndex:5]);
    if ([goal isEqual:@"How do I open Chrome?"] || [goal isEqual:@"How do I open Notes?"])
        return fixtureTask(@"guideApp",[goal containsString:@"Notes"] ? @"Notes" : @"Chrome");
    if ([goal isEqual:@"Close"]) return fixtureTask(@"close",@"");
    if ([goal isEqual:@"Where is Export?"]) return fixtureTask(@"guide",@"");
    if ([goal isEqual:@"Open Chrome and Go to Amazon"] ||
        [goal isEqual:@"Open Chrome and go to Amazon and find shoes"] ||
        [goal isEqual:@"Open Chrome and go to north.test"])
        return fixtureTask(@"control",@"Chrome");
    if ([goal isEqual:@"Click Export"] || [goal isEqual:@"Show me running shoes under $100"] ||
        [goal isEqual:@"Go to north.test and show me shoes"] ||
        [goal isEqual:@"Go to example.org and show me light jackets"] ||
        [goal isEqual:@"Go to ridge.test"] || [goal isEqual:@"Go to Amazon"] ||
        [goal isEqual:@"Show me shoes"] || [goal isEqual:@"and show me shoes"] ||
        [goal isEqual:@"Actually, running shoes under $100"] || [goal isEqual:@"Actually, walking shoes"])
        return fixtureTask(@"control",@"");
    // A proposal can be well-formed yet have no valid recent task to amend.
    if ([goal isEqual:@"Actually, Calendar"]) return fixtureTask(@"control",@"");
    if ([goal isEqual:@"Go there"])
        return fixtureTask(@"answer",@"Which app, website or item do you mean?");
    if ([goal isEqual:@"Go to http://example.org"]) return fixtureTask(@"answer",@"Please give a secure address.");
    return nil;
}

static NSData *fixtureResponse(NSString *answer, NSString *resolved) {
    NSDictionary *block = @{@"type":@"output_text", @"text":answer};
    NSDictionary *message = @{@"type":@"message",@"role":@"assistant",@"content":@[block]};
    return [NSJSONSerialization dataWithJSONObject:@{@"model":resolved,@"output":@[message]} options:0 error:nil];
}
