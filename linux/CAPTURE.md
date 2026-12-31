# One-shot screen sharing on X11

Use the [Linux X11 build](../docs/linux.md) with a trusted local desktop and a trusted MCP client. The client can save or forward any image it receives.

## Review a request

1. When **Share one screenshot?** appears, check the screen number and size. The image covers the entire default X11 screen. This may include several monitors, private windows and notifications. Hide sensitive material first.
2. Choose **Deny**, close the prompt, press Escape while it has focus, or wait 15 seconds to decline. Every new request needs a fresh decision.
3. To approve, wait for the prompt to remain fully visible, then press and release the primary mouse button on **Share once**. A click during the first 650 ms after the prompt is painted cancels the request. Keyboard input cannot approve sharing.

BloodDrive hides its own guide while approval is pending. After approval it destroys the dialog, waits 250 ms for the compositor, checks that the guide window is still unmapped and reads the root window once. A compositor can still present an older frame. The guide returns after completion or cancellation.

The JPEG preserves orientation and aspect ratio to integer pixel precision. The encoder samples down to a maximum long edge of 1,920 pixels at quality 85, with a 4 MiB output limit. BloodDrive returns the image through MCP over standard I/O. The native module clears its pixel buffer and wipes its JPEG buffer after copying or cancellation. It writes no screenshot files or image logs. The client controls any subsequent handling of the response.

## Compatibility and trust

The tool requires a local X11 display using a local display name such as `:0` or `unix:0`, XInput 2, and a TrueColor screen at least 528 × 260 pixels with at most 25,165,824 pixels. Changing screen dimensions during a request prevents capture. Headless mode, Wayland and detected XWayland sessions lack support.

The prompt checks both button events for the same XInput pointer and verifies that its device node names a local `/dev/input/eventN` character device. This checks file metadata only. The prompt rejects XSendEvent, XTEST, pointer emulation flags and input with unverifiable provenance. Virtual desktops and some accessibility tools or remappers may be unable to approve even if the prompt appears.

**X11 provides limited isolation between applications.** These checks cannot authenticate a person or defend against a hostile X server, a compromised desktop, kernel-level virtual input devices or applications able to tamper with the display. Use a separate trusted desktop session for sensitive work.

## Test without reading the desktop

The native test uses an in-memory color fixture and replaces the screen read with an immediate abort. The optional dialog tests run only on isolated Xvfb. They exercise guide hiding and restoration, cancellation, expiry, window destruction, Escape and rejection of simulated clicks. They never grant consent. An actual hardware approval and compositor behavior still need separate manual verification on a trusted X11 desktop.

From the project root, use the X11 build dependencies plus the XTest development library, Xvfb and xauth. On Ubuntu these extra packages are `libxtst-dev`, `xvfb` and `xauth`.

```sh
mkdir -p build/linux
cc -std=c11 -O2 -Wall -Wextra -Werror linux/capture_test.c \
  $(pkg-config --cflags --libs cairo-xlib x11 xext xrender xi libjpeg xtst) \
  -lm -o build/linux/capture_test
./build/linux/capture_test
env -u WAYLAND_DISPLAY -u XDG_SESSION_TYPE BLOODDRIVE_XVFB_TEST=1 \
  xvfb-run -a ./build/linux/capture_test --x11
```
