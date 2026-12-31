# Contributing to BloodDrive Studio 0.5.0

Start a branch in a clean checkout. Check for overlapping work before editing the event loop or platform interface. Keep application behavior and portable tests in Blood. Objective-C binds the macOS services. Linux shares the protocol and uses C for X11 drawing.

```sh
git clone https://github.com/cfortuner/BloodDrive.git
cd BloodDrive
git switch -c feature/short-description
# Use Blood 0.0.28 on PATH, set BLOOD or see README for the optional fetch script.
./Build.command
bash qa/mcp.sh
bash qa/assistant.sh
bash qa/clients.sh
```

For [Linux](docs/linux.md), run `./scripts/build-linux.sh --x11` or `./scripts/build-linux.sh --headless`. Each builds and tests the selected target offline.

To check the protocol, action and provider modules without AppKit, set `BLOOD` to Blood 0.0.28 for your platform and run `bash qa/portable.sh`. It runs tests in the VM and a guarded native build.

## Choose a test

Run the named scripts with Bash from the checkout root. The desktop tests need an unlocked Mac session.

| Work | Start here | Checks in `qa/` |
| --- | --- | --- |
| Floating bar, cursor and captions | `src/bar.blood`, `src/scene.blood`, `src/caption.blood` | `render.sh` with dark and light backgrounds |
| Input, keyboard and displays | `src/session.blood`, `mac/Input.m`, `mac/Host.m` | `smoke.sh`, `integration.sh` |
| Model requests and replies | `src/provider.blood`, `src/sse.blood`, `src/assistant.blood` | `assistant.sh`, `transport.sh` |
| Settings and local clients | `mac/Connections.m`, `src/clients.blood`, `src/codex.blood`, `src/claude.blood`, `mac/ClientHost.m` | `clients.sh`, `client-quit.sh`, `connections.sh` |
| Dictation and hands-free voice | `src/dictation.blood`, `src/conversation.blood`, `mac/Voice.m` | `voice.sh`, `assistant.sh` |
| OpenAI Realtime | `src/realtime.blood`, `mac/Realtime.m`, `mac/RealtimeAudio.m`, `mac/RealtimeCodec.m` | `realtime.sh`, `realtime-audio.sh`, `realtime-codec.sh`, `realtime-loop.sh` |
| Screen guidance and continuous vision | `src/steps.blood`, `src/context.blood`, `src/follow.blood`, `mac/Still.m` | `still.sh`, `assistant.sh`, `consent.sh` |
| Control and review | `src/action.blood`, `src/controller.blood`, `mac/Control.m`, `mac/Consent.m` | `control.sh`, `control-loop.sh`, `consent.sh` |
| MCP | `src/bridge.blood`, `src/rpc.blood`, `src/wire.blood` | `mcp.sh`, `agent.sh` |
| Installation | `Setup.command`, `scripts/`, `src/connect.blood` | `setup.sh`, `connections.sh` |

If a change crosses the platform boundary, update `mac/Drive.h`, `src/platform.blood` and the test ports in `qa/` together. Keep the [bar guide](docs/agents.md#use-the-blooddrive-bar) aligned with Settings, consent dialogs, the Dock, the bar context menu and the red menu bar droplet.

## Preserve user control

- Verify the standalone Dock icon, red droplet and **Settings…** from the bar and Dock context menus. Keep the MCP process out of the Dock. **×** quits. The shortcut hides an idle bar and stops active work.
- Keep the question field literal. Return sends text and recent conversation immediately. Use fake providers to verify that the default route opens no dialog and shares no image. Require explicit menu selection and approval for screen or control requests. Verify the next ordinary turn returns to text.
- Focus leaves the microphone off. Clicking it starts local recognition subject to macOS permissions. Keep **Listening** compact throughout. Never display partial or final speech in the editor. Check that a finished question goes directly to the selected provider as text with recent conversation, without a dialog, image or control action, even after an explicit mode selection.
- Test the mic’s stop button separately from the global shortcut. The button finalizes a question for automatic submission. The shortcut cancels recognition. Silent, empty or cancelled input must return quietly to idle without a request.
- Voice Conversation sends transcripts after explicit session consent. OpenAI Realtime requires independent audio consent. Both voice modes need a separate Start with Screen choice for images. Test both ten-minute limits with simulated input.
- Follow My Screen permits five images in 60 seconds. Continuous Vision permits six per rolling minute and must stop on a display or provider change or stream interruption. Exclude BloodDrive windows.
- Control My Mac binds to one foreground app. Review every action and limit capture to eight images in 120 seconds. Cross-App Task binds to the starting app plus up to four approved running apps, with 24 images in five minutes. Keep automatic navigation narrow. Require review for other clicks, text entry and keys.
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
