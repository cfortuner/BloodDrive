<p align="center"><img src="Resources/AppIcon.svg" width="108" alt="BloodDrive"></p>
<h1 align="center">BloodDrive</h1>
<p align="center">A floating assistant for Mac and a screen guidance overlay for Linux, written in Blood.</p>

Say or type **“Open Chrome and look at shoes.”** The planner can turn your request into a search, even if you misspell a word. BloodDrive opens Chrome and checks the window. Once you allow screen sharing, the planner looks at a fresh screenshot after each action to decide what to do next.

**Development candidate · 0.5.0 build 28.** The Mac app has independent speech and planner settings. BloodDrive sends clicks directly to apps with its own ruby cursor so your pointer can stay in place. Some apps may ignore those events. The [acceptance checks](docs/acceptance.md) distinguish offline replays from physical input, live microphone and provider tests.

[Mac setup](#run-on-mac) · [Connections](#choose-a-provider) · [Voice](#voice) · [App control](#control-apps) · [Linux setup](#run-on-linux)

## Run on Mac

Build from the checkout containing this candidate on an Apple Silicon Mac with macOS 15 or later, Apple’s Command Line Tools and [Blood 0.0.28](https://github.com/anomalyco/blood/releases/tag/v0.0.28).

```sh
git rev-parse HEAD
./Setup.command --plan
```

Use Blood on your PATH, set `BLOOD` to the compiler path or run `bash scripts/fetch-blood.sh` to download and verify it inside the checkout.

Run `./Build.command` to build, test and sign locally. Use `./Build.command --compile-only` to compile and sign a candidate without running offline tests. `./Try.command` also opens the app. `./Setup.command --install` builds and installs in `/Applications`, verifies the installed copy and opens it. The default local build is signed ad hoc and unnotarized. For repeated installs, [use a consistent signing identity](CONTRIBUTING.md#keeping-the-same-identity-for-mac-testing). [Setup and rollback](docs/install.md) cover installing from a DMG, verifying a ZIP, keeping an earlier build and using the same tested executable.

## Use the floating bar on Mac

Open **BloodDrive**. On the first launch, [allow desktop access](docs/install.md#first-launch), press the shortcut shown and choose the mic or **Continue without voice**. Click the red menu bar droplet or right-click the bar or Dock icon to open **Settings…**. Check **Voice** and **Planner** before starting. You can begin with typing and leave the microphone off.

Click **Talk or type** or choose **Focus Bar** from the droplet. **Command–L** works while BloodDrive is active. Press **Return** to submit typed text. Try these requests with an installed app.

| Ask | What happens |
| --- | --- |
| “What is Chrome?” | The selected planner answers a question. |
| “How do I open Chrome?” | BloodDrive points to the Dock icon if it can find it. You make the click. |
| “Open Chrome” | BloodDrive asks macOS to open Chrome and checks which app comes forward. The app can be absent from the Dock. |

[Check desktop permissions](docs/install.md#check-existing-permissions) and hide private windows first. By default, review the browser, display and planner and choose **Start Task**. If you use **OpenAI Responses**, you can enable [**Allow screen sharing for web searches**](docs/agents.md#navigate-and-correct-a-search) in Settings. Then a spoken or typed public search can share full-display screenshots with OpenAI and run in the active browser without another prompt.

The planner chooses search terms from your request before it sees the screen. A page cannot change them. BloodDrive can open a tab, focus the browser’s address bar and type the terms into an empty or fully selected field. It checks the field and its contents before pressing Return.

Check the results in the browser. If delivery is unclear, inspect the page before retrying. A correction cannot recall a submitted search. See [search and review limits](docs/agents.md#navigate-and-correct-a-search).

**“Wait”** pauses a task. Using the mouse or keyboard outside BloodDrive can do the same. **“Continue”** asks BloodDrive to recheck the target and sharing permission. **“Stop”**, the square and **the registered bar shortcut** cancel work and listening. The shortcut toggles the idle bar. Hover and click the outer **×** to quit.

## Choose a provider

For a fresh profile, **Settings…** offers OpenAI Realtime (`gpt-live-transcribe`) for voice and OpenAI Responses (`gpt-6.1-terra`) for planning. Enter the API key for each service you want to use. An empty optional field leaves that service disconnected. Saved configurations keep their selected providers.

| Setting | Options | What it receives |
| --- | --- | --- |
| **Voice** | Apple on device, Azure OpenAI Realtime or OpenAI Realtime | Apple recognition requires prior authorization. Clicking the mic sends audio to the selected cloud service when a cloud route is configured. |
| **Planner** | Codex, Claude Code, Amazon Bedrock GPT-6.1 Terra, OpenAI Responses, Anthropic Messages, a custom gateway or Disconnected | A connected planner can receive typed or transcribed text, recent context and authorized screenshots. Custom gateways are text-only. |

**Save** sends no request. **Remember in Keychain** is on by default. Clear it to use the selected pair and keys for this session while preserving any previously saved pair. Sign in to subscription clients through their own apps. For APIs, use the secure fields in Settings. [Connection setup](docs/agents.md#choose-voice-and-planner) explains resource names, profiles, keys and disconnecting. Cloud speech and planner requests can incur separate charges.

If you save a new connection while waiting for a planner reply, BloodDrive may offer **Keep Paused**. Review the text and planner. Say or type **Continue** within two minutes of opening Settings to send only that request. **Cancel** drops it. [See what can carry over](docs/agents.md#change-connections-during-a-request).

## Voice

Click the mic and wait for **Listening**. The ruby lens reacts to input. Hover to expand the bar and click to type while listening. Focusing the editor alone leaves the mic off. A pause finishes a request. Listening can continue for up to ten minutes. Nearby speech can trigger requests.

**BloodDrive waits for the whole phrase.** The planner receives your final transcript. BloodDrive checks the proposed action against your request and the current target. A correction or Stop cannot undo an action already delivered. See [how to steer](docs/agents.md#type-or-speak).

BloodDrive can send a request and excerpts of up to three recent exchanges to the planner without another prompt. **Advanced → Clear Recent Context** clears local chat history. Keep passwords, keys and private details out of the bar and microphone.

## Screen guidance

Ask **“Where is the list view button?”** in Finder. A guide leaves the click to you. BloodDrive can point to a visible Dock icon using Accessibility. When a screenshot is needed, review the provider and display before choosing **Share Once**. A screenshot covers the **entire selected display**, including other windows and notifications. Hide private content first.

Drag the bar to the desired display. Right-click the bar and choose **Advanced** → **Preview Screen Locally…** to check the view. Sharing needs Screen Recording and a vision-capable model. **Follow My Screen…** and **Continuous Vision…** offer longer guidance with separate approval.

## Control apps

Ask for the action directly. **“Close it”** refers to the window BloodDrive can still verify. For a screen-based task, focus an empty field and ask **“Type Hello”**. Review the app, display and provider before approving. This path requires Accessibility and Screen Recording. Stay present and review the proposed target and input. Handle sign-ins, payments, deletions and security changes yourself.

**Start Task** allows BloodDrive to move its cursor, scroll, focus text fields and select tabs automatically when it can verify the target. For other clicks, check the marker and press **Tab** or click the panel’s approval button. Press **Escape** to cancel. Review drags and any typing or key presses outside the [approved browser search](docs/agents.md#navigate-and-correct-a-search) separately. A reviewed drag stays on one visible slider, scroll bar or splitter.

After each action, BloodDrive checks the screen again. Small thumbnails stay on your Mac and help time the next screenshot. The planner can receive up to 32 full-display screenshots in five minutes for one app or 64 in ten minutes for an approved cross-app task. You review each proposed app switch. Switching apps yourself interrupts control.

For a file or draft, focus the intended empty chat field first. You choose the file and review the destination. **Attaching replaces the clipboard and can upload immediately**, even if a draft fails. Review and send the message yourself. See [control and attachment details](docs/agents.md#control-and-review) for limits and supported actions.

## Connect a coding agent

[Set up MCP](docs/agents.md#use-your-mcp-client) to let a coding agent draw guides and request individually approved screenshots on Mac. MCP cannot use voice or send physical input.

## Run on Linux

From the checkout, build with a native Blood 0.0.28 compiler. Choose one target.

| Target | Build | Run |
| --- | --- | --- |
| X11 desktop guidance | `./scripts/build-linux.sh --x11` | `./build/linux/blooddrive --mcp` |
| Headless request validation | `./scripts/build-linux.sh --headless` | `./build/linux/blooddrive --mcp-headless` |

Both use MCP over standard input and output. The [Linux guide](docs/linux.md) lists dependencies and client setup. Local X11 sessions support a screenshot after you approve it with a physical click. Headless mode uses a simulated display. Voice, direct model connections and real input require the Mac app.

## Source

The [design system](design/README.md) includes interactive motion, components, type and theme previews. To tune motion with [Knobs](https://github.com/anomalyco/knobs), run `npm ci --prefix design --ignore-scripts` once, then `bash qa/design.sh` and open `design/index.html` locally. The app builds directly from checked-in Blood sources without these preview tools.

The [Blood app](src/main.blood) owns [drawing](src/scene.blood), [task coordination](src/runtime.blood), [intent recognition](src/intent.blood), [voice input](src/listener.blood), [provider requests](src/assistant.blood), [action validation](src/action.blood), [browser search limits](src/browser_scope.blood) and [agent tools](src/tools.blood). [Objective-C](mac) binds macOS services. [C](linux/overlay.c) draws the X11 overlay.

[Build and test](CONTRIBUTING.md) · [Mac setup](docs/install.md) · [Linux setup](docs/linux.md) · [Agent tools](docs/agents.md) · [MIT license](LICENSE)
