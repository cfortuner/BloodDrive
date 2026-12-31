<p align="center"><img src="Resources/AppIcon.svg" width="108" alt="BloodDrive"></p>
<h1 align="center">BloodDrive</h1>
<p align="center">A Mac screen guide with a floating question bar, written in Blood.</p>

**Ask “Where is Export?” and get a pointer on the control.** BloodDrive Studio runs on your Mac. Ask from the floating bar using a signed-in Codex or Claude Code client, an API key or a compatible gateway. You choose when to share the screen. The ruby pointer draws over other apps while your mouse stays yours.

<p align="center">
  <img src="docs/overlay.gif" width="540" alt="The ruby pointer draws an arrow to the command bar, circles a label and drags a sample chart as captions appear.">
  <br>
  <sub>Tour highlights rendered by BloodDrive on a synthetic desktop.</sub>
</p>

**Try it offline first.** Open the menu bar droplet and choose **Try Sample Report**, or type `/demo Where is Export?` in the bar. The built-in report works without screen access, a model or an account. To label a real button yourself, type `label here Export`, press Return and move the mouse to it within three seconds.

## Ask in the overlay

1. Choose the droplet → **Connections…** → **Codex (ChatGPT)** or **Claude Code (Claude)**. Check the local executable path. Sign in separately in the official client if needed.
2. Click **Use for Session**. The bar shows the selected client. This step sends nothing. You can skip MCP setup.
3. Type a question. To include the screen, click the monitor before pressing Return. Review the destination and scope in the confirmation dialog. Cancel is the default.

| Try in the bar | What happens |
| --- | --- |
| `How do I export a PDF?` | When connected, an ordinary question streams a text answer. Use `/ask` to disambiguate a local command. |
| `/preview` | Preview one display on this Mac. No model or internet connection is needed. |
| `/see Where is Export?` | **Allow Once** adds one screenshot. A vision model can draw an arrow, label, ring, highlight, box or cursor, or just explain. |
| `/follow Help me export a PDF` | **Allow Guidance** lets the model update its guidance as the display changes. The limit is five images in 60 seconds. |
| `/new` | Forget the recent conversation and start over. |

A single answer can mark up to five visible targets. Click the step label below the bar to advance locally. Click the square or press **Control–Option–B** to stop a pending turn. Stopping cannot recall a request that has already left the Mac. The overlay cannot click, type into other apps or carry out actions for you. Check the suggested target before acting.

**Speak a question** with the waveform button or **Dictate Question…**. If you approve, Apple’s on-device speech recognition listens for up to 30 seconds. Tap the waveform to finish, then edit the transcript before pressing Return. Sending still requires confirmation. The feature needs Microphone and Speech Recognition permissions and a supported local language. It stops if on-device recognition is unavailable.

## Install with your agent

Paste this into a coding agent that can run commands on your Mac.

```text
Help me set up https://github.com/cfortuner/BloodDrive on this Mac.
Read AGENTS.md and docs/install.md, then show me the setup plan.
Ask before downloads, installation or changing a client. Keep existing settings.
Test locally without any keys, screen access or paid model calls.
```

The [installation guide](docs/install.md) includes manual steps, client setup and undo commands. You can also try the app directly from source.

## Run on macOS

Use macOS 15 or later on Apple Silicon, Apple’s Command Line Tools, and [Blood 0.0.28](https://github.com/anomalyco/blood/releases/tag/v0.0.28).

```sh
git clone https://github.com/cfortuner/BloodDrive.git
cd BloodDrive
bash scripts/fetch-blood.sh
./Try.command
```

The optional fetch script downloads the pinned Apple Silicon release and verifies its SHA-256 and signature in `.blood/toolchain`. Skip that step if Blood 0.0.28 is already on your PATH, or set `BLOOD` to the compiler path. The build runs offline. It creates a locally signed, unnotarized app at `build/BloodDrive Studio.app`. Quit a running copy before rebuilding.

## Choose a model or agent

- **Signed-in client.** BloodDrive invokes your local Codex or Claude Code client with its default model. Sign in through that client. BloodDrive does not import its tokens, manage your subscription or fall back to an API key. The client may sync requests with its service. Plan limits, data retention and any charges depend on your client and provider.
- **API key or gateway.** In **Connections…**, select **OpenAI Responses**, **Anthropic Messages** or **Custom gateway (Chat Completions)**. Enter a model ID, then put the key in the secure field. For a gateway, use the complete HTTPS chat completions URL of a service you trust. Select **Use for Session**. Direct requests reject redirects, support streaming and standard JSON responses, and may incur API charges. Choose **Disconnect** to clear the connection.
- **Ask inside a coding agent.** To let a client launch the overlay and draw over MCP, choose **Offline demo** under **Connections…**. Copy and review the setup command or JSON, then follow the [MCP guide](docs/agents.md#ask-in-your-mcp-client). The agent manages that conversation. Try “Draw a ring at x 0.5, y 0.5 without taking a screenshot.” MCP cannot start a provider turn, dictation or Follow.

BloodDrive has no hosted backend. The app keeps a short text history in memory for follow-ups. It can send excerpts from the last three completed exchanges with the selected provider, up to 384 UTF-8 bytes per question or answer. Previous images are never added to the history. Use **New Conversation** to clear it. Opening Connections also clears the current context.

## What screen sharing includes

- Each `/see` or MCP `screen_capture` request asks separately. A screenshot covers **the entire selected display, including other windows and notifications**. The recipient could save or forward it. BloodDrive asks ScreenCaptureKit to exclude its own windows, omits sound and the mouse cursor, and encodes an in-memory JPEG up to 1,440 pixels on its longer side.
- `/follow` starts with one approved image, then checks locally at most every two seconds. The app compares a small grayscale thumbnail with the last accepted frame. At least 0.5% of the samples must change, with a minimum of four seconds between accepted images. It waits for each answer before sampling again. The visible **Watching** indicator, Stop and the shortcut remain available. Each new interval requires approval.
- **Preview Screen Locally…** shows the image before you try sharing. Screen Recording access must already be enabled for the running build. **Screen Access…** reveals the app in Finder and opens the macOS settings pane for your review. A locally signed rebuild may need a new grant. The tour, sample, manual annotations and text questions work without it. No Accessibility grant is needed.

## Try the overlay

The 32-second tour starts on launch. Drag the bar to move it. Click its text area, type a command and press Return. Click the small label below the bar to advance, or to restart the tour when idle. The square stops an active scene. Hover over a note to reveal its close button.

From the droplet in the Mac menu bar, choose **Place a Label…** to start with the command filled in. Enter just the label, press Return and point. **Point Here in 3 Seconds** draws an arrow without text. The countdown follows the pointer across displays. The same menu has playback controls, Light Captions, Reduce Motion and Quit.

**Control–Option–B** toggles the bar when no request is active. If that shortcut is occupied, the app tries adding Shift, then Command. The droplet menu shows the active shortcut. Escape cancels an edit when the text field has focus.

| Try | What happens |
| --- | --- |
| `tour` | Play the guided sequence. |
| `text Hello, world` | Reveal your words in an animated caption. |
| `light Hello`, `dark Hello` | Set the appearance of one caption without changing the menu preference. |
| `cursor` | Watch a virtual pointer glide and pulse. |
| `red arrow`, `ring`, `highlight`, `box` | Draw an example using the chosen tool. |
| `ring here`, `red box here` | Mark a spot at the end of the three-second countdown. |
| `label here Export` | Point to a control during the countdown. An arrow connects the exact spot to a label that fits beside it. |
| `drag` | Move a sample chart window with the virtual pointer. |
| `voice` | See a simulated voice interaction. The microphone stays off. |
| `pause`, `resume`, `next`, `repeat` | Control playback. |
| `stop`, `clear` | Stop keeps the last scene for replay. Clear forgets it. |
| `help` | Show a quick command guide. |

Offline, other plain text becomes a caption. Use the `text` prefix to display a word that would otherwise run a command. The editor accepts up to 4 KB of UTF-8. A long caption is shortened to fit the display.

## How it works

- [Blood application](src/main.blood) runs the event loop and controls redraws. [Session](src/session.blood) interprets events and [scene](src/scene.blood) turns them into drawing commands.
- [The timeline](src/timeline.blood) supplies deterministic cues. The bar, caption layout, grapheme reveal, vector ink, cursor motion, chart and palette live in [src](src).
- [Assistant turns](src/assistant.blood), [provider formats](src/provider.blood), [MCP messages](src/rpc.blood), [stdio](src/wire.blood) and [tool validation](src/tools.blood) are Blood. The [local client adapters](src/clients.blood), [subprocess transport](src/child.blood), [streaming decoder](src/sse.blood), [follow policy](src/follow.blood) and [multi-step plans](src/plan.blood) share the same renderer.
- [mac](mac) binds Objective-C to AppKit panels and controls, Carbon shortcuts, Core Graphics and Core Text drawing, ScreenCaptureKit, Speech, AVFoundation and URLSession. The current build targets Apple Silicon Macs.

## Verify a change

```sh
./Build.command
bash qa/mcp.sh
bash qa/setup.sh
bash qa/assistant.sh
bash qa/clients.sh
bash qa/voice.sh
bash qa/agent.sh
bash qa/transport.sh
bash qa/consent.sh
bash qa/still.sh
bash qa/render.sh
bash qa/connections.sh
bash qa/smoke.sh
bash qa/integration.sh
```

The build runs the Blood tests and verifies the signed bundle. The MCP and assistant checks use a local pipe or synthetic inputs. The client tests launch stand-ins for both CLIs. Native transport, dictation, consent and capture tests also use fixtures. No check requires a key or real screen capture. The rendering harness runs the same Blood loop with a deterministic clock on a synthetic desktop and checks pixels at key frames.

The last three commands need a logged-in Mac. The connections test uses offscreen controls and an in-memory clipboard. The setup check uses a temporary folder and stand-in clients. Run `bash qa/portable.sh` to test the protocol and provider formats with Blood alone, without AppKit. The smoke test opens its own panels and checks native events, menu states, editing and shortcut registration. The integration test runs the Blood app with in-process input and checks the animated caption, dismissal, dragging, shortcut handling and timed placement. Add `--export` to the integration command to save PNGs of its own views under `build/`. Check the physical shortcut separately in another app. Run `bash qa/mcp.sh --live` to exercise actual panels with a local scripted client.

Use `BACKDROP=light bash qa/render.sh` to check the same scenes on a light background. Set `VERIFY_REUSE=1` to render every frame and confirm that the desktop artwork stays pixel-identical whenever Blood asks AppKit to redraw just the controls.

To export a silent Retina demo from the renderer, use `MOVIE=1 FPS=60 bash qa/render.sh` with an existing FFmpeg installation that supports libx264. The app itself has no FFmpeg dependency.

For a local ZIP, run `bash scripts/package-zip.sh`. It builds a fresh app, unpacks the archive into a temporary folder, checks the signature and executable, and writes the ZIP and its SHA-256 file in `build/`.

[How to contribute](CONTRIBUTING.md) · [MIT license](LICENSE)
