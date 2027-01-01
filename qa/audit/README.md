# Independent offline checks

Run in a clean checkout with Blood 0.0.28. Set `BLOOD` to the absolute executable if needed.

| Command | Evidence |
| --- | --- |
| `bash qa/audit/portable.sh` | Builds the Linux headless modules in a private directory and checks the simulated MCP catalog, denied capture, rejected physical input and simulated drawing. The output names the host OS. Run the X11 build separately on Linux. |
| `bash qa/integration.sh --headless` | Runs the same probes through Studio's Mac headless path. The test host aborts if the app enters the UI. |
| `bash qa/audit/replay.sh` | Runs both default fake matrices three times. Requires matching Journey metrics, numeric target and host records, and control counts. `JOURNEY_SEED=23 bash qa/audit/replay.sh` overrides the visible shop seeds. |
| `bash qa/smoke.sh --build-only` and `bash qa/integration.sh --build-only` | Compile checks only. No accessibility, keyboard, display or physical interaction evidence. |

The replay judge compares every visible field action with independent mock target receipts from the same tick. It checks the reviewed revision, correction, submit count, delayed render, result ID, Stop fence and cleanup. A render that follows a prior submission may arrive after Stop. It cannot earn completion. Twenty-two deliberately corrupted traces must fail. The judge reads no field contents. The fixture itself checks literal equality.

## Focused replays

Run these from the Studio checkout. Each command builds a private copy of the production event loop and connects synthetic ports. The fixtures interact through the ordinary bar, recognition and provider interfaces.

| Command | Required evidence |
| --- | --- |
| `bash qa/journey.sh session-voice-typed session-typed-voice session-fast-final` | One Chrome launch. After the old search field is verified, the opposite input source revises the query before Return. The storefront receives only the reviewed replacement. The fast final arrives during launch. |
| `bash qa/journey.sh session-takeover session-stop session-gate session-epoch session-stale` | A trailing final after takeover cannot restart the task. Continue resolves the app again. No late dispatch can follow a withdrawn speech grant, Stop, provider change or newer request. |
| `bash qa/journey.sh session-continuation-before session-continuation-after model-takeover-between model-takeover-pending model-takeover-reply` | The planner receives the original request, verified progress and outstanding clause. Focus and website receipts precede their respective planning rounds. A control step has separate approval. |
| `bash qa/journey.sh session-settings-typed session-settings-voice session-settings-same` | Settings cancels a pending plan and closes the mic before switching connections. Keeping the request leaves it paused. Only Continue sends the reviewed goal, without the seeded chat history. Ready leaves the request paused even when the provider name stays the same. |
| `bash qa/journey.sh session-settings-cancel session-settings-decline session-settings-stop session-settings-drift session-settings-expire` | An unchanged connection, declined review, Stop, a second connection change during review or the two-minute limit prevents resubmission. The old callback and a later Continue produce no further requests or actions. |
| `bash qa/journey.sh visible-after visible-after-unverified` | A correction after Return retains the first receipt. A replacement can proceed only after the original result is observed. |
| `bash qa/control-loop.sh drag-success drag-stop drag-swap drag-unsolicited` | A drag needs two reviewed points, a current frame and separate event polls. A stopped or unrequested gesture has no delivery. |
| `bash qa/control-loop.sh proof-type proof-check proof-uncheck proof-swap return-proof-match return-proof-mismatch` | Exact single-step verification keeps the second image local. A separate request to press Return requires an exact field match and a second review. |

The shell script reports only counts, case IDs, seeds and failed checks. Temporary synthetic traces are private to the run. Control counts summarize the scripted fixture. The remaining journeys cover steering, provider responses, transfer and control. Only a live trial can verify desktop input. The simulated clock cannot estimate real cold or warm latency, human review time or provider cost.
