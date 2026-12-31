# Install BloodDrive Studio 0.5.0 on Mac

Use an Apple Silicon Mac with macOS 15 or later, Apple Command Line Tools and Blood 0.0.28. Setup requires no sign-in, screen access, Accessibility grant or model call. For X11 or a headless server, use the separate [Linux guide](linux.md).

## Ask a local coding agent to help

> Help me install BloodDrive Studio from https://github.com/cfortuner/BloodDrive. Read AGENTS.md and docs/install.md, show the commit and run the setup plan. Explain the destination and what’s missing. Ask before downloading tools, installing the app or changing any client. Preserve existing settings. Run the local check and show me how to open the bar. Leave credentials, permissions, model calls and screen sharing to me.

## Build and install yourself

Inspect the source and run the read-only plan. If you already have a checkout, start there and preserve your local edits.

```sh
git clone https://github.com/cfortuner/BloodDrive.git
cd BloodDrive
git rev-parse HEAD
./Setup.command --plan
```

If Blood 0.0.28 is on your PATH, run `./Setup.command --install`. You can also set `BLOOD` to the executable path. To let setup download and verify the pinned compiler inside this checkout, run `./Setup.command --install --download-blood`.

Setup builds and tests the app, verifies its local signature, copies it to `~/Applications/BloodDrive Studio.app` and checks the installed copy. The app is unnotarized. To choose another location, pass `--destination "/absolute/folder"` on every invocation. Setup preserves an existing different build. For an upgrade, quit the old copy and move it aside first.

To repeat the local check, run `./Setup.command --check`. To build and launch directly from a checkout with the compiler available, use `./Try.command`.

## Use the floating bar

1. Open **BloodDrive Studio**. Look for its Dock icon and the red menu bar droplet.
2. Click the droplet or right-click the bar or Dock icon, then choose **Settings…**. Review the selected provider. BloodDrive prefers a detected Codex client. To change clients, select **Codex (ChatGPT)** or **Claude Code (Claude)**, check the path and click **Save**. Sign in through the official client. You can also [choose an API provider](../README.md#choose-a-provider).
3. Click **Control computer** to type in **Talk or type**. **Return sends ordinary text immediately**, including up to three recent exchanges with that provider. Use **New Conversation** to clear text history.
4. For a spoken question, click the microphone. macOS may ask for microphone and speech permissions. The compact **Listening** bar keeps your words off screen. Your Mac recognizes speech locally and automatically sends the finished question and recent chat as text to the selected provider. This skips confirmation and ignores earlier screen or control choices.

**The mic’s stop button finishes and sends the question.** Press **Control–Option–B** while listening to cancel. Silence and cancellation return quietly to idle.

Click the Dock icon to show or focus the idle bar. **Control–Option–B** shows or hides the idle bar and stops an active session. Check the droplet for your shortcut. Hover over the bar and click **×** to quit.

In **Settings…**, use **Voice & appearance** to change **Read Answers Aloud**, **Light Captions** or **Reduce Motion**, then click **Save**. **Permissions** links open macOS System Settings. You decide whether to change access.

### Optional sessions

Click the red droplet or right-click the bar outside the text field, then choose a mode before entering your goal. Screen sharing and control each require approval. Read the [sharing and control guide](agents.md#use-the-blooddrive-bar) before starting.

- **Share Screen Once…**, **Follow My Screen…** and **Continuous Vision…** require Screen Recording and a model that accepts images. **Control My Mac…** and **Cross-App Task…** also require Accessibility.
- **Voice Conversation…** uses Microphone and Speech Recognition. Your Mac automatically sends transcripts to your provider and speaks the replies locally.
- **OpenAI Realtime…** streams your microphone to OpenAI. Under **Settings…**, select **OpenAI Responses**, enter an OpenAI API key in the secure field and choose **Save**. This requires its own approval and may incur API charges. A Codex sign-in alone cannot enable it.
- **Start with Screen** in either voice dialog also requires Screen Recording. It adds one full-display screenshot per question in Voice Conversation, up to 20 questions, or up to six full-display images per rolling minute in OpenAI Realtime.

## Optional MCP setup

Use this route to ask questions inside another agent and let it draw over your desktop. Quit the standalone app to avoid a second bar. Preview your configuration with `./Setup.command --check --client codex`. Replace `codex` with `claude`, `opencode` or `generic` as needed. The preview checks local tools on a simulated display and leaves client settings untouched.

| Client | Register only if approved | Undo |
| --- | --- | --- |
| Codex CLI, user configuration | `./Setup.command --connect --client codex` | `codex mcp remove blooddrive` |
| Claude Code, current project | `/absolute/path/to/BloodDrive/Setup.command --connect --client claude` | `claude mcp remove --scope local blooddrive` in that project |
| OpenCode v2 | Merge the preview into `mcp.servers` | Remove only `mcp.servers.blooddrive` |
| Other compatible clients | Merge the preview into `mcpServers` | Remove only `mcpServers.blooddrive` |

For Claude Code, run the command from the project where you want the overlay. Quote paths containing spaces. Registration stops if the CLI cannot confirm the server name is available. Preserve other entries. Reload the client and [try a guide](agents.md#try-a-guide).

## Troubleshooting

- **Client unavailable.** Check your account and default model in the official client. Reopen **Settings…** and confirm the path. The bar can find Codex bundled with ChatGPT. MCP registration needs a working CLI on PATH. If registration fails, check `command -v codex` and `codex --version` in Terminal.
- **Screenshots or control unavailable.** Under **Settings…** → **Permissions**, choose **Screen Recording** or **Accessibility**. Review the exact running build in **System Settings → Privacy & Security** yourself. Screen capture needs **Screen & System Audio Recording**. Real input also needs **Accessibility**. A local rebuild may require renewed permission.
- **Dictation unavailable.** Under **Settings…** → **Permissions**, check **Microphone** and **Speech Recognition**. Choose a language supported on device. Typed text questions work without those permissions.

To uninstall, undo any MCP registration, quit the app and move the installed copy to Trash. The optional compiler stays in `.blood/toolchain` inside your checkout.
