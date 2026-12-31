# BloodDrive Design System · 0.1

**Start with Studio.** Keep the bar charcoal and the pointer ruby. Save the glass, ripples and condensed lettering for the places where BloodDrive owns the whole frame. In a working session, each mark should help someone find one thing on their own screen.

## From a BloodDrive checkout

From the repository root, install the preview dependencies once with `npm ci --prefix design --ignore-scripts`. Run `bash qa/design.sh`, then open `design/index.html`. This builds the kit and checks the generated Blood file, Knobs settings, JavaScript and archives. The preview build uses Node 20+, npm, zip and unzip. The native build stays independent of these tools.

The editable source for shared values is [tokens/blooddrive.json](tokens/blooddrive.json). To change a shared value, run these commands from the repository root after editing the JSON.

```sh
node scripts/design-tokens.mjs --write
bash qa/design.sh
./Build.command
BACKDROP=dark bash qa/render.sh
BACKDROP=light bash qa/render.sh
```

Review and commit the JSON and `src/design_tokens.blood` together. Running the generator without `--write` checks for drift and leaves the checkout unchanged. The icon and license come from the app during the preview build. Generated HTML, CSS tokens, web component and ZIP files stay out of Git.

The generator selects the native palette, bar widths, listening size, caption metrics, marker opacity, guide dimensions, pointer rim, timing values, voice meter peaks and lens rates. The Mac renderer still owns paths, easing functions, font shaping, hit testing and state changes. Keep curve samples in the JSON aligned when changing those functions in Blood. The Linux X11 renderer has its own drawing code. Neither client runs the web kit.

## Use the kit

The full kit includes `index.html`. Open it directly in a modern browser. It works offline, and the current theme and motion preference are stored locally when the browser permits it. The examples use simulated input and never request a microphone, screenshot or model connection.

- **Motion** has twelve previews. Click a preview for its full clock, source, reduced alternative and copyable timing values. The number on the card is the main movement. For example, a 220 ms glide and a 270 ms press beginning at 240 ms take 510 ms together.
- **Components** lets you type, press Return, try the microphone state or stop a simulated session. The meter slider supplies a synthetic RMS level. HTML snippets are visual markup. Wire actual consent, state, focus and stop handling in the host.
- **Colors** offers swatches, CSS references and calculated text contrast. **Typography** previews your own words across the scale.
- **Themes** compares the same scene three ways. **Assets** and **Export kit** provide a smaller resources archive with the files needed to reuse the design. The full project archive also includes the interactive page, authoring sources and build tools.

## Tune motion with Kit Langton’s Knobs

Open any motion card. The embedded [Knobs panel](https://github.com/anomalyco/knobs) uses the official `@kitlangton/knobs` 0.3.0 package. Drag a row or use its arrow keys to tune and replay the preview. Use the plus sign to keep a named variation in this browser. Undo and Reset are in the panel header. Reduce Motion keeps the specimen at its final frame.

**Save tokens** downloads a complete `blooddrive.json` with this preview’s settings. Each card starts from the kit defaults. A download captures the current card’s edits only. In a checkout, review the changed values and apply them to `design/tokens/blooddrive.json` before regeneration. The browser cannot change the app or your source files. The waveform and ripple affect only brand examples.

The HTML includes the MIT notices for Knobs and its rolling-number dependency. The exported web component and packaged desktop app contain no tuning UI.

## What comes from the product

The visual baseline is BloodDrive Studio 0.5.0 at `2a8f796`. The native defaults match that version. Opening the library and changing preview controls leaves app preferences untouched.

| Surface | Decision | Native source under src |
| --- | --- | --- |
| Bar | 240 × 36 pt idle, 462 × 36 pt filled draft, 88 × 27 pt compact listening. Constrain to the screen. | `session.blood`, `bar.blood` |
| Voice | Show the six-lobed lens when listening is ready. In a metered state, four stems follow one level. Silence holds at 3 pt. | `bar.blood` |
| Live sessions | Pair the live indicator with Watching or Controlling and an accessible Stop action. Keep them present with reduced motion. | `bar.blood`, `main.blood` |
| Pointer | Use the white rim and stable tip. Fly along a direct path to one target. Bend inward only when switching guides. | `cursor.blood`, `transitions.blood` |
| Guidance | Ring for one control, arrow for a distant target, highlight for a phrase, box for a group. Avoid covering the destination. | `scene.blood`, `ink.blood`, `guidance.blood` |
| Captions | Preserve word breaks and reveal whole graphemes. Dark uses 19.84/29 pt, light uses 25/36 pt. | `caption.blood`, `theme.blood` |

**Studio** groups the native dark-caption values. **Paper** groups light captions and deeper ink with the same charcoal bar. These names and the surrounding library surfaces are kit conventions. **Oxblood** (key `noir`) is a warm proposed third theme. Use the existing system type for live assistance. Display serif, poster treatments, the new droplet mark and the supporting spacing scale are proposals.

The web examples approximate the native renderer. They enlarge small marks for inspection and simplify light, pen pressure, caption layout and host positioning. The dashed routes, targets, sample file controls, brief bar rise, 2.4 s lens sampling window and brand artwork belong to the preview. Studio uses a continuing lens while listening. The large waveform and contact ripple are decorative studies. Never use them to signal recording, consent or successful completion.

## Reuse a motion

`blood-motion.js` contains all twelve specimens as a dependency-free Web Component. Include it once on the page. The element scales to its container and inherits the operating system's reduced-motion preference.

```html
<script defer src="./blood-motion.js"></script>
<blood-motion name="glide" theme="studio" autoplay
  role="img" aria-label="A ruby pointer lands and presses"></blood-motion>
```

Names are `glide`, `wave`, `ring`, `lens`, `bar`, `caption`, `arrow`, `highlight`, `box`, `change`, `press` and `ripple`. Themes are `studio`, `paper` and `noir`. Omit `autoplay` to show the last frame. Add `still` to force a static specimen. Set `--bd-preview-bg: transparent` for a clear backdrop. Use a meaningful label or `aria-hidden="true"` for purely decorative artwork.

Call `play()` to restart, `pause()` to stop, `play(element.time)` to resume or `seek(ms)` to inspect one frame. The `duration` property is in milliseconds. Playback runs once and fires `finish` after the last animated frame. Product logic should work even when animation is suppressed.

## Reuse tokens and controls

Load the generated variables before the component styles. Place `data-bd-theme` on the page or a subtree. The CSS uses one reference pixel per desktop point before preview scaling. To use Anton, declare an `@font-face` pointing to `assets/Anton-Regular.ttf`. The remaining families resolve locally.

```html
<link rel="stylesheet" href="tokens/blooddrive.css">
<link rel="stylesheet" href="src/components.css">
<section data-bd-theme="paper">
  <span class="bd-caption">Choose Export</span>
  <mark class="bd-marker">Quarterly report</mark>
</section>
```

Use `--bd-color-ruby` for an invariant pigment and `--bd-stroke` for theme-aware ink. Type styles pair `--bd-font-dark` with `--bd-track-dark`. Layout variables include `--bd-space-12` and `--bd-radius-panel`. Durations such as `--bd-ms-glide` already include ms in CSS. The JSON uses numbers. Lens spin and pulse are angular rates in radians per second.

For custom geometry use `src/motion.js` and the parsed contents of `tokens/blooddrive.json`. In a browser, load the helper as a classic script and supply the JSON through your own data loader. In Node use CommonJS.

```js
const tokens = require('./tokens/blooddrive.json')
const motion = require('./src/motion.js')(tokens)
const sample = motion.sample(120, false)
const x = 40 + (210 - 40) * sample.flight
const size = sample.scale
const visible = motion.caption('Choose Export').at(320)
const stems = motion.meter(125)
```

All curves sample elapsed time. The second argument of `sample` and `caption(...).at` requests the final reduced-motion state. The caption helper uses `Intl.Segmenter` where available and falls back to code points on older hosts. Use a grapheme-aware host for production captions. Keep the active state legible independently of a transition.

## Visual direction and credits

The eight original film references informed three design choices. BLOOD and Tomorrow inspired glass and scale. BLOODSHOT, Switchblade and Blood-Hex informed the relationship between contact, type and timing. Automations, Darkline and Tear informed the deadpan desktop study. All examples use original or project artwork. The package contains no footage, characters, voices or soundtracks from the references.

`assets/AppIcon.svg` is the Studio icon. The pointer silhouette, lens and timing adaptations follow Studio. Retain `assets/Studio-LICENSE.txt` with them. Anton is bundled with its SIL Open Font License in `assets/OFL.txt`. The separate droplet mark and glass scene are design studies. The glass scene is rendered by `tools/ruby.cpp` from geometry and procedural waves.

## Maintain the full kit

Edit `tokens/blooddrive.json` and the files under `src/`. Use Node 20 or newer with the system `zip` and `unzip` utilities. Opening the prebuilt HTML works offline. For a fresh source build, install the pinned preview dependencies first.

```sh
npm ci --ignore-scripts
node tools/build.mjs
node tools/check.mjs
```

The build regenerates `tokens/blooddrive.css`, `blood-motion.js`, `index.html` and `BloodDrive-Design-Kit.zip`. The check covers timing curves, reduced states, graphemes, generated script syntax and packaged files. The smaller resource ZIP intentionally omits build tools. To regenerate the optional art, compile `tools/ruby.cpp` with C++17 and run it with arguments `1000 3`. It writes a 3000 × 1000 PPM to standard output. Encode with `cwebp -q 95 -m 6`.
