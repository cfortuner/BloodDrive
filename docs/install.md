# Install BloodDrive Studio with a local agent

The Mac app builds from public source. You need macOS 15 or later on Apple Silicon, Apple Command Line Tools and Blood 0.0.28. There is no hosted installer, subscription sign-in or API key required to try the sample.

## Give this request to a coding agent

> Help me install BloodDrive Studio from https://github.com/cfortuner/BloodDrive on this Mac. Start with a clean checkout, show the commit and read docs/install.md. Run the setup plan. Explain what is missing, the destination, and which MCP client you can configure. Ask before downloading tools, installing the app or changing my client. Keep my current entries. Verify the installed app locally with --check. Preview the setup command for my chosen client and show how to undo it. Leave my credentials, screen permissions and other apps alone. Finish with Try Sample Report. Don't call a model or share my screen.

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

## 3. Check the app and preview a client

```sh
./Setup.command --check --client codex
```

Choose `codex`, `claude`, `opencode` or `generic`. The check verifies the installed build, starts a temporary headless process, sends local test messages and prints the setup text. It requires no sign-in and does not contact the client. The `--client` flag alone never registers a server.

For OpenCode v2 or a generic client, merge only the printed BloodDrive entry into your settings. Preserve other servers. The app also offers **Connections… → Offline demo → Copy Command** or **Copy JSON**.

## 4. Register a client if you want to use it

Quit the standalone app to avoid a second bar. Run only the command that matches the client you approved. The client CLI must already be installed. These actions use the CLI's own configuration commands. They can change your user or project settings.

| Client | Register | Undo |
| --- | --- | --- |
| Codex CLI, user configuration | `./Setup.command --connect --client codex` | `codex mcp remove blooddrive` |
| Claude Code, current project | `/absolute/path/to/BloodDrive/Setup.command --connect --client claude` | `claude mcp remove --scope local blooddrive` in the same project |
| OpenCode v2 | Merge the preview into `mcp.servers` | Remove only `mcp.servers.blooddrive` |
| Other MCP clients | Merge the `mcpServers` entry where supported | Remove only `mcpServers.blooddrive` |

For Claude Code, change to the project where you want to use the overlay first. Quote the script path if it contains spaces. For both CLIs, registration stops if the server already exists or the CLI cannot confirm it is absent. If this happens, inspect your client's settings yourself. Avoid sharing configuration dumps containing secrets.

Reload the client. When it starts the BloodDrive server, look for **Agent ready**. The local check tests BloodDrive's end of the connection. A real client session requires your own sign-in and may incur usage charges. See [agent tools](agents.md) for an example. For direct provider access, use the app's secure **Connections…** panel instead.

To uninstall, unregister the client entry, quit the overlay and move the copy you installed to Trash. The optional Blood compiler stays inside the source checkout under `.blood/toolchain`. Setup never changes your PATH.
