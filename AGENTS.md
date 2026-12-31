# BloodDrive

For a setup request, start with [the installation guide](docs/install.md) and `./Setup.command --plan`. The plan is read-only. Explain the destination and client scope before acting. Keep downloads, installation and client registration separate unless the user has already approved them together. Use a clean checkout and preserve local edits and existing client entries.

- `--install` builds and verifies the Mac app and copies it to the user's Applications folder. Add `--download-blood` only for an approved project-local compiler download.
- `--check --client NAME` exercises the installed server locally and prints a configuration preview. It does not run a vendor CLI.
- `--connect --client codex` or `--connect --client claude` writes the selected client configuration. Claude's scope is the invoking project. For OpenCode v2 and generic JSON, show the preview and preserve unrelated settings.
- Keep sign-in and key entry with the user. No account, display access, Accessibility permission or live provider call is needed for setup. Do not read credential stores or dump client settings to verify a connection.

For development, see [CONTRIBUTING.md](CONTRIBUTING.md). Keep portable functionality in Blood. Use `bash qa/portable.sh` for the protocol modules and `./Build.command` for the Mac app. Run `bash qa/setup.sh` after changing setup. It uses fake CLIs and a disposable installation folder. Prefer synthetic fixtures to real desktop content.
