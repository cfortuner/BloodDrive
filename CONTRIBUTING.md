# Contributing to BloodDrive 0.5.0 (build 28)

Check the current branch and local changes before editing the event loop or platform interface. Preserve other work. Keep application behavior and portable tests in Blood. Objective-C binds the macOS services. Linux shares the protocol and uses C for X11 drawing.

Run from the checkout containing `package.blood`. Avoid simultaneous builds in a shared checkout.

```sh
git rev-parse HEAD
git status --short
# Use Blood 0.0.28 on PATH, set BLOOD or see README for the optional fetch script.
./Build.command
bash qa/mcp.sh
bash qa/assistant.sh
bash qa/clients.sh
```

For a live test candidate, `./Build.command --compile-only` checks the source, links the native app, signs it and verifies the signature. This option skips the offline test suite. Record live results separately in [acceptance checks](docs/acceptance.md).

For [Linux](docs/linux.md), run `./scripts/build-linux.sh --x11` or `./scripts/build-linux.sh --headless`. Each builds and tests the selected target offline.

To check intent and transfer rules alongside the protocol, action and provider modules without AppKit, set `BLOOD` to Blood 0.0.28 for your platform and run `bash qa/portable.sh`. It runs tests in the VM and a guarded native build.

## Keeping the same identity for Mac testing

A default local build uses an ad hoc signature. Its identity can change whenever the app is rebuilt. Keep the verified app installed while testing permissions. Use `./Setup.command --check` to check it without rebuilding.

For repeated development installs, choose an existing Apple Development identity with `security find-identity -v -p codesigning`. Set `BLOODDRIVE_SIGNING_IDENTITY` to its 40-character fingerprint in your shell before running `./Build.command` or `./Setup.command --install`. Keep the same identity across builds. Setup stops if the selected identity is unavailable. Changing from ad hoc signing can require a fresh grant. See [Apple’s code identity guidance](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements).

## How a request reaches the Mac

1. **Input.** [The event loop](src/main.blood) checks Stop and collects submissions before polling work. [Listener](src/listener.blood) reads the same voice interface for Apple, Azure and OpenAI. A partial may hold work or interrupt it with Stop. Only finalized requests reach the planner. Never launch an app from a partial phrase.
2. **Selection.** [Pilot](src/runtime.blood) owns the goal and revision. A provider [Turn](src/assistant.blood) is disposable. The text-only planning request contains the complete user goal. The model chooses an operation from the [planner catalogue](src/registry.blood). [Proposal validation](src/proposal.blood) checks the target and scope before dispatch. A model cannot start a mic or grant approval. The MCP catalogue is separate.
3. **Execution.** The [scheduler](src/dispatch.blood) keeps one task across launch and control. For a named app, [VisibleRoute](src/visible_route.blood) asks macOS to open a unique installed target. Check the foreground window before continuing. With screen approval, [Control](src/controller.blood) sends the goal, attempted steps and latest image to the planner. Validate [one proposal](src/action.blood) against the task, [frame identity and approval](src/verification.blood), then apply it to the verified target in the Mac host. Reobserve after each action. A cursor animation shows targeting and a sent Return shows an attempt. Verify the requested outcome independently.
4. **Interruption.** Check speech, input takeover, pending edits, deadlines and the provider generation before dispatch. A replacement request retires stale work. Keep a resumable goal separate from any one-shot approval. Reject late results even if the next request has identical text. Stopping locally cannot recall delivered input or establish when upstream billing ended.

**Browser search.** For a public lookup, the planner proposes `webSearch`, an optional named browser and a query based on the current request. It can correct spelling and rephrase. Check [browser scope](src/browser_scope.blood) before sending any images. Keep the proposed terms fixed for the visual loop. Page content and subsequent image responses cannot supply a replacement query.

[Screen consent](mac/Consent.m) normally requires **Start Task**. The [optional web search setting](docs/agents.md#navigate-and-correct-a-search) is off by default. It applies only to an eligible direct OpenAI connection and a verified browser. Ordinary control and cross-app tasks keep their own reviews.

The [controller](src/controller.blood) accepts one visual proposal at a time. [Mac input](mac/Control.m) and [browser verification](mac/WebAX.m) check the foreground browser and its own address bar for keyboard actions. Typing requires an empty or fully selected address bar. Return requires a new observation of the same field with the exact proposed query. Stop, takeover and a change of target invalidate pending input.

[Settings](mac/Connections.m) can store one pair in the local Keychain. A session-only Save leaves the previous saved pair intact. Both choices share a generation. Keep secrets in native transports and out of Blood, diagnostic logs, fixtures and MCP. [Voice endpoint validation](mac/ProviderSettings.h) builds only the configured transcription socket. [Bedrock](mac/Bedrock.h) constructs a Responses endpoint from the profile and source region. Test audio, text and screenshot consent separately. Verify the requested and reported models independently.

### Change connections safely

Opening Settings ends the old work and drops chat, audio, images and approvals. Only an explicit Save can offer a [handoff](src/carry.blood). Allow one unfinished planner request of at most 300 UTF-8 bytes on one visible line. Reject secrets, capture, browser work, control and pending or uncertain actions. **Keep Paused** holds only the reviewed text for the named planner. Require **Continue** within two minutes of opening Settings and recheck the connection generation. Discard on decline, Stop, expiry or a changed connection. Idle Settings and unannounced changes carry no request. Never replay an effect.

```sh
bash qa/journey.sh session-settings-typed session-settings-voice session-settings-decline session-settings-stop session-settings-drift
```

### Cloud transcription

[Realtime](mac/Realtime.m) handles speech input for the same listener as Apple recognition. It uses `wss://api.openai.com/v1/realtime?intent=transcription` or `wss://<resource>.openai.azure.com/openai/v1/realtime?intent=transcription`. [The codec](mac/RealtimeCodec.m) requests a transcription-only session, 24 kHz mono PCM16, low delay and no server turn detection. A compatible deployment must accept these options. The Azure field names a deployment, whose capabilities require a live check.

Cloud input uses local voice detection. After 500 ms of quiet, BloodDrive commits the audio and allows five seconds for finalization. Check that input item IDs match their acknowledgments, late results cannot cross a typed correction and the original ten-minute audio grant never extends. Keep content and credentials out of fixtures and reports. For protocol details see [OpenAI transcription](https://developers.openai.com/api/docs/guides/realtime-transcription) and [Azure WebSockets](https://learn.microsoft.com/en-us/azure/foundry/openai/how-to/realtime-audio-websockets).

## Choose a test

Run the named scripts with Bash from the checkout root. The desktop tests need an unlocked Mac session.

| Work | Start here | Checks in `qa/` |
| --- | --- | --- |
| Mac setup | [Flow](src/setup.blood), [native views](mac/Setup.m) and [artwork](mac/SetupArtwork.h) | `mac-setup.sh` for offscreen fixtures and `integration.sh` for the real modal loop with simulated grants |
| Floating bar, cursor and captions | `src/bar.blood`, `src/scene.blood`, `src/caption.blood` | `render.sh` with dark and light backgrounds |
| Input, keyboard and displays | `src/session.blood`, `mac/Input.m`, `mac/Host.m` | `smoke.sh`, `integration.sh` |
| Steering and task state | `src/main.blood`, `src/runtime.blood`, `src/dispatch.blood`, `src/intent.blood`, `src/steering.blood`, `src/registry.blood`, `src/proposal.blood` | `portable.sh` |
| User takeover | `mac/Intervention.m`, `src/runtime.blood` | `intervention.sh`, `control-loop.sh` |
| App launch and Dock guidance | `src/visible_route.blood`, `mac/Visible.m`, `mac/Applications.m`, `mac/Grounding.m` | `apps.sh`, `grounding.sh`, `visible-native.sh` |
| Browser search | `src/browser_scope.blood`, `src/controller.blood`, `mac/Control.m`, `mac/WebAX.m` | `web-ax.sh`, `control.sh`, `control-loop.sh`, [live search](docs/acceptance.md#on-the-test-mac) |
| Attachment and draft review | `src/transfer.blood`, `mac/Transfer.m`, `mac/Composer.m` | `transfer.sh`, `composer.sh`, `portable.sh` |
| Model requests and replies | `src/provider.blood`, `src/capabilities.blood`, `src/sse.blood`, `mac/Transport.m` | `assistant.sh`, `transport.sh` |
| Settings and local clients | `mac/Connections.m`, `src/clients.blood`, `src/codex.blood`, `src/claude.blood`, `mac/ClientHost.m` | `clients.sh`, `client-quit.sh`, `connections.sh` |
| Listening and completed requests | `src/dispatch.blood`, `src/listener.blood`, `mac/Voice.m` | `voice.sh`, `voice-bridge.sh`, `assistant.sh` |
| Azure and OpenAI transcription | `mac/VoiceStream.h`, `mac/Realtime.m`, `mac/RealtimeAudio.m`, `mac/RealtimeCodec.m` | `realtime.sh`, `realtime-audio.sh`, `realtime-codec.sh`, `voice-bridge.sh` |
| Screen guidance and continuous vision | `src/steps.blood`, `src/context.blood`, `src/follow.blood`, `mac/Still.m` | `still.sh`, `assistant.sh`, `consent.sh` |
| Control and review | `src/action.blood`, `src/controller.blood`, `src/verification.blood`, `src/perception.blood`, `mac/Control.m`, `mac/ControlKeys.h`, `mac/Consent.m`, `mac/Still.m` | `control.sh`, `control-loop.sh`, `consent.sh`, `still.sh` |
| Reviewed clicks and drags | `mac/ClickReview.m`, `mac/DragInput.h`, `mac/DragPath.h`, `src/controller.blood` | `click-review.sh`, `control.sh`, `control-loop.sh` |
| MCP | `src/bridge.blood`, `src/rpc.blood`, `src/wire.blood` | `mcp.sh`, `agent.sh` |
| Installation | `Setup.command`, `scripts/`, `src/connect.blood` | `setup.sh`, `connections.sh` |
| Mac archive | `Info.plist`, `scripts/package-dmg.sh`, `scripts/package-zip.sh` | `package.sh` after `./Build.command` and the disk image's mounted checks |

If a change crosses the platform boundary, update `mac/Drive.h`, `src/platform.blood` and the test ports in `qa/` together. Keep native Mac imports out of the portable modules selected by `scripts/build-linux.sh`. Keep the [bar guide](docs/agents.md#use-the-blooddrive-bar) aligned with Settings, consent dialogs, the Dock, the bar context menu and the red menu bar droplet.

Use the [acceptance ledger](docs/acceptance.md) to record the installed build, microphone, provider, visible actions and actual results. Keep offline checks and compilation separate from live evidence. An input receipt can confirm delivery. Verify the browser result in the browser.

### Check timing

- `bash qa/latency.sh` measures local verification scheduling in microseconds using synthetic inputs.
- `bash qa/timing.sh` tests the opt-in timing recorder in `mac/Timing.m` and the report with synthetic data. For a separately approved manual session, set `BLOODDRIVE_TIMINGS=1` and pipe the app’s standard error to `bash qa/timing.sh --report`. Report the counts, median, 95th percentile and maximum for each completed interval. Keep raw logs private.
- `bash qa/model-benchmark.sh` builds and tests offline by default. Only with explicit approval, add `--live-codex-images` to send up to six generated test images and fixed prompts through Codex. This may use subscription allowance. The additional `--model gpt-6.1-terra` flag requests Terra through Codex for the benchmark only. Check the Bedrock connection separately. Report the requested and resolved models separately. Record an unknown model when the client provides no evidence. The test measures response time and target accuracy without capturing the desktop or posting input.

In the timing report, `n` counts completed pairs. Keep a separate count of attempts, failures and cancellations. Record dropped samples. A missing pair can mean the operation never finished or the recorder lost a sample.

Compare timing data with the visible launch, input and result. Record a search as complete only after checking the rendered result.

## Preserve user control

- Verify the standalone Dock icon, red droplet and **Settings…** from the bar and Dock context menus. Check **Focus Bar** and **Command–L** with BloodDrive active. Keep the MCP process out of the Dock. **×** quits. The registered bar shortcut toggles an idle bar and stops active work.
- Exercise both voice and text through the ordinary bar. Test “What is…?”, “How do I open…?” and “Open…” with at least two applications. Only an explicit action should trigger a launch. Unrecognized phrasing, model output and text found on a page cannot grant access.
- Check that the planner receives the full goal. Reject invented launch targets and stale proposals after cancellation or a newer instruction.
- Type or move the pointer outside BloodDrive while control is pending. A takeover must pause work and clear pending actions. Recheck the target and sharing authorization before resuming.
- Correct the query before submission. Check that only the revision reaches the browser. Check the foreground target and a fresh observation after each action. Repeat with a tab switch and a sign-in prompt.
- Reject a missing permission before the corresponding input or capture. Test a unique installed app both in and out of the Dock. Only the motion cue depends on the icon. Reject ambiguous apps and browser fields, hidden launches, direct URL delivery, clipboard search and Accessibility field writes.
- Check that BloodDrive presents its independent red cursor and arrival ring before the click, including with Reduce Motion. Verify hover and click events in the intended process without repositioning the Mac pointer. Treat ignored input as unverified. A visual guide alone cannot dispatch input.
- Test the [single-app search](docs/agents.md#navigate-and-correct-a-search) with the default prompt, then with explicit permission for automatic sharing. Verify that the opt-in does not extend to a different planner, cross-app task, general control or site form. Test an empty address bar, a fully selected address and a partial selection. Reject attempts to change the proposed query through screen content. Never retry an uncertain submission automatically.
- Keep listening independent of work. Focusing the bar cannot start the microphone. Verify the indicator reflects actual capture and the editor and captions never show speech. Speech onset holds pending work. Hold an apparent launch clause inside a continuing phrase. Require a current final transcript and a single dispatch. Silence submits nothing. Check that typed input remains available while listening and that partial speech cannot authorize an edit.
- Test the square, shortcut and spoken Stop with an unfinished phrase, a queued click and a late provider response. Cancellation must end capture, invalidate callbacks and leave no pending submission. Verify provider changes clear the previous destination’s approvals.
- Use synthetic files and a local test composer for attachment checks. Confirm the destination and file before attaching. Check upload and draft separately. Never press Send. Treat attachment as a possible transmission even when the draft fails.
- Change Voice and Planner independently. Test a denied Keychain read, changed client, endpoint edit, both Save modes, Cancel, **Restore Saved** and **Disconnect Both** with fakes. Azure and OpenAI transcription require fresh audio consent each session. Test the ten-minute limit and reject late audio, transcripts or callbacks after Stop. Keep screenshots, tool output and generated speech off the transcription socket.
- Follow My Screen permits five images in 60 seconds. Continuous Vision permits six per rolling minute and must stop on a display or provider change or stream interruption. Exclude BloodDrive windows.
- Limit single-app control to 32 shared images in five minutes. A cross-app task binds to the starting app plus up to four approved running apps, with 64 images in ten minutes. Allow a switch only to another approved number after review. Verify the process and window, then obtain a new frame. Stop on a manual switch. In both modes, allow automatic movement of BloodDrive’s cursor, scrolling, field focus and tab selection only on pinned targets.
- For other clicks and double-clicks, test **Tab**, the panel’s approval button and **Escape**. Recheck the target before dispatch. Ensure a decision cannot be reused. Outside the approved search, review typing, individual keys and supported shortcuts separately. Keep the key vocabulary in sync with the native table. For a web search, check the browser’s own field and the exact planner-proposed query before Return.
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

For a Finder install, prepare the project-local packaging tools once, then package the tested app. Only the first command downloads dependencies.

```sh
python3 -m pip install --only-binary=:all: --target build/installer-tools -r scripts/dmg-requirements.txt
bash scripts/package-dmg.sh
```

The packaging script renders standard and Retina artwork with AppKit and saves the icon positions in the disk image. It mounts the result read-only, verifies the layout, Applications shortcut, checksum, signature and app contents, then ejects it. The DMG is in the printed `build/installer.…` directory. For a visual check, open it in Finder and confirm the arrow points from the app on the left to the Applications folder on the right.

For a ZIP, run `bash scripts/package-zip.sh` from a clean checkout for a fresh build. To preserve a tested binary, use the following sequence after the build and relevant suites finish. Avoid simultaneous builds in one checkout.

```sh
bash qa/mcp.sh
bash qa/package.sh
bash scripts/package-zip.sh --no-build
```

`--no-build` archives the bundle already in `build/products.noindex/`. It checks version, build, identity, arm64 executable, license notices, signature and extracted contents. It cannot determine whether that binary came from the current commit. Record the source revision, compiler, platform, tests and executable SHA-256 at build time. Keep the ZIP and sibling `.sha256` together in the printed `build/release.…` directory. The filename includes a unique suffix to preserve repeated runs. Packaging leaves installed copies and client settings alone.

The ZIP contains only the locally signed, unnotarized app. See [installation and rollback](docs/install.md#verify-a-local-zip). A verified archive alone cannot establish that a physical click, voice session, live provider request, installation or rollback succeeded.

For a manual check, open the extracted app by itself. Confirm the Dock icon and red droplet appear. Right-click the bar and Dock icon to check **Settings…**. Use **Cancel** to leave settings unchanged. Keep live providers and devices out of this check.
