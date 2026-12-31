// All documents and URLs are synthetic. No browser, network or permissions.
#import "../mac/Discovery.h"
#include <assert.h>
#ifdef NDEBUG
#error "Search form QA must run with assertions"
#endif

static NSString *const source = @"https://shop.example/";
static NSString *const basic = @"<form action='/search'><input name=q></form>";
static NSUInteger cases;

static void check(NSString *html, NSString *page, NSString *query, NSString *expected) {
    NSURL *url = bd_search_url([html dataUsingEncoding:NSUTF8StringEncoding], [NSURL URLWithString:page], query);
    ++cases;
    if (expected ? ![expected isEqual:url.absoluteString] : url != nil) {
        NSLog(@"Case %lu, expected %@, got %@", (unsigned long)cases, expected, url);
        abort();
    }
    if (!url) return;
    assert(!url.baseURL && !url.user && !url.password && !url.port && !url.fragment);
    assert([url.scheme isEqual:@"https"] && [url.host isEqual:@"shop.example"]);
    NSURLComponents *parts = [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO];
    assert(parts.queryItems.count == 1 && [parts.queryItems.firstObject.value isEqual:query]);
}

static void reject(NSString *html) {
    check(html, source, @"boots", nil);
}

static void accepted(void) {
    check(@"<!doctype html><html><body><form role='search' action='/s/ref=nb_sb_noss' method='GET'>"
           "<select name='category'><option selected value='abc'>All</option></select>"
           "<input type=hidden name=token value=private><input type=hidden name=field-keywords value=old>"
           "<input name='field-keywords' type=text placeholder='Search…' value='other'>"
           "<input type=submit value=Go name=action></form></body></html>",
          source, @"C++ & 50% / #?=猫", @"https://shop.example/s/ref=nb_sb_noss?field-keywords=C%2B%2B%20%26%2050%25%20%2F%20%23%3F%3D%E7%8C%AB");
    check(@"<FORM METHOD=GeT ACTION='https://SHOP.example/find?token=private&amp;next=external#here'>"
           "<input type=search name=term><button type=submit>Find</button></FORM>",
          source, @"  a+b  ", @"https://shop.example/find?term=%20%20a%2Bb%20%20");
    check(@"<form name=search action=results><input type=text name=k></form>",
          @"https://shop.example/catalog/index.html", @"boots", @"https://shop.example/catalog/results?k=boots");
    check(@"<form><label for=i>Search products</label><input id=i name=text></form>",
          @"https://shop.example/?discard=this#also", @"boots", @"https://shop.example/?text=boots");
    check(@"<label for=x>Site search</label><form action='./search'><input id=x name=phrase></form>",
          source, @"boots", @"https://shop.example/search?phrase=boots");
    check(@"<form action='/lookup'><label>Search… <input name=words></label></form>",
          source, @"boots", @"https://shop.example/lookup?words=boots");
    check(@"<form role=search><input name=s></form>", source, @"boots", @"https://shop.example/?s=boots");
    check(@"<form action=/search><input role=searchbox name=term></form>",
          source, @"boots", @"https://shop.example/search?term=boots");
    check(@"<form action='/en-us/search/'><input aria-label='Search books' name=terms></form>",
          source, @"boots", @"https://shop.example/en-us/search/?terms=boots");
    check(@"<form method=post action='/newsletter'><input type=email name=email></form>"
           "<form method=get action='/search.php'><input name=search_query></form>",
          source, @" boots", @"https://shop.example/search.php?search_query=%20boots");
    check(@"<!--<form><input name=q></form>--><script>let fake='<form><input name=q></form>';</script>"
           "<form action='/search'><input name='&#x71;'></form>",
          source, @"tea&next=https://other.example", @"https://shop.example/search?q=tea%26next%3Dhttps%3A%2F%2Fother.example");
}

static void rejected(void) {
    for (NSString *action in @[@"http://shop.example/search", @"https://shop.example:443/search",
            @"https://shop.example:/search", @"https://shop.example.other.example/search",
            @"https://shop.example@other.example/search", @"https://other.example@shop.example/search",
            @"https://user:pass@shop.example/search", @"//shop.example/search", @"//other.example/search",
            @"https://other.example/search", @"https://www.shop.example/search", @"https://shop.example//other.example",
            @"&#47;&#47;other.example/search", @"\\\\other.example\\search", @"javascript:evil()",
            @"data:text/html,hello", @"file:///search", @"/search/../checkout", @"/delete", @"/search/delete",
            @"/buy", @"/add-to-cart", @"/sign-in", @"/search;token=private", @"/s/token=private", @"/s/ref=private",
            @"/search/%2E%2E/delete", @"/%64elete", @"/%2fother.example/search", @"#script"]) {
        reject([NSString stringWithFormat:@"<form role=search action='%@'><input name=q></form>", action]);
    }
    for (NSString *page in @[@"http://shop.example/", @"https://a:b@shop.example/", @"https://shop.example:443/",
            @"https://localhost/", @"https://127.0.0.1/", @"https://host.internal/", @"file:///empty",
            @"https://shop.example:/", @"https://shop%2eexample/", @"https://@shop.example/"]) {
        check(basic, page, @"boots", nil);
    }
    for (NSString *attr in @[@"method=POST", @"method=dialog", @"method=put", @"hidden",
                             @"aria-hidden=true", @"style='display: none'", @"inert"]) {
        reject([NSString stringWithFormat:@"<form action=/search %@><input name=q></form>", attr]);
    }
    for (NSString *attr in @[@"type=hidden name=q", @"type=password name=q", @"type=email name=q", @"name=username",
            @"name=password", @"type=search name=token", @"name=next", @"name=delete", @"name='q&amp;secret'",
            @"type=search", @"name=q disabled", @"name=q readonly", @"name=q form=other",
            @"name=q autocomplete=one-time-code", @"name=q autocomplete=current-password",
            @"name=q placeholder='Search or enter address'", @"name=q aria-label=Password"]) {
        reject([NSString stringWithFormat:@"<form role=search action=/search><input %@></form>", attr]);
    }
    for (NSString *extra in @[@"<input name=other>", @"<textarea></textarea>", @"<input name=q>",
            @"<input type=password>", @"<input type=submit formaction='/delete'>",
            @"<button formmethod=post>Search</button>", @"<button formaction='https://other.example/'>Search</button>",
            @"<button>Delete</button>", @"<button>Search</button><button>Go</button>", @"<input type=image>",
            @"<button value=delete>Search</button>", @"<input type=hidden name=password>",
            @"<button type=hidden>Buy</button><button>Go</button>"]) {
        reject([NSString stringWithFormat:@"<form action=/search><input name=q>%@</form>", extra]);
    }
    reject([basic stringByAppendingString:basic]);
    reject([@"<title>Robot Check</title>" stringByAppendingString:basic]);
    reject([@"<h1>Sign in to continue</h1>" stringByAppendingString:basic]);
    reject([@"<base href='https://other.example/'>" stringByAppendingString:basic]);
    reject(@"<form id=s action=/search><input name=q></form><button form=s formaction=/buy>Go</button>");
    reject(@"<form action='/search'><input name=text></form>");
    reject(@"<form action='/search'><input name=q id=x></form><label for=x>Password</label>");
    reject(@"<label for=x>Search</label><label for=x>Username</label><form><input name=q id=x></form>");
    reject(@"<form method=get method=post action='/search'><input name=q></form>");
    reject(@"<form action='/search' action='/buy'><input name=q></form><main></main>");
    reject(@"<form action='/search'><input name=q");
    reject(@"<form><input type=text placeholder='Search…' name=message></form>");
    reject(@"<template><form><input name=q></form></template>");
    reject(@"<noscript><form><input name=q></form></noscript>");
    reject(@"<script>document.write('<form action=\"/search\"><input name=q></form>')</script>");
    reject(@"<!DOCTYPE html [<!ENTITY x SYSTEM 'https://never.invalid/'>]><form action='/search'><input name='&x;'></form>");
    reject(@"");
    reject(@"<html><p>A homepage without a form.</p></html>");
    for (NSString *bad in @[@"", @"   ", @"a\nb", @"a\u2028b", @"x\u202Ey",
            [@"x" stringByPaddingToLength:301 withString:@"x" startingAtIndex:0]]) check(basic, source, bad, nil);
    NSMutableData *bytes = [[basic dataUsingEncoding:NSUTF8StringEncoding] mutableCopy];
    [bytes appendBytes:"\0" length:1];
    assert(!bd_search_url(bytes, [NSURL URLWithString:source], @"boots"));
    bytes.length = 2 * 1024 * 1024 + 1;
    memset((char *)bytes.mutableBytes + basic.length, ' ', bytes.length - basic.length);
    assert(!bd_search_url(bytes, [NSURL URLWithString:source], @"boots"));
}

int main(void) {
    @autoreleasepool {
        accepted();
        rejected();
        printf("Search form QA passed (%lu URL cases, NUL and size limits).\n", (unsigned long)cases);
    }
    return 0;
}
