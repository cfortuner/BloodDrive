# Contributing to BloodDrive

Start a new branch in a separate checkout for each independent change. Check open pull requests for overlapping work. If another session is coordinating the change, tell it which files you intend to touch and which test will demonstrate success. Keep the event loop and platform interface under one owner during parallel changes.

```sh
git clone https://github.com/cfortuner/BloodDrive.git
cd BloodDrive
git switch -c feature/short-description
# Use a local Blood 0.0.28 compiler on PATH, set BLOOD, or see README for the optional fetch script.
./Build.command
bash qa/mcp.sh
bash qa/assistant.sh
bash qa/clients.sh
```

For a quick protocol check without native desktop dependencies, set `BLOOD` to a Blood 0.0.28 compiler for your platform and run `bash qa/portable.sh`. This exercises the original Blood modules in the VM and guarded native build. The Mac app still requires AppKit.

## Pick a boundary

| Work | Start here | Verify with |
| --- | --- | --- |
| Cursor, animation or caption layout | `src/scene.blood`, `guidance.blood`, `caption.blood`, `example.blood` | `bash qa/render.sh`, also with `BACKDROP=light` |
| Model request and response formats | `src/provider.blood`, `sse.blood`, `assistant.blood`, `plan.blood` | Blood fixtures and `bash qa/assistant.sh` |
| Signed-in clients | `src/clients.blood`, `child.blood`, `codex.blood`, `claude.blood` | `bash qa/clients.sh` with its fake clients |
| Dictation and editable drafts | `src/dictation.blood`, `mac/Voice.m`, `mac/Input.m` | `bash qa/voice.sh`, `bash qa/assistant.sh` |
| Guidance, history and screen changes | `src/steps.blood`, `transitions.blood`, `context.blood`, `follow.blood` | Blood tests, `bash qa/assistant.sh`, `bash qa/still.sh` |
| MCP and agent setup | `src/connect.blood`, `bridge.blood`, `rpc.blood`, `wire.blood` | `bash qa/mcp.sh` and `bash qa/agent.sh` |
| Installation and agent setup | `Setup.command`, `scripts/`, `src/connect.blood` | `bash qa/setup.sh` and `bash qa/connections.sh` |
| Native settings, consent, capture or HTTPS | `mac/Connections.m`, `Consent.m`, `Still.m`, `Transport.m` | `bash qa/consent.sh`, `bash qa/still.sh`, `bash qa/transport.sh` |
| Keyboard, drag and display lifecycle | `mac/Host.m`, `Input.m`, `src/session.blood` | `bash qa/smoke.sh` and `bash qa/integration.sh` on an unlocked Mac |

Keep portable behavior and tests in Blood. Native code should bind operating system APIs. If a change crosses the interface, update `mac/Drive.h`, `src/platform.blood` and the test ports in `qa/` together. A new visual needs one validated tool schema and a render test. Keep model responses and agent text out of the local command parser.

## Submit a change

- Include the user-visible effect, files changed, commands run and any checks you could not perform. Distinguish scripted events and simulated provider responses from physical or live checks.
- Test offline by default. Use generated images and inert provider fixtures. Never commit keys, user data, private recordings, local client settings, compiler downloads or app bundles.
- Keep captions and guidance usable without any account or OS permission. Preserve one-time approval for individual requests and the explicit time and image limits for Follow. Never use a signed-in client in automated QA.
- For a visual change, include a render from the synthetic desktop. Check both normal animation and Reduce Motion. For a new adapter, include cancellation, failure and malformed input cases.
- Open a focused pull request against `main`. Record follow-up work separately so another session can start from a known commit.
