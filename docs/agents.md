# BloodDrive Studio 0.5.0 and local agents

Use the Mac bar for direct questions, screen sharing, voice and app control. Use a connected agent for [MCP guidance](#use-your-mcp-client). Linux has a [separate X11 overlay and headless server](linux.md).

## Use the BloodDrive bar

The standalone Mac app appears in the Dock and adds a red droplet to the menu bar. Click the droplet or right-click the floating bar or Dock icon, then choose **Settings…**. Review the provider before sending. BloodDrive prefers a detected Codex client.

For **Codex (ChatGPT)** or **Claude Code (Claude)**, sign in through the official client, verify the path and choose **Save**. Selecting a client sends nothing. Requests use the client’s default model and may count against your plan. Keep keys and sign-in codes out of the bar and chat.

Click **Control computer** to type in **Talk or type**. Focusing the field leaves the microphone off.

**Return sends ordinary text immediately** to the selected client or provider. The default bar and **Text Only…** skip confirmation and include no image. Up to three recent text exchanges with that provider may be included. Choose **New Conversation** to clear history.

To ask one spoken question, click the microphone or choose **Dictate Question…**. macOS may request permissions. Speak for up to 30 seconds. The bar stays compact and shows **Listening** without displaying your words. Audio stays on your Mac. When recognition finishes, BloodDrive automatically sends the question and recent chat as text to the selected client or provider. There is no review dialog. An earlier screen or control choice is cleared.

**The mic’s stop button finishes and sends the question.** To cancel while listening, press **Control–Option–B**. Silence and cancellation return quietly to idle.

Under **Settings…** → **Voice & appearance**, choose **Read Answers Aloud**, **Light Captions** or **Reduce Motion** and click **Save**.

**Control–Option–B** toggles the idle bar and stops active sessions. Check the droplet for the registered shortcut. **Stop Session** ends the current session. Hover over the bar and click **×** to quit BloodDrive. Stopping cannot recall data or undo an action.

### Screen guidance

Click the droplet or right-click the bar outside the text field, then select a guide. Enter your goal and press Return to review the sharing request. Check the display and provider before sharing. Every screenshot covers the **entire selected display**, including other windows and notifications. Hide private content and use **Preview Screen Locally…** first.

| Menu item | Approval and limits |
| --- | --- |
| **Share Screen Once…** | **Share Once** adds a single screenshot to this request. |
| **Follow My Screen…** | **Follow** sends the first screenshot and changed frames, up to five images in 60 seconds. |
| **Continuous Vision…** | **Start Vision** watches locally until stopped. The provider receives one full screenshot at the start and further screenshots when content changes, up to six images in any rolling minute. |

Continuous Vision uses ScreenCaptureKit to exclude BloodDrive’s own windows. Small changes may be skipped or combined. A display change, provider change or interruption ends sharing. Choose **Stop Session** to end it yourself. These guides use no audio input and cannot control apps. Screen sharing requires Screen Recording and a vision-capable model.

### Voice sessions

Start from the standalone app’s red droplet or bar menu. Both options can pick up nearby speech and play replies aloud. They run until you stop or ten minutes elapse. Neither can control apps.

| Option | Standard start | Optional **Start with Screen** |
| --- | --- | --- |
| **Voice Conversation…** | **Start Voice** begins a fresh chat. Your Mac automatically sends each finished transcript and recent chat as text, speaks the reply locally and listens again. Audio stays on device. | Adds one screenshot per finished question, up to 20 questions. Your provider can point to visible controls. |
| **OpenAI Realtime…** | **Start Live Voice** streams microphone audio to OpenAI using `gpt-realtime-2.1` and `gpt-transcribe` without previous chats. | Adds the initial screenshot and changed images, up to six per rolling minute, even between questions. |

Both standard options leave the display private. **Start with Screen** needs Screen Recording and shares the entire selected display, including other windows and notifications. Choose **Stop Session** to end sharing.

For **OpenAI Realtime…**, select **OpenAI Responses** in **Settings…**, enter an OpenAI API key in the secure field and click **Save**. Voice and transcription use your API account. A Codex sign-in alone cannot start this session.

### Control one app

Both control options require Screen Recording and Accessibility. Choose **Settings…** → **Permissions** and open **Screen Recording** or **Accessibility** to review the macOS settings yourself.

1. Open a blank TextEdit document. Click inside it. Choose **Control My Mac…** from the red droplet and enter **Type “Hello from BloodDrive” in this document and stop.** Include the exact text you want typed.
2. Press Return. Check the destination, app and display, then choose **Start Review**. This shares up to eight screenshots in 120 seconds.
3. Check each marker for a pointer move, click, double-click or scroll. For typing or a basic key, check the focused field and exact input. **Allow Once** permits one action. The next screenshot lets the model verify the result. At most seven actions fit in one session.

### Control several apps

Open the apps first. Bring your starting app to the foreground, choose **Cross-App Task…** from the red droplet, enter your goal and press Return. Check the included foreground app, select up to four more running apps and choose **Start Task**.

- The provider receives your goal, task progress, selected app names and up to 24 full-display images in five minutes. Unselected windows may be visible.
- BloodDrive can automatically switch among approved apps, move the pointer, scroll, focus plain text fields and select tabs. Other clicks, text entry and key presses need review. Protected targets can stop the task.

Stay present during either control session. Cancel if a target changes or a proposal looks wrong. Handle credentials, payments, messages, deletions and permission changes yourself.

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
