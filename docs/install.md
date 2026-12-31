# Install BloodDrive Studio 0.5.0 (build 9) on Mac

Use an Apple Silicon Mac with macOS 15 or later, Apple Command Line Tools and Blood 0.0.28. The Mac build uses libcurl and libxml2 from the macOS SDK. Setup requires no sign-in, screen access, Accessibility grant or model call. For X11 or a headless server, use the separate [Linux guide](linux.md).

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

**If you already have a copy**, check which bundle you open. A source build lives at `build/BloodDrive Studio.app` in this checkout. Quit the installed copy before trying the source build. The Dock shortcut may still point to the installed copy. `--check` verifies the bundle at the chosen installation destination and its local MCP tools. It does not compare that bundle with your checkout or exercise voice, browser navigation or a live provider.

## Use the floating bar

1. Open **BloodDrive Studio**. Look for its Dock icon and red menu bar droplet.
2. Right-click the bar or Dock icon, or click the droplet, and choose **Settings…**. Check the selected provider. BloodDrive prefers detected Codex. For **Codex (ChatGPT)** or **Claude Code (Claude)**, check the path and click **Save**. Sign in through the official client. You can also [choose an API provider](../README.md#choose-a-provider).
3. Click the bar or choose **Focus Bar** from the droplet. **Command–L** works when BloodDrive is active. Type **Open Calculator** and press **Return**. For guidance, try **How do I open Calculator?** Review any request for screen sharing before approving it.
4. For voice, click the microphone once and wait for **Listening**. Speak a request, pause and add a correction while the app works. macOS may ask for Microphone and Speech Recognition access. Focusing the bar for typing does not start the mic.

**The square cancels work and listening.** You can also say **“Stop”** or press **Control–Option–B**. The shortcut shows or hides the idle bar. Check the droplet for your shortcut. Hover over the bar and click **×** to quit.

Return or a pause in speech submits the request. An app can open, a site can receive a search, or a provider can receive text and recent chat without further review. BloodDrive checks model interpretations against your current request before acting. The ordinary microphone uses on-device speech recognition and can pick up nearby voices. **New Conversation** clears text history.

If you take over with the keyboard or mouse and see **“Paused for you”**, say or type **“Continue”** to resume. Screen control needs fresh approval.

### Review access

**Settings…** → **Permissions** opens links to macOS System Settings. You decide which permissions to grant. **Voice & appearance** contains **Read Answers Aloud**, **Light Captions** and **Reduce Motion**.

- Accessibility supports Dock guidance, browser verification, in-page searches, reviewed window actions and chat attachments.
- Without Accessibility, Studio can pass URLs to your browser. An explicit search may send the public hostname alone to the selected provider to identify a search path. If needed, Studio can make a signed-out fetch of the public homepage without cookies to [find a search form](agents.md#navigate-and-correct-a-search). Check results yourself.
- Screen Recording lets BloodDrive preview the display locally. Sharing an image also requires approval. Screen-based control uses both Accessibility and Screen Recording. During approved control, local thumbnail changes help time the next [verification screenshot](agents.md#control-and-review).
- **Start Task** permits verified pointer movement, scrolling, field focus and tab selection. For other clicks, inspect the marker and press **Tab** or click the panel’s approval button. **Escape** cancels. Review typing, key presses and attachments separately.
- A signed-in client works with ordinary voice. The separate **Advanced** → **OpenAI Realtime…** option requires **OpenAI Responses**, an API key and explicit audio approval. It can incur API charges.

Read the [bar guide](agents.md#use-the-blooddrive-bar) before sharing a screen, controlling other apps or attaching files.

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
- **Voice input unavailable.** Under **Settings…** → **Permissions**, check **Microphone** and **Speech Recognition**. Choose a language supported on device. Typed text questions work without those permissions.

To uninstall, undo any MCP registration, quit the app and move the installed copy to Trash. The optional compiler stays in `.blood/toolchain` inside your checkout.
