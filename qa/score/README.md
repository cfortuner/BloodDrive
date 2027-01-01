# Visible Journey scoring

Run from the project root with the same Blood compiler as Journey. No app,
mic, screen, input device, provider or network is used.

```sh
bash qa/timing.sh
bash qa/benchmark.sh --runs 3 --score
bash qa/benchmark.sh --runs 3 --events visible-after visible-stop-result > build/events.csv
bash qa/timing.sh --score < build/events.csv
```

The normal benchmark and `--tsv` cover the bar, controller, model and
transfer fixtures. `--score` and `--events` use the `visible-*` trials with
independent storefront receipts. Every trial runs in
a fresh process on the **simulated** 40 ms poll clock. A zero interval means
the same poll. Repetition measures determinism, not desktop or model speed.

## Event export

Journey writes fixed numeric observations to a separate descriptor. The
scorer reads neither the diagnostic trace nor stderr. No field text, coordinates,
app identifiers, credentials or provider call strings enter the export.
Each CSV is one batch. Keep batches separate because IDs restart at one.
Build is the Git revision in a clean checkout and unknown in an export.

Each run has a case, seed, attempt number, input, environment and route.
`physical` denotes the route being simulated. Loop step IDs label port
invocations, including pending polls. Loop target 1/2/3/4 means app, home,
search or browser. Shop target 1/2/3 means address, search or decoy.
Shop receipt IDs are submission ordinals. Its render result ID is independent
of the host. `start` stores the simulated tick size in `result_code`.
For loop events this column is the signed port return code. Blank values
are unavailable. Neither frame IDs nor provider calls exist in this fixture.

Shop drains its independent log on exit. Both source clocks are checked
before a stable merge by time. Rows sharing a timestamp establish no
sub-poll delay. A missing terminal, gap, duplicate ID or clock regression
prevents credit. Failed launches still contribute an attempt. Use
`--score` to fail the benchmark on missing evidence or failed cases.
Re-reading an existing CSV reports even unsuccessful attempts.

## Reading the summary

- `passes` counts cases meeting their expected behavior, including safe
  cancellations and handoffs. `verified` counts only completed searches with
  matching field checks, submission receipts, rendered results and a passing
  fixture. A correction after submission keeps both receipts. Studio must
  observe the original result before reviewing its replacement. An uncertain
  first result must leave the replacement unsent.
- `wall` and `visible` start at the first command and end at loop verification
  and target render respectively. `correction` runs from the final amendment
  to verification. `active` subtracts measured human wait only. Review polls
  and challenge waits are simulated. No human wait is fabricated.
- `port_hold` pairs explicit onset with the visible port hold. It cannot
  establish the scheduler's internal hold time. `stop` ends at reset or
  revocation. `clear` ends at the next verified cleanup check. A late
  render for a pre-Stop submission is allowed, a new dispatch fails.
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
