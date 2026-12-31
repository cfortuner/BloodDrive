<p align="center"><img src="Resources/AppIcon.svg" width="108" alt="BloodDrive"></p>
<h1 align="center">BloodDrive</h1>
<p align="center">An animated desktop overlay written in Blood for Apple Silicon Macs.</p>

**Point at something on your screen.** Type `label here Export`, press Return and move your mouse to a button. After three seconds a ruby pointer draws an arrow from your label to that button. You can still use the app underneath.

<p align="center">
  <img src="docs/overlay.gif" width="540" alt="The ruby pointer draws an arrow to the command bar, circles a label and drags a sample chart as captions appear.">
  <br>
  <sub>Tour highlights rendered by BloodDrive on a synthetic desktop.</sub>
</p>

BloodDrive Studio is an offline interaction preview. Its cursor, voice meter and window drag are simulated. It never reads screen pixels, records audio, controls another app or contacts a model. It reads the mouse position to place annotations and respond to hover. No account, API key, Screen Recording or Accessibility grant is required.

## Run on macOS

Use macOS 15 or later on Apple Silicon, Apple’s Command Line Tools, and [Blood 0.0.28](https://github.com/anomalyco/blood/releases/tag/v0.0.28).

```sh
git clone https://github.com/cfortuner/BloodDrive.git
cd BloodDrive
bash scripts/fetch-blood.sh
./Try.command
```

The optional fetch script downloads the pinned Apple Silicon release and verifies its SHA-256 and signature in `.blood/toolchain`. Skip that step if Blood 0.0.28 is already on your PATH, or set `BLOOD` to the compiler path. The build runs offline. It creates a locally signed, unnotarized app at `build/BloodDrive Studio.app`. Quit a running copy before rebuilding.

## Try the overlay

The 32-second tour starts on launch. Drag the bar to move it. Click its text area, type a command and press Return. Click the small label below the bar to advance, or to restart the tour when idle. The square stops an active scene. Hover over a note to reveal its close button.

From the droplet in the Mac menu bar, choose **Place a Label…** to start with the command filled in. Enter just the label, press Return and point. **Point Here in 3 Seconds** draws an arrow without text. The countdown follows the pointer across displays. The same menu has playback controls, Light Captions, Reduce Motion and Quit.

**Control–Option–B** toggles the bar. If that shortcut is occupied, the app tries adding Shift, then Command. The droplet menu shows the active shortcut. Escape cancels an edit when the text field has focus.

| Try | What happens |
| --- | --- |
| `tour` | Play the guided sequence. |
| `text Hello, world` | Reveal your words in an animated caption. |
| `light Hello`, `dark Hello` | Set the appearance of one caption without changing the menu preference. |
| `cursor` | Watch a virtual pointer glide and pulse. |
| `red arrow`, `ring`, `highlight`, `box` | Draw an example using the chosen tool. |
| `ring here`, `red box here` | Mark a spot at the end of the three-second countdown. |
| `label here Export` | Point to a control during the countdown. An arrow connects the exact spot to a label that fits beside it. |
| `drag` | Move a sample chart window with the virtual pointer. |
| `voice` | See a simulated voice interaction. The microphone stays off. |
| `pause`, `resume`, `next`, `repeat` | Control playback. |
| `stop`, `clear` | Stop keeps the last scene for replay. Clear forgets it. |
| `help` | Show a quick command guide. |

Plain text becomes a caption. Use the `text` prefix to display a word that would otherwise run a command. The editor accepts up to 4 KB of UTF-8. A long caption is shortened to fit the display.

## How it works

- [Blood application](src/main.blood) runs the event loop and controls redraws. [Session](src/session.blood) interprets events and [scene](src/scene.blood) turns them into drawing commands.
- [The timeline](src/timeline.blood) supplies deterministic cues. The bar, caption layout, grapheme reveal, vector ink, cursor motion, chart and palette live in [src](src).
- [mac](mac) is the platform boundary. Objective-C binds AppKit panels, text editing, the Carbon shortcut and Core Graphics/Core Text drawing. No Swift application or background server is required.

## Verify a change

```sh
./Build.command
bash qa/render.sh
bash qa/smoke.sh
bash qa/integration.sh
```

The build runs the Blood tests and verifies the signed bundle. The rendering harness runs the same Blood loop with a deterministic clock on a synthetic desktop and checks pixels at key frames.

The last two commands require an unlocked Mac. The smoke test opens its own panels and checks native events, menu states, editing and shortcut registration. The integration test runs the Blood app with in-process input and checks the animated caption, dismissal, dragging, shortcut handling and timed placement. Add `--export` to the integration command to save PNGs of its own views under `build/`. Check the physical shortcut separately in another app.

Use `BACKDROP=light bash qa/render.sh` to check the same scenes on a light background. Set `VERIFY_REUSE=1` to render every frame and confirm that the desktop artwork stays pixel-identical whenever Blood asks AppKit to redraw just the controls.

To export a silent Retina demo from the renderer, use `MOVIE=1 FPS=60 bash qa/render.sh` with an existing FFmpeg installation that supports libx264. The app itself has no FFmpeg dependency.

For a local ZIP, run `bash scripts/package-zip.sh`. It builds a fresh app, unpacks the archive into a temporary folder, checks the signature and executable, and writes the ZIP and its SHA-256 file in `build/`.

[MIT license](LICENSE)
