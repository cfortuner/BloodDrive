# Install BloodDrive Studio on Mac

BloodDrive Studio 0.3.0 builds from source on Apple Silicon with macOS 15 or later, Apple Command Line Tools and Blood 0.0.28. Setup and the offline sample run without a model, sign-in, API key or screen access.

**Where do you want to ask questions?** To ask in the floating bar, follow steps 1–3. To ask inside your coding agent and let it draw on the Mac, follow steps 1–2 and the optional MCP instructions.

## Give this request to a coding agent

> Help me install BloodDrive Studio from https://github.com/cfortuner/BloodDrive on this Mac. Start with a clean checkout, show the commit and read docs/install.md. Run the setup plan. Explain what's missing and where the app will go. Ask before downloading tools, installing the app or changing my client. Verify the installed app locally with --check. Show me Try Sample Report. Leave sign-in, permissions and live requests to me. Only preview MCP registration if I ask to use BloodDrive from my agent.

The agent needs local terminal access. A chat-only session can explain the commands. Never paste an API key into a chat or shell command.

## 1. Inspect the source and plan

```sh
git clone https://github.com/cfortuner/BloodDrive.git
cd BloodDrive
git rev-parse HEAD
./Setup.command
```

If you already have a checkout, inspect its revision and working tree before building. The default action prints a plan. It does not run client commands, download a toolchain or install anything. Review the scripts before running them. The optional compiler download checks the pinned release digest and signature. The app is signed locally, without Apple notarization.

## 2. Build and install

With Blood 0.0.28 already available, run the first command. If you need a project-local compiler and agree to its download, run the second **instead**.

```sh
./Setup.command --install
# Or, to permit the pinned compiler download
./Setup.command --install --download-blood
```

The build runs the Blood tests and verifies the app signature. Setup exercises the MCP tools on a simulated display, copies the app to `~/Applications/BloodDrive Studio.app`, then verifies the installed copy. You can pass `--destination "/absolute/folder"` on every invocation. Setup will not replace an existing different build. Quit and move that copy aside yourself if you intend to upgrade. It uses no administrator privileges.

Open **BloodDrive Studio**, then choose **Try Sample Report** from the droplet in the menu bar. No model, account, screen access or downloads are involved in the sample. For the local preview without installation, use `./Try.command` from the checkout.

## 3. Ask directly in the floating bar

1. Sign in yourself through the official Codex client with ChatGPT, or through Claude Code with your Claude subscription. Use an unmodified local client. Keep sign-in codes and credentials in that client.
2. In BloodDrive, open the menu bar droplet → **Connections…**. Choose **Codex (ChatGPT)** or **Claude Code (Claude)**. Check the executable path, then select **Use for Session**. This selects the client's default model and sends nothing. You can skip MCP registration.
3. When you want a live answer, type `/ask How do I export a PDF?` and press Return. Review the destination and choose **Allow Once** or **Cancel**. The client may send the request to its service. BloodDrive cannot tell which usage allowance or charges will apply.

See [screen guidance and dictation](agents.md#ask-in-the-blooddrive-bar) for `/see`, `/follow` and spoken drafts.

## Optional MCP setup

### Check the app and preview a client

```sh
./Setup.command --check --client codex
```

Choose `codex`, `claude`, `opencode` or `generic`. The check verifies the installed build, starts a temporary headless process, sends local test messages and prints the setup text. It requires no sign-in and does not contact the client. The `--client` flag alone never registers a server.

For OpenCode v2 or a generic client, merge only the printed BloodDrive entry into your settings. Preserve other servers. The app also offers **Connections… → Offline demo → Copy Command** or **Copy JSON**.

### Register a client if you want to use it

Quit the standalone app to avoid a second bar. Run only the command that matches the client you approved. Registration uses a working CLI on your shell's `PATH` and changes that client's configuration.

| Client | Register | Undo |
| --- | --- | --- |
| Codex CLI, user configuration | `./Setup.command --connect --client codex` | `codex mcp remove blooddrive` |
| Claude Code, current project | `/absolute/path/to/BloodDrive/Setup.command --connect --client claude` | `claude mcp remove --scope local blooddrive` in the same project |
| OpenCode v2 | Merge the preview into `mcp.servers` | Remove only `mcp.servers.blooddrive` |
| Other MCP clients | Merge the `mcpServers` entry where supported | Remove only `mcpServers.blooddrive` |

For Claude Code, change to the project where you want to use the overlay first. Quote the script path if it contains spaces. For both CLIs, registration stops if the server already exists or the CLI cannot confirm it is absent. If this happens, inspect your client's settings yourself. Avoid sharing configuration dumps containing secrets.

Reload the client and [try a guide](agents.md#try-a-guide). A real client session requires your own sign-in and may incur usage charges. Setup only verifies the local tools.

## Troubleshooting

- **Client missing or sign-in refused.** Open the official client yourself and check your account and model access. Reopen **Connections…** and inspect the selected path. Detection alone cannot verify your login.
- **Codex works in the bar but registration fails.** The bar can find Codex bundled with ChatGPT. Registration uses the separate `codex` command on `PATH`. Check `command -v codex` and `codex --version` in Terminal. If a stale launcher fails, repair the CLI through its official installer before retrying MCP setup.
- **A permission is missing.** Review BloodDrive Studio yourself in **System Settings → Privacy & Security**. For screenshots, check **Screen & System Audio Recording**. Dictation needs **Microphone** and **Speech Recognition**. Typed text questions need none of these permissions.

## Uninstall

To uninstall, unregister the client entry, quit the overlay and move the copy you installed to Trash. The optional Blood compiler stays inside the source checkout under `.blood/toolchain`. Setup never changes your PATH.
