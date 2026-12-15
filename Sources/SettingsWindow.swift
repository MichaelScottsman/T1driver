import AppKit
import SwiftUI

final class SettingsWindowController {
    static let shared = SettingsWindowController()
    private var window: NSWindow?

    func show() {
        if let window {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let hosting = NSHostingController(rootView: SettingsView())
        let window = NSWindow(contentViewController: hosting)
        window.title = "T1 Driver Settings"
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.setContentSize(NSSize(width: 480, height: 620))
        window.center()
        window.isReleasedWhenClosed = false
        self.window = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}

private struct SettingsView: View {
    @AppStorage("tapToClick") private var tapToClick = true
    @AppStorage("tapToDrag") private var tapToDrag = true
    @AppStorage("dragLock") private var dragLock = false
    @AppStorage("secondaryClickMode") private var secondaryClickMode = "twoFinger"
    @AppStorage("threeFingerTapAction") private var threeFingerTapAction = "middleClick"
    @AppStorage("smartZoom") private var smartZoom = false
    @AppStorage("naturalScrolling") private var naturalScrolling = true
    @AppStorage("pinchToZoom") private var pinchToZoom = true
    @AppStorage("threeFingerDrag") private var threeFingerDrag = false
    @AppStorage("threeFingerSwipes") private var threeFingerSwipes = true
    @AppStorage("swipeFingerCount") private var swipeFingerCount = "threeOrFour"
    @AppStorage("swipeUpAction") private var swipeUpAction = "missionControl"
    @AppStorage("swipeDownAction") private var swipeDownAction = "appExpose"
    @AppStorage("swipeLeftAction") private var swipeLeftAction = "spaceRight"
    @AppStorage("swipeRightAction") private var swipeRightAction = "spaceLeft"

    @AppStorage("pointerSpeed") private var pointerSpeed = 1.0
    @AppStorage("scrollSpeed") private var scrollSpeed = 1.0
    @AppStorage("swipeDistance") private var swipeDistance = 18.0
    @AppStorage("restingEdge") private var restingEdge = 8.0
    @AppStorage("tapMaxTime") private var tapMaxTime = 0.22
    @AppStorage("tapMaxTravel") private var tapMaxTravel = 2.5
    @AppStorage("pointerMinGain") private var pointerMinGain = 3.5
    @AppStorage("pointerAccel") private var pointerAccel = 0.10
    @AppStorage("scrollMinGain") private var scrollMinGain = 6.0
    @AppStorage("momentumFriction") private var momentumFriction = 2.6
    @AppStorage("pinchGain") private var pinchGain = 1.0

    var body: some View {
        Form {
            Section("Point & Click") {
                Toggle("Tap to click", isOn: $tapToClick)
                Toggle("Tap then touch again to drag", isOn: $tapToDrag)
                    .disabled(!tapToClick)
                Toggle("Drag lock (tap again to release)", isOn: $dragLock)
                    .disabled(!tapToClick || !tapToDrag)

                Picker("Secondary click", selection: $secondaryClickMode) {
                    Text("Click or tap with two fingers").tag("twoFinger")
                    Text("Click in bottom-right corner").tag("bottomRight")
                    Text("Click in bottom-left corner").tag("bottomLeft")
                    Text("Off").tag("off")
                }

                Picker("Tap with three fingers", selection: $threeFingerTapAction) {
                    Text("Middle click").tag("middleClick")
                    Text("Look up / data detectors").tag("lookUp")
                    Text("Off").tag("off")
                }
                if threeFingerDrag && threeFingerTapAction == "middleClick" {
                    Text("Three-finger middle click is ignored while three-finger drag is enabled.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                LabeledContent("Tracking speed") {
                    HStack {
                        Slider(value: $pointerSpeed, in: 0.3...3.0)
                        Text(String(format: "%.2f", pointerSpeed))
                            .monospacedDigit()
                            .frame(width: 44, alignment: .trailing)
                    }
                }
            }

            Section("Scroll & Zoom") {
                Toggle("Natural scrolling", isOn: $naturalScrolling)
                Toggle("Pinch to zoom", isOn: $pinchToZoom)
                Toggle("Smart zoom (double-tap with two fingers)", isOn: $smartZoom)
                LabeledContent("Scroll speed") {
                    HStack {
                        Slider(value: $scrollSpeed, in: 0.3...3.0)
                        Text(String(format: "%.2f", scrollSpeed))
                            .monospacedDigit()
                            .frame(width: 44, alignment: .trailing)
                    }
                }
                Text("Smart zoom is experimental (uses a private macOS gesture event).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Gestures") {
                Toggle("Use three fingers to drag", isOn: $threeFingerDrag)
                Toggle("Enable swipe gestures", isOn: $threeFingerSwipes)

                Picker("Swipe with", selection: $swipeFingerCount) {
                    Text("Three fingers").tag("three")
                    Text("Four fingers").tag("four")
                    Text("Three or four fingers").tag("threeOrFour")
                }
                .disabled(!threeFingerSwipes || threeFingerDrag)

                swipePicker("Swipe up", selection: $swipeUpAction)
                swipePicker("Swipe down", selection: $swipeDownAction)
                swipePicker("Swipe left", selection: $swipeLeftAction)
                swipePicker("Swipe right", selection: $swipeRightAction)

                if threeFingerDrag {
                    Text("When three-finger drag is on, swipes use four fingers.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text("Tip: set swipe directions to match your Mac Trackpad preferences.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section("Advanced") {
                LabeledContent("Swipe distance (mm)") {
                    HStack {
                        Slider(value: $swipeDistance, in: 8...40)
                        Text(String(format: "%.0f", swipeDistance))
                            .monospacedDigit()
                            .frame(width: 44, alignment: .trailing)
                    }
                }
                LabeledContent("Resting edge (mm)") {
                    HStack {
                        Slider(value: $restingEdge, in: 0...20)
                        Text(String(format: "%.0f", restingEdge))
                            .monospacedDigit()
                            .frame(width: 44, alignment: .trailing)
                    }
                }
                LabeledContent("Tap max time (s)") {
                    HStack {
                        Slider(value: $tapMaxTime, in: 0.1...0.5)
                        Text(String(format: "%.2f", tapMaxTime))
                            .monospacedDigit()
                            .frame(width: 44, alignment: .trailing)
                    }
                }
                LabeledContent("Tap max travel (mm)") {
                    HStack {
                        Slider(value: $tapMaxTravel, in: 1...8)
                        Text(String(format: "%.1f", tapMaxTravel))
                            .monospacedDigit()
                            .frame(width: 44, alignment: .trailing)
                    }
                }
                LabeledContent("Pointer min gain") {
                    HStack {
                        Slider(value: $pointerMinGain, in: 1...10)
                        Text(String(format: "%.1f", pointerMinGain))
                            .monospacedDigit()
                            .frame(width: 44, alignment: .trailing)
                    }
                }
                LabeledContent("Pointer acceleration") {
                    HStack {
                        Slider(value: $pointerAccel, in: 0...0.4)
                        Text(String(format: "%.2f", pointerAccel))
                            .monospacedDigit()
                            .frame(width: 44, alignment: .trailing)
                    }
                }
                LabeledContent("Scroll min gain") {
                    HStack {
                        Slider(value: $scrollMinGain, in: 1...20)
                        Text(String(format: "%.1f", scrollMinGain))
                            .monospacedDigit()
                            .frame(width: 44, alignment: .trailing)
                    }
                }
                LabeledContent("Momentum friction") {
                    HStack {
                        Slider(value: $momentumFriction, in: 0.5...8)
                        Text(String(format: "%.1f", momentumFriction))
                            .monospacedDigit()
                            .frame(width: 44, alignment: .trailing)
                    }
                }
                LabeledContent("Pinch gain") {
                    HStack {
                        Slider(value: $pinchGain, in: 0.2...3.0)
                        Text(String(format: "%.2f", pinchGain))
                            .monospacedDigit()
                            .frame(width: 44, alignment: .trailing)
                    }
                }
                Text("Changes apply on the next touch. For more tunables, use `defaults write local.T1Driver <key> ...` (see Support.swift / README).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(minWidth: 480, minHeight: 620)
        .padding(.vertical, 8)
    }

    @ViewBuilder
    private func swipePicker(_ title: String, selection: Binding<String>) -> some View {
        Picker(title, selection: selection) {
            Text("Mission Control").tag("missionControl")
            Text("App Exposé").tag("appExpose")
            Text("Switch Space Left").tag("spaceLeft")
            Text("Switch Space Right").tag("spaceRight")
            Text("Show Desktop (F11)").tag("desktop")
            Text("Off").tag("none")
        }
        .disabled(!threeFingerSwipes)
    }
}
