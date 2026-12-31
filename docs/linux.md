# BloodDrive on Linux

Run visual guidance on an X11 desktop or check an agent’s requests without a display. A supported local X11 session can also share one screenshot per approval. The Linux server uses the same Blood schemas, JSON-RPC parser, argument checks and stdio transport as the Mac app. It has no input injection, microphone, account setup, provider connection or menu bar.

Mac Dock and browser actions are outside this server. An MCP request to move the guide cursor only updates the overlay. Each capture request needs its own approval. A portable test on macOS checks shared code only. Verify each native Linux target on Linux.

## Build from source

Use Bash, Clang 16 or newer, LLD, and a native [Blood 0.0.28 compiler](https://github.com/anomalyco/blood/releases/tag/v0.0.28) for your CPU. Keep the extracted toolchain together. Put `blood` on PATH or set `BLOOD` to its absolute executable path. Run the commands below from the directory containing `package.blood`. The build runs VM tests, guarded native tests and a headless stdio check offline. It installs nothing.

The overlay needs an X11 session with the Shape extension and a working `DISPLAY`. On Debian and Ubuntu the additional build dependencies are `build-essential`, `pkg-config`, `libcairo2-dev`, `libx11-dev`, `libxext-dev`, `libxrender-dev`, `libxi-dev` and `libjpeg-dev`. A font such as `fonts-dejavu-core` is useful for labels. Native Wayland is unsupported. XWayland can restrict where the overlay appears, and screen sharing is disabled there.

```sh
./scripts/build-linux.sh --x11
./build/linux/blooddrive --demo
```

The demo shows several visual guides and exits. For a live check, keep the pipe open for three seconds after drawing a ring.

```sh
{
  printf '%s\n' '{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"draw_ring","arguments":{"x":0.65,"y":0.45}}}'
  sleep 3
} | ./build/linux/blooddrive --mcp
```

## Connect an MCP client

Set the command to the absolute path of `build/linux/blooddrive` and the argument to `--mcp`. Keep stdin open while using the overlay. The server reads one UTF-8 JSON message per line and exits on EOF. Only connect trusted clients. A connected agent can draw arbitrary text over other windows.

Each guide replaces the previous one. Coordinates range from 0 to 1, measured from the top left of the default X11 screen. The overlay lets clicks pass through, and the pointer tool leaves the system mouse in place.

| Tools | Effect |
| --- | --- |
| `cursor_move`, `draw_arrow` | Mark a target at x, y. |
| `draw_ring`, `draw_highlight`, `draw_box` | Emphasize a region with optional fractional width and height. |
| `overlay_caption`, `draw_label` | Show text at the center or near a target. |
| `overlay_clear` | Remove the current guide. |
| `screen_info` | Return the X11 screen dimensions in pixels. |
| `screen_capture` | Request a single JPEG through the local approval prompt on supported X11 displays. |

## Share a screenshot

**The default X11 screen may span multiple monitors.** Hide private windows and notifications first. The connected client can store or forward an approved screenshot. BloodDrive returns it over the client’s local pipe and does not save a file.

Each request opens **Share one screenshot?**. Check the screen number and dimensions. Choose **Share once** with a physical pointer to approve this request. Choose **Deny**, press Escape in the prompt or wait 15 seconds to decline. While the prompt is open, drawing and additional capture requests are blocked. A matching MCP cancellation or client disconnection dismisses the prompt.

The prompt and visual guide disappear before capture. The JPEG has a maximum long edge of 1,920 pixels and a 4 MiB size limit. Metadata describes the original screen, so target normalized coordinates even if the image is smaller.

Approval requires local X11 with XInput 2, a compatible TrueColor screen and a physical pointing device identifiable by X11. The adapter rejects keyboard approvals and simulated XTEST or XSendEvent clicks. A virtual display can exercise the prompt without a physical device, but approval will fail. Use a trusted X11 session because other applications on the same X server share access to the desktop. See [capture requirements and tests](../linux/CAPTURE.md) for details.

## Run without a display

Both builds accept `--mcp-headless`. A headless-only build skips the X11, Cairo and JPEG dependencies. Each build replaces the same output executable. Use separate checkouts or copy each binary under a distinct name before building the other target.

```sh
./scripts/build-linux.sh --headless
printf '%s\n' '{"jsonrpc":"2.0","id":1,"method":"tools/list"}' |
  ./build/linux/blooddrive --mcp-headless
```

Headless mode checks drawing requests against the same schemas and reports a simulated 1352 × 878 screen. No window opens. It publishes nine tools, omits `screen_capture` from discovery and rejects direct calls to it.
