# App launch and interruption scoring

Run from the project root with the same Blood compiler as Journey. No app,
mic, screen, input device, provider or network is used.

```sh
bash qa/timing.sh
bash qa/benchmark.sh --runs 3 --score
bash qa/benchmark.sh --runs 3 --events visible-resume visible-stop-launch > build/events.csv
bash qa/timing.sh --score < build/events.csv
```

The normal benchmark and `--tsv` cover the bar, controller, model and transfer
fixtures. Every trial runs in a fresh process on a **simulated** 40 ms poll
clock. A zero interval means the same poll. Repetition checks determinism.

The `--score` and `--events` options cover these three cases.

| Case | Expected evidence |
| --- | --- |
| `visible-stop-pending` | Stop cancels a pending request before app resolution. |
| `visible-stop-launch` | Stop follows resolution and marker travel, before dispatch. |
| `visible-resume` | Continue precedes resolution. One launch ends with verified foreground focus. |

Each Stop needs a reset and a cleanup check on the next poll. The resumed request
must use the same operation revision and app target throughout its steps.
Use the installed app and inspect the actual browser separately for live results.

## Event export

Journey writes fixed numeric observations to a separate descriptor. The
scorer reads neither the diagnostic trace nor stderr. No field text, coordinates,
app identifiers, credentials or provider call strings enter the export.
Each CSV is one batch. Keep batches separate because IDs restart at one.
Build is the Git revision in a clean checkout and unknown in an export.

Each run has a case, seed, attempt number, input, environment and route.
`physical` denotes the route being simulated. Loop step IDs label port
invocations, including pending polls. Target 1 means an app. The `click`
event records launch dispatch. `focus` confirms the foreground window
when its result code is 2. `start` stores the simulated tick size in `result_code`.
For loop events this column is the signed port return code. Blank values
are unavailable. Neither frame IDs nor provider calls exist in this fixture.

Rows sharing a timestamp establish no
sub-poll delay. A missing terminal, gap, duplicate ID or clock regression
prevents credit. Failed launches still contribute an attempt. Use
`--score` to fail the benchmark on missing evidence or failed cases.
Re-reading an existing CSV reports even unsuccessful attempts.

## Reading the summary

- `passes` counts cases meeting their expected behavior, including safe
  cancellations. `verified` counts a completed launch with confirmed focus.
  A cancellation never earns launch credit.
- `wall` runs from the first command to verified foreground focus. `active`
  subtracts measured human wait. These metrics require a confirmed focus
  observation on the same app and revision as the dispatch.
- `port_hold` pairs explicit onset with the visible port hold. It cannot
  establish the scheduler's internal hold time. `stop` ends at reset or
  revocation. `clear` ends at the next verified cleanup check. A new
  dispatch after Stop fails.
- Each interval has its own count and nearest-rank p50 and p95. NA means
  unavailable. Totals cover all attempts. Cost per verified success includes
  failed spend and is NA with no successes or missing billing.
- Offline provider replays can exercise the same numeric schema. Call and
  frame IDs must be local. A successful response names the observed frame.
  `passive` requires a current-frame response from an already running call.
  `recovery` uses a new call. An item ACK or HTTP/WSS success alone proves
  neither. Resolved models require an explicit provider confirmation event.
  Human wait, usage and cost are per-attempt totals on the final event.
  These replay checks do not call or validate a provider.

The app's opt-in duration-only stderr recorder remains separate. Use
`bash qa/timing.sh --report` for that stream. Loss is reported on the next
successful write. A permanently closed reader cannot receive a final count.
