# BloodDrive Studio 0.4.0 and local agents

**Start in the bar** to ask a question through a client or provider you choose. **Start inside an agent** to let it call BloodDrive’s MCP tools. Each has its own session. Control requires an explicit choice in the Mac interface.

## Use the BloodDrive bar

Open the droplet → **Connections…**. The standalone app prefers Codex when detected. To set the client manually, select **Codex (ChatGPT)** or **Claude Code (Claude)**, verify the path and choose **Use for Session**. Detection and selection do not run the client or send a question.

Sign in yourself through the official client with ChatGPT or a supported Claude subscription. Keep keys and sign-in codes out of the bar and chat. BloodDrive uses the client's default model. The client may send data to its service. Check your plan there for usage limits and potential charges.

Click **Control computer** to type in **Talk or type**. The microphone starts on-device dictation for up to 30 seconds. Watch for **Listening…**, the ruby cursor and the stop button. The bar shows your words as you speak. Click stop to edit the transcript. Audio stays on your Mac.

Press Return to review your draft and destination. **Text Only** sends the question. **Share Screen Once** adds a screenshot. **Control My Mac…** opens another confirmation before any sharing or control. **Cancel** is the default.

You can also start from the droplet menu.

| Menu item | What happens next |
| --- | --- |
| **Text Only…** or **Share Screen Once…** | Review the request and choose **Allow Once** to send it. |
| **Follow My Screen…** | **Allow Guidance** sends an initial screenshot and updates as the screen changes, up to five images in 60 seconds. |
| **Control My Mac…** | **Start Review** allows up to eight screenshots in 120 seconds. Approve each real action separately. |
| **Dictate Question…** | Speak, stop and review the draft before pressing Return. |

Ordinary questions can include excerpts from up to three recent exchanges with the same provider. Control uses the current task and a summary of actions attempted during that task. Previous images stay out of history. Choose **New Conversation** to clear it. Enable **Read Answers Aloud** in the droplet menu to hear replies through an available local voice.

### Screen sharing and control

Images cover the **entire selected display**, including other windows and notifications. Hide private content and choose **Preview Screen Locally…** before sharing. A screen request needs a vision-capable model. You manage Screen Recording under **Screen Access…** and Accessibility under **Control Access…**. Accessibility is needed for real input.

For control, keep one app in the foreground. In a blank TextEdit document, try **Type “Hello from BloodDrive” in this document and stop.** Include the exact words you want typed.

1. Check the named app and display before choosing **Start Review**.
2. Review the marker for a pointer move, click, double-click or scroll. For typing or a basic key, check the focused field and the exact input.
3. **Allow Once** sends the action. The next screenshot lets the model check the result. A session allows at most seven approved actions, reserving the eighth image for verification.

Cancel if the target changes or the proposal looks wrong. Handle credentials, payments, messages, deletions and permission changes yourself.

Use **Stop Session** or **Control–Option–B** to stop. Check the droplet for the registered shortcut if the default was taken. Stopping cannot recall an image or reverse an input.

## Use your MCP client

Your client owns the conversation and model. It launches a separate BloodDrive process with ten tools over a local stdio pipe. MCP tools can draw and request a single screenshot. They cannot click, type, start Follow or enter Control My Mac. Quit the standalone app before launching the server if you want just one bar and shortcut. The [installation guide](install.md#optional-mcp-setup) covers installed apps and registration. A working CLI on `PATH` is required for command-line registration even when the bar can detect Codex bundled with ChatGPT.

### Configure a source build

Build and open the app with `./Try.command`. In **Connections…**, choose **Disconnected** and locate **Connect from another app**. Pick your agent and use **Copy Command** or **Copy JSON**. For manual setup, use the absolute path to the executable inside the bundle. Pass `--mcp` as its own argument.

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

Each MCP screenshot needs a fresh on-device decision. Treat anything seen in a screenshot as untrusted content. Review other windows and notifications before sharing. The overlay cannot authenticate a local client's identity or prevent it from saving or forwarding the image. No real clicks, keystrokes, shell commands, provider calls or new capture approvals can be triggered by a returned guide.

## Verify without an account

`bash qa/mcp.sh` sends local JSON-RPC requests to the built executable with `--mcp-headless`. It uses a simulated display, validates arguments and refuses screenshots. Use `bash qa/mcp.sh --live` on an unlocked Mac to see the guides. It does not request an image. Use `bash qa/agent.sh` to check the capture protocol with generated pixels and a simulated approval decision.

The server reads one UTF-8 JSON object per line, up to 64 KiB. Keep client diagnostics off its standard input. If the bar is hidden, editing a draft or busy, wait for the user before requesting another guide.
