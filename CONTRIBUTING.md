# Contributing to BloodDrive Studio 0.5.0

Start a branch in a clean checkout. Check for overlapping work before editing the event loop or platform interface. Keep application behavior and portable tests in Blood. Objective-C binds the macOS services. Linux shares the protocol and uses C for X11 drawing.

The Mac build uses libcurl and libxml2 from the macOS SDK. `Build.command` locates the libxml2 headers with `xcrun`. `package.blood` links both libraries.

```sh
git clone https://github.com/cfortuner/BloodDrive.git
cd BloodDrive
git switch -c feature/short-description
# Use Blood 0.0.28 on PATH, set BLOOD or see README for the optional fetch script.
./Build.command
bash qa/mcp.sh
bash qa/assistant.sh
bash qa/journey.sh
bash qa/clients.sh
```

For [Linux](docs/linux.md), run `./scripts/build-linux.sh --x11` or `./scripts/build-linux.sh --headless`. Each builds and tests the selected target offline.

To check intent, destination and transfer rules alongside the protocol, action and provider modules without AppKit, set `BLOOD` to Blood 0.0.28 for your platform and run `bash qa/portable.sh`. It runs tests in the VM and a guarded native build.

## Choose a test

Run the named scripts with Bash from the checkout root. The desktop tests need an unlocked Mac session.

| Work | Start here | Checks in `qa/` |
| --- | --- | --- |
| Floating bar, cursor and captions | `src/bar.blood`, `src/scene.blood`, `src/caption.blood` | `render.sh` with dark and light backgrounds |
| Input, keyboard and displays | `src/session.blood`, `mac/Input.m`, `mac/Host.m` | `smoke.sh`, `integration.sh` |
| Steering and task state | `src/main.blood`, `src/runtime.blood`, `src/intent.blood`, `src/steering.blood`, `src/proposal.blood` | `journey.sh`, `portable.sh` |
| User takeover | `mac/Intervention.m`, `src/runtime.blood` | `intervention.sh`, `journey.sh`, `control-loop.sh` |
| App launch and Dock guidance | `src/grounding.blood`, `mac/Applications.m`, `mac/Grounding.m` | `apps.sh`, `grounding.sh` |
| Browser navigation and search | `src/destination.blood`, `mac/Browser.m`, `mac/WebAX.m` | `browser.sh`, `web-ax.sh`, `journey.sh` |
| Public search forms | `mac/Discovery.m`, `mac/SearchForm.m` | `discovery.sh`, `search-form.sh`, `browser.sh`, `journey.sh` |
| Attachment and draft review | `src/transfer.blood`, `mac/Transfer.m`, `mac/Composer.m` | `transfer.sh`, `composer.sh`, `portable.sh` |
| Model requests and replies | `src/provider.blood`, `src/sse.blood`, `src/assistant.blood` | `assistant.sh`, `transport.sh` |
| Settings and local clients | `mac/Connections.m`, `src/clients.blood`, `src/codex.blood`, `src/claude.blood`, `mac/ClientHost.m` | `clients.sh`, `client-quit.sh`, `connections.sh` |
| Continuous local voice | `src/listener.blood`, `mac/Voice.m` | `voice.sh`, `assistant.sh`, `journey.sh` |
| OpenAI Realtime | `src/realtime.blood`, `mac/Realtime.m`, `mac/RealtimeAudio.m`, `mac/RealtimeCodec.m` | `realtime.sh`, `realtime-audio.sh`, `realtime-codec.sh`, `realtime-loop.sh` |
| Screen guidance and continuous vision | `src/steps.blood`, `src/context.blood`, `src/follow.blood`, `mac/Still.m` | `still.sh`, `assistant.sh`, `consent.sh` |
| Control and review | `src/action.blood`, `src/controller.blood`, `src/perception.blood`, `mac/Control.m`, `mac/Consent.m`, `mac/Still.m` | `control.sh`, `control-loop.sh`, `consent.sh`, `still.sh` |
| Marked clicks | `mac/ClickReview.m`, `src/controller.blood` | `click-review.sh`, `control-loop.sh` |
| MCP | `src/bridge.blood`, `src/rpc.blood`, `src/wire.blood` | `mcp.sh`, `agent.sh` |
| Installation | `Setup.command`, `scripts/`, `src/connect.blood` | `setup.sh`, `connections.sh` |

If a change crosses the platform boundary, update `mac/Drive.h`, `src/platform.blood` and the test ports in `qa/` together. Keep native Mac imports out of the portable modules selected by `scripts/build-linux.sh`. Keep the [bar guide](docs/agents.md#use-the-blooddrive-bar) aligned with Settings, consent dialogs, the Dock, the bar context menu and the red menu bar droplet.

The journey check runs the production Blood loop with synthetic client, microphone, app and browser ports. To isolate a failure, run a named case such as `bash qa/journey.sh typed voice mixed handoff`. Keep the input source, observed target, time of correction, query actually submitted and effect of Stop in the test report. Report live checks separately and call out anything you could not verify.

### Check timing

- `bash qa/latency.sh` measures local intent recognition and verification scheduling in microseconds using synthetic inputs.
- `bash qa/benchmark.sh --runs 3` replays journeys on a simulated clock. It checks for inconsistent results and stale actions. The reported milliseconds exclude real device, provider and network delays.
- `bash qa/timing.sh` tests the opt-in timing recorder in `mac/Timing.m` and the report with synthetic data. For a separately approved manual session, set `BLOODDRIVE_TIMINGS=1` and pipe the app’s standard error to `bash qa/timing.sh --report`. Report the counts, median, 95th percentile and maximum for each completed interval. Keep raw logs private.
- `bash qa/model-benchmark.sh` builds offline by default. Only with explicit approval, add `--live-codex-images` to send up to six generated test images and fixed prompts through Codex. This may use subscription allowance. The test measures response time and target accuracy without capturing the desktop or posting input.

## Preserve user control

- Verify the standalone Dock icon, red droplet and **Settings…** from the bar and Dock context menus. Check **Focus Bar** and **Command–L** with BloodDrive active. Keep the MCP process out of the Dock. **×** quits. **Control–Option–B** toggles an idle bar and stops active work.
- Exercise both voice and text through the ordinary bar. Test “What is…?”, “How do I open…?” and “Open…” with at least two applications. Only an explicit action should trigger a launch. Unrecognized phrasing, model output and text found on a page cannot grant access.
- Check that a model can act only within the current explicit request. Run `bash qa/journey.sh direct-notes model-act model-stop model-invented model-superseded` to cover direct and model-assisted launches, cancellation, invented targets and newer instructions.
- Simulate keyboard and pointer activity outside BloodDrive during navigation and control. A takeover must pause work and clear pending control actions. Resuming screen control requires new approval.
- Use delayed fixtures for launch, navigation and search. Add a search while navigation is pending, revise it and assert that only the revised query is submitted. Require a verified foreground target and evidence after each step. Test ambiguous names, a tab switch, a blocked sign-in and a human check that pauses until the user is ready.
- Without Accessibility, distinguish URL delivery from verified results. Test `no-ax-page`, `no-ax-search`, `no-ax-correct` and `no-ax-after`. Only an explicit search can trigger a signed-out HTTPS GET of the public IPv4 site root. Exclude cookies and query terms, limit time and size, and allow one redirect between the original host and its `www` alias. Accept a single compatible GET form on the final host.
- Keep listening independent of work. Focusing the bar cannot start the microphone. Verify the indicator reflects actual capture and the editor and captions never show speech. Speech onset holds pending actions. Silence submits nothing. Check that typed input remains available while listening and that partial speech cannot authorize an edit.
- Test the square, shortcut and spoken Stop with an unfinished phrase, a queued click and a late provider response. Cancellation must end capture, invalidate callbacks and leave no pending submission. Verify provider changes clear the previous destination’s approvals.
- Use synthetic files and a local test composer for attachment checks. Confirm the destination and file before attaching. Check upload and draft separately. Never press Send. Treat attachment as a possible transmission even when the draft fails.
- Ordinary voice uses local recognition. OpenAI Realtime requires independent audio consent. Only **Start with Screen** adds images to Realtime. Test both ten-minute limits with simulated input.
- Follow My Screen permits five images in 60 seconds. Continuous Vision permits six per rolling minute and must stop on a display or provider change or stream interruption. Exclude BloodDrive windows.
- Limit single-app control to eight shared images in 120 seconds. A cross-app task binds to the starting app plus up to four approved running apps, with 24 images in five minutes. In both modes, allow automatic pointer movement, scrolling, field focus and tab selection only on pinned targets.
- For other clicks and double-clicks, test **Tab**, the panel’s approval button and **Escape**. Recheck the target before dispatch. Ensure a decision cannot be reused and typing and key presses still require separate review.
- Start the local thumbnail feed only after control approval and stop it when control ends. Changes only guide the timing of verification screenshots. Test missing, unchanged and rapidly changing thumbnails without bypassing focus checks or increasing sharing limits.
- Keep Cancel as the default in approval dialogs and reserve the last control image for verification. Test denial, stale images, focus changes, the stop shortcut and timeouts.
- MCP may draw and query the display. Mac and supported local X11 sessions require approval for every MCP screenshot. Never expose physical input or voice through MCP.

## Submit a change

Describe the user-visible effect, tests run and remaining checks. Use fake clients and generated inputs for automated QA. Never commit keys, user data, private recordings, local client settings, compiler downloads or app bundles.

For a visual change, include a synthetic desktop render and check Reduce Motion. Run `BACKDROP=light bash qa/render.sh` or `BACKDROP=dark bash qa/render.sh` for offscreen checks.

`bash qa/integration.sh --export` displays scripted pointers, captions and the listening indicator on the active desktop while saving the app's own view images under `build/`. Use `bash qa/integration.sh --build-only` to compile the test without displaying the sequence.

Open a focused pull request against `main`.

## Package for Mac

To package locally, run `bash scripts/package-zip.sh`. It builds and signs the app, verifies the extracted ZIP and writes a SHA-256 file in `build/`. The app is signed ad hoc and unnotarized.

For a manual check, open the extracted app by itself. Confirm the Dock icon and red droplet appear. Right-click the bar and Dock icon to check **Settings…**. Use **Cancel** to leave settings unchanged. Keep live providers and devices out of this check.
