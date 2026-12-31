<p align="center"><img src="Resources/AppIcon.svg" width="108" alt="BloodDrive"></p>
<h1 align="center">BloodDrive</h1>
<p align="center">A floating screen guide written in Blood for Apple Silicon Macs.</p>

Ask **“Where is the list view button?”** from Finder. With your approval, BloodDrive Studio can send a screenshot to your chosen model and draw a pointer beside the button. You can keep working in Finder while the guide is visible.

**Control–Option–B** opens the bar or stops an active task. If another app uses that shortcut, check the droplet in the menu bar for the active combination.

## Run on Mac

Version 0.4.0 requires macOS 15 or later, Apple’s Command Line Tools and [Blood 0.0.28](https://github.com/anomalyco/blood/releases/tag/v0.0.28).

```sh
git clone https://github.com/cfortuner/BloodDrive.git
cd BloodDrive
./Setup.command --plan
```

If you need the compiler, run `bash scripts/fetch-blood.sh` to download and verify it inside the checkout. You can also use Blood on your PATH or set `BLOOD` to the compiler path.

Run `./Try.command` to build and open the app locally, or `./Setup.command --install` to install it in `~/Applications`. The app is locally signed and unnotarized. Setup needs no account, API key or screen access. See the [installation guide](docs/install.md) for agent-assisted setup and upgrades.

## Use the floating bar

1. Open the app you want help with. Drag the bar to the display you want to use.
2. Check the menu bar droplet → **Connections…**. BloodDrive prefers a detected Codex client for the session. It starts the client only after you approve a request. You can [choose another connection](#connections).
3. Click **Control computer** to type in **Talk or type**, or click the microphone to dictate. **Listening…** appears with a ruby cursor and a stop button. As you speak, the transcript appears in the bar. Click stop, review the draft and press Return.
4. Check the destination. **Text Only** sends your question without an image. **Share Screen Once** adds one screenshot. **Control My Mac…** opens a separate review. **Cancel** is the default.

Every screenshot covers the **entire selected display**, including other windows and notifications. Hide private content first. Use **Preview Screen Locally…** to inspect one image on your Mac. Sharing requires Screen Recording and a model that accepts images.

For ongoing guidance, choose **Follow My Screen…** from the droplet menu. **Allow Guidance** shares an initial screenshot and updates as the display changes, up to five images in 60 seconds. Choose **Next** to advance through a guide.

Dictation runs on device for up to 30 seconds. Audio stays on your Mac. Enable **Read Answers Aloud** in the droplet menu for spoken replies.

## Try Control My Mac in TextEdit

Control requires Screen Recording and Accessibility. You decide whether to grant them in macOS.

1. Open a blank TextEdit document and click inside it. In the bar, type **Type “Hello from BloodDrive” in this document and stop.** Press Return.
2. Choose **Control My Mac…**. Check that the separate confirmation names TextEdit, the right display and your chosen provider. Choose **Start Review** to begin sharing screenshots.
3. Check the proposed text and the focused field. **Allow Once** authorizes only the displayed action. The next screenshot lets the model check the result.

A session stays in one foreground app and allows up to seven reviewed actions and eight images in 120 seconds. BloodDrive can move your actual pointer, click, double-click, scroll, type or press a basic key. Cancel if the target moves or a proposal looks wrong.

Stay present. Handle sign-ins, payments, messages, deletions and security changes yourself. Choose **Stop Session** or press **Control–Option–B** to stop. Stopping cannot undo a completed action or recall data already sent.

## Connections

- **Codex or Claude Code.** Sign in through the official client. Select it under **Connections…** and choose **Use for Session**. The client chooses its default model and may send requests to its service. Check usage and charges there.
- **API or gateway.** Choose **OpenAI Responses**, **Anthropic Messages** or **Custom gateway (Chat Completions)**. Supply a model ID and enter the key in the secure field. For a gateway, use its full trusted HTTPS endpoint. Direct API usage may incur charges.
- **MCP.** Ask inside your coding agent and let it draw on the Mac. Each screenshot needs separate approval. MCP cannot control your mouse or keyboard. See [agent setup](docs/agents.md#use-your-mcp-client).

BloodDrive has no hosted backend. Ordinary questions may include excerpts from up to three recent exchanges with the same provider. Control draws on the current task and its action history. Previous images stay out of the conversation history. Choose **New Conversation** to clear the local text history or **Disconnect** to end the connection.

## Source

The [Blood application](src/main.blood) owns the event loop, [drawing](src/scene.blood), [assistant turns](src/assistant.blood), [action validation](src/action.blood) and [agent tools](src/tools.blood). [Objective-C bindings](mac) provide access to macOS windows, input, speech, capture and networking. The app builds without Swift.

[Build and test](CONTRIBUTING.md) · [Installation](docs/install.md) · [Agent tools](docs/agents.md) · [MIT license](LICENSE)
