# BloodDrive Studio 0.5.0 (build 12)

For Linux, follow the [Linux guide](docs/linux.md) for the X11 overlay or headless MCP server. Supported local X11 sessions can share one screenshot per explicit approval. Headless mode cannot capture. The microphone, direct model connections and physical input require the Mac app. Use the following instructions on Mac.

## Mac setup

Read [the installation guide](docs/install.md) and run `./Setup.command --plan`. Explain the destination and client scope. Preserve local edits and existing settings. Keep downloads, installation and client registration separate unless approved together.

- `--install` builds, verifies and copies the app. Add `--download-blood` only for an approved project-local compiler download. For an already tested candidate, follow [update and rollback](docs/install.md#update-or-roll-back) to preserve the previous app and avoid rebuilding.
- Finish with `--check` for a local signature and headless MCP check. Compare the printed build and executable SHA-256 with the intended candidate. Add `--client NAME` for an MCP preview. Neither starts a vendor client. Leave sign-in, permissions, keys and live requests to the user. Never inspect credentials or print client settings.
- For MCP, `--connect --client codex` changes user settings. `--connect --client claude` affects the invoking project. Both need a working CLI on PATH. OpenCode and generic clients use manual JSON setup.

## Explain the Mac bar

The standalone app has a Dock icon and a red menu bar droplet. Click the droplet or right-click the floating bar or Dock icon, then choose **Settings…**. The app prefers detected Codex for the session. Choosing a provider and clicking **Save** sends nothing. **Voice & appearance** contains playback and display preferences. **Permissions** opens links to macOS System Settings.

Explain [the bar and its access](docs/agents.md#use-the-blooddrive-bar) before use. Leave live submission, microphone use, screen sharing and consequential actions to the user unless explicitly authorized.

- **One bar.** Choose **Focus Bar** from the droplet or press **Command–L** while BloodDrive is active. Return or a pause in speech submits a request. Type or speak to ask a question, request guidance, perform a task or correct a pending search.
- **Scope.** The model can interpret an explicit request. BloodDrive checks the action and target against the current request before acting. Model output cannot grant permission.
- **Cursor.** Guides draw without clicking. A direct action can click a verified Dock icon or focus a browser field. This candidate uses a separate red cursor and app-directed input to leave the Mac pointer in place. App support varies. Physical desktop behavior needs on-device verification.
- **Pause.** “Wait” pauses work. Keyboard or pointer activity outside BloodDrive can also pause navigation or control. “Continue” asks Studio to recheck a paused task. Screen control needs fresh approval.
- **Voice.** Focusing the editor does not start the mic. The mic starts on-device recognition for up to ten minutes, subject to permissions. Keep transcripts out of the editor and captions. Nearby speech can trigger requests. The square, “Stop” and **Control–Option–B** cancel work and listening. The shortcut toggles the idle bar. Hovering reveals **×**, which quits.
- **Data.** A request can launch an app or send text and up to three recent exchanges to a provider without a second prompt. Custom gateways are text-only. Saving a model name does not establish model access. **New Conversation** clears chat history.
- **Browser.** The [address and search](docs/agents.md#navigate-and-correct-a-search) each require review of the exact text and Return. **Tab** approves once. **Escape** cancels. Missing Accessibility, denied input or an ambiguous target requires manual intervention. Never substitute a direct URL. Inspect uncertain delivery before retrying. A correction cannot recall data already delivered. Search evidence alone cannot confirm a price filter.
- **Local tools.** Browser verification, in-page search, Dock guidance, reviewed window close and chat editing use Accessibility. A file requires selection and review. Attaching may upload immediately and replaces the clipboard. Verify attachment, upload status and draft separately. Sending remains a separate user action.
- **Screen and control.** Each sharing request needs approval. Screenshots cover the full display. Screen control requires Accessibility and Screen Recording. During approved control, local thumbnail changes help time verification screenshots. One app allows eight images in 120 seconds. Cross-app tasks allow up to five approved running apps and 24 images in five minutes. The user switches apps manually. Changing the foreground app interrupts control.
- **Review.** In either mode, **Start Task** allows Studio to move its cursor, scroll, focus fields and select tabs on verified targets. For other clicks, the user checks the marker and presses **Tab** or clicks the panel’s approval button. **Escape** cancels. Typing and keys require separate review.
- **Advanced.** Follow allows five images in 60 seconds. Continuous Vision allows six per rolling minute. OpenAI Realtime streams microphone audio only after separate approval, requires OpenAI Responses and an API key, and stops within ten minutes. Its **Start with Screen** option also shares up to six images per rolling minute.
- **MCP.** No physical input or voice tools. Mac screenshot requests need individual approval.

Keep application behavior in Blood. Use synthetic inputs and fake clients. See [CONTRIBUTING.md](CONTRIBUTING.md) for the platform bindings and test commands.
