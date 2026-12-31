<p align="center"><img src="Resources/AppIcon.svg" width="108" alt="BloodDrive"></p>
<h1 align="center">BloodDrive</h1>
<p align="center">A floating assistant for Mac and a screen guidance overlay for Linux, written in Blood.</p>

On Mac, ask **“What is Chrome?”** for an answer from your provider. Ask **“How do I open Chrome?”** for a guide that leaves the click to you. Say **“Open Chrome”** to let Studio use its own red cursor to click a verified Dock icon. All three requests start in the same bar.

**Development candidate · 0.5.0 build 11.** Studio is designed to send clicks directly to the target app while leaving your Mac pointer in place. Some apps may ignore those events. This flow, microphone input and live services still need verification on a Mac. Offline replays use simulated targets.

[Mac setup](#run-on-mac) · [Voice](#voice) · [App control](#control-apps) · [Linux setup](#run-on-linux)

## Run on Mac

Build from the checkout containing this candidate on an Apple Silicon Mac with macOS 15 or later, Apple’s Command Line Tools and [Blood 0.0.28](https://github.com/anomalyco/blood/releases/tag/v0.0.28). The build uses the macOS SDK’s libcurl and libxml2.

```sh
git rev-parse HEAD
./Setup.command --plan
```

Use Blood on your PATH, set `BLOOD` to the compiler path or run `bash scripts/fetch-blood.sh` to download and verify it inside the checkout.

Run `./Build.command` to build, test and sign locally. `./Try.command` also opens the app. `./Setup.command --install` builds and installs in `~/Applications`. The app is signed ad hoc and unnotarized. [Setup and rollback](docs/install.md) cover verifying a ZIP, keeping an earlier build and using the same tested executable.

## Use the floating bar on Mac

BloodDrive Studio appears in the Dock and adds a red droplet to the menu bar. Right-click the bar and choose **Settings…** to review the [selected provider](#choose-a-provider). BloodDrive prefers Codex when detected.

Click **Control computer** or choose **Focus Bar** from the droplet. When BloodDrive is active, **Command–L** also focuses the bar. Type a request and press **Return**, or click the mic once and speak. The following example needs Accessibility, permission to post input and a browser that exposes its fields to macOS.

1. Ask **“Open Chrome”** using the name of an installed browser with a visible Dock icon. Watch for a ring at the tip of Studio’s red cursor, then check which window comes forward.
2. Say **“Go to amazon.com”**. Studio looks for the address field. Check the exact HTTPS address in the review panel. **Tab** approves typing that address and pressing Return once. **Escape** cancels.
3. Ask **“Show me shoes”**. Before approving the search, try **“Actually, running shoes under $100”**. Check the revised text and the site’s search field. Approve the new search separately with **Tab**.
4. Inspect the results yourself. A matching query does not establish that a price filter was applied. Complete sign-in and human checks yourself.

If access is missing or Studio cannot identify the icon, window, page or field, take over manually. There is no direct URL fallback for these requests. If typing or submission stopped partway through, inspect the browser before trying again. A site can see input as you type. [Read the search and correction guide](docs/agents.md#navigate-and-correct-a-search).

Say or type **“Wait”** to pause. Using the mouse or keyboard in another app can also pause work. **“Continue”** asks Studio to recheck a paused task. Screen control needs fresh approval.

**“Stop”**, the square button and **Control–Option–B** end active work and listening. Stop cannot reverse an action already delivered. The shortcut toggles the idle bar. Hover over the bar and click **×** to quit.

## Voice

The slashed microphone is off. Focusing the text field leaves it off. Click the mic and wait for **Listening** to use on-device recognition. A pause finishes each request, and the mic stays available for the next one for up to ten minutes. The bar keeps the transcript out of the editor and captions. Nearby voices can trigger requests. Use the square to **cancel**, including before a phrase is complete.

Typed and spoken requests can trigger Dock clicks, focus browser fields or send text to your provider without another prompt. If the model interprets your request, BloodDrive checks the action and target against what you asked for. Browser typing and submission, screen sharing, screen-based control and attachments require review.

The provider can receive excerpts from up to three recent exchanges. Use **New Conversation** to clear history. A website receives searches through your browser. Keep passwords and other secrets out of the bar.

Ordinary voice keeps audio on the Mac. The separate **Advanced** → **OpenAI Realtime…** option streams audio to OpenAI after approval and requires an API key. See [voice and sharing limits](docs/agents.md#advanced-options).

## Screen guidance

Ask **“Where is the list view button?”** in Finder. A guide leaves the click to you. BloodDrive can point to a visible Dock icon using Accessibility. When a screenshot is needed, review the provider and display before choosing **Share Once**. A screenshot covers the **entire selected display**, including other windows and notifications. Hide private content first.

Drag the bar to the desired display. Right-click the bar and choose **Advanced** → **Preview Screen Locally…** to check the view. Sharing needs Screen Recording and a vision-capable model. **Follow My Screen…** and **Continuous Vision…** offer longer guidance with separate approval.

## Control apps

Ask for the action directly. **“Close it”** refers to the window BloodDrive can still verify. For a screen-based task such as **“Type Hello in this document”**, review the app, display and provider before approving. This path requires Accessibility and Screen Recording. Stay present and review the proposed target and input. Handle sign-ins, payments, deletions and security changes yourself.

**Start Task** allows BloodDrive to move its cursor, scroll, focus text fields and select tabs automatically when it can verify the target. For other clicks, check the marker and press **Tab** or click the panel’s approval button. Press **Escape** to cancel. Typing and key presses still need separate review.

During approved screen control, BloodDrive compares small thumbnails on your Mac to decide when to take the next verification screenshot. The thumbnails stay local. The provider can receive up to eight full-display screenshots in 120 seconds for one app, or 24 in five minutes for an approved cross-app task.

For a file or draft, focus the intended empty chat field first. You choose the file and review the destination. **Attaching replaces the clipboard and can upload immediately**, even if a draft fails. Review and send the message yourself. See [control and attachment details](docs/agents.md#control-and-review) for limits and supported actions.

## Choose a provider

Open **Settings…** and check **Provider**. The selection applies to this session.

- **Codex or Claude Code.** Sign in through the official client. Select it and click **Save**. The client chooses its default model and may charge for usage.
- **API or gateway.** Select **OpenAI Responses**, **Anthropic Messages** or **Custom gateway (Chat Completions)**. Enter a model ID, put the key in the secure **API key** field and click **Save**. Use a trusted HTTPS endpoint for a custom gateway. Gateways are text-only. Direct API screenshots require a model Studio recognizes as image-capable and access through your account.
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

The [Blood app](src/main.blood) owns [drawing](src/scene.blood), [task coordination](src/runtime.blood), [intent recognition](src/intent.blood), [voice input](src/listener.blood), [provider requests](src/assistant.blood), [action validation](src/action.blood) and [agent tools](src/tools.blood). [Objective-C](mac) binds macOS services. [C](linux/overlay.c) draws the X11 overlay.

[Build and test](CONTRIBUTING.md) · [Mac setup](docs/install.md) · [Linux setup](docs/linux.md) · [Agent tools](docs/agents.md) · [MIT license](LICENSE)
