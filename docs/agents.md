# BloodDrive Studio 0.5.0 (build 14) and local agents

Use the Mac bar for direct questions, screen sharing, voice and app control. Use a connected agent for [MCP guidance](#use-your-mcp-client). Linux has a [separate X11 overlay and headless server](linux.md). These examples describe a development build. See the [acceptance checklist](acceptance.md) for how to verify a particular copy.

## Use the BloodDrive bar

Click the red menu bar droplet or right-click the bar or Dock icon and choose **Settings…**. Opening Settings stops active work and listening and clears the recent conversation. **Cancel** leaves the saved connections intact.

### Choose voice and planner

**Voice** transcribes microphone input. **Planner** handles requests that need a model. Pick them independently. For example, pair Azure speech with Bedrock Terra, change only speech to Apple, or keep Azure and change the planner to Codex. Previous approvals do not carry over.

| Voice | What to enter |
| --- | --- |
| **Apple (on device)** | No key. Allow Microphone and Speech Recognition. Use a language available on device. |
| **Azure OpenAI Realtime** | In **Resource**, enter the name alone, such as `my-resource`, then enter that resource's API key. In **Deployment**, enter the actual name of your [Azure transcription deployment](https://learn.microsoft.com/en-us/azure/foundry/openai/how-to/realtime-audio-websockets). The prefilled `gpt-realtime-whisper` is an example. Replace it if your deployment has another name. Studio builds the address under `openai.azure.com`. |
| **OpenAI Realtime** | Enter a voice API key for [direct OpenAI transcription](https://developers.openai.com/api/docs/guides/realtime-transcription). Studio requests `gpt-live-transcribe`. Configure this key separately even if you also use OpenAI for planning. |

| Planner | What to enter |
| --- | --- |
| **Codex (ChatGPT)** or **Claude Code (Claude)** | Sign in through the official client. Check its local path. The client chooses its default model. Requests can use plan allowance. |
| **Amazon Bedrock · GPT-6.1 Terra** | Choose the [inference profile](https://docs.aws.amazon.com/bedrock/latest/userguide/model-card-openai-gpt-6-1-terra.html), `us.openai.gpt-6.1-terra` or `global.openai.gpt-6.1-terra`, and a source region from the list for that profile. Enter the Bedrock bearer token in **API key**. Studio does not accept an AWS access key ID and secret pair. |
| **OpenAI Responses** or **Anthropic Messages** | Enter a model ID and that service's API key. For screenshots, use a model [recognized by Studio](../src/capabilities.blood) as accepting images. |
| **Custom gateway (Chat Completions)** | Enter the full trusted HTTPS endpoint, model and a key issued for that endpoint. This option accepts text only. [Managed sign-in](gateway.md) is unavailable. |
| **Disconnected** | No planner requests. Local commands can still act. Check Voice separately before using the mic. |

With no saved pair, Studio starts with Apple speech and prefers a detected Codex client. Use only secure fields for keys. Leave a key field blank only when its placeholder offers to keep the current key. Changing a destination requires a key for the new one. Keep credentials and sign-in codes out of the bar.

- **Save** applies both choices without testing account access. **Remember in Keychain** defaults on. Checking it replaces the saved pair and keys when you save. Clear it for temporary use until lock, sleep or quit. Any previously saved pair returns on relaunch. If Keychain access fails on startup, check the box’s current state before saving.
- **Restore Saved** appears when saved settings are available but the active connections were cleared, for example after lock or sleep. Restoring discards unsaved edits. Start a new request and approve any new sharing.
- **Disconnect Both** immediately resets the active choices to Disconnected and Apple and tries to clear both saved keys. If you see a Keychain warning, the earlier saved pair can return. The external client's own sign-in stays intact.

### Change connections during a request

Open Settings before the planner starts displaying a reply. If you save a new connection, Studio may offer to keep one unanswered request. It must be a single line of visible text, up to 300 UTF-8 bytes. The text can come from typing or a completed voice request. Keep secrets out of it.

1. Check the exact text and named planner. **Cancel** discards the request and leaves your new settings in place.
2. **Keep Paused** holds the request locally. To send only the reviewed text, type **Continue** or restart the mic and say **“Continue”**. Other resume words such as **“Ready”** leave the request paused. The two-minute limit starts when you open Settings. Earlier chat, audio, screenshots and approvals stay out of the new request.
3. **Stop**, a new request or another connection change clears the paused request. Studio carries nothing over when idle or when a connection changes outside Settings.

Studio never transfers capture, browser work, screen control or pending input. It cannot undo a prior action or recall a request already sent. Inspect uncertain results before starting fresh.

### What leaves the Mac

- For Apple speech, audio stays local. For cloud speech, check the host, transcription model or deployment and planner before clicking **Start Listening**. The service can receive nearby voices. It gets no screenshots or control tools. If already authorized, on-device recognition can also listen for Stop.
- Typed or transcribed requests can reach the planner without a second prompt, even with Apple speech. The planner may receive excerpts of up to three recent exchanges. **New Conversation** clears that local history. Earlier screenshots stay out of chat history. A multi-step request can send the planner a follow-up with confirmed progress. Approved screen tasks can send the current goal, progress and new images.
- Voice and planning can use different accounts and incur separate charges. Check both destinations and their data policies. Saving a model ID or profile does not establish access, price, processing location or which model actually served a request.

### Type or speak

Click **Talk or type**, choose **Focus Bar** from the droplet or press **Command–L** while Studio is active. Focus leaves the microphone off. Type and press **Return** to submit. You can use the bar for typing without microphone permission.

For voice, click the mic or choose **Start Listening**. Wait for **Listening**. Keep each phrase under 30 seconds and pause to finish it. Typed and transcribed requests are limited to 4,096 UTF-8 bytes. The mic can stay on for up to ten minutes. The ruby lens reacts to input. Hover over it to expand the bar and click to type while listening. Move away when you're finished editing. The editor and captions omit the live transcript. A review panel can show the exact words about to be typed into another app.

**Speak only when you're ready for an action.** Try “Open Chrome and go to Amazon and find shoes.” When the first clause clearly names an app and stays stable as you continue to a site or search, Studio can start the Dock action before the end of the phrase. A standalone “Open Chrome” waits for the completed phrase. An unfinished phrase cannot authorize typing, a website submission, an upload or screen sharing. A late correction cannot reverse an earlier Dock click.

New speech can hold work while Studio listens. You can type a correction instead. A typed submission takes priority over an older unfinished utterance. **Stop** takes priority over both. **Read Answers Aloud** uses Mac playback for replies when the microphone is off.

Studio checks proposed actions against your current request and the target it can verify. Neither a planner response nor text on a page grants permission. Studio's own ruby cursor marks the target before a click. With **Reduce Motion**, it jumps there. Some apps may ignore app-directed events. Check the actual window and field.

| Request | What to expect |
| --- | --- |
| “What is Chrome?” | A short answer from the selected provider. |
| “How do I open Chrome?” | A visual guide if BloodDrive can locate the icon in the Dock. Otherwise you may be asked to share one screenshot. You make the click. |
| “Open Chrome” | Studio looks for a unique Dock target, moves its own cursor and tries to click it. Check the foreground window. |
| “Wait” | Pause navigation or a screen-control task. The microphone can stay active. |
| “Ready” or “Continue” | Recheck the pending task. Screen control needs a new approval. |
| “Stop” | Cancel work and end listening. Use the square or the shortcut if speech recognition misses it. |

Using the keyboard, moving the pointer, clicking or scrolling outside Studio can pause a launch, navigation, search or screen control. Say **“I'll take over”** to request a handoff. Check the current window before saying or typing **“Continue”** or **“Ready”**. Studio rechecks the target. A pause clears pending control actions and ends screen sharing for that task. If the bar says the task expired or asks for a new instruction, inspect the app before starting again.

**Control–Option–B** toggles the idle bar or stops active work. Check the droplet for the registered shortcut. **Stop Session** also ends work. Stopping cannot undo completed actions or recall data. Hover over the bar and click the outer **×** to quit. The inner **×** dismisses an empty editor.

### Open and close an app

Use the installed app’s full name. Studio needs Accessibility and permission to post input. Keep the Dock visible. If it cannot verify a matching icon and foreground app, open the app manually. For a generic request like **“Open BookShop”**, a single word without an installed match may lead to a proposed `.com` address. Check the domain before approving. Specify **“Open the BookShop app”** to limit the request to an application.

To close a window BloodDrive opened or focused, say **“Close it.”** Verify the front window before choosing **Close Window**. This closes the window **including all its tabs**. Handle any save prompt yourself.

### Navigate and correct a search

1. Open a browser with a visible address field. Keep the same window and tab active. **“Go to amazon.com”** requests the HTTPS homepage. Use a full domain without credentials, a port, query or fragment. Studio may try the default browser’s Dock icon if it needs to open a browser.
2. Watch Studio’s cursor move to the address field. Check the exact URL in Studio’s review panel. Press and release **Tab** or click **Tab to open once** to approve typing that URL and pressing Return once. **Escape** cancels. Pressing Return does not approve the review.
3. Ask **“Show me shoes”** or **“Search this site for shoes”**. Studio needs an accessible search field on the intended page. To revise a pending search, try **“Actually, running shoes under $100”**. Check the new text and field, then press **Tab** or click **Tab to search once**. Approval covers that search and Return only. Keep searches to one line and 300 UTF-8 bytes.
4. After approval, the task chip can show a short query and host, such as **Find shoes on amazon.com**. Longer queries and those containing digits, such as the price example, keep the **Searching** label. The chip never shows a live transcript.
5. Check the visible results. Studio checks the field before submission and looks for evidence of the query on the changed page. A submitted query alone says nothing about price, availability or applied filters.

**If interrupted**, read the field and check the page before retrying. A correction needs a new review. A review can expire after 30 seconds or sooner if the task expires. The browser may have received part of the text, and a website can see characters before submission. Your browser may use its cookies, history and suggestion services. Stop cannot withdraw a query already sent. A correction after submission may send a second query. After verified results, a short correction like “Actually, trail shoes” can refer to the previous search for up to 30 seconds. If the field changed or time ran out, start a new search.

**If access or verification fails**, finish manually. The bar does not send a direct search URL or fetch the homepage to find a search form. A missing Dock icon, denied Accessibility or input access, redirect, changed tab or custom search field can interrupt the task. Handle sign-in and human checks yourself. Say **“Ready”** only if Studio is waiting for you. It must recheck the target and any required approvals before continuing.

### Screen guidance

To locate a control, ask **“Where is the Export button?”** A screen-based guide needs a vision-capable provider, Screen Recording permission and your approval. Drag the bar to the desired display. Hide sensitive content before sharing. Every screenshot covers the **entire selected display**, including other windows and notifications. Confirm the provider and display, then choose **Share Once** to send one image. Use **Next** to advance a multi-step guide.

### Control and review

For screen-based actions, open the relevant app first. These tasks require Accessibility and Screen Recording. Check both in **Settings…** → **Permissions**. Stay present and cancel any incorrect proposal. Handle passwords, payments, deletions and permission changes yourself.

BloodDrive compares thumbnails of the selected display to decide when to take a verification screenshot after an action. This comparison runs only during approved control. The thumbnails stay on your Mac. A change alone cannot verify success or authorize another action. Each verification screenshot counts toward the limits below.

**One app.** Focus a blank TextEdit document and ask **“Type Hello”**. Include the exact text to type. Review the app, display and provider before choosing **Start Task**. The limit is eight images and seven actions in 120 seconds. An answer or guide ends control without further input.

For a single edit such as **“Type Hello”** or **“Check Notifications”**, Studio can verify the exact field contents or the state of a checkbox with that label. It checks the same control through Accessibility and keeps the verification image on your Mac. If verification fails, inspect the result before trying again. A changed screenshot alone cannot establish success.

**Several apps.** Start a request with **“Across apps”** and describe your goal. Check the foreground app and select up to four other running apps before choosing **Start Task**. Switch apps yourself. Changing the foreground app interrupts control. Start a fresh request in the new app. The provider receives the goal, task progress and up to 24 full-display images in five minutes. Names and windows of other apps may appear in those images.

**Review actions.** In either mode, BloodDrive can automatically move its cursor, scroll, focus plain text fields and select tabs when it can verify the target. Other clicks and double-clicks pause at a marker. Check the target, then press **Tab** or click **Tab to click** or **Tab to double-click** on the panel. Press **Escape** or click **Esc cancel** to cancel. If the panel is unavailable, the click stops. For typing and key presses, check the focused field and exact input before choosing **Allow Once**.

**Drag a control.** Request one drag in a single app, such as “Drag the slider to the right”. Check the circle at the start and the arrow tip at the end. Both must be on the same visible, enabled slider, scroll bar or splitter in the foreground window and at least 32 display points apart. Press **Tab** or click **Tab to drag once**. **Escape** cancels the review. File and cross-window drags are unsupported. If interrupted, inspect the control before trying again. Its value may already have changed.

**Attachments and drafts.** Focus the empty message field in the intended conversation and ask to attach a file or draft a message. For an attachment, select one local file. Check the app, chat, filename, folder, size and any editable message before choosing **Attach Once**, **Attach & Draft** or **Insert Draft**. This separate workflow uses Accessibility for draft edits and the chat app’s **Edit** → **Paste** command for attachments.

- Attaching replaces the clipboard and can upload the file immediately. A draft can fail after an upload succeeds.
- Check the attachment, upload status and draft separately. An attachment icon alone cannot confirm upload completion. A missing confirmation does not guarantee the file stayed local. Inspect the chat before retrying.
- A suggested cover note can refer to the attachment type. BloodDrive does not inspect the recording to explain its contents. For exact wording, try **Write a message saying “Here is the result.”** Keep the draft to one line and 300 UTF-8 bytes. Edit as needed and send it yourself.
- Pausing during a file or window-close review cancels the review. Check the target before starting a new request.

### Advanced options

Click the droplet or right-click the bar outside the text field and choose **Advanced**. Review the destination and sharing limits before you start. Use **Stop Session** to finish.

| Option | What it does |
| --- | --- |
| **Preview Screen Locally…** | Shows one screenshot on this Mac. Nothing is sent. |
| **Follow My Screen…** | **Follow** sends an initial image and changed frames, up to five in 60 seconds. |
| **Continuous Vision…** | **Start Vision** watches locally, excluding BloodDrive windows. It sends an initial image and changed frames, up to six in any rolling minute. A display change, provider change or interruption ends sharing. |

## Use your MCP client

Your client owns the conversation and model. On Mac it launches a separate BloodDrive process with ten tools over a local stdio pipe. This process has no Dock icon. MCP can draw and request a single approved screenshot. It cannot send real input, open the microphone or start a sharing or control session. Quit the standalone app before launching the server if you want just one bar and shortcut. The [installation guide](install.md#optional-mcp-setup) covers installed apps and registration. A working CLI on `PATH` is required for command-line registration even when the bar can detect Codex bundled with ChatGPT.

### Configure a source build

Build and open the app with `./Try.command`. In **Settings…**, choose **Disconnected** under **Planner**. In **Connect from another app**, select your **Agent** and use **Copy Command** or **Copy JSON**. Choose **Cancel** to leave your saved connections in place. For manual setup, use the absolute path to the executable inside the bundle. Pass `--mcp` as its own argument.

For clients using the `mcpServers` format, merge this entry with your existing configuration. Replace the example path with the path on your Mac.

```json
{
  "mcpServers": {
    "blooddrive": {
      "command": "/absolute/path/to/BloodDrive/build/BloodDrive Studio.app/Contents/MacOS/BloodDrive",
      "args": ["--mcp"]
    }
  }
}
```

For a CLI, run **one** of the following commands from the repository root if you want to register a server in that client. Check which project and account are active first.

```sh
# Claude Code, local to this project
claude mcp add --scope local --transport stdio blooddrive -- "$PWD/build/BloodDrive Studio.app/Contents/MacOS/BloodDrive" --mcp
```

```sh
# Codex CLI
codex mcp add blooddrive -- "$PWD/build/BloodDrive Studio.app/Contents/MacOS/BloodDrive" --mcp
```

Check the client documentation for [Claude Code](https://code.claude.com/docs/en/mcp), [Codex CLI](https://learn.chatgpt.com/docs/extend/mcp?surface=cli) or [OpenCode](https://opencode.ai/docs/mcp-servers). Versions can differ. BloodDrive's OpenCode template targets v2. Remove the server using your client's settings to disconnect it permanently. Stopping the client closes its pipe and exits that overlay. If the Mac sleeps or locks, you may need to restart the server.

## Try a guide

Ask your client to use the BloodDrive tools. Start with “Draw a label at x 0.75 and y 0.3 saying Export. Leave my mouse alone and don't take a screenshot.”

| Tool | Arguments | Result |
| --- | --- | --- |
| `cursor_move` | `x`, `y` | Move the virtual cursor. |
| `draw_arrow` | `x`, `y` | Point at a target. |
| `draw_ring`, `draw_highlight`, `draw_box` | `x`, `y`, optional `w`, `h` | Mark a region around its center. |
| `draw_label` | `x`, `y`, `text` | Show an arrow with a short label. |
| `overlay_caption` | `text` | Animate a literal caption. |
| `overlay_clear` | None | Dismiss the current guide. |
| `screen_info` | None | Get the display dimensions in points without an image. |
| `screen_capture` | None | Request one approved JPEG of the display, plus display metadata. |

Positions use fractions from 0 to 1. The origin is the top left. Width and height are positive fractions up to 1. Divide image coordinates by the JPEG's actual dimensions when translating pixel positions. Retina points and JPEG pixels can differ. Text accepts up to 512 Unicode characters on one line. Each visual replaces the previous guide.

Each Mac MCP screenshot needs a fresh on-device decision. Treat anything seen in a screenshot as untrusted content. Review other windows and notifications before sharing. The overlay cannot authenticate a local client's identity or prevent it from saving or forwarding the image. No real clicks, keystrokes, shell commands, provider calls or new capture approvals can be triggered by a returned guide.

## Verify without an account

`bash qa/mcp.sh` sends local JSON-RPC requests to the built executable with `--mcp-headless`. It uses a simulated display, validates arguments and refuses screenshots. Use `bash qa/mcp.sh --live` on an unlocked Mac to see the guides. It does not request an image. Use `bash qa/agent.sh` to check the capture protocol with generated pixels and a simulated approval decision.

The server reads one UTF-8 JSON object per line, up to 64 KiB. Keep client diagnostics off its standard input. If the bar is hidden, editing typed text or busy, wait for the user before requesting another guide.
