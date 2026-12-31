// Read only the public search endpoint and field name. There is no browser,
// script execution, form submission, cookie store or network client here.
#import "Discovery.h"
#include <libxml/HTMLparser.h>

static BOOL tag(xmlNode *node, const char *name) {
    return xmlStrEqual(node->name, BAD_CAST name);
}

static BOOL has(xmlNode *node, const char *key) {
    return xmlHasProp(node, BAD_CAST key) != NULL;
}

static NSString *attr(xmlNode *node, const char *key) {
    xmlChar *value = xmlGetProp(node, BAD_CAST key);
    if (!value) return @"";
    NSString *text = [NSString stringWithUTF8String:(const char *)value];
    xmlFree(value);
    return text ?: @"";
}

static NSString *labelText(xmlNode *node) {
    xmlChar *value = xmlNodeGetContent(node);
    if (!value) return @"";
    NSString *text = [NSString stringWithUTF8String:(const char *)value];
    xmlFree(value);
    return [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
}

static BOOL matches(NSString *text, NSString *pattern) {
    return text.length && [text rangeOfString:pattern options:NSRegularExpressionSearch].location != NSNotFound;
}

// Never treat markup from an inert template, fallback, frame or hidden
// control as the page's search box. Static inspection cannot resolve CSS.
static BOOL visible(xmlNode *node) {
    for (; node && node->type == XML_ELEMENT_NODE; node = node->parent) {
        if (tag(node, "template") || tag(node, "noscript") || tag(node, "iframe") ||
            tag(node, "textarea") || tag(node, "svg") || tag(node, "object") ||
            has(node, "hidden") || has(node, "inert") || has(node, "disabled") ||
            [attr(node, "aria-hidden").lowercaseString isEqual:@"true"] ||
            [attr(node, "aria-disabled").lowercaseString isEqual:@"true"] ||
            matches(attr(node, "style"), @"(?i)(display\\s*:\\s*none|visibility\\s*:\\s*hidden)")) return NO;
    }
    return YES;
}

static xmlNode *nextElement(xmlNode *node, xmlNode *root) {
    xmlNode *child = xmlFirstElementChild(node);
    if (child) return child;
    while (node && node != root) {
        xmlNode *sibling = xmlNextElementSibling(node);
        if (sibling) return sibling;
        node = node->parent;
    }
    return NULL;
}

static BOOL searchLabel(NSString *label) {
    return matches(label, @"(?i)^\\s*(?:search\\b(?!\\s+or\\b)|(?:site|catalog|product) search\\b|type to search\\b)");
}

static BOOL conflicting(NSString *text) {
    return matches(text, @"(?i)password|passcode|one.time|captcha|e.?mail|username|sign.?in|log.?in|"
                         "message|comment|recipient|address|search or |delete|remove|subscribe|checkout|purchase");
}

static BOOL searchField(xmlNode *field, xmlNode *form, NSDictionary *labels) {
    NSString *key = attr(field, "name");
    NSNumber *labelled = labels[attr(field, "id")];
    if ([labelled isEqual:@NO] || !matches(key, @"^[a-zA-Z][a-zA-Z0-9_-]{0,63}\\z") || !visible(field) ||
        has(field, "readonly") || [attr(field, "aria-readonly").lowercaseString isEqual:@"true"] ||
        ![@[@"", @"off", @"on"] containsObject:attr(field, "autocomplete").lowercaseString]) return NO;

    // A field key is also server input. Do not turn an arbitrary parameter
    // (e.g. a redirect, credential or action) into the user's query.
    BOOL named = matches(key, @"(?i)^(?:q|query|(?:field[-_])?keywords?|(?:site[-_])?search"
                              "(?:[-_]?(?:text|query|terms?|keywords?|string|phrase))?)\\z");
    if (!named && !matches(key, @"(?i)^(?:s|k|p|text|terms?|words?|phrase|find|needle|input|value)\\z")) return NO;
    BOOL identified = named || [attr(field, "type").lowercaseString isEqual:@"search"] ||
        [attr(field, "role").lowercaseString isEqual:@"searchbox"] ||
        [attr(form, "role").lowercaseString isEqual:@"search"] ||
        matches(attr(form, "name"), @"(?i)^search(?:[-_]?form)?\\z") ||
        labelled.boolValue;
    for (NSString *label in @[attr(field, "placeholder"), attr(field, "aria-label"),
                              attr(field, "title"), attr(form, "aria-label")]) {
        if (conflicting(label)) return NO;
        identified |= searchLabel(label);
    }
    for (xmlNode *n = field->parent; n != form; n = n->parent) {
        if (!tag(n, "label") || has(n, "for")) continue;
        NSString *label = labelText(n);
        if (conflicting(label)) return NO;
        identified |= searchLabel(label);
    }
    return identified;
}

static NSString *searchKey(xmlNode *form, NSDictionary *labels, NSSet *linked) {
    if (![@[@"", @"get"] containsObject:attr(form, "method").lowercaseString] ||
        [linked containsObject:attr(form, "id")] || !visible(form)) return nil;
    xmlNode *field = NULL;
    BOOL submit = NO;
    for (xmlNode *n = xmlFirstElementChild(form); n; n = nextElement(n, form)) {
        if (tag(n, "form") || tag(n, "textarea")) return nil;
        BOOL button = tag(n, "button");
        if (!button && !tag(n, "input")) continue;
        if (has(n, "form") || has(n, "formaction") || has(n, "formmethod") ||
            has(n, "formtarget") || has(n, "formenctype")) return nil;
        NSString *type = attr(n, "type").lowercaseString;
        if (!button && [type isEqual:@"hidden"]) {
            if (matches(attr(n, "name"), @"(?i)password|passcode|username|one.time|captcha")) return nil;
            continue;
        }
        if ([type isEqual:@"button"]) continue;
        if ([type isEqual:@"submit"] || (button && !type.length)) {
            if (submit || conflicting(attr(n, "name")) || conflicting(attr(n, "value"))) return nil;
            submit = YES;
            for (NSString *label in @[button ? labelText(n) : attr(n, "value"),
                                      attr(n, "title"), attr(n, "aria-label")]) {
                if (conflicting(label)) return nil;
                if (label.length && !searchLabel(label) &&
                    !matches(label, @"(?i)^\\s*(?:go|find|submit)[!.…]?\\s*\\z")) return nil;
            }
        } else if (!button && (!type.length || [type isEqual:@"text"] || [type isEqual:@"search"])) {
            if (field) return nil;
            field = n;
        } else return nil;
    }
    return field && searchField(field, form, labels) ? attr(field, "name") : nil;
}

static NSString *searchPath(NSString *action, NSURL *source, NSString *origin) {
    if (action.length > 2048 || [action hasPrefix:@"#"]) return nil;
    // A GET form replaces the action query. Never inherit its parameters or
    // a fragment, even if they appear to be necessary for the search.
    NSRange cut = [action rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"?#"]];
    if (cut.length) action = [action substringToIndex:cut.location];
    if (![action canBeConvertedToEncoding:NSASCIIStringEncoding]) return nil;
    NSString *path = [NSURLComponents componentsWithURL:source resolvingAgainstBaseURL:YES].percentEncodedPath;
    if ([action.lowercaseString hasPrefix:@"https://"]) {
        if ([action.lowercaseString isEqual:origin]) action = @"/";
        else if ([action.lowercaseString hasPrefix:[origin stringByAppendingString:@"/"]])
            action = [action substringFromIndex:origin.length];
        else return nil;
    }
    if ([action hasPrefix:@"/"]) path = action;
    else if (action.length) {
        if ([action hasPrefix:@"./"]) action = [action substringFromIndex:2];
        NSRange slash = [path rangeOfString:@"/" options:NSBackwardsSearch];
        path = [(slash.length ? [path substringToIndex:NSMaxRange(slash)] : @"/") stringByAppendingString:action];
    }
    if (!path.length) path = @"/";
    // Require a conventional, read-only search route. Never give a page
    // carte blanche to name an arbitrary same-origin GET endpoint.
    if ([path isEqual:@"/"]) return path;
    return matches(path, @"(?i)^/(?:[a-z]{2}(?:-[a-z]{2})?/)?(?:(?:shop|store|catalog|products|site)/)?"
                         "(?:s|search|search[-_]?results|results|find|lookup|query|catalog|products)"
                         "(?:\\.(?:html?|php|aspx?))?(?:/ref=[a-z]{1,6}(?:_[a-z]{1,6}){1,3})?/?\\z") ? path : nil;
}

static NSURL *extract(xmlNode *root, NSURL *source, NSString *origin, NSString *encoded) {
    xmlNode *forms[128];
    size_t count = 0, nodes = 0, descriptions = 0, controls = 0;
    NSMutableDictionary *labels = [NSMutableDictionary dictionary];
    NSMutableSet *linked = [NSMutableSet set];
    // A button outside a form may change its action or method by ID.
    // Collect those associations before considering any candidate.
    for (xmlNode *n = root; n; n = nextElement(n, root)) @autoreleasepool {
        if (++nodes > 65536) return nil;
        if ((tag(n, "input") || tag(n, "button")) && ++controls > 1024) return nil;
        if ((tag(n, "label") || tag(n, "h1") || tag(n, "title")) && ++descriptions > 512) return nil;
        if (tag(n, "base") && has(n, "href")) return nil;
        if (has(n, "form")) [linked addObject:attr(n, "form")];
        if (tag(n, "form")) {
            if (count == sizeof(forms) / sizeof(*forms)) return nil;
            forms[count++] = n;
        } else if (tag(n, "label") && has(n, "for") && visible(n)) {
            NSString *text = labelText(n), *target = attr(n, "for");
            if (!target.length) continue;
            if (conflicting(text)) labels[target] = @NO;
            else if (!labels[target] && searchLabel(text)) labels[target] = @YES;
        } else if ((tag(n, "title") || tag(n, "h1")) && visible(n) &&
                   matches(labelText(n), @"(?i)captcha|robot check|verify (?:that )?you|human verification|"
                                         "security check|sign.?in|log.?in|authentication required")) return nil;
        else if (tag(n, "input") && [attr(n, "type").lowercaseString isEqual:@"password"] && visible(n)) return nil;
    }
    NSURL *result = nil;
    for (size_t i = 0; i < count; ++i) {
        NSString *key = searchKey(forms[i], labels, linked);
        if (!key) continue;
        NSString *path = searchPath(attr(forms[i], "action"), source, origin);
        if (!path || result) return nil;
        result = [NSURL URLWithString:[NSString stringWithFormat:@"%@%@?%@=%@", origin, path, key, encoded]];
    }
    return result;
}

// The system HTML4 parser also reports ordinary HTML5 tags as errors.
// Inspect each diagnostic locally so a later unknown tag cannot mask
// duplicate attributes or a truncated start tag.
static void parseError(void *context, const char *message, ...) {
    (void)message;
    htmlParserCtxtPtr parser = context;
    if (!parser || !parser->_private) return;
    const xmlError *error = xmlCtxtGetLastError(parser);
    if (!error || error->code == XML_ERR_ATTRIBUTE_REDEFINED || error->code == XML_ERR_GT_REQUIRED ||
        error->code == XML_ERR_TAG_NOT_FINISHED || error->code == XML_ERR_ATTRIBUTE_NOT_FINISHED ||
        error->level == XML_ERR_FATAL) *(BOOL *)parser->_private = NO;
}

NSURL *bd_search_url(NSData *html, NSURL *source, NSString *query) {
    if (!html.length || html.length > 2 * 1024 * 1024 || memchr(html.bytes, 0, html.length) ||
        ![query stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length ||
        [query lengthOfBytesUsingEncoding:NSUTF8StringEncoding] > 300 ||
        [query rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].length ||
        [query rangeOfCharacterFromSet:NSCharacterSet.newlineCharacterSet].length) return nil;
    NSString *host = source.host.lowercaseString;
    if (![source.scheme.lowercaseString isEqual:@"https"] || source.port || source.user || source.password ||
        host.length > 253 || !matches(host, @"^(?:(?!xn--)[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\\.)+"
                                           "(?!(?:local|localhost|lan|home|corp|internal|arpa|onion)\\z)[a-z]{2,63}\\z")) return nil;
    NSString *origin = [@"https://" stringByAppendingString:host];
    NSString *raw = source.absoluteString.lowercaseString;
    if (source.baseURL || ![raw hasPrefix:origin] || (raw.length > origin.length &&
        ![[NSCharacterSet characterSetWithCharactersInString:@"/?#"] characterIsMember:[raw characterAtIndex:origin.length]]))
        return nil;
    NSCharacterSet *unreserved = [NSCharacterSet characterSetWithCharactersInString:
        @"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~"];
    NSString *encoded = [query stringByAddingPercentEncodingWithAllowedCharacters:unreserved];
    if (!encoded.length) return nil;

    // HTML mode uses only built-in HTML entities. No DTD loading, XML
    // substitution, XInclude, encoding switches or remote resources.
    int options = HTML_PARSE_NONET | HTML_PARSE_NODEFDTD | HTML_PARSE_IGNORE_ENC |
                  HTML_PARSE_NOWARNING | HTML_PARSE_COMPACT;
    htmlParserCtxtPtr parser = htmlNewParserCtxt();
    if (!parser) return nil;
    BOOL valid = YES;
    parser->_private = &valid;
    parser->sax->error = parseError;
    htmlDocPtr doc = htmlCtxtReadMemory(parser, html.bytes, (int)html.length, NULL, "UTF-8", options);
    htmlFreeParserCtxt(parser);
    NSURL *url = doc && valid ? extract(xmlDocGetRootElement(doc), source, origin, encoded) : nil;
    xmlFreeDoc(doc);
    return url;
}
