# Independent offline targets

Run `bash qa/visible.sh` from the checkout root. It compiles the target and replay
as C99, checks imports, then exercises seeds 1–30. If Node is available it also
runs the browser listeners against a synthetic DOM. No packages are required.
Run `node qa/visible/BrowserReplay.cjs` on Node 20+ to require that check.

The self-test supplies simulated events directly to these targets. It includes
Storefront receipt tests for missing and reordered steps, mixed senders, wrong
keys, out-of-band edits and duplicate submission. Keep the Studio Journey run,
synthetic DOM, desktop window, browser, test audio and real mic results separate.

## Local Mac delivery

Run `bash qa/visible.sh --build-only` from the checkout to build the manual
fixtures and the local input driver. This checks imports and the ad hoc signatures
of `build/Storefront.app` and `build/VisibleSmoke` without opening either.
Rebuild after changing native input code. Record the exact source revision and
binary hash for each trial. Both commands below are separate opt-in desktop runs.

### Test physical delivery without a provider

On an authorized, unlocked Mac with existing Accessibility and input posting
access, run `bash qa/visible.sh --device`. The driver checks access without
requesting it. A denial or Secure Input blocks the trial. The driver may have
different permissions from an installed Studio build.

1. Check the fixed click, text and Return shown in Storefront. Click **Start
   local input test** within 60 seconds or close the window to cancel.
2. Leave the Mac pointer still. Watch for the ruby cursor, arrival ring and
   focus on **Search catalog**. The order history field must remain empty.
   Look for the exact query and a single result. Moving the pointer or pressing
   a key during the run should cancel remaining input.
3. Expect `hover → press → focus → input → input → submit → display` in stdout.
   The two cumulative lengths are 16 and 24 bytes. The last two rows must have
   one submission each. The driver waits another 1.2 seconds for unexpected
   events before closing its child. Any failure ends the run without retrying.

The driver uses Studio's production marker, hardware takeover detector and
guarded app-directed input primitives. It accepts no destination, coordinates,
text or key from the command line. Only its own foreground Storefront child
can receive input. The field center comes from that child's window. No screen
capture, microphone, planner, browser, general-control grant or bar is involved.
The pointer check compares samples during this run.

### Test the ordinary bar and screen workflow

With separate authorization for full-display sharing and planner requests, use
an otherwise empty test desktop. Run `bash qa/visible.sh --storefront`. This
opens only the local target. Keep Storefront frontmost and use the candidate's
ordinary bar. Include both quotation marks in the request below.

> Click Search catalog, type “running shoes under $100” and press Return once

For a separate trial from a fresh window, split the request into two tasks.

1. `Click Search catalog and type running shoes under $100`
2. After checking the field, `Press Return once`

Check the target and provider on each **Start Task** panel. Approve only the
expected field, exact text and Return in their respective reviews. Cancel an
unexpected action. A fresh trial needs a fresh window. Do not repeat an
uncertain submission. The fixture has no network or browser connection.
Studio may send the approved display and request to its planner.

In both trials Storefront checks event metadata on its own window, editor
contents after each key chunk, the native Return action and a later display
refresh while the window is visible. Stdout includes timing, event names,
lengths and submission counts. Reject any `invalid` event, including one
after `display`. Independently inspect the rendered heading and sample item.
Event tags identify the expected posting convention but cannot authenticate
a sender. A display refresh cannot prove the user saw an unobstructed result.
The synthetic price cannot verify a filter or a real search.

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
