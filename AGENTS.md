# BloodDrive Studio 0.4.0 for Mac

For setup, read [the installation guide](docs/install.md) and run `./Setup.command --plan`. Explain the destination and client scope. Preserve local edits and existing settings. Keep downloads, installation and client registration separate unless the user has approved them together.

- `--install` builds, verifies and copies the app. Add `--download-blood` only for an approved project-local compiler download.
- Finish with `--check` for a local check. Add `--client NAME` for an MCP preview. Neither starts a vendor client. Leave sign-in, OS permissions and live requests to the user. Never inspect credentials or print client settings.
- Show **Connections…**. A detected Codex client is preferred for the session. Selection sends nothing. Let the user click **Control computer** to type or use the microphone, stop and edit the transcript.
- Explain [the confirmation choices](docs/agents.md#use-the-blooddrive-bar). Return offers **Text Only**, **Share Screen Once** or **Control My Mac…**. **Cancel** is the default. Control requires a separate **Start Review** for one foreground app and up to eight images in 120 seconds. Each real action needs approval. **Follow My Screen…** in the droplet menu allows up to five images in 60 seconds. **Control–Option–B** stops the session.
- For client-led MCP, `--connect --client codex` changes user settings. `--connect --client claude` affects the invoking project. Both need a working CLI on PATH. OpenCode and generic clients use manual JSON setup. MCP has no physical input tools.

Keep portable behavior in Blood and native bindings in Objective-C. Use `bash qa/portable.sh` for protocol changes, `./Build.command` for the Mac app and `bash qa/setup.sh` for setup changes. Use synthetic inputs and fake clients. See [CONTRIBUTING.md](CONTRIBUTING.md).
