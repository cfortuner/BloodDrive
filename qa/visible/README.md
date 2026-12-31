# Independent offline targets

Run `bash qa/visible.sh` from the checkout root. It compiles the target and replay
as C99, checks imports, then exercises seeds 1–30. If Node is available it also
runs the browser listeners against a synthetic DOM. No packages are required.
Run `node qa/visible/BrowserReplay.cjs` on Node 20+ to require that check.

The self-test supplies simulated events directly to these targets. It does
not prove Studio dispatched them. Keep the Studio Journey run, synthetic DOM,
desktop window, browser, test audio and real mic results separate.

## Using the C target from a synthetic port

Link `Shop.c` and include `Shop.h`. Call `shop_init` with the seed and the exact
expected HTTPS homepage. Advance `shop_tick` on the trial's monotonic millisecond
clock, including while waiting. Look up address and search field centers with
`shop_point` in 800 × 480 local points. The search point has a negative x until
the homepage loads. Odd seeds place the search field on the left. Even seeds
place it below and to the right of a decoy. Use `shop_relocate` to exchange them.

Feed only the input the port actually received. Call `shop_move`, `shop_click`,
`shop_type` per delivered chunk, `shop_clear` for keyboard replacement and
`shop_return`. Call `shop_bypass` for any paste, AX mutation or shortcut. A
failed action or full log invalidates the trial. The target never decides
whether the controller was allowed to act.

- `shop_verified` requires one search submission, matching input, a later
  matching render and the preceding pointer, focus, key and navigation events.
- `shop_revised` requires both ordered submissions when correction follows
  delivery. Replacing a draft discards any pending obsolete render.
- Call `shop_stop` at the fence. Assert `shop_stopped_clean` and the expected
  submission count independently. A request delivered before Stop may render.
- `bash qa/visible.sh --trace 7` prints target event metadata for one
  correction before Return. Field IDs are 1 for address, 2 for search and 3
  for the decoy. Ordinal counts searches only. Durations use simulated time.

The mock composer takes only run-local chat, clip and version numbers. Fixture
clips share a name. Their sizes differ. Compare the acceptance, upload and
unsent text independently. A pending or rejected attachment can have a draft.

## Separate manual targets

For a later authorized disposable profile, `bash qa/visible.sh --build-only`
compiles `build/VisibleFixture` on macOS without opening it. The first argument
selects `shop`, `move`, `composer` or `reject`. The second is an unsigned seed.
The window observes its own AppKit input. Its address bar is simulated. It
has no browser origin, Send action, real files, checkout or network client.
The event stream on stdout contains IDs and times. A display request still
needs independent observation before claiming desktop completion.

The two files in `browser/` can instead be served unchanged at the root of each
of two separately approved disposable HTTPS origins. This repository supplies
no server or certificate. The page reads optional per-tab session storage keys
`fixtureSeed` (unsigned integer string) and `fixtureMove` (`1` swaps controls at
the first search hover). For paired trials set these before a fresh navigation.
Otherwise record the random seed shown on the page. Do not append a query or
fragment. Both invalidate the trial.

After a trial, `window.fixtureEvents()` returns a copy of the page's in-memory
receipts. Check entry, delayed readiness, pointer arrival, press, focus, click,
keys and input, submission count, then the render ID after two frame callbacks.
Reject any invalid event. Independently compare the expected query with the
field, heading and title. The page cannot witness the browser's address bar,
verify OS event provenance or prove a frame reached the display. Correlate
those steps with separate evidence. Neither a page render nor a sample price
establishes an applied price filter.
