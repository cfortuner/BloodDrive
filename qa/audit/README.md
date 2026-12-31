# Independent offline checks

Run in a clean checkout with Blood 0.0.28. Set `BLOOD` to the absolute executable if needed.

| Command | Evidence |
| --- | --- |
| `bash qa/audit/portable.sh` | Builds the Linux headless modules in a private directory and checks the simulated MCP catalog, denied capture, rejected physical input and simulated drawing. The output names the host OS. Run the X11 build separately on Linux. |
| `bash qa/integration.sh --headless` | Runs the same probes through Studio's Mac headless path. The test host aborts if the app enters the UI. |
| `bash qa/audit/replay.sh` | Runs both default fake matrices three times. Requires matching Journey metrics, numeric target and host records, and control counts. `JOURNEY_SEED=23 bash qa/audit/replay.sh` overrides the visible shop seeds. |
| `bash qa/smoke.sh --build-only` and `bash qa/integration.sh --build-only` | Compile checks only. No accessibility, keyboard, display or physical interaction evidence. |

The replay judge compares every visible field action with independent mock target receipts from the same tick. It checks the reviewed revision, correction, submit count, delayed render, result ID, Stop fence and cleanup. A render that follows a prior submission may arrive after Stop. It cannot earn completion. Six deliberately corrupted copies of a positive trace must fail. The judge reads no field contents. The fixture itself checks literal equality.

The shell script reports only counts, case IDs, seeds and failed checks. Temporary synthetic traces are private to the run. Control counts summarize the scripted fixture. The remaining journeys cover steering, provider responses, transfer and control. Only a live trial can verify desktop input. The simulated clock cannot estimate real cold or warm latency, human review time or provider cost.
