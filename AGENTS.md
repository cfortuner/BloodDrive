# BloodDrive Studio 0.3.0 for Mac

For a setup request, start with [the installation guide](docs/install.md) and `./Setup.command --plan`. The plan is read-only. Explain the destination and client scope before acting. Keep downloads, installation and client registration separate unless the user has already approved them together. Use a clean checkout and preserve local edits and existing client entries.

- `--install` builds and verifies the Mac app and copies it to the user's Applications folder. Add `--download-blood` only for an approved project-local compiler download.
- `--check --client NAME` exercises the installed server locally and prints a configuration preview. It does not run a vendor CLI.
- For questions in the bar, show **Connections…**, choose **Codex (ChatGPT)** or **Claude Code (Claude)**, then **Use for Session**. The unmodified local client needs its own first-party sign-in and uses its default model. Selection sends nothing. BloodDrive cannot determine billing.
- For conversations inside an agent, MCP registration is optional. `--connect --client codex` or `--connect --client claude` writes the selected client configuration. The bar can detect ChatGPT's bundled Codex. Registration requires a working CLI on `PATH`. Claude's scope is the invoking project. For OpenCode v2 and generic JSON, show the preview and preserve unrelated settings.
- Finish setup with **Try Sample Report**. Keep model requests and display sharing out of setup. Leave sign-in, permissions and key entry to the user. Never inspect credentials or dump client settings to verify a connection.
- For live use, explain [the approval choices](docs/agents.md#ask-in-the-blooddrive-bar). `/ask` sends text, `/see` adds one screenshot and `/follow` permits up to five screenshots in 60 seconds. Dictation creates an editable draft. The user reviews the text and approves sending it.

For development, see [CONTRIBUTING.md](CONTRIBUTING.md). Keep portable functionality in Blood. Use `bash qa/portable.sh` for the protocol modules and `./Build.command` for the Mac app. Run `bash qa/setup.sh` after changing setup. It uses fake CLIs and a disposable installation folder. Prefer synthetic fixtures to real desktop content.
