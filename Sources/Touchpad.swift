import Foundation
import IOKit.hid

struct Contact {
    var id: Int
    var tip: Bool
    var confident: Bool
    var x: Double  // mm from the left edge
    var y: Double  // mm from the top edge
}

struct Frame {
    var contacts: [Contact]
    var buttons: Int  // bit 0 = pad click, bit 1 = right button, bit 2 = middle button
    var time: Double
    var dt: Double
    var width = 0.0   // pad size in mm
    var height = 0.0
}

/// One opened precision touchpad: switches it into touchpad mode and turns its reports into frames.
final class TouchpadDevice {
    let device: IOHIDDevice
    let registryID: UInt64
    let layout: PTPLayout
    let name: String
    let buffer: UnsafeMutablePointer<UInt8>
    let bufferSize = 512
    var onFrame: ((Frame) -> Void)?
    private(set) var reportsReceived = 0

    // Hybrid mode: a frame with more fingers than slots arrives over several reports.
    private var pending: [Contact] = []
    private var expected = 0
    private var pendingButtons = 0
    private var pendingScan: Int?
    private var lastScan: Int?
    private var lastTime: Double?
    private var averageInterval = 0.01

    init(device: IOHIDDevice, registryID: UInt64, layout: PTPLayout, name: String) {
        self.device = device
        self.registryID = registryID
        self.layout = layout
        self.name = name
        buffer = .allocate(capacity: bufferSize)
    }

    deinit { buffer.deallocate() }

    func configure() {
        for (reportID, values) in layout.configuration.sorted(by: { $0.key > $1.key }) {
            var bytes = [UInt8](repeating: 0, count: layout.featureLengths[reportID] ?? 2)
            if layout.usesReportIDs { bytes[0] = reportID }
            for (field, value) in values { field.write(value, into: &bytes, skipReportID: layout.usesReportIDs) }
            let result = IOHIDDeviceSetReport(device, kIOHIDReportTypeFeature, CFIndex(reportID), bytes, bytes.count)
            Log.info(String(format: "%@: set feature 0x%02x [%@] -> 0x%08x", name, reportID, hex(bytes), result))
        }
    }

    func handle(report: UnsafeMutablePointer<UInt8>, length: Int, reportID: UInt32) {
        reportsReceived += 1
        let debug = Log.debug
        if debug { Log.info("report \(reportID) [\(hex(report, length))]") }
        if layout.usesReportIDs && reportID != UInt32(layout.inputReportID) { return }

        let now = ProcessInfo.processInfo.systemUptime
        let skip = layout.usesReportIDs
        let bytes = UnsafePointer(report)
        func value(_ field: HIDField?) -> Int? { field?.value(in: bytes, length: length, skipReportID: skip) }

        var buttons = 0
        for (index, field) in layout.buttons.enumerated() where (value(field) ?? 0) != 0 { buttons |= 1 << index }
        let slots = layout.fingers.enumerated().map { index, finger in
            Contact(id: value(finger.contactID) ?? index,
                    tip: (value(finger.tip) ?? 1) != 0,
                    confident: (value(finger.confidence) ?? 1) != 0,
                    x: Double((value(finger.x) ?? 0) - finger.x.logicalMin) * layout.mmPerUnitX,
                    y: Double((value(finger.y) ?? 0) - finger.y.logicalMin) * layout.mmPerUnitY)
        }
        let scan = value(layout.scanTime)

        guard let count = value(layout.contactCount) else {
            emit(slots.filter { $0.tip }, buttons: buttons, scan: scan, now: now)
            return
        }
        if count > 0 {
            pending = []
            expected = count
            pendingButtons = buttons
            pendingScan = scan
        } else if expected == 0 {
            emit([], buttons: buttons, scan: scan, now: now)  // e.g. a button change with no fingers
            return
        }
        for slot in slots where pending.count < expected { pending.append(slot) }
        if pending.count >= expected {
            emit(pending, buttons: pendingButtons, scan: pendingScan, now: now)
            pending = []
            expected = 0
        }
    }

    private func emit(_ contacts: [Contact], buttons: Int, scan: Int?, now: Double) {
        // Prefer the pad's own scan time (100 µs units). When it's missing (the T1 always sends 0), use the
        // average report interval: Bluetooth delivers reports in bunches, so arrival gaps swing from 2 ms to 25 ms.
        let arrival = lastTime.map { now - $0 } ?? 0.05
        var dt = arrival < 0.05 ? averageInterval : min(arrival, 0.05)
        if arrival < 0.05 { averageInterval += (min(max(arrival, 0.002), 0.03) - averageInterval) * 0.05 }
        if let scan, let last = lastScan, let field = layout.scanTime {
            let seconds = Double((scan - last) & ((1 << field.bitSize) - 1)) * 1e-4
            if seconds > 0 && seconds < 0.05 { dt = seconds }
        }
        lastScan = scan
        lastTime = now
        if Log.debug {
            let desc = contacts.map { String(format: "#%d%@%@(%.1f,%.1f)", $0.id, $0.tip ? "" : " up", $0.confident ? "" : " palm", $0.x, $0.y) }
            Log.info(String(format: "frame dt=%.1fms btn=%d %@", dt * 1000, buttons, desc.joined(separator: " ")))
        }
        onFrame?(Frame(contacts: contacts, buttons: buttons, time: now, dt: dt, width: layout.widthMM, height: layout.heightMM))
    }
}

/// Finds precision touchpads (the ProtoArc T1, plus any other Windows-style touchpad) and keeps them open.
final class TouchpadManager {
    private var manager: IOHIDManager?
    private(set) var devices: [TouchpadDevice] = []
    private var unopened: [IOHIDDevice] = []
    private(set) var lastOpenError: IOReturn = kIOReturnSuccess
    var onFrame: ((Frame) -> Void)?
    var onChange: (() -> Void)?

    var hasUnopenedDevices: Bool { !unopened.isEmpty }

    func start() {
        guard manager == nil else { return }
        let m = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        // Digitizer / Touch Pad: matches the ProtoArc T1 and any other Windows precision touchpad.
        let matching: [String: Any] = [kIOHIDDeviceUsagePageKey: 0x0D, kIOHIDDeviceUsageKey: 0x05]
        IOHIDManagerSetDeviceMatching(m, matching as CFDictionary)
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(m, { context, _, _, device in
            Unmanaged<TouchpadManager>.fromOpaque(context!).takeUnretainedValue().added(device)
        }, context)
        IOHIDManagerRegisterDeviceRemovalCallback(m, { context, _, _, device in
            Unmanaged<TouchpadManager>.fromOpaque(context!).takeUnretainedValue().removed(device)
        }, context)
        IOHIDManagerScheduleWithRunLoop(m, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        let result = IOHIDManagerOpen(m, IOOptionBits(kIOHIDOptionsTypeNone))
        Log.info(String(format: "IOHIDManagerOpen -> 0x%08x", result))
        manager = m
    }

    func retryUnopened() {
        let pending = unopened
        unopened = []
        pending.forEach(added)
    }

    func reconfigureAll() {
        devices.forEach { $0.configure() }
    }

    private func intProperty(_ device: IOHIDDevice, _ key: String) -> Int? {
        (IOHIDDeviceGetProperty(device, key as CFString) as? NSNumber)?.intValue
    }

    private func registryID(_ device: IOHIDDevice) -> UInt64 {
        var id: UInt64 = 0
        IORegistryEntryGetRegistryEntryID(IOHIDDeviceGetService(device), &id)
        return id
    }

    private func added(_ device: IOHIDDevice) {
        // The same pad can be handed to us through more than one IOHIDDevice reference; open it only once.
        let id = registryID(device)
        guard !devices.contains(where: { $0.registryID == id }), !unopened.contains(where: { registryID($0) == id }) else { return }
        let vendor = intProperty(device, kIOHIDVendorIDKey) ?? 0
        let product = intProperty(device, kIOHIDProductIDKey) ?? 0
        let name = (IOHIDDeviceGetProperty(device, kIOHIDProductKey as CFString) as? String) ?? "Touchpad"
        if vendor == 0x05AC || vendor == 0x004C { return }  // Apple trackpads already work natively

        guard let data = IOHIDDeviceGetProperty(device, kIOHIDReportDescriptorKey as CFString) as? Data,
              let layout = PTPLayout(HIDDescriptor([UInt8](data))) else {
            Log.info("\(name): no precision touchpad collection, ignoring")
            return
        }

        let result = IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone))
        guard result == kIOReturnSuccess else {
            Log.info(String(format: "%@: open failed 0x%08x (Input Monitoring permission?)", name, result))
            lastOpenError = result
            unopened.append(device)
            onChange?()
            return
        }
        lastOpenError = kIOReturnSuccess

        Log.info(String(format: "%@ (%04x:%04x) opened: %d finger slots, report 0x%02x, %.0f x %.0f mm, contact count %@, buttons %d",
                        name, vendor, product, layout.fingers.count, layout.inputReportID, layout.widthMM, layout.heightMM,
                        layout.contactCount == nil ? "no" : "yes", layout.buttons.count))

        let touchpad = TouchpadDevice(device: device, registryID: id, layout: layout, name: name)
        touchpad.onFrame = { [weak self] in self?.onFrame?($0) }
        devices.append(touchpad)
        IOHIDDeviceRegisterInputReportCallback(device, touchpad.buffer, touchpad.bufferSize, { context, _, _, _, reportID, report, length in
            Unmanaged<TouchpadDevice>.fromOpaque(context!).takeUnretainedValue()
                .handle(report: report, length: length, reportID: reportID)
        }, Unmanaged.passUnretained(touchpad).toOpaque())

        // Bluetooth pads can ignore the first request right after connecting, so repeat it until touches arrive.
        touchpad.configure()
        for delay in [0.5, 2.0, 5.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak touchpad] in
                if let touchpad, touchpad.reportsReceived == 0 { touchpad.configure() }
            }
        }
        onChange?()
    }

    private func removed(_ device: IOHIDDevice) {
        unopened.removeAll { $0 == device }
        guard let index = devices.firstIndex(where: { $0.device == device }) else { return }
        let touchpad = devices.remove(at: index)
        Log.info("\(touchpad.name) disconnected")
        IOHIDDeviceRegisterInputReportCallback(device, touchpad.buffer, touchpad.bufferSize, nil, nil)
        onFrame?(Frame(contacts: [], buttons: 0, time: ProcessInfo.processInfo.systemUptime, dt: 0.01))
        onChange?()
    }
}
