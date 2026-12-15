import AppKit
import IOKit.hid
import ServiceManagement

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private let output = EventOutput()
    private lazy var engine = GestureEngine(output: output)
    private let touchpads = TouchpadManager()
    private var askedForInputMonitoring = false
    private var askedForAccessibility = false
    private var ticks = 0

    private var hasInputMonitoring: Bool { IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted }
    private var hasAccessibility: Bool { CGPreflightPostEventAccess() }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Log.setup()
        Settings.register()
        Log.info("T1Driver \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") ?? "") starting from \(Bundle.main.bundlePath)")

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        updateIcon()

        touchpads.onFrame = { [weak self] frame in self?.engine.process(frame) }
        touchpads.onChange = { [weak self] in self?.updateIcon() }
        touchpads.start()

        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Log.info("system woke, reconfiguring touchpads")
            self?.touchpads.reconfigureAll()
        }

        checkPermissions()
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(timer, forMode: .common)
    }

    func applicationWillTerminate(_ notification: Notification) {
        engine.reset()
    }

    private func tick() {
        engine.watchdog(now: ProcessInfo.processInfo.systemUptime)
        ticks += 1
        if ticks % 8 == 0 { checkPermissions() }
    }

    private func checkPermissions() {
        if !hasInputMonitoring && !askedForInputMonitoring {
            askedForInputMonitoring = true
            Log.info("requesting Input Monitoring")
            IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
        } else if !hasAccessibility && !askedForAccessibility && hasInputMonitoring {
            askedForAccessibility = true
            Log.info("requesting Accessibility")
            CGRequestPostEventAccess()
        }
        if hasInputMonitoring && touchpads.hasUnopenedDevices { touchpads.retryUnopened() }
        updateIcon()
    }

    private func updateIcon() {
        guard let button = statusItem?.button else { return }
        let ready = hasInputMonitoring && hasAccessibility && !touchpads.devices.isEmpty
        let symbol = ready ? "hand.point.up.left.fill" : "hand.point.up.left"
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "T1 Driver")
        button.appearsDisabled = !ready
        button.toolTip = statusLines().joined(separator: "\n")
    }

    private func statusLines() -> [String] {
        var lines: [String] = []
        if !touchpads.devices.isEmpty {
            lines.append(touchpads.devices.map(\.name).joined(separator: ", ") + " connected")
        } else if touchpads.hasUnopenedDevices {
            lines.append("Touchpad found but can't be opened")
        } else {
            lines.append("No touchpad connected")
        }
        if !hasInputMonitoring { lines.append("Needs Input Monitoring permission") }
        if !hasAccessibility { lines.append("Needs Accessibility permission") }
        return lines
    }

    // MARK: Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        for line in statusLines() {
            let item = NSMenuItem(title: line, action: nil, keyEquivalent: "")
            item.isEnabled = false
            menu.addItem(item)
        }
        if !hasInputMonitoring { menu.addItem(action("Allow Input Monitoring…", #selector(openInputMonitoring))) }
        if !hasAccessibility { menu.addItem(action("Allow Accessibility…", #selector(openAccessibility))) }
        if hasInputMonitoring && touchpads.hasUnopenedDevices { menu.addItem(action("Restart T1 Driver", #selector(restart))) }
        menu.addItem(.separator())

        menu.addItem(toggle("Tap to Click", "tapToClick"))
        menu.addItem(toggle("Natural Scrolling", "naturalScrolling"))
        menu.addItem(toggle("Three-Finger Drag", "threeFingerDrag"))
        menu.addItem(toggle("Three-Finger Swipes", "threeFingerSwipes"))
        menu.addItem(toggle("Pinch to Zoom", "pinchToZoom"))
        menu.addItem(choices("Pointer Speed", "pointerSpeed", [("Slow", 0.6), ("Medium", 1.0), ("Fast", 1.5), ("Very Fast", 2.2)]))
        menu.addItem(choices("Scroll Speed", "scrollSpeed", [("Slow", 0.6), ("Medium", 1.0), ("Fast", 1.6)]))
        menu.addItem(.separator())
        menu.addItem(action("Settings…", #selector(openSettings), key: ","))
        menu.addItem(.separator())

        let login = action("Open at Login", #selector(toggleLogin))
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(login)
        menu.addItem(toggle("Debug Logging", "debugLog"))
        menu.addItem(action("Show Log", #selector(showLog)))
        menu.addItem(.separator())
        menu.addItem(action("Quit T1 Driver", #selector(quit), key: "q"))
    }

    private func action(_ title: String, _ selector: Selector, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: selector, keyEquivalent: key)
        item.target = self
        return item
    }

    private func toggle(_ title: String, _ key: String) -> NSMenuItem {
        let item = action(title, #selector(toggleSetting(_:)))
        item.representedObject = key
        item.state = UserDefaults.standard.bool(forKey: key) ? .on : .off
        return item
    }

    private func choices(_ title: String, _ key: String, _ options: [(String, Double)]) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        let current = UserDefaults.standard.double(forKey: key)
        for (name, value) in options {
            let option = action(name, #selector(chooseSetting(_:)))
            option.representedObject = [key: value]
            option.state = abs(current - value) < 0.001 ? .on : .off
            submenu.addItem(option)
        }
        item.submenu = submenu
        return item
    }

    @objc private func toggleSetting(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        UserDefaults.standard.set(!UserDefaults.standard.bool(forKey: key), forKey: key)
    }

    @objc private func chooseSetting(_ sender: NSMenuItem) {
        guard let choice = sender.representedObject as? [String: Double], let (key, value) = choice.first else { return }
        UserDefaults.standard.set(value, forKey: key)
    }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            Log.info("login item change failed: \(error)")
            let alert = NSAlert()
            alert.messageText = "Couldn't change the login item"
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }
    }

    @objc private func openInputMonitoring() {
        IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")!)
    }

    @objc private func openAccessibility() {
        CGRequestPostEventAccess()
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }

    @objc private func showLog() {
        NSWorkspace.shared.open(Log.url)
    }

    @objc private func openSettings() {
        SettingsWindowController.shared.show()
    }

    @objc private func restart() {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", "sleep 1; /usr/bin/open \"$0\"", Bundle.main.bundlePath]
        try? task.run()
        NSApp.terminate(nil)
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
