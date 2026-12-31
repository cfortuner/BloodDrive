# Install BloodDrive Studio 0.5.0 (build 11) on Mac

This is a local development candidate for Apple Silicon and macOS 15 or later. Building requires Apple Command Line Tools and Blood 0.0.28. The Mac build uses libcurl and libxml2 from the macOS SDK. Setup requires no account, screen access, Accessibility grant or model call. For X11 or a headless server, use the separate [Linux guide](linux.md).

The checkout includes source and a script to package a locally signed, unnotarized app in a ZIP. There is no disk image, installer package or automatic updater. Installation, rollback and physical desktop operation need separate verification. If you already have a copy, [preserve it first](#update-or-roll-back).

## Ask a local coding agent to help

> Help me install BloodDrive Studio from this checkout. Read AGENTS.md and docs/install.md, show the commit and run the setup plan. Explain the destination and what’s missing. Ask before downloading tools, installing the app or changing any client. Preserve my current app and settings. Run the local check and show me how to open the bar. Leave credentials, permissions, model calls and screen sharing to me.

## Build and install yourself

Start in the checkout with the reviewed source. Check the commit, local changes and build number before installing. A different branch or public checkout may contain another build.

```sh
git rev-parse HEAD
git status --short
./Setup.command --plan
```

If Blood 0.0.28 is on your PATH, run `./Setup.command --install`. You can also set `BLOOD` to the executable path. To let setup download and verify the pinned compiler inside this checkout, run `./Setup.command --install --download-blood`.

Setup builds and tests the app, verifies its local signature, copies it to `~/Applications/BloodDrive Studio.app` and checks the installed copy. To choose another location, pass `--destination "/absolute/folder"` on every invocation. Setup refuses to replace a different build.

To repeat the local check, run `./Setup.command --check`. To build and launch directly from a checkout with the compiler available, use `./Try.command`.

**Check which bundle you open.** A source build lives at `build/BloodDrive Studio.app` in this checkout. Quit the installed copy before trying the source build. The Dock shortcut may still point to the installed copy. `--check` verifies the chosen bundle’s signature and runs local MCP checks on a simulated display. It prints the build number and executable SHA-256 for you to compare. It does not compare against your checkout or exercise voice, browser navigation or a live provider.

## Verify a local ZIP

Only use an archive from a trusted source. The ad hoc signature checks consistency and does not authenticate a publisher. From the printed `build/release.…` directory containing a single ZIP and checksum, verify the archive and extract it to a fresh directory.

```sh
shasum -a 256 -c ./*.zip.sha256 &&
  folder="$(mktemp -d "$PWD/check.XXXXXXXX")" &&
  ditto -x -k ./*.zip "$folder" &&
  codesign --verify --deep --strict -R='identifier "app.blooddrive.studio"' "$folder/BloodDrive Studio.app" &&
  shasum -a 256 "$folder/BloodDrive Studio.app/Contents/MacOS/BloodDrive"
```

Compare the final hash with the **executable** SHA-256 recorded at packaging. The ZIP checksum covers the archive and is different. Stop on any mismatch. If you choose to install this copy, move only the verified app to an empty destination in Finder. Run `./Setup.command --check` from the checkout and compare the executable hash again. Keep macOS security protections in place.

## Update or roll back

1. Quit Studio and stop any MCP process using the app. Record the old bundle’s location, build number and executable hash with `./Setup.command --check`. Move the intact bundle into a new backup folder outside the checkout. Keep your client settings and system permissions unchanged.
2. Use the verified ZIP instructions above, or install an already tested source build without rebuilding. In the checkout, preview with `bash scripts/install-app.sh`. Compare its executable hash to the candidate’s. If you choose to proceed, run `bash scripts/install-app.sh --apply`, then `./Setup.command --check` and compare again. Use the same destination throughout.
3. To restore, quit the new copy and stop its MCP process. Move the new bundle aside. Move the backup to its original path with its original filename. Repeat the local check and compare with the old build number and hash. Reopen the intended copy. macOS may ask you to grant permissions again after either change.

## Use the floating bar

1. Open **BloodDrive Studio**. Look for its Dock icon and red menu bar droplet.
2. Right-click the bar or Dock icon, or click the droplet, and choose **Settings…**. Check the selected provider. BloodDrive prefers detected Codex. For **Codex (ChatGPT)** or **Claude Code (Claude)**, check the path and click **Save**. Sign in through the official client. You can also [choose an API provider](../README.md#choose-a-provider).
3. Click the bar or choose **Focus Bar** from the droplet. **Command–L** works when BloodDrive is active. Choose an app visible in the Dock. **How do I open Calculator?** asks for guidance. **Open Calculator** asks Studio to click the icon with its own red cursor while leaving your Mac pointer in place. Press **Return** to submit. Review any screen-sharing request first.
4. For voice, click the microphone once and wait for **Listening**. Speak a request, pause and add a correction while the app works. macOS may ask for Microphone and Speech Recognition access. Focusing the bar for typing does not start the mic.

**The square cancels work and listening.** You can also say **“Stop”** or press **Control–Option–B**. The shortcut shows or hides the idle bar. Check the droplet for your shortcut. Hover over the bar and click **×** to quit.

Return or a pause in speech submits the request. An app can open, a browser field can receive focus or a provider can receive text and recent chat without further review. Studio asks before typing and submitting a browser address or search. The ordinary microphone uses on-device speech recognition and can pick up nearby voices. **New Conversation** clears text history.

If you take over with the keyboard or mouse and the task pauses, inspect the target before asking Studio to **“Continue”**. Screen control needs fresh approval.

### Review access

**Settings…** → **Permissions** opens links to macOS System Settings. You decide which permissions to grant. **Voice & appearance** contains **Read Answers Aloud**, **Light Captions** and **Reduce Motion**.

- Accessibility supports Dock guidance, browser verification, reviewed window actions and chat attachments. Dock clicks and browser typing also require macOS to allow input posting. Without these permissions, use typed help or navigate yourself.
- If the bar reports **Secure Input**, finish the protected entry before retrying. This is a temporary input restriction. For an **Accessibility** or **posting input** notice, check the installed copy in **System Settings → Privacy & Security → Accessibility**. Retry the request once access is available.
- For a [browser address or search](agents.md#navigate-and-correct-a-search), check the target and the exact text in Studio’s review panel. **Tab** allows that text and Return once. **Escape** cancels.
- Screen Recording lets BloodDrive preview the display locally. Sharing an image also requires approval. Screen-based control uses both Accessibility and Screen Recording. During approved control, local thumbnail changes help time the next [verification screenshot](agents.md#control-and-review).
- **Start Task** permits movement of Studio’s cursor, scrolling, field focus and tab selection. For other clicks, inspect the marker and press **Tab** or click the panel’s approval button. **Escape** cancels. Review typing, key presses and attachments separately.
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
