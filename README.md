<p align="center"><img src="Resources/AppIcon.svg" width="108" alt="BloodDrive"></p>
<h1 align="center">BloodDrive</h1>
<p align="center">An animated desktop overlay written in Blood for Apple Silicon Macs.</p>

**Point at something on your screen.** Type `label here Export`, press Return and move your mouse to a button. After three seconds a ruby pointer draws an arrow from your label to that button. You can still use the app underneath.

<p align="center">
  <img src="docs/overlay.gif" width="540" alt="The ruby pointer draws an arrow to the command bar, circles a label and drags a sample chart as captions appear.">
  <br>
  <sub>Tour highlights rendered by BloodDrive on a synthetic desktop.</sub>
</p>

BloodDrive Studio starts offline. Choose **Try Sample Report** from the droplet menu or type `/demo Where is Export?` to see an animated answer on a built-in report. You can also let an existing agent draw guides over MCP, or ask a provider directly with your own API key. BloodDrive runs locally without a BloodDrive account or hosted backend.

The ruby cursor, voice meter and window drag are visual demonstrations. They never move your mouse, listen to your microphone or operate other apps. The overlay reads the mouse position for hovering and placement. Screen access is optional and limited to one approved image at a time.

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

## Choose where to ask

| Mode | Where you ask | Who handles the session and usage |
| --- | --- | --- |
| Offline | Type `/demo Where is Filter?` in the bar | Local rules point at Filter, Share or Export in a sample report. No key required. |
| Existing agent | Ask in your MCP client | The client manages sign-in, history, model and charges under its own plan. |
| Direct API | Type `/ask` or `/see` followed by a question in the bar | Each request uses your provider or gateway account. BloodDrive sends no previous turns. |

### Connect an agent

1. Open the menu bar droplet → **Connections…** and select **Offline demo**. Under **Connect your existing agent**, pick Claude Code, Codex CLI, OpenCode v2 or Other MCP client.
2. Click **Copy Command** or **Copy JSON**. Review the generated text. Run the command in your terminal or merge the JSON into your client settings. Copying alone changes no settings. The executable path is specific to this build. Regenerate it if you move the app.
3. Quit the standalone app to avoid duplicate bars. Start or reload the client with BloodDrive enabled. It launches its own overlay and talks to it over standard input and output. Look for **Agent ready**.
4. Ask the client “Use BloodDrive to draw a ring at x 0.5, y 0.5 without taking a screenshot.” You should see a ring at the center of the display. Ask it to call `overlay_clear` to dismiss the guide.

A subscription works through a client that supports it. BloodDrive never imports subscription tokens. Whether usage counts against a plan or incurs additional charges depends on the client and provider. The standalone bar does not forward questions to an agent. See [the MCP guide](docs/agents.md) for manual setup and tool arguments.

### Use your own key or gateway

Choose **Connections…** → **OpenAI Responses**, **Anthropic Messages** or **Custom gateway (Chat Completions)**. Enter a model ID available to your account and a key in the secure field. For a gateway, supply its complete HTTPS chat completions URL. Only use a destination you trust. Select **Use for Session**. This makes no request. Choose **Disconnect** to clear the connection.

- **Ask…** fills in `/ask `. Type a question and press Return. After approval the app sends the question and formatting instructions. In offline mode this command runs the sample report.
- **Ask About Screen…** fills in `/see `. For a vision-capable model, try `/see Where is the Export button?`. Review the destination and display before choosing **Allow Once**. Offline mode cannot capture a screen.
- A response can display a short caption or a single visual guide. It cannot invoke commands, take another screenshot or click. An invalid response produces a local message. Stop cancels pending work. It cannot recall a request already transmitted.

Direct requests use HTTPS, reject redirects and may incur API charges. The app keeps connection details in memory and clears them on disconnect or quit. Responses are single-turn and non-streaming. The provider or agent you choose may keep its own history.

### What screen sharing includes

Each `/see` or MCP `screen_capture` asks separately. An approved screenshot can include **all other windows and notifications on the selected display**. A client receiving the image could save or forward it. BloodDrive asks ScreenCaptureKit to exclude its own windows, omits audio and the mouse cursor, and encodes one in-memory JPEG up to 1,440 pixels on its longer side.

Screen Recording access must already be enabled for the running build. If access is missing, the request stops. To enable it yourself, review **System Settings → Privacy & Security → Screen & System Audio Recording** and select the exact app you intend to run. A locally signed rebuild may require a new grant. The tour, offline sample, annotations and text-only API questions work without it. No Accessibility grant is needed.

## Try the overlay

The 32-second tour starts on launch. Drag the bar to move it. Click its text area, type a command and press Return. Click the small label below the bar to advance, or to restart the tour when idle. The square stops an active scene. Hover over a note to reveal its close button.

From the droplet in the Mac menu bar, choose **Place a Label…** to start with the command filled in. Enter just the label, press Return and point. **Point Here in 3 Seconds** draws an arrow without text. The countdown follows the pointer across displays. The same menu has playback controls, Light Captions, Reduce Motion and Quit.

**Control–Option–B** toggles the bar. If that shortcut is occupied, the app tries adding Shift, then Command. The droplet menu shows the active shortcut. Escape cancels an edit when the text field has focus.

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

Other plain text becomes a caption. Use the `text` prefix to display a word that would otherwise run a command. The editor accepts up to 4 KB of UTF-8. A long caption is shortened to fit the display.

## How it works

- [Blood application](src/main.blood) runs the event loop and controls redraws. [Session](src/session.blood) interprets events and [scene](src/scene.blood) turns them into drawing commands.
- [The timeline](src/timeline.blood) supplies deterministic cues. The bar, caption layout, grapheme reveal, vector ink, cursor motion, chart and palette live in [src](src).
- [Assistant turns](src/assistant.blood), [provider formats](src/provider.blood), [MCP messages](src/rpc.blood), [stdio](src/wire.blood) and [tool validation](src/tools.blood) are Blood. Both paths share the same rendering code.
- [mac](mac) binds Objective-C to AppKit panels and controls, Carbon shortcuts, Core Graphics and Core Text drawing, ScreenCaptureKit and URLSession. The current build targets Apple Silicon Macs.

## Verify a change

```sh
./Build.command
bash qa/mcp.sh
bash qa/setup.sh
bash qa/assistant.sh
bash qa/agent.sh
bash qa/transport.sh
bash qa/consent.sh
bash qa/still.sh
bash qa/render.sh
bash qa/connections.sh
bash qa/smoke.sh
bash qa/integration.sh
```

The build runs the Blood tests and verifies the signed bundle. The MCP and assistant checks use a local pipe or synthetic inputs. The native transport, consent and capture tests use stand-ins. No check requires a key or real screen capture. The rendering harness runs the same Blood loop with a deterministic clock on a synthetic desktop and checks pixels at key frames.

The last three commands need a logged-in Mac. The connections test uses offscreen controls and an in-memory clipboard. The setup check uses a temporary folder and stand-in clients. Run `bash qa/portable.sh` to test the protocol and provider formats with Blood alone, without AppKit. The smoke test opens its own panels and checks native events, menu states, editing and shortcut registration. The integration test runs the Blood app with in-process input and checks the animated caption, dismissal, dragging, shortcut handling and timed placement. Add `--export` to the integration command to save PNGs of its own views under `build/`. Check the physical shortcut separately in another app. Run `bash qa/mcp.sh --live` to exercise actual panels with a local scripted client.

Use `BACKDROP=light bash qa/render.sh` to check the same scenes on a light background. Set `VERIFY_REUSE=1` to render every frame and confirm that the desktop artwork stays pixel-identical whenever Blood asks AppKit to redraw just the controls.

To export a silent Retina demo from the renderer, use `MOVIE=1 FPS=60 bash qa/render.sh` with an existing FFmpeg installation that supports libx264. The app itself has no FFmpeg dependency.

For a local ZIP, run `bash scripts/package-zip.sh`. It builds a fresh app, unpacks the archive into a temporary folder, checks the signature and executable, and writes the ZIP and its SHA-256 file in `build/`.

[How to contribute](CONTRIBUTING.md) · [MIT license](LICENSE)
