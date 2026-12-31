// The only action on an external app's menu is Edit > Paste, after review.
// A draft is a direct value edit. Never press Return or a Send control.
#import "Composer.h"
#import "Drive.h"
#import <ApplicationServices/ApplicationServices.h>
#import <Carbon/Carbon.h>
#import <unistd.h>

enum { Waiting = 1, Verified = 2, Changed = -3, Unsafe = -4, Unverified = -7 };

// Keep a slow target from multiplying the per-call AX timeout by the number
// of nodes in its menus. Each step runs on the main thread without yielding.
static double deadline;
static void observation(void) { deadline = bd_now() + 120; }

static AXUIElementRef ax(id node) { return (__bridge AXUIElementRef)node; }

static BOOL owned(id node, pid_t pid) {
    pid_t actual = 0;
    return node && CFGetTypeID((__bridge CFTypeRef)node) == AXUIElementGetTypeID() &&
        AXUIElementGetPid(ax(node), &actual) == kAXErrorSuccess && actual == pid;
}

static id get(id node, CFStringRef key) {
    if (!node || bd_now() >= deadline) return nil;
    CFTypeRef value = NULL;
    AXUIElementSetMessagingTimeout(ax(node), 0.04f);
    AXError status = AXUIElementCopyAttributeValue(ax(node), key, &value);
    id result = CFBridgingRelease(value);
    return status == kAXErrorSuccess ? result : nil;
}

static NSString *string(id node, CFStringRef key) {
    id result = get(node, key);
    return [result isKindOfClass:NSString.class] ? result : nil;
}

static BOOL plain(NSString *label) {
    return label.length && label.length <= 256 &&
        ![label rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].length &&
        ![label rangeOfCharacterFromSet:NSCharacterSet.newlineCharacterSet].length;
}

// The AX character count suffices to reject an existing draft. Only read
// text after inserting the approved draft, to check our own edit.
static BOOL emptyField(id field) {
    return [get(field, kAXNumberOfCharactersAttribute) isEqual:@0];
}

// An arbitrary editable field is insufficient evidence of a message composer.
// Never consult its value until protection, role and purpose are established.
static BOOL composerField(id field) {
    NSString *role = string(field, kAXRoleAttribute);
    if (![role isEqual:@"AXTextArea"] && ![role isEqual:@"AXTextField"]) return NO;
    for (NSString *attribute in @[@"AXSubrole", @"AXProtectedContent"]) {
        CFTypeRef value = NULL;
        AXError status = AXUIElementCopyAttributeValue(ax(field), (__bridge CFStringRef)attribute, &value);
        id result = CFBridgingRelease(value);
        if (status == kAXErrorNoValue || status == kAXErrorAttributeUnsupported) continue;
        if (status != kAXErrorSuccess) return NO;
        if ([attribute isEqual:@"AXProtectedContent"]) {
            if (![result isEqual:@NO]) return NO;
        } else if (![result isEqual:@""] && ![result isEqual:@"AXTextEntryArea"]) return NO;
    }
    if (![get(field, kAXEnabledAttribute) isEqual:@YES]) return NO;
    BOOL matches = NO;
    for (NSString *attribute in @[@"AXTitle", @"AXDescription", @"AXPlaceholderValue", @"AXIdentifier"]) {
        NSString *label = string(field, (__bridge CFStringRef)attribute).lowercaseString;
        if (!label) continue;
        if ([label containsString:@"password"] || [label containsString:@"secure"] ||
            [label containsString:@"search"] || [label containsString:@"passcode"]) return NO;
        for (NSString *purpose in @[@"message", @"reply", @"composer", @"chat", @"ask anything"]) {
            if ([label containsString:purpose]) matches = YES;
        }
    }
    return matches;
}

static NSArray *children(id node, NSUInteger limit) {
    id list = get(node, kAXChildrenAttribute);
    return [list isKindOfClass:NSArray.class] && [list count] <= limit ? list : nil;
}

static id child(id node, pid_t pid, NSString *role, NSString *title) {
    id result = nil;
    for (id item in children(node, 64)) {
        if (!owned(item, pid) || ![string(item, kAXRoleAttribute) isEqual:role]) continue;
        if (title && ![string(item, kAXTitleAttribute) isEqual:title]) continue;
        if (result) return nil;
        result = item;
    }
    return result;
}

static BOOL pasteCommand(id item) {
    return [string(item, kAXRoleAttribute) isEqual:@"AXMenuItem"] &&
        [string(item, kAXTitleAttribute) isEqual:@"Paste"] &&
        [string(item, kAXMenuItemCmdCharAttribute).uppercaseString isEqual:@"V"] &&
        [get(item, kAXMenuItemCmdModifiersAttribute) isEqual:@0];
}

static id pasteItem(id app, pid_t pid) {
    id bar = get(app, kAXMenuBarAttribute);
    if (!owned(bar, pid)) return nil;
    id edit = child(bar, pid, @"AXMenuBarItem", @"Edit");
    id menu = child(edit, pid, @"AXMenu", nil);
    id paste = child(menu, pid, @"AXMenuItem", @"Paste");
    return pasteCommand(paste) ? paste : nil;
}

@implementation BDComposer {
    NSRunningApplication *_target;
    pid_t _pid;
    id _app, _window, _field, _container, _page;
    NSURL *_pageURL;
    NSString *_title, *_document;
    NSURL *_file;
    NSString *_draft;
    BOOL _verified;
    NSString *_marker;
    NSInteger _generation;
}

+ (instancetype)pinPID:(pid_t)pid error:(int32_t *)error {
    observation();
    if (error) *error = Changed;
    if (pid <= 0 || pid == getpid() || bd_target_pid() != pid) return nil;
    // Borrow the controller's restricted app and permission checks. A transfer
    // never runs concurrently with Control and inherits none of its grants.
    int32_t eligible = bd_control_bind();
    bd_control_clear();
    if (eligible != 1) {
        if (error) *error = eligible;
        return nil;
    }
    BDComposer *pin = [self new];
    pin->_target = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
    pin->_pid = pid;
    pin->_app = CFBridgingRelease(AXUIElementCreateApplication(pid));
    if (!owned(pin->_app, pid)) return nil;
    pin->_window = get(pin->_app, kAXFocusedWindowAttribute);
    pin->_field = get(pin->_app, kAXFocusedUIElementAttribute);
    if (!owned(pin->_window, pid) || !owned(pin->_field, pid)) return nil;
    pin->_container = get(pin->_field, kAXParentAttribute);
    pin->_title = string(pin->_window, kAXTitleAttribute);
    pin->_document = string(pin->_window, kAXDocumentAttribute) ?: @"";
    if (!owned(pin->_container, pid) || !plain(pin->_title) || !plain(pin->_target.localizedName) ||
        ![pin context:YES] || ![pin valid:YES] || !emptyField(pin->_field)) {
        if (error) *error = Unsafe;
        return nil;
    }
    NSString *app = pin->_target.localizedName;
    if (pin->_pageURL) app = [app stringByAppendingFormat:@" · %@", pin->_pageURL.host];
    pin->_destination = [NSString stringWithFormat:@"%@ — %@", app, pin->_title];
    if (error) *error = 0;
    return pin;
}

// A web app can recycle a field and a title across conversations. Pin the
// page identity and URL too, exposing only the host in the local review.
- (BOOL)context:(BOOL)initial {
    id node = _container;
    for (NSUInteger depth = 0; depth < 24 && owned(node, _pid); ++depth) {
        if ([node isEqual:_window]) return !_page;
        NSString *role = string(node, kAXRoleAttribute);
        if (!role) return NO;
        if ([role isEqual:@"AXWebArea"]) {
            id value = get(node, kAXURLAttribute);
            NSURL *url = [value isKindOfClass:NSURL.class] ? value :
                [value isKindOfClass:NSString.class] ? [NSURL URLWithString:value] : nil;
            if (![url.scheme.lowercaseString isEqual:@"https"] || !plain(url.host)) return NO;
            if (initial) { _page = node; _pageURL = url; }
            return [_page isEqual:node] && [_pageURL isEqual:url];
        }
        node = get(node, kAXParentAttribute);
    }
    return NO;
}

- (BOOL)foreground:(BOOL)allowStudio {
    NSRunningApplication *front = NSWorkspace.sharedWorkspace.frontmostApplication;
    return bd_now() < deadline && _target && !_target.terminated && !_target.hidden && _target.processIdentifier == _pid &&
        [_target isEqual:[NSRunningApplication runningApplicationWithProcessIdentifier:_pid]] &&
        ([front isEqual:_target] || (allowStudio && front.processIdentifier == getpid())) &&
        bd_target_pid() == _pid && AXIsProcessTrusted() && !IsSecureEventInputEnabled();
}

- (BOOL)valid:(BOOL)allowStudio {
    return [self foreground:allowStudio] &&
        [_window isEqual:get(_app, kAXFocusedWindowAttribute)] &&
        [_title isEqual:string(_window, kAXTitleAttribute)] &&
        [_document isEqual:(string(_window, kAXDocumentAttribute) ?: @"")] &&
        [_field isEqual:get(_app, kAXFocusedUIElementAttribute)] &&
        [_window isEqual:get(_field, kAXWindowAttribute)] &&
        [_container isEqual:get(_field, kAXParentAttribute)] && composerField(_field) && [self context:NO] &&
        [self foreground:allowStudio];
}

// Only inspect attachment metadata near the pinned composer. A filename in
// the draft or an earlier message is never evidence of a newly attached file.
- (int)attachment:(NSURL *)url {
    NSString *role = string(_container, kAXRoleAttribute);
    if (![role isEqual:@"AXGroup"] && ![role isEqual:@"AXForm"] && ![role isEqual:@"AXScrollArea"]) return -1;
    NSArray *list = children(_container, 24);
    if (![list containsObject:_field]) return -1;
    NSMutableArray *queue = [list mutableCopy];
    NSString *name = url.lastPathComponent;
    for (NSUInteger i = 0; i < queue.count; ++i) {
        id element = queue[i];
        if ([element isEqual:_field]) continue;
        if (!owned(element, _pid)) return -1;
        NSString *kind = string(element, kAXRoleAttribute);
        if ([kind isEqual:@"AXGroup"] || [kind isEqual:@"AXList"]) {
            NSArray *nested = children(element, 24);
            if (!nested || queue.count + nested.count > 32) return -1;
            [queue addObjectsFromArray:nested];
        }
        if ([string(element, kAXFilenameAttribute).lastPathComponent isEqual:name]) return 1;
        if (![kind isEqual:@"AXButton"]) continue;
        for (NSString *key in @[@"AXTitle", @"AXDescription"]) {
            NSString *label = string(element, (__bridge CFStringRef)key);
            for (NSString *prefix in @[@"Remove ", @"Remove file ", @"Remove attachment "]) {
                if ([label isEqual:[prefix stringByAppendingString:name]]) return 1;
            }
        }
    }
    return 0;
}

// Never read or save previous clipboard payloads. The review explicitly
// authorizes replacement. A subsequent user copy must survive cleanup.
- (BOOL)ownsClipboard {
    if (!_marker) return NO;
    NSPasteboard *board = NSPasteboard.generalPasteboard;
    return board.changeCount == _generation && [board.types containsObject:_marker];
}

- (void)clearClipboard {
    if ([self ownsClipboard]) [NSPasteboard.generalPasteboard clearContents];
    _marker = nil;
}

- (int32_t)attach:(NSURL *)url {
    observation();
    if (_file || _draft || !url.isFileURL || !plain(url.lastPathComponent)) return Unsafe;
    if (![self valid:NO]) return Changed;
    id paste = pasteItem(_app, _pid);
    if (!paste || [self attachment:url] != 0) return Unsafe;
    NSPasteboard *board = NSPasteboard.generalPasteboard;
    if ([board.types containsObject:@"org.nspasteboard.ConcealedType"]) return Unsafe;
    NSPasteboardItem *item = [NSPasteboardItem new];
    NSString *marker = [@"app.blooddrive.transfer." stringByAppendingString:NSUUID.UUID.UUIDString];
    if (![item setString:url.absoluteString forType:NSPasteboardTypeFileURL] ||
        ![item setData:NSData.data forType:@"org.nspasteboard.TransientType"] ||
        ![item setData:NSData.data forType:marker]) return Unsafe;
    if (![self valid:NO] || !emptyField(_field) || ![self foreground:NO]) return Changed;
    _file = [url copy];
    [board prepareForNewContentsWithOptions:NSPasteboardContentsCurrentHostOnly];
    if (![board writeObjects:@[item]]) return Unsafe;
    _generation = board.changeCount;
    _marker = marker;
    if (!pasteCommand(paste) || ![self valid:NO] || !emptyField(_field) ||
        ![self ownsClipboard] || ![self foreground:NO]) {
        [self clearClipboard];
        return Changed;
    }
    if (AXUIElementPerformAction(ax(paste), kAXPressAction) != kAXErrorSuccess) {
        [self clearClipboard];
        return Unverified;
    }
    return Waiting;
}

- (int32_t)verifyAttachment:(NSURL *)url {
    observation();
    if (![_file isEqual:url]) return Unsafe;
    if (![self valid:NO]) { [self clearClipboard]; return Changed; }
    int found = [self attachment:url];
    if (found == 0 && !_verified && [self ownsClipboard]) return Waiting;
    [self clearClipboard];
    _verified = found == 1 && [self valid:NO];
    return _verified ? Verified : Unverified;
}

- (int32_t)draft:(NSString *)text {
    observation();
    if (_draft || (_file && !_verified) || !text.length ||
        [text lengthOfBytesUsingEncoding:NSUTF8StringEncoding] > 4096 ||
        [text rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].length ||
        [text rangeOfCharacterFromSet:NSCharacterSet.newlineCharacterSet].length) return Unsafe;
    if (![self valid:NO]) return Changed;
    Boolean writable = false;
    if (AXUIElementIsAttributeSettable(ax(_field), kAXValueAttribute, &writable) != kAXErrorSuccess ||
        !writable || (_file && [self attachment:_file] != 1)) return Unsafe;
    if (![self valid:NO] || !emptyField(_field) ||
        ![self foreground:NO]) return Changed;
    _draft = [text copy];
    if (AXUIElementSetAttributeValue(ax(_field), kAXValueAttribute,
                                    (__bridge CFStringRef)_draft) != kAXErrorSuccess) return Unverified;
    return Waiting;
}

- (int32_t)verifyDraft:(NSString *)text {
    observation();
    if (![_draft isEqual:text]) return Unsafe;
    if (![self valid:NO]) return Changed;
    if (_file && [self attachment:_file] != 1) return Unverified;
    NSString *value = string(_field, kAXValueAttribute);
    if ([value isEqual:@""]) return Waiting;
    return [value isEqual:text] && [self valid:NO] ? Verified : Unverified;
}

- (void)cancel {
    [self clearClipboard];
    _target = nil;
    _window = _app = _field = _container = _page = nil;
    _pageURL = nil;
    _file = nil;
    _draft = _destination = _title = _document = nil;
}

- (void)dealloc { [self clearClipboard]; }
@end
