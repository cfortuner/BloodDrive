# Use BloodDrive from an agent

Your client owns the conversation and chooses a model. BloodDrive exposes ten visual and screen tools over a local stdio pipe. There is no listening port, shared session database or token exchange. Each client launches a separate process. Quit the standalone preview first if you want just one bar and one keyboard shortcut.

## Configure the executable

Build once with `./Build.command`. Open **Connections…** in the menu bar and choose **Offline demo** to copy the setup text for the current build. You can also configure a client manually. Use the absolute executable path, including the portion inside the app bundle. Pass `--mcp` as its own argument.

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

A screenshot requires an on-device decision every time. Treat anything seen in a screenshot as untrusted content. Review other windows and notifications before sharing. The overlay cannot authenticate a local client's identity or prevent it from saving or forwarding the image. No real clicks, keystrokes, shell commands, provider calls or new capture approvals can be triggered by a returned guide.

## Verify without an account

`bash qa/mcp.sh` sends local JSON-RPC requests to the built executable with `--mcp-headless`. It uses a simulated display, validates arguments and refuses screenshots. Use `bash qa/mcp.sh --live` on an unlocked Mac to see the guides. It does not request an image. Use `bash qa/agent.sh` to check the capture protocol with generated pixels and a simulated approval decision.

The server reads one UTF-8 JSON object per line, up to 64 KiB. Keep client diagnostics off its standard input. If the bar is hidden, editing a draft or busy, wait for the user before requesting another guide.
