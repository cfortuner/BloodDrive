#pragma once
// The native visible stepper runs against VisibleNativeQA's Dock fixture.
// Reduce Motion only shortens travel. Presentation and launch remain
// separate, with an opportunity for the transcript to change in between.
void bridgeResolve(void) {
    start();
    sim.reduce = YES;
    request(BD_VISIBLE_APP, @"Editor");
    complete(BD_VISIBLE_RESOLVE, BD_VISIBLE_RESOLVE);
    assert(pollStep(BD_VISIBLE_TRAVEL) == BD_VISIBLE_PENDING && !sim.arrived);
}
void bridgeHold(void) {
    assert(pollStep(BD_VISIBLE_TRAVEL) == BD_VISIBLE_PENDING && !sim.arrived && !sim.launches);
}
void bridgeClick(void) {
    complete(BD_VISIBLE_TRAVEL, BD_VISIBLE_TRAVEL);
    assert(sim.arrived && !sim.launches);
    complete(BD_VISIBLE_CLICK, BD_VISIBLE_FOCUS);
    assert(adopted == editor && sim.launches == 1);
    resetHost();
}
