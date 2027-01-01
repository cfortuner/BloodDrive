// Link the production review policy to the production control executor.
// Only the window and key events are synthetic. ControlQA supplies the
// same fake display, app, AX tree, clock, focus and PID event sink.
#define BD_CLICK_REVIEW_FIXTURE 1
#import "../mac/ClickReview.m"
#include <assert.h>

extern void testDragPanelKey(BOOL visible);
static BOOL presentedPanel;

static BOOL localKey(void) { return presentedPanel; }
static BOOL contextFor(uint32_t display, pid_t *pid, NSRect *screen, NSRect *area) {
    *pid = bd_target_pid();
    *screen = *area = NSMakeRect(-1000, -150, 1000, 500);
    return display && display == bd_display_id();
}
static BOOL openPanel(NSRect rect) { return !NSIsEmptyRect(rect) && review.kind == DragReview; }
static BOOL openLiteralPanel(void) { return openPanel(literalFrame(NSZeroPoint,NSZeroSize)); }
static BOOL openDragPanel(NSRect rect) {
    assert(review.dragTicket && !presentedPanel && !NSIntersectsRect(rect,review.path));
    assert(openPanel(rect) && [reviewTitle() containsString:@"arrow"] &&
           [approvalLabel() isEqual:@"Tab to drag once"]);
    testDragPanelKey(YES);
    presentedPanel = YES;
    return YES;
}
static void closePanel(void) {
    presentedPanel = NO;
    testDragPanelKey(NO);
}
void testDragPanelDecision(BOOL allow) {
    assert(presentedPanel && bd_control_focus() == 0);
    reviewKey(allow ? kVK_Tab : kVK_Escape,0,NO,bd_now());
    releaseTab(bd_now());
}
