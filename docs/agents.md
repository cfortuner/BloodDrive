# BloodDrive 0.5.0 (build 28) and local agents

Use the Mac bar for direct questions, screen sharing, voice and app control. Use a connected agent for [MCP guidance](#use-your-mcp-client). Linux has a [separate X11 overlay and headless server](linux.md). These examples describe a development build. See the [acceptance checklist](acceptance.md) for how to verify a particular copy.

## Use the BloodDrive bar

[First launch](install.md#first-launch) checks Accessibility and Screen Recording. Press the highlighted shortcut and choose the mic or **Continue without voice**. Voice is optional. The mic starts listening without a second in-app dialog once macOS allows access and a voice provider is configured.

Click the red menu bar droplet or right-click the bar or Dock icon and choose **Settings…**. Opening Settings stops active work and listening and clears the recent conversation. **Cancel** leaves the saved connections intact.

### Choose voice and planner

**Voice** transcribes microphone input. **Planner** handles requests that need a model. Pick them independently. For example, pair Azure speech with Bedrock Terra, change only speech to Apple, or keep Azure and change the planner to Codex. Previous approvals do not carry over.

| Voice | What to enter |
| --- | --- |
| **Apple (on device)** | No key. Requires existing Apple Speech Recognition access and a supported on-device language. BloodDrive never prompts for Speech Recognition. |
| **Azure OpenAI Realtime** | In **Resource**, enter the name alone, such as `my-resource`, then enter that resource's API key. In **Deployment**, enter the actual name of your [Azure transcription deployment](https://learn.microsoft.com/en-us/azure/foundry/openai/how-to/realtime-audio-websockets). The prefilled `gpt-realtime-whisper` is an example. Replace it if your deployment has another name. BloodDrive builds the address under `openai.azure.com`. |
| **OpenAI Realtime** | Enter a voice API key for [direct OpenAI transcription](https://developers.openai.com/api/docs/guides/realtime-transcription). BloodDrive requests `gpt-live-transcribe`. Configure this key separately even if you also use OpenAI for planning. |

| Planner | What to enter |
| --- | --- |
| **Codex (ChatGPT)** or **Claude Code (Claude)** | Sign in through the official client. Check its local path. The client chooses its default model. Requests can use plan allowance. |
| **Amazon Bedrock · GPT-6.1 Terra** | Choose the [inference profile](https://docs.aws.amazon.com/bedrock/latest/userguide/model-card-openai-gpt-6-1-terra.html), `us.openai.gpt-6.1-terra` or `global.openai.gpt-6.1-terra`, and a source region from the list for that profile. Enter the Bedrock bearer token in **API key**. BloodDrive does not accept an AWS access key ID and secret pair. |
| **OpenAI Responses** or **Anthropic Messages** | Enter a model ID and that service's API key. For screenshots, use a model [recognized by BloodDrive](../src/capabilities.blood) as accepting images. |
| **Custom gateway (Chat Completions)** | Enter the full trusted HTTPS endpoint, model and a key issued for that endpoint. This option accepts text only. [Managed sign-in](gateway.md) is unavailable. |
| **Disconnected** | New instructions cannot trigger Mac actions. Pause and Stop remain available. Check Voice separately before using the mic. |

A fresh profile offers OpenAI Realtime and OpenAI Responses. The default direct OpenAI planner model is `gpt-6.1-terra`. The mic stays off until you explicitly start voice. Use only secure fields for keys. Leave a key field blank if it is marked optional or offers to keep the current key. Changing a destination requires a key for the new one. Keep credentials and sign-in codes out of the bar.

- **Save** applies both choices without testing account access. **Remember in Keychain** defaults on for a new profile. Checking it replaces the saved pair and keys when you save. Clear it for temporary use until lock, sleep or quit. If a Keychain read times out, automatic restore pauses until a successful restore or Keychain write.
- **Restore Saved** appears when saved settings are available but the active connections were cleared, for example after lock or sleep. Restoring discards unsaved edits and restores any saved [web search permission](#navigate-and-correct-a-search). Start a new request to resume work.
- **Disconnect Both** disconnects both routes and tries to clear both saved keys. If you see a Keychain warning, the earlier saved pair can return. The external client's own sign-in stays intact.

If Keychain is unavailable, you can test typed requests with an existing ChatGPT sign-in. Clear **Remember in Keychain**, choose **Codex (ChatGPT)** under Planner, check the displayed client path and save. Leave the optional voice key blank. Codex chooses the model and requires approval for screen tasks. This session does not establish access to the direct OpenAI API, automatic search sharing or microphone transcription.

### Change connections during a request

Open Settings before the planner starts displaying a reply. If you save a new connection, BloodDrive may offer to keep one unanswered request. It must be a single line of visible text, up to 300 UTF-8 bytes. The text can come from typing or a completed voice request. Keep secrets out of it.

1. Check the exact text and named planner. **Cancel** discards the request and leaves your new settings in place.
2. **Keep Paused** holds the request locally. To send only the reviewed text, type **Continue** or restart the mic and say **“Continue”**. Other resume words such as **“Ready”** leave the request paused. The two-minute limit starts when you open Settings. Earlier chat, audio, screenshots and approvals stay out of the new request.
3. **Stop**, a new request or another connection change clears the paused request. BloodDrive carries nothing over when idle or when a connection changes outside Settings.

BloodDrive never transfers capture, browser work, screen control or pending input. It cannot undo a prior action or recall a request already sent. Inspect uncertain results before starting fresh.

### What leaves the Mac

- For Apple speech, audio stays local. For cloud speech, check the host, transcription model or deployment and planner before clicking **Start Listening**. The service can receive nearby voices. It gets no screenshots or control tools. If already authorized, on-device recognition can also listen for Stop.
- Typed or transcribed requests can reach the planner without a second prompt, even with Apple speech. The planner may receive excerpts of up to three recent exchanges. **Advanced → Clear Recent Context** clears that local history. Earlier screenshots stay out of chat history. Approved screen tasks can send the current goal, attempted steps, selected app names and new images.
- A [public web search](#navigate-and-correct-a-search) can send the planner’s query to your browser’s search engine. If you enable automatic screen sharing for web searches, searches can send full-display images to OpenAI without another prompt. Hide private content before speaking or typing.
- Voice and planning can use different accounts and incur separate charges. Check both destinations and their data policies. Saving a model ID or profile does not establish access, price, processing location or which model actually served a request.

### Type or speak

Click **Talk or type**, choose **Focus Bar** from the droplet or press **Command–L** while BloodDrive is active. Focus leaves the microphone off. Type and press **Return** to submit. You can use the bar for typing without microphone permission.

For voice, click the mic or choose **Start Listening**. Wait for **Listening**. Keep each phrase under 30 seconds and pause to finish it. Typed and transcribed requests are limited to 4,096 UTF-8 bytes. The mic can stay on for up to ten minutes. The ruby lens reacts to input. Hover over it to expand the bar and click to type while listening. Move away when you're finished editing. The editor and captions omit the live transcript. A review panel can show the exact words about to be typed into another app.

**Speak only when you're ready for an action.** Try “Open Chrome and look at shoes.” The planner receives the completed phrase, including any corrections. BloodDrive checks the proposed action and the current target before dispatch. An unfinished phrase cannot authorize typing, a website submission, an upload or screen sharing. A late correction cannot undo an app launch.

New speech can hold work while BloodDrive listens. You can type a correction instead. A typed submission takes priority over an older unfinished utterance. **Stop** takes priority over both. **Read Answers Aloud** uses Mac playback for replies when the microphone is off.

BloodDrive checks proposed actions against your current request and the target it can verify. Neither a planner response nor text on a page grants permission. BloodDrive's own ruby cursor marks the target before a click. With **Reduce Motion**, it jumps there. Some apps may ignore app-directed events. Check the actual window and field.

| Request | What to expect |
| --- | --- |
| “What is Chrome?” | A short answer from the selected provider. |
| “How do I open Chrome?” | A visual guide if BloodDrive can locate the icon in the Dock. Otherwise you may be asked to share one screenshot. You make the click. |
| “Open Chrome” | BloodDrive identifies the installed app, opens it and checks the foreground window. |
| “Open Chrome and look at shoes” | The planner proposes search terms. By default, review the task after launch. The planner checks the screen after each action. |
| “Wait” | Pause navigation or a screen-control task. The microphone can stay active. |
| “Ready” or “Continue” | Recheck the pending task, target and sharing permission. |
| “Stop” | Cancel work and end listening. Use the square or the shortcut if speech recognition misses it. |

Using the keyboard, moving the pointer, clicking or scrolling outside BloodDrive can pause a launch, navigation, search or screen control. Say **“I'll take over”** to request a handoff. Check the current window before saying or typing **“Continue”** or **“Ready”**. BloodDrive rechecks the target. A pause clears pending control actions and ends screen sharing for that task. If the bar says the task expired or asks for a new instruction, inspect the app before starting again.

The registered bar shortcut toggles the idle bar or stops active work. Check the droplet for the registered shortcut. **Stop Session** also ends work. Stopping cannot undo completed actions or recall data. Hover over the bar and click the outer **×** to quit. The inner **×** dismisses an empty editor.

### Open and close an app

Use the installed app’s full name. BloodDrive asks macOS to open a uniquely identified installed app. Its cursor can point to the Dock icon if visible. It checks which app came to the foreground before continuing. If there are multiple matches, clarify the name. If the app opens but its window cannot be verified, inspect the window before retrying. BloodDrive does not use the global Spotlight shortcut.

To close a window BloodDrive opened or focused, say **“Close it.”** Verify the front window before choosing **Close Window**. This closes the window **including all its tabs**. Handle any save prompt yourself.

### Navigate and correct a search

Try **“Open Chrome and look at shoes.”** The planner receives the full typed request or final transcript. It can fix a typo or reword the public search terms. It chooses those terms before seeing any screenshots of the task. Text on a web page cannot change them.

1. Hide private content before asking. BloodDrive opens the named browser or checks the active app if you didn't name one. It stops if it cannot verify a browser. By default, review the task, browser, display and provider and choose **Start Task**.
2. The planner uses the current screenshot to decide whether to open a tab with **Command–T**, focus the address bar with **Command–L** or take another step. BloodDrive can type the proposed query only in the browser’s own empty or fully selected address bar.
3. BloodDrive checks the same field and the exact proposed text again before pressing **Return**. The query goes to the browser’s search engine. Your browser may send partial queries to suggestion services while typing. This permission never covers typing in a web page’s own form.
4. BloodDrive checks for screen changes locally to time the next screenshot. The planner sees a new image after each action, up to 32 full-display images in five minutes. Check the results, prices and filters in the browser before relying on them.

To change a pending request, say or type **“Actually, running shoes.”** A correction cannot recall data already sent. If delivery is unclear, check the page before retrying. Stop if you see the wrong target. Handle sign-in and human checks yourself.

**Optional automatic sharing for web searches.** This is off by default, including for older profiles. Under **Settings… → Voice & planning**, choose **OpenAI Responses** for **Planner**. Check **Allow screen sharing for web searches** under the planner key and choose **Save**.

With it on, a spoken or typed public search can run in a verified browser without the **Start Task** prompt. OpenAI can receive screenshots of the entire display, including other windows and notifications. Other approvals still apply.

To turn it off, clear the checkbox and save. Changing the planner, model, keys or voice route clears the checkbox. **Remember in Keychain** stores the choice with the connection pair. With **Remember in Keychain** off, edits last for the session and restoring saved settings or relaunching can bring back an earlier choice.

### Screen guidance

To locate a control, ask **“Where is the Export button?”** A screen-based guide needs a vision-capable provider, Screen Recording permission and your approval. Drag the bar to the desired display. Hide sensitive content before sharing. Every screenshot covers the **entire selected display**, including other windows and notifications. Confirm the provider and display, then choose **Share Once** to send one image. Use **Next** to advance a multi-step guide.

### Control and review

For screen-based actions, name the app in your request or bring its window to the front. These tasks require Accessibility and Screen Recording. Check both in **Settings…** → **Permissions**. Stay present and cancel any incorrect proposal. Handle passwords, payments, deletions and permission changes yourself.

BloodDrive compares thumbnails of the selected display to decide when to take a verification screenshot after an action. This comparison runs only during approved control. The thumbnails stay on your Mac. A change alone cannot verify success or authorize another action. Each verification screenshot counts toward the limits below.

**One app.** Focus a blank TextEdit document and ask **“Type Hello”**. Include the exact text to type. Review the app, display and provider before choosing **Start Task**. A task can share up to 32 images in five minutes. BloodDrive reserves the final image to check the result. An answer or guide ends control without further input.

For a single edit such as **“Type Hello”** or **“Check Notifications”**, BloodDrive can verify the exact field contents or the state of a checkbox with that label. It checks the same control through Accessibility and keeps the verification image on your Mac. If verification fails, inspect the result before trying again. A changed screenshot alone cannot establish success.

**Several apps.** Start a request with **“Across apps”** and describe your goal. Check the foreground app and select up to four other running apps before choosing **Start Task**. The provider can receive your goal, task progress, selected app names and up to 64 full-display images in ten minutes. Other windows and notifications may appear in the images. The planner can request a switch by the number of an approved app. Check the destination before choosing **Allow Once**. BloodDrive checks the new foreground window and takes a fresh screenshot. Switching apps yourself interrupts control.

**Review actions.** In either mode, BloodDrive can automatically move its cursor, scroll, focus plain text fields and select tabs when it can verify the target. Other clicks and double-clicks pause at a marker. Check the target, then press **Tab** or click **Tab to click** or **Tab to double-click** on the panel. Press **Escape** or click **Esc cancel** to cancel. If the panel is unavailable, the click stops. When asked to review typing or a key press, check the focused field and exact input before choosing **Allow Once**.

**Keyboard actions.** Outside the [approved browser search](#navigate-and-correct-a-search), typing, key presses and supported shortcuts require separate review. These include **Command–F** to find text and shortcuts for selection and navigation. BloodDrive cannot use global shortcuts, clipboard shortcuts or arbitrary key combinations.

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
      "command": "/absolute/path/to/BloodDrive/build/products.noindex/BloodDrive.app/Contents/MacOS/BloodDrive",
      "args": ["--mcp"]
    }
  }
}
```

For a CLI, run **one** of the following commands from the repository root if you want to register a server in that client. Check which project and account are active first.

```sh
# Claude Code, local to this project
claude mcp add --scope local --transport stdio blooddrive -- "$PWD/build/products.noindex/BloodDrive.app/Contents/MacOS/BloodDrive" --mcp
```

```sh
# Codex CLI
codex mcp add blooddrive -- "$PWD/build/products.noindex/BloodDrive.app/Contents/MacOS/BloodDrive" --mcp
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
