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
| 3 or 4 finger swipe left/right | Switch Space (⌃→ / ⌃←) |
| 3 or 4 finger swipe up/down | Mission Control (⌃↑) / App Exposé (⌃↓) |

A thumb or palm resting on the bottom 8 mm of the pad is ignored until it moves.
Pinch to zoom isn't supported, because macOS gives other apps no public way to create zoom gestures.

## Build and install

```bash
./build.sh --install
```

This builds a universal (Apple Silicon + Intel) `build/T1Driver.app`, copies it to `~/Applications`, and launches it.
On first launch, grant **Input Monitoring** (to read the pad) and **Accessibility** (to move
the pointer) in System Settings → Privacy & Security. Because the app is signed with a
requirement that only checks its bundle ID, rebuilding keeps those permissions.

Use **Open at Login** in the menu-bar icon to start it automatically.

## Settings

The menu-bar icon has toggles for tap to click, natural scrolling, swipes, pointer speed and
scroll speed. Finer adjustments take effect on the next touch, with no rebuild needed:

```bash
defaults write local.T1Driver pointerMinGain -float 3.5   # pointer points per mm when moving slowly
defaults write local.T1Driver pointerAccel -float 0.10    # acceleration
defaults write local.T1Driver scrollMinGain -float 6      # scroll pixels per mm
defaults write local.T1Driver momentumFriction -float 2.6 # higher = shorter coasting
defaults write local.T1Driver restingEdge -float 8        # bottom-edge palm zone in mm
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
