# BloodDrive Studio 0.5.0

For Linux, follow the [Linux guide](docs/linux.md) for the X11 overlay or headless MCP server. Supported local X11 sessions can share one screenshot per explicit approval. Headless mode cannot capture. The microphone, direct model connections and physical input require the Mac app. Use the following instructions on Mac.

## Mac setup

Read [the installation guide](docs/install.md) and run `./Setup.command --plan`. Explain the destination and client scope. Preserve local edits and existing settings. Keep downloads, installation and client registration separate unless approved together.

- `--install` builds, verifies and copies the app. Add `--download-blood` only for an approved project-local compiler download.
- Finish with `--check` for a local check. Add `--client NAME` for an MCP preview. Neither starts a vendor client. Leave sign-in, permissions, keys and live requests to the user. Never inspect credentials or print client settings.
- For MCP, `--connect --client codex` changes user settings. `--connect --client claude` affects the invoking project. Both need a working CLI on PATH. OpenCode and generic clients use manual JSON setup.

## Explain the Mac bar

Show **Connections…**. The standalone app prefers detected Codex for the session. Selection sends nothing. Focusing the bar leaves the microphone off. The microphone creates an editable draft. Return offers **Text Only**, **Share Screen Once** or **Control My Mac…**. **Cancel** is the default.

Explain [session choices](docs/agents.md#use-the-blooddrive-bar) before use. **Control–Option–B** shows or hides the idle bar and stops active sessions. Hovering reveals **×**, which quits the app.

- Follow shares up to five images in 60 seconds. Continuous Vision shares up to six images per rolling minute until stopped or interrupted. Every image covers the full display.
- Voice Conversation automatically sends transcripts as text. OpenAI Realtime requires the OpenAI Responses provider, an API key and separate approval to stream live microphone audio. Both stop within ten minutes. In either voice dialog, only Start with Screen also shares full display images.
- Control My Mac requires approval for each action in one app, up to eight images in 120 seconds. Cross-App Task can navigate automatically in the approved running apps for up to five minutes and 24 images. Other clicks, text entry and keys require review.
- MCP has no physical input or voice tools. Mac screenshot requests need individual approval.

Keep application behavior in Blood. Use synthetic inputs and fake clients. See [CONTRIBUTING.md](CONTRIBUTING.md) for the platform bindings and test commands.
