<p align="center"><img src="Resources/AppIcon.svg" width="108" alt="BloodDrive"></p>
<h1 align="center">BloodDrive</h1>
<p align="center">Screen guidance written in Blood for Mac and Linux.</p>

Open Finder and type **Where is the list view button?** in BloodDrive’s floating bar. With your approval, BloodDrive Studio can send a screenshot to your model and point to the button.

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

**Control–Option–B** shows or hides the idle bar and stops an active session. Check the menu bar droplet for your shortcut. Hover over the bar and click **×** to quit.

1. Open the app you want help with. Drag the bar to that display.
2. Check the droplet → **Connections…**. BloodDrive prefers a detected Codex client and starts it only after approval. You can [choose another connection](#connections).
3. Click **Control computer** to type in **Talk or type**. Focusing the bar leaves the microphone off. To dictate, click the microphone, speak when **Listening** appears, then click stop. Review the draft and press Return.
4. **Text Only** sends your question. **Share Screen Once** adds one screenshot. **Control My Mac…** opens a separate review. **Cancel** is the default.

## Screen guidance

Images cover the **entire selected display**, including notifications. Hide private content and try **Preview Screen Locally…** first. Sharing needs Screen Recording and a vision-capable model.

Choose a guide from the droplet, enter a goal and press Return. Use **Next** to advance.

- **Follow My Screen…** → **Allow Guidance** shares up to five images in 60 seconds.
- **Continuous Vision…** → **Start Vision** watches locally, excluding BloodDrive windows. It sends a full screenshot at the start and when the display changes, up to six images in any 60 seconds. Sharing continues until you stop, the display or provider changes, or capture is interrupted.

## Voice

Dictation runs on device for up to 30 seconds. **Read Answers Aloud** enables local speech. For a conversation, choose a droplet menu option.

| Option | What leaves your Mac |
| --- | --- |
| **Voice Conversation…** → **Start Voice** | Your Mac transcribes speech locally, automatically sends transcripts and recent conversation as text to your provider, then speaks replies aloud. Audio stays on device. |
| **OpenAI Realtime…** → **Start Live Voice** | Live microphone audio goes to OpenAI’s `gpt-realtime-2.1` and `gpt-transcribe`. First select **OpenAI Responses** in **Connections…** and enter your API key. Voice and transcription incur API charges. |

Both can pick up nearby speech. They stop after ten minutes or when you choose **Stop Session**. Neither can control apps. The standard start buttons leave the screen private.

**Start with Screen** is a separate choice in each voice dialog. It shares the entire selected display, including notifications, and requires Screen Recording.
- **Voice Conversation** adds one image per finished question, up to 20 questions. The provider can point to visible controls while your Mac reads the reply.
- **OpenAI Realtime** adds changed screen images during live audio, up to six per rolling minute. The call can include nearby speech and visible windows even between questions. Stop the session to end sharing.

## Control apps

Both options require Screen Recording and Accessibility. Stay present. Handle sign-ins, payments, messages, deletions and security changes yourself.

### Control My Mac

1. Click inside a blank TextEdit document. In the bar, enter **Type “Hello from BloodDrive” in this document and stop.** Press Return.
2. Choose **Control My Mac…**. Check the app, display and provider before choosing **Start Review**.
3. Check the focused field and proposed text. **Allow Once** authorizes one action. The next screenshot lets the model check the result.

This permits up to seven reviewed actions in one foreground app and eight images in 120 seconds. Actions include pointer moves, clicks, double-clicks, scrolling, typing and basic keys.

### Cross-App Task

Choose **Cross-App Task…**, enter your goal and press Return. Check the included foreground app, select up to four more running apps and choose **Start Task**.

BloodDrive can switch among those apps, move the pointer, scroll, focus plain text fields and select tabs automatically. Other clicks, typing and key presses require review. The provider receives your goal, progress, app names and up to 24 full-display images in five minutes. Unselected windows may appear.

**Control–Option–B** stops the task. Stopping cannot undo an action or recall data.

## Connections

- **Codex or Claude Code.** Sign in through the official client. Select it under **Connections…** and choose **Use for Session**. The client chooses its default model and may charge for usage.
- **API or gateway.** Select **OpenAI Responses**, **Anthropic Messages** or **Custom gateway (Chat Completions)**. Supply a model ID and use the secure key field. Gateways require a trusted HTTPS endpoint.
- **[MCP](docs/agents.md#use-your-mcp-client).** Your coding agent can draw guides and request individually approved Mac screenshots. MCP cannot control your mouse or keyboard.

Ordinary questions may include text from up to three recent exchanges with the same provider. Control uses the current task and its progress. Previous images stay out of history. Choose **New Conversation** to clear text history or **Disconnect** to end the connection.

## Run on Linux

From the checkout, build with a native Blood 0.0.28 compiler. Choose one target.

| Target | Build | Run |
| --- | --- | --- |
| X11 desktop guidance | `./scripts/build-linux.sh --x11` | `./build/linux/blooddrive --mcp` |
| Headless request validation | `./scripts/build-linux.sh --headless` | `./build/linux/blooddrive --mcp-headless` |

Both use MCP over standard input and output. The [Linux guide](docs/linux.md) lists dependencies and client setup. Local X11 sessions support a screenshot after you approve it with a physical click. Headless mode uses a simulated display. Voice, direct model connections and real input require the Mac app.

## Source

The [Blood app](src/main.blood) owns [drawing](src/scene.blood), [assistant turns](src/assistant.blood), [action validation](src/action.blood) and [agent tools](src/tools.blood). [Objective-C](mac) binds macOS services. [C](linux/overlay.c) draws the X11 overlay.

[Build and test](CONTRIBUTING.md) · [Mac setup](docs/install.md) · [Linux setup](docs/linux.md) · [Agent tools](docs/agents.md) · [MIT license](LICENSE)
