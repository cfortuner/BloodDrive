# Build 28 acceptance checks

Use this ledger for **BloodDrive 0.5.0** on Mac. Each row needs evidence from the same candidate. A blank result means unverified. Record the commit and any local changes, executable SHA-256, bundle path, macOS version, device and date in a private copy. Repeat affected checks when the executable changes.

| Check | Evidence to record | Result |
| --- | --- | --- |
| Offline | Command, scenario, seed if applicable and outcome | |
| Setup | Two desktop grants, helper placement and drag, shortcut, optional mic, restart and revocation | |
| Installed copy | Build, hash, signature and headless MCP check | |
| Desktop input | Independent receipt from the native test window | |
| Bar geometry | 240 × 36 pt composer, 55 pt lens, short draft stays compact, long draft expands, no focus on hover | |
| Bar and takeover | Verified app launch with and without a Dock icon, foreground window, pointer position, pause and resume | |
| Browser search | Request, proposed query, matching address bar text, one Return and newly visible results | |
| Optional search sharing | Default prompt, explicit opt-in, changed connection, revoked permission and scope boundaries | |
| Local voice → text | Actual mic, time of first action relative to end of speech, corrected search | |
| Text → local voice | Actual mic, field, exact reviewed revision and rendered result | |
| Azure voice + Bedrock Terra | Audio consent, transcription, separate planner response, approved image if tested | |
| Other pairings | Change voice alone, then planner alone. Record each pair separately | |
| Planner change | Reviewed text and destination, no send until Continue, cancellation and expiry | |
| Keychain recovery | After a timed-out read, relaunch without a new prompt. Check a session-only client, then restore saved settings and verify the next launch. | |
| Secure Input | A protected entry blocks both actions and image sharing. Finish the entry and repeat the request. Verify normal operation without resetting Screen Recording. | |
| Screen control | Approved display, target, reviewed input, independent post-action check | |
| Stop and recovery | Last delivered step, cancellations, late results and new task | |

Use generated inputs and a clean test desktop. Get authorization for the specific device actions, sites, microphone, credentials, media and billable requests involved. Stop at the first unexpected action. Leave sign-in, permissions and human checks to the operator. Keep tokens, account IDs, recordings, transcripts, screenshots and personal window contents out of test reports.

## Live OpenAI check

Start with the installed copy. Record the executable hash and check the app’s own grants after launch. A switch left on from an earlier signature is insufficient evidence. Use a clean desktop containing only the test target and the bar. Never record keys or raw microphone data.

1. In BloodDrive Settings, confirm the selected planner and transcription route. Use OpenAI Responses with `gpt-6.1-terra` and OpenAI Realtime with `gpt-live-transcribe` for this run. Leave spoken playback off. Use the saved connection. Record the actual provider response or failure at each step.
2. Type “What is 17 times 23?” in the bar. Require a visible **391** reply. In a separate untitled text document, press Return between two test lines while the reply arrives. Both lines must stay in that document.
3. Start the mic on the intended audio route. Require the ruby during startup, a live input meter and an answer to a different spoken question. Stop, check the recording indicator and repeat. Test the built-in mic and Bluetooth independently.
4. In a full-screen blank document, put a new random short word on the first line. Ask “What word is visible in this document?” without giving the word. Review the display and destination before sharing. Require the exact word in the reply.
5. Open a new, empty document and say “Type ruby”. Review the marked target and literal text before approving. Check independently that the intended field contains exactly one copy. Ask what the document now says, then repeat with a new word and cancel before approval. Require no change on cancellation.
6. Use the same real app and equivalent new words for the Skydive run. Record startup, first visible answer, focus after Return, interruptions, final field contents and any review panels for each app. Mark any stage that could not be observed as unverified.

A simulated reply, a local action, a model name in Settings or a successful socket connection cannot establish a live end-to-end pass.

## First launch on the test Mac

1. With desktop grants missing, open a test copy in Downloads. Verify that the permissions page directs you to Applications and no Downloads permission or drag guide appears. Quit that copy.
2. Install from the disk image and open **BloodDrive** in Applications. Choose **Allow** for Accessibility. Move System Settings, switch to another app, then return. The guide should track the window and disappear on the switch without bringing BloodDrive forward. Check hiding, closing and minimizing System Settings separately.
3. Choose **Allow** again. Drag into the list. Check that the helper disappears even if the entry is a duplicate or macOS still needs approval. The row should show **Done** only after macOS confirms this copy has access. Repeat with Screen Recording. If macOS prompts, choose **Quit & Reopen** without closing the setup window yourself. Confirm the process ID changes, only one app remains open, and both rows read **Done** with **Continue** enabled. Record the result of the [access diagnostic](install.md#check-existing-permissions) for the installed copy.

## On the test Mac

1. **Identify the running copy.** Follow [installation and rollback](install.md#update-or-roll-back). Compare the build and executable hash from `./Setup.command --check` to the tested bundle. Quit other copies and MCP overlays. [Check existing permissions](install.md#check-existing-permissions) on the exact bundle and record any missing grants. Start that candidate. Check the Dock icon, droplet and **Settings…**. Choose **Cancel** to preserve settings.
2. **Prepare the optional input check.** Run `bash qa/visible.sh --build-only` to compile Storefront without opening it. Use the [screen control check](#check-screen-control) to observe input from the installed app. Storefront cannot establish that a real browser search succeeded.
3. **Check launch.** With the mic off and planner connected, type “Open Chrome.” Verify Chrome comes forward and the Mac pointer stays put. Repeat with a different installed app absent from the Dock. Neither “What is Chrome?” nor “How do I open Chrome?” should launch it.
4. **Take over.** With automatic sharing off, move the mouse outside BloodDrive while a screen action is pending. Confirm it pauses and sends no stale input. Say “Continue” and require a fresh approval and target check. Check that a partial transcript alone cannot launch an app.
5. **Search.** Start with **Allow screen sharing for web searches** off. Type “Open Chrome and look at shoes” in the bar. Check the full goal and target before choosing **Start Task**. The planner may rephrase the search. Require a query that matches the goal, an empty or fully selected browser address bar before typing, and the exact proposed query in that field before Return. Look for a fresh observation after each action and newly loaded matching results in Chrome. An old results tab cannot establish success. Repeat by voice from a clean start. Test “open chrome nad lok at shoes” separately.
6. **Check automatic sharing.** With permission, use **OpenAI Responses** and enable [**Allow screen sharing for web searches**](agents.md#navigate-and-correct-a-search). Save. Ask by voice for a different public search in Chrome. Check that it runs without **Start Task**, reaches the expected results and stops sharing. Check an ordinary non-search task still requires review. Clear the checkbox and save. Verify that the prompt returns. Record the opt-in and spoken runs separately.
7. **Check boundaries.** Reject a webpage form, partial address selection or changed field for automatic submission. Confirm screen text cannot change the proposed terms. Try a spoken correction during a typed task and a typed correction during a spoken task. Check that stale input is discarded. If the first search already landed, inspect its result before retrying. A sign-in wall or unclear target leaves the search incomplete.
8. **Cancel.** Repeat with Escape during review. Test the square and the shortcut shown in the droplet menu during speech, cursor travel and a delayed response. Also try a spoken “Stop”. Confirm capture ends and no further click, submission or completion claim appears. A prior submission can still render. Start a different task and check that its approvals are fresh.

## Prove both provider choices

Follow [connection setup](agents.md#choose-voice-and-planner). Clear **Remember in Keychain** before a temporary test. Confirm the selected pair each time. Saving a pair makes no planner request. With the planner disconnected, verify that “Open Chrome” leaves the foreground app unchanged. Test a question such as “What is a web browser?” and check the selected service actually answered. For each pair, record which voice and planner were selected and which deployment or model was reported, keeping unknowns explicit.

1. Start with OpenAI Realtime and OpenAI Responses. Choose **Continue without voice** during setup. Check that typing works and neither audio permission is requested. With the operator's consent, set the keys, click the mic and record any macOS Microphone request. Speak the question. Verify transcription and a separate planner reply. Stop, then start voice again. Confirm there is no recurring audio confirmation and no Speech Recognition request.
2. For the Azure OpenAI Realtime and Bedrock Terra pairing, repeat the question and cancellation. With permission, try “Please open Calculator.” Record separately whether the planner returned a valid proposal and the app actually came forward. Repeat the search and correction checks. Keep Terra and change only voice to OpenAI Realtime. Check that changing settings retires old work, grants and replies. A denial or timeout must never silently switch providers.

## Change the planner mid-request

With two approved planners, ask a short test question. Open Settings before any answer appears and save the other planner. Check the exact question and destination. Choose **Keep Paused**. Type **Ready** and check that the request stays paused. Confirm nothing reaches the second planner until you type **Continue** within two minutes of opening Settings. Verify only the reviewed question carries over. Repeat with a completed spoken question. Verify that listening stops and BloodDrive ignores any late reply from the first planner.

Repeat with **Cancel**, Stop, expiry and another connection change. Require no transfer in each case. Check that idle Settings, browser work, screen control and uncertain input never produce a handoff. Use synthetic tests for secrets and unexpected connection changes.

## Check screen control

1. For a separately approved screen-control test, run `bash qa/visible.sh --storefront` on the clean desktop. With Storefront frontmost, use the installed BloodDrive bar to submit `Click Search catalog, type “running shoes under $100” and press Return once` including the quotes. Review the display and planner. Check the Search catalog field and exact text before approving typing. Review Return separately. Require one submission and a later display event in the target log. Check the visible result and that the order history field stayed empty. Record full-display sharing separately from transcription. Only the planner should receive the approved screenshots.
2. Try “Type Hello” in a blank disposable field. For a test checkbox named Notifications, try “Check Notifications” then “Uncheck Notifications” in separate requests. Confirm that the field or checkbox actually matches any success report. Check for a local verification image and no automatic retry. A later screenshot alone cannot prove a multi-step task finished.
3. Try “Drag the slider to the right” on a harmless test slider. Inspect the marked path and cancel with Escape. Repeat and approve once with Tab. Check the value and pointer. Repeat with physical takeover partway through. Verify release and inspect for a partial change. Do not retry automatically.

## Interpret results

Record failures by stage. Distinguish silence, transcription, intent recognition, planner response, review, targeting, input delivery and result verification. For latency, separate first speech, first visible action, end of speech, approval, submission and observed result. Compare the [optional timing report](../CONTRIBUTING.md#check-timing) to what the operator actually saw. Report any input sent before a final transcript as a failure.

## Optional offline regression checks

Use [targeted checks](../CONTRIBUTING.md#choose-a-test) to isolate failures in app launch, browser verification, control or transcription. Keep those results in the offline row. Verify microphone capture, planner responses, input delivery and browser results through the installed app.
