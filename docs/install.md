# Install BloodDrive Studio 0.5.0 (build 15) on Mac

This is a local development candidate for Apple Silicon and macOS 15 or later. Building requires Apple Command Line Tools and Blood 0.0.28. Setup requires no account, screen access, Accessibility grant or model call. For X11 or a headless server, use the separate [Linux guide](linux.md).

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

### Moving to build 15

Short requests stay in the compact bar. Longer drafts expand when they no longer fit. Moving the pointer over the lens reveals the field without taking keyboard focus. Click to edit.

Build 12 kept API keys in memory for the session. It provides no saved pair to import. When you first open the standalone app, check **Settings…**. If no saved connections exist, the microphone uses Apple on-device recognition and the planner prefers a detected Codex client. The mic starts off.

- Select **Voice** and **Planner** separately. The former **Advanced** voice session has been removed. Realtime now transcribes speech for the same bar you use to type. For spoken replies with the mic off, use **Read Answers Aloud**. Screen sharing still needs a separate decision.
- Enter API keys only in the appropriate secure fields. By default **Save** replaces the selected pair in the local Keychain. Uncheck **Remember in Keychain** before saving to use the pair temporarily. Any previously saved pair returns on relaunch. **Cancel** leaves the saved pair alone. **Disconnect Both** switches to Disconnected and Apple and clears both saved keys if Keychain access succeeds. Changing a connection does not register or unregister MCP.
- Build 15 can [keep a short planner request paused](agents.md#change-connections-during-a-request) after saving a different connection. Review the destination and text before choosing **Keep Paused**. Say or type **Continue** within two minutes of opening Settings to send only the reviewed request.
- Restoring an older app bundle does not restore previous keys or remove a saved pair. Use **Disconnect Both** in build 15 before rolling back if you want to clear its saved keys.

## Use the floating bar

1. Open **BloodDrive Studio**. Look for its Dock icon and red menu bar droplet.
2. Right-click the bar or Dock icon, or click the droplet and choose **Settings…**. Check [both connections](agents.md#choose-voice-and-planner). Use **Cancel** if you're just inspecting the panel.
3. Click **Talk or type** or choose **Focus Bar** from the droplet. **Command–L** works when Studio is active. Press **Return** to submit. Try **“How do I open Calculator?”** for guidance. **“Open Calculator”** asks Studio to click the Dock icon with its own cursor. Check the foreground window.
4. To speak, click the mic once, review any audio prompt and wait for **Listening**. Hover over the ruby lens to expand the bar and click to type a correction. Focusing the editor alone leaves the mic off.

**The square cancels work and listening.** You can also say **“Stop”** or press **Control–Option–B**. The shortcut shows or hides the idle bar. Check the droplet for your shortcut. Hover over the bar and click the outer **×** to quit.

Nearby speech can trigger requests. A clear app command followed by a site or search can start a Dock action before the phrase ends. A submitted request can focus a browser field or send text and recent chat to the planner without another prompt. **New Conversation** clears local text history.

If you take over with the keyboard or mouse and the task pauses, inspect the target before asking Studio to **“Continue”**. Screen control needs fresh approval.

### Review access

**Settings…** → **Permissions** opens links to macOS System Settings. You decide which permissions to grant. **Playback & appearance** contains **Read Answers Aloud**, **Light Captions** and **Reduce Motion**.

- Accessibility supports Dock guidance, browser verification, reviewed window actions and chat attachments. Dock clicks and browser typing also require macOS to allow input posting. Without these permissions, use typed help or navigate yourself.
- If the bar reports **Secure Input**, finish the protected entry before retrying. This is a temporary input restriction. For an **Accessibility** or **posting input** notice, check the installed copy in **System Settings → Privacy & Security → Accessibility**. Retry the request once access is available.
- For a [browser address or search](agents.md#navigate-and-correct-a-search), check the target and the exact text in Studio’s review panel. **Tab** allows that text and Return once. **Escape** cancels.
- Screen Recording lets BloodDrive preview the display locally. Sharing an image also requires approval. Screen-based control uses both Accessibility and Screen Recording. During approved control, local thumbnail changes help time the next [verification screenshot](agents.md#control-and-review).
- **Start Task** permits movement of Studio’s cursor, scrolling, field focus and tab selection. For other clicks, inspect the marker and press **Tab** or click the panel’s approval button. **Escape** cancels. Review [drags](agents.md#control-and-review), typing, key presses and attachments separately.
- All voice options need Microphone access. Apple on-device transcription also needs Speech Recognition. Cloud options need separate audio approval each session. An approved session can transmit nearby speech for up to ten minutes. Billing for voice is separate from planner usage.

Read the [bar guide](agents.md#use-the-blooddrive-bar) before sharing a screen, controlling other apps or attaching files.

### Check existing permissions

First verify build 15 and its executable hash with `./Setup.command --check`. Use the exact app path you checked. This command starts a separate instance that prints the app’s current access and exits without opening the bar, requesting permissions, starting capture or loading providers.

```sh
(
  report="$(mktemp "${TMPDIR:-/tmp}/blooddrive-access.XXXXXXXX")" || exit 1
  trap 'rm -f "$report"' EXIT
  open -n -W --stdout "$report" "$HOME/Applications/BloodDrive Studio.app" --args --check-access &&
    cat "$report"
)
```

Read all five lines for Accessibility, Input posting, Screen Recording, Microphone and Speech Recognition. **Unavailable** or **not requested** means the app lacks that access. Missing output leaves access unknown. A successful check alone cannot verify a click, capture or transcription. Use **Settings…** → **Permissions** to review a missing grant yourself.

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
- **No speech input.** Check Microphone in **Settings…** → **Permissions**. For Apple, check Speech Recognition and an available on-device language. A slashed mic or **Starting** does not mean capture is ready. Wait for **Listening**. Use **Talk or type** if voice is unavailable.
- **Voice disconnected.** Check the connection and restart the mic. For **Voice access denied**, check the Voice selection and its own key. For **Voice limit reached**, check speech quota before another attempt.
- **Speech model unavailable.** The Azure resource name accepts 2–63 lowercase letters, digits and hyphens. Use letters or digits at both ends. Use your transcription deployment name, up to 64 letters, digits, periods, hyphens or underscores. The speech deployment must support [Studio’s transcription format](../CONTRIBUTING.md#cloud-transcription). A key in the planner field cannot configure voice. After a failure, inspect the target for any earlier action before starting again.
- **Planner unavailable.** Check the selected client path or API model and key. A successful Save checks configuration only. Try a typed question to isolate planning from speech input.
- **Bedrock access denied.** Match the region to the profile and key. AWS [short-term keys](https://docs.aws.amazon.com/bedrock/latest/userguide/api-keys.html) work in the issuing region and expire with the session or after 12 hours, whichever comes first. Replace expired keys in Settings. For streaming, check [Responses permissions](https://docs.aws.amazon.com/bedrock/latest/userguide/inference-responses-api.html) with your administrator. They include `bedrock:InvokeModelWithResponseStream` on the inference target and `bedrock:InvokeModel` on the default project.
- **Saved pair unavailable.** Check the running copy and Keychain access. After lock, sleep or a denied Keychain read, try **Settings…** → **Restore Saved**. A task and mic session will not restart automatically. If an installed client changed, verify the new path before selecting it again. To leave the saved pair intact, clear **Remember in Keychain** before testing another pair. Keep credentials out of diagnostics.
- **Disconnected for now.** The active pair was cleared, but the saved keys may remain. Resolve the Keychain access problem and use **Disconnect Both** again before assuming the keys were removed.
- **No request to continue after Save.** Only a short, unfinished planner request can be kept. Browser work, control and capture never transfer. If the pause expired or the connection changed, check any earlier result before starting a new request.
- **Paused for you.** Inspect the target, then say or type **“Continue”** if the task is still paused. If the task expired or a submission may already have landed, verify what happened before asking again. See [live checks](acceptance.md#on-the-test-mac).

To uninstall, undo any MCP registration. Use **Disconnect Both** if you also want to clear Studio’s saved keys. Quit the app and move the installed copy to Trash. The optional compiler stays in `.blood/toolchain` inside your checkout.
