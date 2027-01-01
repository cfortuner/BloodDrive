# Contributing to BloodDrive Studio 0.5.0 (build 15)

Check the current branch and local changes before editing the event loop or platform interface. Preserve other work. Keep application behavior and portable tests in Blood. Objective-C binds the macOS services. Linux shares the protocol and uses C for X11 drawing.

Run from the checkout containing `package.blood`. Avoid simultaneous builds in a shared checkout.

```sh
git rev-parse HEAD
git status --short
# Use Blood 0.0.28 on PATH, set BLOOD or see README for the optional fetch script.
./Build.command
bash qa/mcp.sh
bash qa/assistant.sh
bash qa/journey.sh
bash qa/clients.sh
```

For [Linux](docs/linux.md), run `./scripts/build-linux.sh --x11` or `./scripts/build-linux.sh --headless`. Each builds and tests the selected target offline.

To check intent, destination and transfer rules alongside the protocol, action and provider modules without AppKit, set `BLOOD` to Blood 0.0.28 for your platform and run `bash qa/portable.sh`. It runs tests in the VM and a guarded native build.

## How a request reaches the Mac

1. **Input.** [The event loop](src/main.blood) checks Stop and collects submissions before polling work. [Listener](src/listener.blood) reads the same voice interface for Apple, Azure and OpenAI. [Utterance](src/utterance.blood) recognizes a complete app clause inside continuing speech. After at least 180 ms of stability, a current clause can start a local Dock action. This is an eligibility threshold. It gives no guarantee of dispatch time. Stop can also interrupt on a partial. The planner receives only finalized requests.
2. **Selection.** [Pilot](src/runtime.blood) owns the goal and revision. A provider [Turn](src/assistant.blood) is disposable. The [planner catalogue](src/registry.blood) lists permitted operations. [Proposal validation](src/proposal.blood) checks them against the user's current words. A model cannot start a mic, issue an approval or execute a tool. The MCP catalogue is separate.
3. **Execution.** Local commands and accepted planner suggestions use the same [scheduler](src/dispatch.blood). A multi-step proposal can take up to four planning rounds. Each continuation needs a matching local receipt for an app launch, navigation or search, plus a remaining clause in the current instruction. [VisibleRoute](src/visible_route.blood) handles Dock launch, browser navigation and search. [WebAX](mac/WebAX.m) observes browser state. Screen control checks [frame identity and approval](src/verification.blood) before posting input. Keep input in the Mac host. A cursor animation shows targeting. A sent Return shows an attempt. An image taken afterward shows the new view. Verify the requested outcome independently.
4. **Interruption.** Check speech, input takeover, pending edits, deadlines and the provider generation before dispatch. A replacement request retires stale work. Keep a resumable goal separate from any one-shot approval. Reject late results even if the next request has identical text. Stopping locally cannot recall delivered input or establish when upstream billing ended.

[Settings](mac/Connections.m) can store one pair in the local Keychain. A session-only Save leaves the previous saved pair intact. Both choices share a generation. Keep secrets in native transports and out of Blood, diagnostic logs, fixtures and MCP. [Voice endpoint validation](mac/ProviderSettings.h) builds only the configured transcription socket. [Bedrock](mac/Bedrock.h) constructs a Responses endpoint from the profile and source region. Test audio, text and screenshot consent separately. Verify the requested and reported models independently.

### Change connections safely

Opening Settings ends the old work and drops chat, audio, images and approvals. Only an explicit Save can offer a [handoff](src/carry.blood). Allow one unfinished planner request of at most 300 UTF-8 bytes on one visible line. Reject secrets, capture, browser work, control and pending or uncertain actions. **Keep Paused** holds only the reviewed text for the named planner. Require **Continue** within two minutes of opening Settings and recheck the connection generation. Discard on decline, Stop, expiry or a changed connection. Idle Settings and unannounced changes carry no request. Never replay an effect.

```sh
bash qa/journey.sh session-settings-typed session-settings-voice session-settings-decline session-settings-stop session-settings-drift
```

### Cloud transcription

[Realtime](mac/Realtime.m) handles speech input for the same listener as Apple recognition. It uses `wss://api.openai.com/v1/realtime?intent=transcription` or `wss://<resource>.openai.azure.com/openai/v1/realtime?intent=transcription`. [The codec](mac/RealtimeCodec.m) requests a transcription-only session, 24 kHz mono PCM16, low delay and no server turn detection. A compatible deployment must accept these options. The Azure field names a deployment, whose capabilities require a live check.

Cloud input uses local voice detection. After 500 ms of quiet, Studio commits the audio and allows five seconds for finalization. Check that input item IDs match their acknowledgments, late results cannot cross a typed correction and the original ten-minute audio grant never extends. Keep content and credentials out of fixtures and reports. For protocol details see [OpenAI transcription](https://developers.openai.com/api/docs/guides/realtime-transcription) and [Azure WebSockets](https://learn.microsoft.com/en-us/azure/foundry/openai/how-to/realtime-audio-websockets).

## Choose a test

Run the named scripts with Bash from the checkout root. The desktop tests need an unlocked Mac session.

| Work | Start here | Checks in `qa/` |
| --- | --- | --- |
| Floating bar, cursor and captions | `src/bar.blood`, `src/scene.blood`, `src/caption.blood` | `render.sh` with dark and light backgrounds |
| Input, keyboard and displays | `src/session.blood`, `mac/Input.m`, `mac/Host.m` | `smoke.sh`, `integration.sh` |
| Steering and task state | `src/main.blood`, `src/runtime.blood`, `src/dispatch.blood`, `src/intent.blood`, `src/steering.blood`, `src/registry.blood`, `src/proposal.blood` | `journey.sh`, `portable.sh` |
| User takeover | `mac/Intervention.m`, `src/runtime.blood` | `intervention.sh`, `journey.sh`, `control-loop.sh` |
| App launch and Dock guidance | `src/visible_route.blood`, `mac/Visible.m`, `mac/Applications.m`, `mac/Grounding.m` | `apps.sh`, `grounding.sh`, `journey.sh` |
| Browser navigation and search | `src/destination.blood`, `src/visible_route.blood`, `mac/Visible.m`, `mac/WebAX.m` | `web-ax.sh`, `visible-native.sh`, `visible.sh`, `journey.sh` |
| Attachment and draft review | `src/transfer.blood`, `mac/Transfer.m`, `mac/Composer.m` | `transfer.sh`, `composer.sh`, `portable.sh` |
| Model requests and replies | `src/provider.blood`, `src/capabilities.blood`, `src/sse.blood`, `mac/Transport.m` | `assistant.sh`, `transport.sh` |
| Settings and local clients | `mac/Connections.m`, `src/clients.blood`, `src/codex.blood`, `src/claude.blood`, `mac/ClientHost.m` | `clients.sh`, `client-quit.sh`, `connections.sh` |
| Listening and early app actions | `src/utterance.blood`, `src/listener.blood`, `mac/Voice.m` | `voice.sh`, `voice-bridge.sh`, `assistant.sh`, `journey.sh` |
| Azure and OpenAI transcription | `mac/VoiceStream.h`, `mac/Realtime.m`, `mac/RealtimeAudio.m`, `mac/RealtimeCodec.m` | `realtime.sh`, `realtime-audio.sh`, `realtime-codec.sh`, `voice-bridge.sh` |
| Screen guidance and continuous vision | `src/steps.blood`, `src/context.blood`, `src/follow.blood`, `mac/Still.m` | `still.sh`, `assistant.sh`, `consent.sh` |
| Control and review | `src/action.blood`, `src/controller.blood`, `src/verification.blood`, `src/perception.blood`, `mac/Control.m`, `mac/Consent.m`, `mac/Still.m` | `control.sh`, `control-loop.sh`, `consent.sh`, `still.sh` |
| Reviewed clicks and drags | `mac/ClickReview.m`, `mac/DragInput.h`, `mac/DragPath.h`, `src/controller.blood` | `click-review.sh`, `control.sh`, `control-loop.sh` |
| MCP | `src/bridge.blood`, `src/rpc.blood`, `src/wire.blood` | `mcp.sh`, `agent.sh` |
| Installation | `Setup.command`, `scripts/`, `src/connect.blood` | `setup.sh`, `connections.sh` |
| Mac archive | `Info.plist`, `scripts/package-zip.sh` | `package.sh` after `./Build.command` |

If a change crosses the platform boundary, update `mac/Drive.h`, `src/platform.blood` and the test ports in `qa/` together. Keep native Mac imports out of the portable modules selected by `scripts/build-linux.sh`. Keep the [bar guide](docs/agents.md#use-the-blooddrive-bar) aligned with Settings, consent dialogs, the Dock, the bar context menu and the red menu bar droplet.

The journey check runs the production Blood loop with synthetic client, microphone, app and browser ports. The `visible-*` cases also record target receipts for independent review with `bash qa/audit/replay.sh`. Record the input source, observed target, correction timing, submitted query and effect of Stop using generated data. Never treat direct URL delivery or an Accessibility field write as proof of a visible search. Use the [acceptance ledger](docs/acceptance.md) for pause before dispatch, early voice launch, mixed corrections, Stop, provider swaps and physical trials. Keep simulated results, build-only checks and live desktop trials separate.

### Check timing

- `bash qa/latency.sh` measures local intent recognition and verification scheduling in microseconds using synthetic inputs.
- `bash qa/benchmark.sh --runs 3` replays journeys on a simulated clock. Add `--score` for [visible search scoring](qa/score/README.md). A safe handoff or cancellation can pass its test. Count verified results separately. The reported milliseconds exclude real device, provider and network delays.
- `bash qa/timing.sh` tests the opt-in timing recorder in `mac/Timing.m` and the report with synthetic data. For a separately approved manual session, set `BLOODDRIVE_TIMINGS=1` and pipe the app’s standard error to `bash qa/timing.sh --report`. Report the counts, median, 95th percentile and maximum for each completed interval. Keep raw logs private.
- `bash qa/model-benchmark.sh` builds and tests offline by default. Only with explicit approval, add `--live-codex-images` to send up to six generated test images and fixed prompts through Codex. This may use subscription allowance. The additional `--model gpt-6.1-terra` flag requests Terra through Codex for the benchmark only. Check the Bedrock connection separately. Report the requested and resolved models separately. Record an unknown model when the client provides no evidence. The test measures response time and target accuracy without capturing the desktop or posting input.

In the timing report, `n` counts completed pairs. Keep a separate count of attempts, failures and cancellations. Record dropped samples. A missing pair can mean the operation never finished or the recorder lost a sample.

| Report entries | What they show |
| --- | --- |
| `submit_to_partial`, `partial_to_launch` | Acceptance of a stable app clause and time from acceptance to sending an early Dock click. Submission starts when Studio accepts an instruction. Measure speech onset separately. |
| `partial_to_final`, `launch_before_final` | Compare the number of matching final transcripts to the number with an earlier click. The latter interval measures positive lead over the final transcript. Check separately whether the click preceded the speaker’s last word. |
| `submit_to_launch_verified`, `submit_to_page_verified` | Time to a confirmed app or page from the latest submission. A prerequisite may already have been in progress at submission. |
| `submit_to_search_return`, `submit_to_search_verified` | Time to sending Return and to confirming matching results. A new instruction can arrive while a previous submission awaits confirmation. |
| `return_to_search_verified` | Time between Return and confirmed results for uninterrupted pairs only. |

## Preserve user control

- Verify the standalone Dock icon, red droplet and **Settings…** from the bar and Dock context menus. Check **Focus Bar** and **Command–L** with BloodDrive active. Keep the MCP process out of the Dock. **×** quits. **Control–Option–B** toggles an idle bar and stops active work.
- Exercise both voice and text through the ordinary bar. Test “What is…?”, “How do I open…?” and “Open…” with at least two applications. Only an explicit action should trigger a launch. Unrecognized phrasing, model output and text found on a page cannot grant access.
- Check that a model can act only within the current explicit request. Run `bash qa/journey.sh direct-notes model-act model-stop model-invented model-superseded` to cover direct and model-assisted launches, cancellation, invented targets and newer instructions.
- Simulate keyboard and pointer activity outside BloodDrive during navigation and control. A takeover must pause work and clear pending control actions. Resuming screen control requires new approval.
- Use delayed fixtures for launch, navigation and search. Add a search while navigation is pending, revise it and assert that only the revised query is submitted. Require a verified foreground target and evidence after each step. Test ambiguous names, a tab switch, a blocked sign-in and a human check that pauses until the user is ready.
- Reject missing Accessibility or input permission, absent Dock targets and ambiguous browser fields. Disallow hidden launch, direct URL delivery, search form discovery, clipboard search and Accessibility field writes.
- Check that Studio presents its independent red cursor and arrival ring before the click, including with Reduce Motion. Verify hover and click events in the intended process without repositioning the Mac pointer. Treat ignored input as unverified. A visual guide alone cannot dispatch input.
- Review the exact address and Return, then the exact query and Return separately. Test cancellation and changes to the target or text during review and typing. Require evidence of the field contents before Return and the rendered result after submission. Never retry uncertain submission automatically. Verify any price constraint independently.
- Keep listening independent of work. Focusing the bar cannot start the microphone. Verify the indicator reflects actual capture and the editor and captions never show speech. Speech onset holds pending work. Test the exception for a stable, explicit Dock launch in a continuing phrase. Require a current transcript and a single dispatch. Silence submits nothing. Check that typed input remains available while listening and that partial speech cannot authorize an edit.
- Test the square, shortcut and spoken Stop with an unfinished phrase, a queued click and a late provider response. Cancellation must end capture, invalidate callbacks and leave no pending submission. Verify provider changes clear the previous destination’s approvals.
- Use synthetic files and a local test composer for attachment checks. Confirm the destination and file before attaching. Check upload and draft separately. Never press Send. Treat attachment as a possible transmission even when the draft fails.
- Change Voice and Planner independently. Test a denied Keychain read, changed client, endpoint edit, both Save modes, Cancel, **Restore Saved** and **Disconnect Both** with fakes. Azure and OpenAI transcription require fresh audio consent each session. Test the ten-minute limit and reject late audio, transcripts or callbacks after Stop. Keep screenshots, tool output and generated speech off the transcription socket.
- Follow My Screen permits five images in 60 seconds. Continuous Vision permits six per rolling minute and must stop on a display or provider change or stream interruption. Exclude BloodDrive windows.
- Limit single-app control to eight shared images in 120 seconds. A cross-app task binds to the starting app plus up to four approved running apps, with 24 images in five minutes. In both modes, allow automatic movement of Studio’s cursor, scrolling, field focus and tab selection only on pinned targets.
- For other clicks and double-clicks, test **Tab**, the panel’s approval button and **Escape**. Recheck the target before dispatch. Ensure a decision cannot be reused and typing and key presses still require separate review.
- For a reviewed drag, bind both ends to the same slider, scroll bar or splitter. Reject short, hidden, moved, reversed or cross-control paths. Test takeover during the gesture, release on interruption and no automatic retry.
- For one-step text or checkbox confirmation, require a post-action frame and an independent match on the same element using [ControlProof](mac/ControlProof.h). Reject a changed window, a stale sample, a partial text match or a mismatched checkbox title. A compound request needs more evidence.
- Start the local thumbnail feed only after control approval and stop it when control ends. Changes only guide the timing of verification screenshots. Test missing, unchanged and rapidly changing thumbnails without bypassing focus checks or increasing sharing limits.
- Keep Cancel as the default in approval dialogs and reserve the last control image for verification. Test denial, stale images, focus changes, the stop shortcut and timeouts.
- MCP may draw and query the display. Mac and supported local X11 sessions require approval for every MCP screenshot. Never expose physical input or voice through MCP.

## Submit a change

Describe the user-visible effect, tests run and remaining checks. Use fake clients and generated inputs for automated QA. Never commit keys, user data, private recordings, local client settings, compiler downloads or app bundles.

For a visual change, include a synthetic desktop render and check Reduce Motion. Run `BACKDROP=light bash qa/render.sh` or `BACKDROP=dark bash qa/render.sh` for offscreen checks.

`bash qa/integration.sh --export` displays scripted pointers, captions and the listening indicator on the active desktop while saving the app's own view images under `build/`. Use `bash qa/integration.sh --build-only` to compile the test without displaying the sequence.

Target `main` for pull requests. Keep each one focused on the change.

## Package for Mac

Run `bash scripts/package-zip.sh` from a clean checkout for a fresh build. To preserve a tested binary, use the following sequence after the build and relevant suites finish. Avoid simultaneous builds in one checkout.

```sh
bash qa/mcp.sh
bash qa/package.sh
bash scripts/package-zip.sh --no-build
```

`--no-build` archives the bundle already in `build/`. It checks version, build, identity, arm64 executable, license notices, signature and extracted contents. It cannot determine whether that binary came from the current commit. Record the source revision, compiler, platform, tests and executable SHA-256 at build time. Keep the ZIP and sibling `.sha256` together in the printed `build/release.…` directory. The filename includes a unique suffix to preserve repeated runs. Packaging leaves installed copies and client settings alone.

The ZIP contains only the ad hoc signed, unnotarized app. See [installation and rollback](docs/install.md#verify-a-local-zip). A verified archive alone cannot establish that a physical click, voice session, live provider request, installation or rollback succeeded.

For a manual check, open the extracted app by itself. Confirm the Dock icon and red droplet appear. Right-click the bar and Dock icon to check **Settings…**. Use **Cancel** to leave settings unchanged. Keep live providers and devices out of this check.
