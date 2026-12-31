# BloodDrive Studio 0.5.0 and local agents

Use the Mac bar for direct questions, screen sharing, voice and app control. Use a connected agent for [MCP guidance](#use-your-mcp-client). Linux has a [separate X11 overlay and headless server](linux.md).

## Use the BloodDrive bar

The standalone Mac app appears in the Dock and adds a red droplet to the menu bar. Click the droplet or right-click the floating bar or Dock icon, then choose **Settings…**. Review the provider before sending. BloodDrive prefers a detected Codex client.

For **Codex (ChatGPT)** or **Claude Code (Claude)**, sign in through the official client, verify the path and choose **Save**. Selecting a client sends nothing. Requests use the client’s default model and may count against your plan. Keep keys and sign-in codes out of the bar and chat.

Opening **Settings…** stops active work and listening and clears recent conversation, even if you cancel the settings change. **Voice & appearance** lets you turn on **Read Answers Aloud** for replies when the ordinary mic is off.

### Type or speak

Click **Control computer** or the Dock icon, or choose **Focus Bar** from the droplet. When BloodDrive is active, **Command–L** also focuses the editor. You can edit a draft without starting the mic. Press **Return** to submit.

Click the mic or choose **Start Listening** to use on-device recognition for up to ten minutes. Wait for **Listening** before speaking. Keep each request under 30 seconds. A pause finishes a request and leaves the mic available. You can also type while the mic is on. The editor and captions keep the transcript hidden.

A nearby voice can trigger an action. BloodDrive recognizes common English requests locally. Other phrasing can go to your provider along with excerpts of up to three recent exchanges. **New Conversation** clears the history. Earlier screenshots stay out of chat history. The ordinary mic keeps audio on this Mac.

An explicit request can open an app, visit a website or submit a search directly. For example, **“Please have Notes visible”** can bring Notes forward. If the model interprets your words, BloodDrive checks the action, target and any search terms against your current request. The model cannot grant screen sharing, control or attachment access.

| Request | What to expect |
| --- | --- |
| “What is Chrome?” | A short answer from the selected provider. |
| “How do I open Chrome?” | A pointer if BloodDrive can locate the icon in the Dock. Otherwise you may be asked to share one screenshot. You make the click. |
| “Open Chrome” | An attempt to launch or focus the installed app. |
| “Wait” | Pause navigation or a screen-control task. The microphone can stay active. |
| “Ready” or “Continue” | Recheck the pending task. Screen control needs a new approval. |
| “Stop” | Cancel work and end listening. Use the square or the shortcut if speech recognition misses it. |

Using the keyboard, moving the pointer, clicking or scrolling outside BloodDrive can pause an app launch, navigation, search or screen control. If you see **“Paused for you”**, check the current window and say or type **“Continue”** when ready. A pause clears pending control actions and ends screen sharing for that task.

**Control–Option–B** toggles the idle bar or stops active work. Check the droplet for the registered shortcut. **Stop Session** also ends work. Stopping cannot undo completed actions or recall data. Hover over the bar and click **×** to quit.

### Open and close an app

Use the installed app’s name. BloodDrive checks standard Applications and Utilities folders and prefers an exact match. If more than one app matches, use the full name. An unmatched single word such as a brand name can open a website ending in `.com`.

To close a window BloodDrive opened or focused, say **“Close it.”** Verify the front window before choosing **Close Window**. This closes the window **including all its tabs**. Handle any save prompt yourself.

### Navigate and correct a search

1. Ask BloodDrive to open an installed browser. **“Go to amazon.com”** requests an HTTPS page in the selected browser or the default browser. Specify the full domain for any other ending. Use an explicit `https://` address for domains ending in a file extension such as `.app`. Use a simple path without a query string, fragment, credentials or port.
2. Add **“Show me shoes”** while the page loads. To replace a pending search, say **“Actually, running shoes under $100.”** If the browser already received the search, a correction can send a second query. The site may see input before submission.
3. Keep the same window and tab active. If asked to sign in or complete a human check, do so yourself, then say **“Ready.”** Never enter credentials in the floating bar.

Keep searches to one line and 300 UTF-8 bytes. Check prices and other filters yourself.

**With Accessibility**, BloodDrive checks the page, looks for an accessible search field and checks the result title or address for your query. A different host, tab switch or custom search control can prevent verification.

**Without Accessibility**, BloodDrive can hand a URL to the browser. When you request a search on a supported HTTPS homepage, Studio may send just the hostname to your selected provider to identify a search path and query parameter. The lookup excludes your search terms, chat history and images. The model can choose only from a fixed list of paths and keys. Studio constructs the URL locally on the selected host with your search terms.

If no provider is available or the lookup fails, Studio may fetch the site’s HTTPS homepage in a temporary, signed-out session without cookies or search terms. This fetch supports public IPv4 addresses and the site root (`/`) only, with one redirect to add or remove `www`. It allows up to seven seconds and 2 MiB of content.

With a supported route or one compatible GET form on that HTTPS host, Studio passes the search URL to your browser. Your browser can use its own cookies and save the query in history. **“Search sent to the browser”** means the browser accepted the URL. Check the results yourself. If Studio cannot find a suitable form, search manually.

### Screen guidance

To locate a control, ask **“Where is Export?”** A screen-based guide needs a vision-capable provider, Screen Recording permission and your approval. Drag the bar to the desired display. Hide sensitive content before sharing. Every screenshot covers the **entire selected display**, including other windows and notifications. Confirm the provider and display, then choose **Share Once** to send one image. Use **Next** to advance a multi-step guide.

### Control and review

For screen-based actions, open the relevant app first. These tasks require Accessibility and Screen Recording. Check both in **Settings…** → **Permissions**. Stay present and cancel any incorrect proposal. Handle passwords, payments, deletions and permission changes yourself.

BloodDrive compares thumbnails of the selected display to decide when to take a verification screenshot after an action. This comparison runs only during approved control. The thumbnails stay on your Mac. A change alone cannot verify success or authorize another action. Each verification screenshot counts toward the limits below.

**One app.** Click in a blank TextEdit document and ask **“Type Hello in this document.”** Include the exact text to type. Review the app, display and provider before choosing **Start Task**. The limit is eight images and seven actions in 120 seconds.

**Several apps.** Start a request with **“Across apps”** and describe your goal. Check the foreground app and select up to four other running apps before choosing **Start Task**. BloodDrive can switch among approved apps. The provider receives the goal, task progress, app names and up to 24 full-display images in five minutes. Unselected windows may appear.

**Review actions.** In either mode, BloodDrive can automatically move the pointer, scroll, focus plain text fields and select tabs when it can verify the target. Other clicks and double-clicks pause at a marker. Check the target, then press **Tab** or click **Tab to click** or **Tab to double-click** on the panel. Press **Escape** or click **Esc cancel** to cancel. If the panel is unavailable, a review dialog may appear. For typing and key presses, check the focused field and exact input before choosing **Allow Once**.

**Attachments and drafts.** Focus the empty message field in the intended conversation and ask to attach a file or draft a message. For an attachment, select one local file and click **Review**. Check the app, window title, filename and any editable message before choosing **Attach Once**, **Attach & Draft** or **Insert Draft**. This path requires Accessibility. The chat app must expose the field to macOS. Attachments also need an accessible **Edit** → **Paste** command and attachment indicator.

- Attaching replaces the clipboard and can upload the file immediately. A draft can fail after an upload succeeds.
- BloodDrive checks for the attachment and the draft separately. Inspect the chat before retrying. A missing confirmation does not guarantee the file stayed local.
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

Realtime uses `gpt-realtime-2.1` and `gpt-transcribe`. Choose **OpenAI Responses** in **Settings…**, enter an OpenAI API key in the secure field and click **Save**. This separate audio session has no computer-control tools and can incur API charges. Ordinary voice works with a signed-in client.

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
