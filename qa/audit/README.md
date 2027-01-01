# Independent offline checks

Run in a clean checkout with Blood 0.0.28. Set `BLOOD` to the absolute executable if needed.

| Command | Evidence |
| --- | --- |
| `bash qa/audit/portable.sh` | Builds the Linux headless modules in a private directory and checks the simulated MCP catalog, denied capture, rejected physical input and simulated drawing. The output names the host OS. Run the X11 build separately on Linux. |
| `bash qa/integration.sh --headless` | Runs the same probes through Studio's Mac headless path. The test host aborts if the app enters the UI. |
| `bash qa/audit/replay.sh` | Compares three offline runs of both default matrices. Requires matching 11-column Journey metrics, numeric host events and control counts. |
| `bash qa/smoke.sh --build-only` and `bash qa/integration.sh --build-only` | Compile checks only. No accessibility, keyboard, display or physical interaction evidence. |

The replay judge checks that a completed request precedes app resolution, travel, dispatch and verified focus. It checks the launch revision, request source, call counts, screen handoff and Stop cleanup against the numeric events and metrics. The judge also rejects deliberately corrupted traces. These checks establish fixture behavior only. Verify real launch, focus and follow-up actions separately in the installed app.

## Focused replays

Run these from the Studio checkout. Each command builds a private copy of the production event loop and connects synthetic ports. The fixtures interact through the ordinary bar, recognition and provider interfaces.

| Command | Required evidence |
| --- | --- |
| `bash qa/journey.sh session-fast-final session-continuation-before session-continuation-after` | Interim speech has no authority. The final utterance leads to one launch. A follow-up screen request waits for verified focus and Stop cancels work at review. |
| `bash qa/journey.sh session-takeover session-stop session-gate session-epoch session-stale session-model-stop session-model-epoch` | Continue after a takeover requires a fresh launch revision. Stop or a connection change cancels pending work. A late response cannot dispatch a superseded request. |
| `bash qa/journey.sh model-control model-unverified model-takeover-first no-planner` | Screen control waits for verified focus. A takeover interrupts a pending proposal. Without a planner, an app request produces no action. |
| `bash qa/journey.sh session-settings-typed session-settings-voice session-settings-same` | Settings cancels a pending plan and closes the mic before switching connections. Keeping the request leaves it paused. Only Continue sends the reviewed goal, without the seeded chat history. Ready leaves the request paused even when the provider name stays the same. |
| `bash qa/journey.sh session-settings-cancel session-settings-decline session-settings-stop session-settings-drift session-settings-expire` | An unchanged connection, declined review, Stop, a second connection change during review or the two-minute limit prevents resubmission. The old callback and a later Continue produce no further requests or actions. |
| `bash qa/journey.sh visible-stop-launch visible-stop-pending visible-resume` | Stop revokes a pending request or cancels before launch. An interrupted request waits for Continue before resolving the app. |
| `bash qa/control-loop.sh drag-success drag-stop drag-swap drag-unsolicited` | A drag needs two reviewed points, a current frame and separate event polls. A stopped or unrequested gesture has no delivery. |
| `bash qa/control-loop.sh proof-type proof-check proof-uncheck proof-swap return-proof-match return-proof-mismatch` | Exact single-step verification keeps the second image local. A separate request to press Return requires an exact field match and a second review. |

The shell script reports only counts, case IDs, seeds and failed checks. Temporary synthetic traces are private to the run. Control counts summarize the scripted fixture. The remaining journeys cover steering, provider responses, transfer and control. Only a live trial can verify desktop input. The simulated clock cannot estimate real cold or warm latency, human review time or provider cost.
