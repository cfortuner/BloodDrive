<p align="center"><img src="Resources/AppIcon.svg" width="108" alt="BloodDrive"></p>
<h1 align="center">BloodDrive</h1>
<p align="center">An animated desktop overlay written in Blood for Apple Silicon Macs.</p>

**Point at something on your screen.** Open the bar, type `arrow here`, press Return and move your mouse to a target. After three seconds a ruby pointer draws an arrow there. You can still use the app underneath.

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

The tour starts on launch. Drag the bar to move it. Click its text area, type a command and press Return. Click the small label below the bar to advance, or to restart the tour when idle. The square stops an active scene. Hover over a note to reveal its close button. The droplet menu contains the same tools, playback controls, light captions, reduced motion and Quit.

**Control–Option–B** toggles the bar. If that shortcut is occupied, the app tries adding Shift, then Command. The droplet menu shows the active shortcut. Escape cancels an edit when the text field has focus.

| Try | What happens |
| --- | --- |
| `tour` | Play the guided sequence. |
| `text Hello, world` | Reveal your words in an animated caption. |
| `light Hello` | Show a light caption. |
| `cursor` | Watch a virtual pointer glide and pulse. |
| `red arrow`, `ring`, `highlight`, `box` | Draw an example using the chosen tool. |
| `blue ring here` | Place a ring at your mouse after three seconds. Keep the target on the display with the bar. |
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
```

The build runs the Blood tests and verifies the signed bundle. The rendering harness runs the same Blood loop with a deterministic clock on a synthetic desktop and checks pixels at key frames. The Mac smoke test briefly opens its own windows and dispatches events to them. Check the physical shortcut separately in another app.

To export a silent Retina demo from the renderer, use `MOVIE=1 FPS=60 bash qa/render.sh` with an existing FFmpeg installation that supports libx264. The app itself has no FFmpeg dependency.

[MIT license](LICENSE)
