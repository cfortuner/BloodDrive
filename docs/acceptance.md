# Build 15 acceptance checks

Use this ledger for **BloodDrive Studio 0.5.0** on Mac. Each row needs evidence from the same candidate. A blank result means unverified. Record the commit and any local changes, executable SHA-256, bundle path, macOS version, device and date in a private copy. Repeat affected checks when the executable changes.

| Check | Evidence to record | Result |
| --- | --- | --- |
| Offline | Command, scenario, seed if applicable and outcome | |
| Installed copy | Build, hash, signature and headless MCP check | |
| Desktop input | Independent receipt from the native test window | |
| Bar geometry | 240 × 36 pt composer, 55 pt lens, short draft stays compact, long draft expands, no focus on hover | |
| Bar and takeover | Visible Dock click, foreground app, pointer position, pause and resume | |
| Local voice → text | Actual mic, time of first action relative to end of speech, corrected search | |
| Text → local voice | Actual mic, field, exact reviewed revision and rendered result | |
| Azure voice + Bedrock Terra | Audio consent, transcription, separate planner response, approved image if tested | |
| Other pairings | Change voice alone, then planner alone. Record each pair separately | |
| Planner change | Reviewed text and destination, no send until Continue, cancellation and expiry | |
| Screen control | Approved display, target, reviewed input, independent post-action check | |
| Stop and recovery | Last delivered step, cancellations, late results and new task | |

Use generated inputs and a clean test desktop. Get authorization for the specific device actions, sites, microphone, credentials, media and billable requests involved. Stop at the first unexpected action. Leave sign-in, permissions and human checks to the operator. Keep tokens, account IDs, recordings, transcripts, screenshots and personal window contents out of test reports.

## Offline

Run from the checkout with Blood 0.0.28. These tests substitute the devices and services. Use the targeted journeys to diagnose a failure. The final replay runs the full journey and control matrices.

```sh
bash qa/visible.sh
bash qa/visible-native.sh
bash qa/intervention.sh
bash qa/control.sh
bash qa/click-review.sh
bash qa/voice.sh
bash qa/voice-bridge.sh
bash qa/realtime-audio.sh
bash qa/realtime-codec.sh
bash qa/realtime.sh
bash qa/transport.sh
bash qa/journey.sh bedrock-model-act bedrock-model-stop bedrock-model-invented bedrock-model-superseded
bash qa/journey.sh bedrock-model-progress bedrock-model-control bedrock-model-stop-followup bedrock-intent-voice
bash qa/journey.sh bedrock-control-ready bedrock-stop-square bedrock-auth bedrock-mismatch
bash qa/journey.sh session-voice-typed session-typed-voice session-takeover session-gate
bash qa/journey.sh session-stop session-epoch session-stale session-model-stop session-model-epoch
bash qa/journey.sh session-settings-typed session-settings-voice session-settings-decline session-settings-stop session-settings-drift
bash qa/benchmark.sh --runs 3 --score
bash qa/audit/replay.sh
```

The voice bridge tests use simulated Apple speech, Azure and OpenAI sockets and a fake Dock. They exercise completion, correction and Stop between hover and click. Check the Blood loop’s decision to act on a partial phrase separately in the journeys.

Compare the [synthetic target receipts](../qa/visible/README.md) to the [replay checks](../qa/audit/README.md). Require zero obsolete actions, no duplicate Return and a matching render after submission. Simulated timestamps exclude hardware, human review and network delays. See [Contributing](../CONTRIBUTING.md#choose-a-test) for more checks.

## On the test Mac

1. **Identify the running copy.** Follow [installation and rollback](install.md#update-or-roll-back). Compare the build and executable hash from `./Setup.command --check` to the tested bundle. Quit other copies and MCP overlays. [Check existing permissions](install.md#check-existing-permissions) on the exact bundle and record any missing grants. Start that candidate. Check the Dock icon, droplet and **Settings…**. Choose **Cancel** to preserve settings.
2. **Check [native delivery](../qa/visible/README.md#local-mac-delivery) separately.** Run `bash qa/visible.sh --build-only` to compile the fixtures without opening them. With input permissions already granted, `bash qa/visible.sh --device` opens the local input test. Click **Start local input test** in Storefront and keep the pointer still. Verify hover, press, focus, exact input, a single submission and display in the target's event log. This test bypasses the user bar, microphone, browser and planner.
3. **Start with the mic off.** In the normal bar, type “Open Chrome” and press Return. Check the ruby cursor, ring, Dock click and actual foreground window. The Mac pointer should stay put. Studio's own movement should never pause work. Repeat with a second installed Dock app. With an approved planner, compare “What is Chrome?” and “How do I open Chrome?” Neither should launch it.
4. **Take over.** Repeat the typed launch and move the mouse outside Studio immediately after Return, before dispatch. Check for a pause and zero clicks. Type “Continue”. Expect a fresh target check and one launch, without repeating the goal. Repeat takeover during an early spoken launch. The trailing words must not resume work or authorize a site or search.
5. **Steer a search.** Choose Apple on-device voice. Start listening and say “Open Chrome and go to Amazon and find shoes” in one continuous phrase. Record whether a Dock action starts before the last word. Review the exact address and approve once with Tab. While the search is pending, type “Actually, running shoes under $100” into the bar and submit. Check the new search panel before pressing Tab. Expect a generic **Searching** chip for the price example. A short search such as “shoes” can appear with the host only after approval. No chip should show unfinished speech or an obsolete query. Repeat from a fresh task with the original request typed and the correction spoken.
6. **Verify delivery.** Require a verified foreground browser, correct origin, visible focus and typing, one Return for the approved address, one for the revised query and matching results on a changed page. Check a price filter separately. In a separate trial, correct just after the first Return for a search. Require confirmation of the first result before reviewing its replacement. If that first delivery is uncertain, the replacement must stay unsent. A sign-in wall, challenge or unclear target leaves the search incomplete. Inspect the page before retrying.
7. **Cancel.** Repeat with Escape during review. Test the square and Control–Option–B during speech, cursor travel and a delayed response. Also try a spoken “Stop”. Confirm capture ends and no further click, submission or completion claim appears. A prior submission can still render. Start a different task and check that its approvals are fresh.

## Prove both provider choices

Follow [connection setup](agents.md#choose-voice-and-planner). Clear **Remember in Keychain** before a temporary test. Confirm the selected pair each time. Saving a pair and launching a known Dock app can both succeed without a planner request. Test a question such as “What is a web browser?” and check the selected service actually answered. For each pair, record which voice and planner were selected and which deployment or model was reported, keeping unknowns explicit.

1. Choose Azure OpenAI Realtime with Bedrock Terra. Decline voice sharing first. Check that no audio leaves and typing still works. Start again and approve voice. Speak the question. Verify transcription and a separate planner reply. With Notes visible in the Dock and permission to open it, try “Please have Notes visible”. Record separately whether the planner returned a valid proposal and the app actually came forward. Repeat the mixed search test.
2. Keep Terra and change only voice to OpenAI Realtime. Repeat the question and cancellation with fresh audio approval. Then keep voice and choose a signed-in client or direct API for planning. Exercise both typed and spoken requests. Check that changing settings retires old work, grants and replies. A simulated denial or timeout must never silently switch providers.

## Change the planner mid-request

With two approved planners, ask a short test question. Open Settings before any answer appears and save the other planner. Check the exact question and destination. Choose **Keep Paused**. Type **Ready** and check that the request stays paused. Confirm nothing reaches the second planner until you type **Continue** within two minutes of opening Settings. Verify only the reviewed question carries over. Repeat with a completed spoken question. Verify that listening stops and Studio ignores any late reply from the first planner.

Repeat with **Cancel**, Stop, expiry and another connection change. Require no transfer in each case. Check that idle Settings, browser work, screen control and uncertain input never produce a handoff. Use synthetic tests for secrets and unexpected connection changes.

## Check screen control

1. For a separately approved screen-control test, compile the fixtures as above and run `bash qa/visible.sh --storefront` on the clean desktop. With Storefront frontmost, type `Click Search catalog, type “running shoes under $100” and press Return once` including the quotes. Review the display and planner. Check the Search catalog field and exact text before approving typing. Review Return separately. Require one submission and a later display event in the target log. Check the visible result and that the order history field stayed empty. Record full-display sharing separately from transcription. Only the planner should receive the approved screenshots.
2. Try “Type Hello” in a blank disposable field. For a test checkbox named Notifications, try “Check Notifications” then “Uncheck Notifications” in separate requests. Confirm that the field or checkbox actually matches any success report. Check for a local verification image and no automatic retry. A later screenshot alone cannot prove a multi-step task finished.
3. Try “Drag the slider to the right” on a harmless test slider. Inspect the marked path and cancel with Escape. Repeat and approve once with Tab. Check the value and pointer. Repeat with physical takeover partway through. Verify release and inspect for a partial change. Do not retry automatically.

## Interpret results

Record failures by stage. Distinguish silence, transcription, intent recognition, planner response, review, targeting, input delivery and result verification. For latency, separate first speech, first visible action, end of speech, approval, submission and observed result. Compare the [optional timing report](../CONTRIBUTING.md#check-timing) to what the operator actually saw. A click before a final transcript can still come after the speaker stops. A late launch can pass ordinary navigation while leaving early action unverified.
