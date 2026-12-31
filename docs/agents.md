# BloodDrive Studio 0.5.0 (build 12) and local agents

Use the Mac bar for direct questions, screen sharing, voice and app control. Use a connected agent for [MCP guidance](#use-your-mcp-client). Linux has a [separate X11 overlay and headless server](linux.md). This development build still needs live Mac verification. The examples below describe how to try it.

## Use the BloodDrive bar

The standalone Mac app appears in the Dock and adds a red droplet to the menu bar. Click the droplet or right-click the floating bar or Dock icon, then choose **Settings…**. Review the provider before sending. BloodDrive prefers a detected Codex client.

For **Codex (ChatGPT)** or **Claude Code (Claude)**, sign in through the official client, verify the path and choose **Save**. Selecting a client sends nothing. Requests use the client’s default model and may count against your plan. Keep keys and sign-in codes out of the bar and chat.

For **OpenAI Responses** or **Anthropic Messages**, your requests go to the selected service. The **Custom gateway (Chat Completions)** option sends text and its API key to the HTTPS endpoint you choose. Use a key issued for that endpoint. Custom gateways are text-only. For API screenshots, Studio also checks whether it recognizes the chosen model as image-capable. Saving a model name does not confirm account access, pricing or the model actually served. Check the provider’s data handling terms before sharing.

Opening **Settings…** stops active work and listening and clears recent conversation, even if you cancel the settings change. **Voice & appearance** lets you turn on **Read Answers Aloud** for replies when the ordinary mic is off.

### Type or speak

Click **Control computer** or the Dock icon, or choose **Focus Bar** from the droplet. When BloodDrive is active, **Command–L** also focuses the editor. You can edit a draft without starting the mic. Press **Return** to submit.

The slashed mic is off. Click it or choose **Start Listening** to use on-device recognition for up to ten minutes. Wait for **Listening** before speaking. Keep each request under 30 seconds. A pause finishes a request and leaves the mic available. You can also type while the mic is on. The editor and captions keep the transcript hidden. A review panel can show the exact words about to be typed into another app.

A nearby voice can trigger an action. BloodDrive recognizes common English requests locally. Other phrasing can go to your provider along with excerpts of up to three recent exchanges. **New Conversation** clears the history. Earlier screenshots stay out of chat history. The ordinary mic keeps audio on this Mac.

For an action, Studio draws its own red cursor. The design sends hover and click events to a specific app while leaving your Mac pointer in place. A ring marks the target before the click. With **Reduce Motion**, the cursor jumps to the target. Some apps may ignore these events. Check the window and field before continuing.

An explicit request can click a Dock icon or focus a browser field. Studio reviews the address and search with you before typing. If a model interprets your words, BloodDrive checks the proposed action, target and any search terms against your current request. Model responses and text on a page cannot grant permission.

| Request | What to expect |
| --- | --- |
| “What is Chrome?” | A short answer from the selected provider. |
| “How do I open Chrome?” | A visual guide if BloodDrive can locate the icon in the Dock. Otherwise you may be asked to share one screenshot. You make the click. |
| “Open Chrome” | Studio looks for a unique Dock target, moves its own cursor and tries to click it. Check the foreground window. |
| “Wait” | Pause navigation or a screen-control task. The microphone can stay active. |
| “Ready” or “Continue” | Recheck the pending task. Screen control needs a new approval. |
| “Stop” | Cancel work and end listening. Use the square or the shortcut if speech recognition misses it. |

Using the keyboard, moving the pointer, clicking or scrolling outside BloodDrive can pause an app launch, navigation, search or screen control. If the task is paused, check the current window and say or type **“Continue”** when ready. A pause clears pending control actions and ends screen sharing for that task. If the task expired, inspect the app before starting a new request.

**Control–Option–B** toggles the idle bar or stops active work. Check the droplet for the registered shortcut. **Stop Session** also ends work. Stopping cannot undo completed actions or recall data. Hover over the bar and click **×** to quit.

### Open and close an app

Use the installed app’s full name. Studio needs Accessibility and permission to post input. Keep the Dock visible. If it cannot verify a matching icon and foreground app, open the app manually. For a generic request like **“Open BookShop”**, a single word without an installed match may lead to a proposed `.com` address. Check the domain before approving. Specify **“Open the BookShop app”** to limit the request to an application.

To close a window BloodDrive opened or focused, say **“Close it.”** Verify the front window before choosing **Close Window**. This closes the window **including all its tabs**. Handle any save prompt yourself.

### Navigate and correct a search

1. Open a browser with a visible address field. Keep the same window and tab active. **“Go to amazon.com”** requests the HTTPS homepage. Use a full domain without credentials, a port, query or fragment. Studio may try the default browser’s Dock icon if it needs to open a browser.
2. Watch Studio’s cursor move to the address field. Check the exact URL in Studio’s review panel. Press and release **Tab** or click **Tab to open once** to approve typing that URL and pressing Return once. **Escape** cancels. Pressing Return does not approve the review.
3. Ask **“Show me shoes”**. Studio needs an accessible search field on the intended page. To revise a pending search, try **“Actually, running shoes under $100”**. Check the new text and field, then press **Tab** or click **Tab to search once**. Approval covers that search and Return only. Keep searches to one line and 300 UTF-8 bytes.
4. Check the visible results. Studio checks the field before submission and looks for evidence of the query on the changed page. A submitted query alone says nothing about price, availability or applied filters.

**If interrupted**, read the field and check the page before retrying. A correction needs a new review. The browser may have received part of the text, and a website can see characters before submission. Your browser may use its cookies, history and suggestion services. Stop cannot withdraw a query already sent. A correction after submission may send a second query.

**If access or verification fails**, finish manually. The bar does not send a direct search URL or fetch the homepage to find a search form. A missing Dock icon, denied Accessibility or input access, redirect, changed tab or custom search field can interrupt the task. Handle sign-in and human checks yourself. Say **“Ready”** only if Studio is waiting for you. It must recheck the target and any required approvals before continuing.

### Screen guidance

To locate a control, ask **“Where is Export?”** A screen-based guide needs a vision-capable provider, Screen Recording permission and your approval. Drag the bar to the desired display. Hide sensitive content before sharing. Every screenshot covers the **entire selected display**, including other windows and notifications. Confirm the provider and display, then choose **Share Once** to send one image. Use **Next** to advance a multi-step guide.

### Control and review

For screen-based actions, open the relevant app first. These tasks require Accessibility and Screen Recording. Check both in **Settings…** → **Permissions**. Stay present and cancel any incorrect proposal. Handle passwords, payments, deletions and permission changes yourself.

BloodDrive compares thumbnails of the selected display to decide when to take a verification screenshot after an action. This comparison runs only during approved control. The thumbnails stay on your Mac. A change alone cannot verify success or authorize another action. Each verification screenshot counts toward the limits below.

**One app.** Click in a blank TextEdit document and ask **“Type Hello in this document.”** Include the exact text to type. Review the app, display and provider before choosing **Start Task**. The limit is eight images and seven actions in 120 seconds.

**Several apps.** Start a request with **“Across apps”** and describe your goal. Check the foreground app and select up to four other running apps before choosing **Start Task**. Switch apps yourself. Changing the foreground app interrupts control. Start a fresh request in the new app. The provider receives the goal, task progress and up to 24 full-display images in five minutes. Names and windows of other apps may appear in those images.

**Review actions.** In either mode, BloodDrive can automatically move its cursor, scroll, focus plain text fields and select tabs when it can verify the target. Other clicks and double-clicks pause at a marker. Check the target, then press **Tab** or click **Tab to click** or **Tab to double-click** on the panel. Press **Escape** or click **Esc cancel** to cancel. If the panel is unavailable, the click stops. For typing and key presses, check the focused field and exact input before choosing **Allow Once**.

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
| **OpenAI Realtime…** | **Start Live Voice** streams microphone audio to OpenAI and plays answers aloud for up to ten minutes. **Start with Screen** also sends the initial display image and changed frames, up to six per rolling minute, including between questions. |

Realtime requests `gpt-realtime-2.1` and `gpt-transcribe`. Choose **OpenAI Responses** in **Settings…**, enter an OpenAI API key in the secure field and click **Save**. This separate audio session provides guidance only and can incur API charges. Its optional screen sharing sends individual still images. Ordinary voice works with a signed-in client.

## Use your MCP client

Your client owns the conversation and model. On Mac it launches a separate BloodDrive process with ten tools over a local stdio pipe. This process has no Dock icon. MCP can draw and request a single approved screenshot. It cannot send real input, open the microphone or start a sharing or control session. Quit the standalone app before launching the server if you want just one bar and shortcut. The [installation guide](install.md#optional-mcp-setup) covers installed apps and registration. A working CLI on `PATH` is required for command-line registration even when the bar can detect Codex bundled with ChatGPT.

### Configure a source build

Build and open the app with `./Try.command`. In **Settings…**, choose **Disconnected** under **Provider**. In **Connect from another app**, select your **Agent** and use **Copy Command** or **Copy JSON**. Choose **Cancel** to leave your existing provider in place. For manual setup, use the absolute path to the executable inside the bundle. Pass `--mcp` as its own argument.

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
