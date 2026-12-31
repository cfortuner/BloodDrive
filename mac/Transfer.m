// A file picker selects local data. Only the separate review can authorize a
// paste, which may upload immediately. UI callbacks never dispatch input.
// Blood can suspend polling on speech onset or revoke the operation on Stop.
#import "Drive.h"
#import "Composer.h"
#import <sys/stat.h>

typedef NS_ENUM(NSInteger, BDTransferPhase) {
    Choosing, ReviewNeeded, Reviewing, Approved, Restoring, Attaching, Writing, CheckingDraft
};

@interface BDTransfer : NSObject <NSWindowDelegate>
@property BDTransferPhase phase;
@property int32_t mode, failure;
@property double deadline, next;
@property BOOL attached;
@property NSRunningApplication *target;
@property BDComposer *composer;
@property NSURL *url;
@property NSArray *identity;
@property NSString *draft;
@property NSOpenPanel *chooser;
@property NSPanel *panel;
@property NSTextField *editor;
@property id activation;
@end

@interface BDTransfer (Presentation)
- (void)choose;
- (void)review;
- (void)dismiss;
@end

static BDTransfer *pending;

static BOOL singleLine(NSString *s, NSUInteger maxBytes) {
    if (![s stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length ||
        [s lengthOfBytesUsingEncoding:NSUTF8StringEncoding] > maxBytes) return NO;
    NSMutableCharacterSet *unsafe = [NSCharacterSet.controlCharacterSet mutableCopy];
    [unsafe formUnionWithCharacterSet:NSCharacterSet.newlineCharacterSet];
    [unsafe addCharactersInRange:NSMakeRange(0xf700,0x200)];
    return [s rangeOfCharacterFromSet:unsafe].location == NSNotFound;
}

// Check the exact item chosen by the user, without reading its contents.
// Replacing or modifying the file after review invalidates the operation.
static NSArray *fileIdentity(NSURL *url) {
    if (!url.isFileURL || url.host.length || !url.path.isAbsolutePath ||
        !singleLine(url.lastPathComponent,255)) return nil;
    NSNumber *local = nil, *alias = nil;
    if (![url getResourceValue:&local forKey:NSURLVolumeIsLocalKey error:nil] || !local.boolValue ||
        ![url getResourceValue:&alias forKey:NSURLIsAliasFileKey error:nil] || alias.boolValue) return nil;
    struct stat st;
    if (lstat(url.fileSystemRepresentation,&st) || !S_ISREG(st.st_mode)) return nil;
    return @[@(st.st_dev), @(st.st_ino), @(st.st_size), @(st.st_mtimespec.tv_sec),
             @(st.st_mtimespec.tv_nsec), @(st.st_ctimespec.tv_sec), @(st.st_ctimespec.tv_nsec)];
}

@implementation BDTransfer

- (void)selected:(NSURL *)file {
    if (self != pending || _phase != Choosing) return;
    if (!file) { _failure = -8; return; }
    _identity = fileIdentity(file);
    if (!_identity) { _failure = -4; return; }
    _url = file;
    _phase = ReviewNeeded;
}

- (void)approveDraft:(NSString *)text {
    if (self != pending || _phase != Reviewing || _failure) return;
    if ((_mode & 2) && !singleLine(text,300)) { _failure = -4; return; }
    _draft = (_mode & 2) ? [text copy] : nil;
    _phase = Approved;
    // Let any pending Stop or correction reach the Blood loop first.
    double now = bd_now();
    _next = now + 150;
    _deadline = MIN(_deadline,now + 3000);
}

- (int32_t)poll {
    double now = bd_now();
    if (_failure) return _failure;
    if (now >= _deadline) return -7;
    if (_target.terminated || bd_target_pid() != _target.processIdentifier) return -3;
    if (now < _next) return 1;
    NSRunningApplication *front = NSWorkspace.sharedWorkspace.frontmostApplication;
    NSRunningApplication *studio = NSRunningApplication.currentApplication;
    if (![front isEqual:_target] && ![front isEqual:studio]) return -3;
    switch (_phase) {
        case Choosing:
        case Reviewing:
            return 1;
        case ReviewNeeded:
            _phase = Reviewing;
            [self review];
            return 1;
        case Approved:
            if ([front isEqual:studio]) {
                [NSApp yieldActivationToApplication:_target];
                if (![_target activateFromApplication:studio options:0]) return -3;
            }
            _phase = Restoring;
            _deadline = MIN(_deadline,now + 2000);
            _next = now + 150;
            return 1;
        case Restoring:
            if (![front isEqual:_target]) return 1;
            _deadline = now + 15000;
            if (_mode & 1) {
                if (![_identity isEqual:fileIdentity(_url)]) return -4;
                _phase = Attaching;
                _next = now + 200;
                return [_composer attach:_url];
            }
            _phase = Writing;
            return 1;
        case Attaching: {
            if (![front isEqual:_target]) return -3;
            _next = now + 200;
            int32_t result = [_composer verifyAttachment:_url];
            if (result != 2) return result;
            _attached = YES;
            if (!(_mode & 2)) return 2;
            _deadline = now + 5000;
            _phase = Writing;
            return 1;
        }
        case Writing:
            if (![front isEqual:_target]) return -3;
            _phase = CheckingDraft;
            _next = now + 150;
            return [_composer draft:_draft];
        case CheckingDraft: {
            if (![front isEqual:_target]) return -3;
            _next = now + 150;
            int32_t result = [_composer verifyDraft:_draft];
            return result == 2 && !_attached ? 4 : result;
        }
    }
}
@end

void bd_transfer_reset(void) {
    @autoreleasepool {
        BDTransfer *old = pending;
        pending = nil;
        if (old.activation) [NSWorkspace.sharedWorkspace.notificationCenter removeObserver:old.activation];
        [old dismiss];
        [old.composer cancel];
    }
}

int32_t bd_transfer_start(int32_t mode, const uint8_t *bytes, uint64_t n) {
    @autoreleasepool {
        if (![NSThread isMainThread]) return -4;
        bd_transfer_reset();
        if (mode < 1 || mode > 3 || n > 300 || (n && (!bytes || mode == 1)) ||
            !NSApp || NSApp.modalWindow) return -4;
        NSString *draft = n ? [[NSString alloc] initWithBytes:bytes length:n encoding:NSUTF8StringEncoding] : @"";
        if (n && !singleLine(draft,300)) return -4;
        pid_t pid = bd_target_pid();
        if (pid < 1 || pid == NSRunningApplication.currentApplication.processIdentifier) return -6;
        NSRunningApplication *target = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
        if (!target || target.terminated) return -3;
        int32_t error = -6;
        BDComposer *composer = [BDComposer pinPID:pid error:&error];
        if (!composer) return error < 0 ? error : -6;
        if (!singleLine(composer.destination,512)) { [composer cancel]; return -6; }
        pending = [BDTransfer new];
        pending.composer = composer;
        pending.mode = mode;
        pending.target = target;
        pending.deadline = bd_now() + 120000;
        pending.draft = draft;
        __weak BDTransfer *operation = pending;
        pending.activation = [NSWorkspace.sharedWorkspace.notificationCenter
            addObserverForName:NSWorkspaceDidActivateApplicationNotification object:nil queue:NSOperationQueue.mainQueue
            usingBlock:^(NSNotification *note) {
                NSRunningApplication *app = note.userInfo[NSWorkspaceApplicationKey];
                if (![app isEqual:target] && ![app isEqual:NSRunningApplication.currentApplication])
                    operation.failure = -3;
            }];
        if (mode & 1) [pending choose];
        else pending.phase = ReviewNeeded;
        return 1;
    }
}

int32_t bd_transfer_state(void) {
    @autoreleasepool {
        if (![NSThread isMainThread] || !pending) return -1;
        int32_t result = [pending poll];
        if (result != 1) {
            // Never invite a blind retry once a paste or value edit may have
            // reached the destination, even if focus was lost mid-check.
            if (pending.attached && result < 0) result = 3;
            else if (result < 0 && (pending.phase == Attaching || pending.phase == CheckingDraft))
                result = -7;
            bd_transfer_reset();
        }
        return result;
    }
}

#ifndef BD_TEST_TRANSFER
// Both panels are modeless. Cancel, voice onset and the bar's Stop button
// stay available without a nested event loop.
@implementation BDTransfer (Presentation)
- (void)choose {
    NSOpenPanel *panel = NSOpenPanel.openPanel;
    panel.canChooseDirectories = NO;
    panel.canChooseFiles = YES;
    panel.allowsMultipleSelection = NO;
    panel.resolvesAliases = NO;
    panel.message = @"Choose one file to review. Selecting it won’t upload it.";
    panel.prompt = @"Review";
    self.chooser = panel;
    __weak BDTransfer *operation = self;
    [NSApp activate];
    [panel beginWithCompletionHandler:^(NSModalResponse result) {
        BDTransfer *txn = operation;
        NSURL *file = result == NSModalResponseOK ? txn.chooser.URL : nil;
        txn.chooser = nil;
        [txn selected:file];
    }];
}

- (void)dismiss {
    [self.chooser cancel:nil];
    self.chooser = nil;
    self.panel.delegate = nil;
    [self.panel close];
    self.panel = nil;
    self.editor = nil;
}

- (void)windowWillClose:(NSNotification *)notification {
    (void)notification;
    if (self.phase == Reviewing) self.failure = -8;
}

- (void)decline:(id)sender {
    (void)sender;
    self.failure = -8;
    [self dismiss];
}

- (void)allow:(id)sender {
    (void)sender;
    if (!self.panel.keyWindow || ![self.panel makeFirstResponder:nil]) return;
    if ((self.mode & 2) && !singleLine(self.editor.stringValue,300)) {
        [self.panel makeFirstResponder:self.editor];
        NSBeep();
        return;
    }
    [self approveDraft:self.editor.stringValue];
    [self dismiss];
}

- (void)review {
    BOOL attach = self.mode & 1, draft = (self.mode & 2) != 0;
    NSString *action = attach ? (draft ? @"Attach & Draft" : @"Attach Once") : @"Insert Draft";
    NSPanel *panel = [[NSPanel alloc] initWithContentRect:NSMakeRect(0,0,456,100)
        styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable backing:NSBackingStoreBuffered defer:NO];
    self.panel = panel;
    panel.title = @"BloodDrive · Review";
    panel.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    panel.delegate = self;
    panel.releasedWhenClosed = NO;
    panel.hidesOnDeactivate = NO;
    panel.level = NSFloatingWindowLevel;
    NSButton *allow = [NSButton buttonWithTitle:action target:self action:@selector(allow:)];
    NSButton *cancel = [NSButton buttonWithTitle:@"Cancel" target:self action:@selector(decline:)];
    cancel.keyEquivalent = @"\033";
    allow.keyEquivalent = @"";
    allow.bezelColor = [NSColor colorWithSRGBRed:0.75 green:0.067 blue:0.20 alpha:1];
    [allow sizeToFit];
    [cancel sizeToFit];
    allow.frameOrigin = NSMakePoint(436 - NSWidth(allow.frame),16);
    cancel.frameOrigin = NSMakePoint(NSMinX(allow.frame)-NSWidth(cancel.frame)-4,16);
    [panel.contentView addSubview:cancel];
    [panel.contentView addSubview:allow];

    CGFloat y = 64;
    if (draft) {
        NSTextField *edit = [NSTextField textFieldWithString:self.draft];
        self.editor = edit;
        edit.frame = NSMakeRect(20,y,416,120);
        edit.font = [NSFont monospacedSystemFontOfSize:12 weight:NSFontWeightRegular];
        edit.lineBreakMode = NSLineBreakByCharWrapping;
        edit.cell.wraps = YES;
        edit.cell.scrollable = NO;
        edit.placeholderString = @"Write a short draft to insert";
        edit.accessibilityLabel = @"Review draft";
        [panel.contentView addSubview:edit];
        y += 128;
    }
    NSString *warning = attach ?
        @"Attaching replaces the Mac clipboard and may upload the file immediately. BloodDrive won’t press Send." :
        @"Review the text before inserting it. BloodDrive won’t press Send.";
    NSString *file = attach ? [NSString stringWithFormat:@"File · %@\n\n",self.url.lastPathComponent] : @"";
    NSString *info = [NSString stringWithFormat:@"To · %@\n\n%@%@%@",self.composer.destination,
        file,warning,draft ? @"\n\nEditable message · up to 300 UTF-8 bytes" : @""];
    NSTextField *label = [NSTextField wrappingLabelWithString:info];
    label.lineBreakMode = NSLineBreakByCharWrapping;
    label.maximumNumberOfLines = 0;
    label.preferredMaxLayoutWidth = 416;
    CGFloat height = ceil([label sizeThatFits:NSMakeSize(416,CGFLOAT_MAX)].height) + 4;
    label.frame = NSMakeRect(20,y,416,height);
    [panel.contentView addSubview:label];
    [panel setContentSize:NSMakeSize(456,y + height + 18)];
    [panel center];
    [NSApp activate];
    [panel makeKeyAndOrderFront:nil];
    if (draft) [panel makeFirstResponder:self.editor];
}
@end
#endif
