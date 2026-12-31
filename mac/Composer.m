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
static void observation(void) { deadline = bd_now() + 100; }

static AXUIElementRef ax(id node) { return (__bridge AXUIElementRef)node; }

static BOOL owned(id node, pid_t pid) {
    pid_t actual = 0;
    return node && CFGetTypeID((__bridge CFTypeRef)node) == AXUIElementGetTypeID() &&
        AXUIElementGetPid(ax(node), &actual) == kAXErrorSuccess && actual == pid;
}

static id attribute(id node, CFStringRef key, id absent) {
    double remaining = deadline - bd_now();
    if (!node || remaining <= 1) return nil;
    CFTypeRef value = NULL;
    AXUIElementSetMessagingTimeout(ax(node), (float)(MIN(remaining,40.0) / 1000.0));
    AXError status = AXUIElementCopyAttributeValue(ax(node), key, &value);
    id result = CFBridgingRelease(value);
    if (status == kAXErrorNoValue || status == kAXErrorAttributeUnsupported) return absent;
    return status == kAXErrorSuccess ? result : nil;
}

static id get(id node, CFStringRef key) { return attribute(node, key, nil); }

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
    for (NSString *key in @[@"AXSubrole", @"AXProtectedContent"]) {
        id result = attribute(field, (__bridge CFStringRef)key, NSNull.null);
        if (result == NSNull.null) continue;
        if ([key isEqual:@"AXProtectedContent"]) {
            if (![result isEqual:@NO]) return NO;
        } else if (![result isEqual:@""] && ![result isEqual:@"AXTextEntryArea"]) return NO;
    }
    if (![get(field, kAXEnabledAttribute) isEqual:@YES]) return NO;
    BOOL matches = NO;
    for (NSString *key in @[@"AXTitle", @"AXDescription", @"AXPlaceholderValue", @"AXIdentifier"]) {
        id value = attribute(field, (__bridge CFStringRef)key, @"");
        if (![value isKindOfClass:NSString.class]) return NO;
        NSString *label = [value lowercaseString];
        if ([label containsString:@"password"] || [label containsString:@"secure"] ||
            [label containsString:@"search"] || [label containsString:@"passcode"] ||
            [label containsString:@"verification code"] || [label containsString:@"one-time"] ||
            [label containsString:@"credit card"]) return NO;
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

// Recycled fields can keep the same title while a different thread loads.
// Pin native document and composer metadata locally. A read failure is not
// equivalent to an absent optional attribute.
static NSArray *threadIdentity(id window, id container, id field) {
    id document = attribute(window, kAXDocumentAttribute, @"");
    id groupID = attribute(container, kAXIdentifierAttribute, @"");
    id groupTitle = attribute(container, kAXTitleAttribute, @"");
    id fieldID = attribute(field, kAXIdentifierAttribute, @"");
    if (![document isKindOfClass:NSString.class] || ![groupID isKindOfClass:NSString.class] ||
        ![groupTitle isKindOfClass:NSString.class] || ![fieldID isKindOfClass:NSString.class]) return nil;
    return @[[document copy], [groupID copy], [groupTitle copy], [fieldID copy]];
}

// Never infer success from a progress percentage, animation, filename or
// unqualified text elsewhere in the chat. Accept explicit AX status only.
static BDUploadStatus uploadLabel(NSString *label) {
    NSString *value = label.lowercaseString;
    if ([value isEqual:@"upload complete"] || [value isEqual:@"upload completed"] ||
        [value isEqual:@"uploaded"]) return BDUploadComplete;
    if ([value isEqual:@"uploading"] || [value isEqual:@"upload pending"] ||
        [value hasPrefix:@"uploading "]) return BDUploadInProgress;
    if ([value isEqual:@"failed"] || [value isEqual:@"error"] || [value isEqual:@"rejected"])
        return BDUploadRejected;
    for (NSString *error in @[@"upload failed", @"upload error", @"upload rejected", @"failed to upload",
                               @"file rejected", @"file too large", @"could not upload", @"retry upload"]) {
        if ([value containsString:error]) return BDUploadRejected;
    }
    return BDUploadUnknown;
}

@implementation BDComposer {
    NSRunningApplication *_target;
    pid_t _pid;
    id _app, _window, _field, _container, _page;
    NSURL *_pageURL;
    NSString *_title;
    NSArray *_thread;
    NSURL *_file;
    NSString *_draft;
    BOOL _verified;
    id _chip;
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
    if (!owned(pin->_container, pid) || !plain(pin->_title) || !plain(pin->_target.localizedName) ||
        !(pin->_thread = threadIdentity(pin->_window, pin->_container, pin->_field)) ||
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
            if (![url.scheme.lowercaseString isEqual:@"https"] || !plain(url.host) ||
                url.user || url.password) return NO;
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
        [_thread isEqual:threadIdentity(_window, _container, _field)] &&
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
    id match = nil;
    BDUploadStatus status = BDUploadUnknown;
    for (NSUInteger i = 0; i < queue.count; ++i) {
        id element = queue[i];
        if ([element isEqual:_field]) continue;
        if (!owned(element, _pid)) return -1;
        NSString *kind = string(element, kAXRoleAttribute);
        if (!kind) return -1;
        if ([kind isEqual:@"AXProgressIndicator"]) status = BDUploadInProgress;
        if ([kind isEqual:@"AXGroup"] || [kind isEqual:@"AXList"]) {
            NSArray *nested = children(element, 24);
            if (!nested || queue.count + nested.count > 32) return -1;
            [queue addObjectsFromArray:nested];
        }
        NSString *filename = attribute(element, kAXFilenameAttribute, @"");
        if (![filename isKindOfClass:NSString.class]) return -1;
        BOOL candidate = filename.length > 0;
        if (candidate && ![filename isEqual:name] && ![filename isEqual:url.path]) return -1;
        BOOL complete = NO;
        for (NSString *key in @[@"AXTitle", @"AXDescription", @"AXValueDescription", @"AXHelp"]) {
            NSString *label = attribute(element, (__bridge CFStringRef)key, @"");
            if (![label isKindOfClass:NSString.class]) return -1;
            if (!label.length || [label isEqual:name]) continue;
            if ([kind isEqual:@"AXButton"] && [label hasPrefix:@"Remove "]) {
                for (NSString *prefix in @[@"Remove ", @"Remove file ", @"Remove attachment "]) {
                    if ([label isEqual:[prefix stringByAppendingString:name]]) candidate = YES;
                }
            }
            switch (uploadLabel(label)) {
                case BDUploadRejected: _upload = BDUploadRejected; return -1;
                case BDUploadInProgress: status = BDUploadInProgress; break;
                case BDUploadComplete: complete = YES; break;
                case BDUploadUnknown: break;
            }
        }
        if (!candidate) continue;
        if (match || (_chip && ![_chip isEqual:element])) return -1;
        match = element;
        if (complete && status != BDUploadInProgress) status = BDUploadComplete;
    }
    if (bd_now() >= deadline || _upload == BDUploadRejected) return -1;
    if (!match) return 0;
    if (_pasteRequested) {
        _chip = match;
        _upload = status;
    }
    return 1;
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

- (BOOL)permitted {
    return _permit && _permit() && [self foreground:NO];
}

- (int32_t)attach:(NSURL *)url {
    observation();
    if (_file || _draft || !url.isFileURL || !plain(url.lastPathComponent)) return Unsafe;
    if (![self valid:NO]) return Changed;
    id paste = pasteItem(_app, _pid);
    if (!paste || [self attachment:url] != 0) return Unsafe;
    NSPasteboard *board = NSPasteboard.generalPasteboard;
    NSInteger before = board.changeCount;
    if ([board.types containsObject:@"org.nspasteboard.ConcealedType"]) return Unsafe;
    NSPasteboardItem *item = [NSPasteboardItem new];
    NSString *marker = [@"app.blooddrive.transfer." stringByAppendingString:NSUUID.UUID.UUIDString];
    if (![item setString:url.absoluteString forType:NSPasteboardTypeFileURL] ||
        ![item setData:NSData.data forType:@"org.nspasteboard.TransientType"] ||
        ![item setData:NSData.data forType:marker]) return Unsafe;
    if (![self valid:NO] || !emptyField(_field) || ![self permitted] || board.changeCount != before) return Changed;
    _file = [url copy];
    NSInteger empty = [board prepareForNewContentsWithOptions:NSPasteboardContentsCurrentHostOnly];
    _clipboardChanged = YES;
    if (![self permitted] || empty != board.changeCount) return Unsafe;
    BOOL written = [board writeObjects:@[item]];
    _generation = board.changeCount;
    _marker = marker;
    if (!written || [self attachment:url] != 0 || ![self valid:NO] || !emptyField(_field) ||
        !pasteCommand(paste) || ![get(paste, kAXEnabledAttribute) isEqual:@YES] ||
        ![self permitted] || ![self ownsClipboard]) {
        [self clearClipboard];
        return Changed;
    }
    _pasteRequested = YES;
    if (AXUIElementPerformAction(ax(paste), kAXPressAction) != kAXErrorSuccess) {
        [self clearClipboard];
        return Unverified;
    }
    return Waiting;
}

- (int32_t)verifyAttachment:(NSURL *)url {
    observation();
    if (!_pasteRequested || ![_file isEqual:url]) return Unsafe;
    if (_marker && ![self ownsClipboard]) return Unverified;
    if (![self valid:NO]) { [self clearClipboard]; return Changed; }
    int found = [self attachment:url];
    if (found == 0 && !_chip && [self ownsClipboard]) return Waiting;
    [self clearClipboard];
    _verified = NO;
    if (found != 1 || ![self valid:NO]) return Unverified;
    if (_upload == BDUploadInProgress) return Waiting;
    _verified = YES;
    return Verified;
}

- (int32_t)draft:(NSString *)text {
    observation();
    if (_draft || (_file && !_verified) || !text.length ||
        [text lengthOfBytesUsingEncoding:NSUTF8StringEncoding] > 300 ||
        [text rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].length ||
        [text rangeOfCharacterFromSet:NSCharacterSet.newlineCharacterSet].length) return Unsafe;
    if (![self valid:NO]) return Changed;
    Boolean writable = false;
    if (AXUIElementIsAttributeSettable(ax(_field), kAXValueAttribute, &writable) != kAXErrorSuccess ||
        !writable || (_file && ([self attachment:_file] != 1 || _upload == BDUploadInProgress))) return Unsafe;
    if (![self valid:NO] || !emptyField(_field) ||
        ![self permitted]) return Changed;
    _draft = [text copy];
    _draftRequested = YES;
    if (AXUIElementSetAttributeValue(ax(_field), kAXValueAttribute,
                                    (__bridge CFStringRef)_draft) != kAXErrorSuccess) return Unverified;
    return Waiting;
}

- (int32_t)verifyDraft:(NSString *)text {
    observation();
    if (![_draft isEqual:text]) return Unsafe;
    if (![self valid:NO]) return Changed;
    BOOL attached = !_file || [self attachment:_file] == 1;
    if (![self valid:NO]) return Changed;
    NSString *value = string(_field, kAXValueAttribute);
    if ([value isEqual:@""] && attached) return Waiting;
    if (!value || [value compare:text options:NSLiteralSearch] != NSOrderedSame || ![self valid:NO]) return Unverified;
    if (_upload == BDUploadRejected) return -13;
    return attached ? Verified : -14;
}

- (void)cancel {
    [self clearClipboard];
    _permit = nil;
    _target = nil;
    _window = _app = _field = _container = _page = _chip = nil;
    _thread = nil;
    _pageURL = nil;
    _file = nil;
    _draft = _destination = _title = nil;
}

- (void)dealloc { [self clearClipboard]; }
@end
