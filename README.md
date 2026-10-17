# T1 Driver

A small menu-bar app that makes the **ProtoArc T1 / T1 Plus** touchpad (and other Windows
"Precision Touchpad" devices) work on macOS.

macOS sees the T1 as a digitizer that reports raw finger positions, and it has no driver that
turns those into cursor movement. This app opens the pad, switches it into touchpad mode
(feature report `0x0F = 3`), reads the finger reports, and posts mouse, scroll and key events.

## Gestures

| Gesture | Action |
| --- | --- |
| 1 finger | Move pointer |
| Press the pad | Click; two fingers together = right click |
| Tap / 2-finger tap / 3-finger tap | Left / right / middle click (can be turned off) |
| Tap, then touch again and move | Drag |
| Hold the pad down and move | Drag |
| 2 fingers | Scroll, with momentum |
| Pinch with 2 fingers | Zoom (can be turned off) |
| 3 or 4 finger swipe left/right | Switch Space (⌃→ / ⌃←) |
| 3 or 4 finger swipe up/down | Mission Control (⌃↑) / App Exposé (⌃↓) |

A thumb or palm resting on the bottom 8 mm of the pad is ignored until it moves.
Pinch to zoom works in apps that support trackpad zooming, such as Safari, Preview, Photos and Maps.
macOS has no public way for an app to create this gesture, so T1 Driver posts the same undocumented
gesture event a Mac trackpad sends; a future macOS update could break it.

## Install

Requires macOS 13 or later, on an Apple Silicon or Intel Mac.

1. Pair the touchpad in **System Settings → Bluetooth**. It connects even though it doesn't work yet.
2. Download `T1Driver-<version>.zip` from the [Releases page](https://github.com/MichaelScottsman/T1driver/releases),
   unzip it, and move **T1Driver.app** to your Applications folder.
3. Open it. Because the app is unsigned, macOS blocks it the first time; see
   [Opening an unsigned app](#opening-an-unsigned-app).
4. Grant the two [permissions](#permissions) it asks for.
5. Click the hand icon in the menu bar and choose **Open at Login** so it starts automatically.

### Opening an unsigned app

T1 Driver isn't signed with an Apple Developer ID or notarized by Apple, so macOS refuses to open
it the first time. The full source is in this repo if you'd like to check it first. You can also
[build it yourself](#build-from-source), which skips this step entirely.

**macOS 15 Sequoia and later**

1. Double-click **T1Driver.app**. macOS says *"Apple could not verify 'T1Driver' is free of malware…"*.
   Click **Done**.
2. Open **System Settings → Privacy & Security** and scroll down to **Security**. Next to the
   message about T1Driver, click **Open Anyway** and enter your password. The button only appears for
   about an hour after you try to open the app.
3. Open **T1Driver.app** again and click **Open Anyway** in the dialog.

**macOS 13 Ventura and 14 Sonoma**

Control-click (or right-click) **T1Driver.app**, choose **Open**, then click **Open** in the dialog.

**Any version, from Terminal**

Remove the quarantine flag that macOS adds to downloads, then open the app normally:

```bash
xattr -dr com.apple.quarantine /Applications/T1Driver.app
```

This also fixes the message *"T1Driver is damaged and can't be opened"* if you ever see it.

You only need to do this once for each version you download.

### Permissions

On first launch T1 Driver asks for two permissions. Turn on **T1Driver** in each list under
**System Settings → Privacy & Security**:

- **Input Monitoring** lets it read the touchpad. macOS describes this permission as "receive
  keystrokes from any application", but T1 Driver only opens touchpads, never keyboards.
- **Accessibility** lets it move the pointer, click and scroll.

Until both are granted, the menu-bar icon is dimmed, and its menu lists what's missing with shortcuts
to the right settings pages. If the touchpad still doesn't respond after granting both, choose
**Quit T1 Driver** from the menu and open the app again.

If a permission is switched on but has no effect (this can happen after replacing the app with a new
version), select T1Driver in that list, remove it with the **–** button, then reopen the app and grant
the permission again.

### Build from source

Requires the Xcode Command Line Tools (`xcode-select --install`).

```bash
./build.sh --install
```

This builds a universal (Apple Silicon + Intel) `build/T1Driver.app`, copies it to `~/Applications`,
and launches it. Apps you build yourself aren't quarantined, so the Gatekeeper steps above don't apply;
you still need to grant the two permissions. Because the app is signed with a requirement that only
checks its bundle ID, rebuilding keeps those permissions.

## Settings

The menu-bar icon has toggles for tap to click, natural scrolling, swipes, pinch to zoom, pointer
speed and scroll speed. Finer adjustments take effect on the next touch, with no rebuild needed:

```bash
defaults write local.T1Driver pointerMinGain -float 3.5   # pointer points per mm when moving slowly
defaults write local.T1Driver pointerAccel -float 0.10    # acceleration
defaults write local.T1Driver scrollMinGain -float 6      # scroll pixels per mm
defaults write local.T1Driver momentumFriction -float 2.6 # higher = shorter coasting
defaults write local.T1Driver restingEdge -float 8        # bottom-edge palm zone in mm
defaults write local.T1Driver pinchGain -float 1.0        # zoom speed
```

All tunables, with their defaults, are listed in `Sources/Support.swift`.

## Troubleshooting

The log is at `~/Library/Logs/T1Driver.log` (menu → Show Log). Turn on **Debug Logging** to
record every raw report and recognised gesture.

## Files

- `Sources/HIDDescriptor.swift`: HID report descriptor parser and precision touchpad layout
- `Sources/Touchpad.swift`: device discovery, touchpad-mode setup, and report → frame decoding
- `Sources/GestureEngine.swift`: pointing, clicking, tapping, scrolling and swipes
- `Sources/EventOutput.swift`: posts the synthetic mouse, scroll and key events
- `Sources/main.swift`: menu-bar app, permissions and settings menu
