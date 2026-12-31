<p align="center"><img src="Resources/AppIcon.svg" width="108" alt="BloodDrive"></p>
<h1 align="center">BloodDrive</h1>
<p align="center">Screen guidance written in Blood for Mac and Linux.</p>

In Finder, choose **Share Screen Once…** from BloodDrive’s red droplet. Type **Where is the list view button?** and press Return. Check the provider and display, then choose **Share Once** to get a pointer on screen.

[Mac setup](#run-on-mac) · [Voice](#voice) · [App control](#control-apps) · [Linux setup](#run-on-linux)

## Run on Mac

Version 0.5.0 requires an Apple Silicon Mac with macOS 15 or later, Apple’s Command Line Tools and [Blood 0.0.28](https://github.com/anomalyco/blood/releases/tag/v0.0.28).

```sh
git clone https://github.com/cfortuner/BloodDrive.git
cd BloodDrive
./Setup.command --plan
```

Use Blood on your PATH, set `BLOOD` to the compiler path or run `bash scripts/fetch-blood.sh` to download and verify it inside the checkout.

Run `./Try.command` to build and open the app, or `./Setup.command --install` to install in `~/Applications`. The app is locally signed and unnotarized. [Setup](docs/install.md) needs no account, key or screen access.

## Use the floating bar on Mac

BloodDrive Studio appears in the Dock and adds a red droplet to the menu bar. Click the droplet or right-click the floating bar or Dock icon, then choose **Settings…**. Check the [selected provider](#choose-a-provider) before sending. BloodDrive prefers Codex when detected.

- **Type** by clicking **Control computer**. Focusing the bar leaves the microphone off.
- **Return sends ordinary text immediately** to the selected client or provider, with up to three recent exchanges. Choose **New Conversation** to clear text history.
- **Click the microphone to ask by voice.** The compact **Listening** bar keeps your words off screen. Your Mac recognizes speech locally. When recognition finishes, BloodDrive automatically sends the question and recent chat as text, without confirmation. Audio stays on your Mac. An earlier screen or control selection never applies to this question.

**The mic’s stop button finishes and sends the question.** To cancel while listening, press **Control–Option–B** instead. Silence and cancellation return quietly to idle.

Click the Dock icon to bring back the idle bar. **Control–Option–B** toggles the bar or stops an active session. Check the droplet for your shortcut. Hover over the bar and click **×** to quit.

## Screen guidance

Drag the bar to the desired display. Images cover the **entire display**, including other windows and notifications. Hide private content and try **Preview Screen Locally…** first. Sharing needs Screen Recording and a vision-capable model.

Click the red droplet or right-click outside the text field on the bar, then choose a mode before entering your goal. Press Return to review what you’ll share. The mode applies to one request. Use **Next** to advance through a guide.

- **Share Screen Once…** → **Share Once** adds one screenshot.
- **Follow My Screen…** → **Follow** shares up to five images in 60 seconds.
- **Continuous Vision…** → **Start Vision** watches locally, excluding BloodDrive windows. It sends a full screenshot at the start and when the display changes, up to six images in any 60 seconds. Sharing ends when you stop, change display or provider, or interrupt capture.

## Voice

Dictation runs on device for up to 30 seconds. Enable **Read Answers Aloud** in **Settings…** → **Voice & appearance** for spoken replies. For a conversation, choose a droplet menu option.

| Option | What leaves your Mac |
| --- | --- |
| **Voice Conversation…** → **Start Voice** | Your Mac transcribes speech locally, automatically sends transcripts and recent conversation as text to your provider, then speaks replies aloud. Audio stays on device. |
| **OpenAI Realtime…** → **Start Live Voice** | Live microphone audio goes to OpenAI’s `gpt-realtime-2.1` and `gpt-transcribe`. In **Settings…**, first select **OpenAI Responses**, enter your API key and click **Save**. Voice and transcription incur API charges. |

Both can pick up nearby speech. They stop after ten minutes or when you choose **Stop Session**. Neither can control apps. The standard start buttons leave the screen private.

**Start with Screen** is a separate choice in each voice dialog. It shares the entire selected display, including notifications, and requires Screen Recording.

- **Voice Conversation** adds one image per finished question, up to 20 questions. The provider can point to visible controls while your Mac reads the reply.
- **OpenAI Realtime** adds changed screen images during live audio, up to six per rolling minute. The call can include nearby speech and visible windows even between questions. Stop the session to end sharing.

## Control apps

Both options require Screen Recording and Accessibility. Review access in **Settings…** → **Permissions**. Stay present. Handle sign-ins, payments, messages, deletions and security changes yourself.

### Control My Mac

1. Click inside a blank TextEdit document. Choose **Control My Mac…** from the red droplet.
2. Enter **Type “Hello from BloodDrive” in this document and stop.** Press Return. Check the app, display and provider before choosing **Start Review**.
3. Check the focused field and proposed text. **Allow Once** authorizes one action. The next screenshot lets the model check the result.

This permits up to seven reviewed actions in one foreground app and eight images in 120 seconds. Actions include pointer moves, clicks, double-clicks, scrolling, typing and basic keys.

### Cross-App Task

Choose **Cross-App Task…** from the red droplet, enter your goal and press Return. Check the included foreground app, select up to four more running apps and choose **Start Task**.

BloodDrive can switch among those apps, move the pointer, scroll, focus plain text fields and select tabs automatically. Other clicks, typing and key presses require review. The provider receives your goal, progress, app names and up to 24 full-display images in five minutes. Unselected windows may appear.

**Control–Option–B** stops the task. Stopping cannot undo an action or recall data.

## Choose a provider

Open **Settings…** and check **Provider**. The selection applies to this session.

- **Codex or Claude Code.** Sign in through the official client. Select it and click **Save**. The client chooses its default model and may charge for usage.
- **API or gateway.** Select **OpenAI Responses**, **Anthropic Messages** or **Custom gateway (Chat Completions)**. Enter a model ID, put the key in the secure **API key** field and click **Save**. Gateways require a trusted HTTPS endpoint.
- **[MCP](docs/agents.md#use-your-mcp-client).** Your coding agent can draw guides and request individually approved Mac screenshots. MCP cannot control your mouse or keyboard.

BloodDrive excludes earlier screenshots from chat history. Control uses the current task and its progress. Choose **Disconnect** in Settings to end the connection.

## Run on Linux

From the checkout, build with a native Blood 0.0.28 compiler. Choose one target.

| Target | Build | Run |
| --- | --- | --- |
| X11 desktop guidance | `./scripts/build-linux.sh --x11` | `./build/linux/blooddrive --mcp` |
| Headless request validation | `./scripts/build-linux.sh --headless` | `./build/linux/blooddrive --mcp-headless` |

Both use MCP over standard input and output. The [Linux guide](docs/linux.md) lists dependencies and client setup. Local X11 sessions support a screenshot after you approve it with a physical click. Headless mode uses a simulated display. Voice, direct model connections and real input require the Mac app.

## Source

The [design system](design/README.md) includes interactive motion, components, type and theme previews. To tune motion with [Knobs](https://github.com/anomalyco/knobs), run `npm ci --prefix design --ignore-scripts` once, then `bash qa/design.sh` and open `design/index.html` locally. The app builds directly from checked-in Blood sources without these preview tools.

The [Blood app](src/main.blood) owns [drawing](src/scene.blood), [assistant turns](src/assistant.blood), [action validation](src/action.blood) and [agent tools](src/tools.blood). [Objective-C](mac) binds macOS services. [C](linux/overlay.c) draws the X11 overlay.

[Build and test](CONTRIBUTING.md) · [Mac setup](docs/install.md) · [Linux setup](docs/linux.md) · [Agent tools](docs/agents.md) · [MIT license](LICENSE)
