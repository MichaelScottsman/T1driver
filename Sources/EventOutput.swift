import AppKit
import CoreGraphics

/// Posts synthetic mouse, scroll and key events (needs the Accessibility permission).
final class EventOutput {
    enum ScrollPhase: Int64 { case none = 0, began = 1, changed = 2, ended = 4, cancelled = 8, mayBegin = 128 }
    enum MomentumPhase: Int64 { case none = 0, begin = 1, `continue` = 2, end = 3 }

    private let source = CGEventSource(stateID: .hidSystemState)
    private var held: Set<UInt32> = []
    private var heldClickState: [UInt32: Int64] = [:]
    private var lastPosted: CGPoint?
    private var clickCount = 0
    private var lastClickTime = 0.0
    private var lastClickPoint = CGPoint.zero
    private var lastClickButton: UInt32 = .max
    private var scrollRemainder = (x: 0.0, y: 0.0)
    private var displays: [CGRect] = []
    private var displaysUpdated = -100.0

    init() {
        source?.localEventsSuppressionInterval = 0
    }

    // MARK: Pointer

    /// Current cursor position, keeping our sub-pixel position if nothing else has moved the cursor.
    private var location: CGPoint {
        let current = CGEvent(source: nil)?.location ?? .zero
        if let p = lastPosted, abs(p.x - current.x) < 1, abs(p.y - current.y) < 1 { return p }
        return current
    }

    private var modifiers: CGEventFlags {
        CGEventSource.flagsState(.hidSystemState).intersection([.maskShift, .maskControl, .maskAlternate, .maskCommand])
    }

    func moveBy(dx: Double, dy: Double) {
        let from = location
        let to = clamp(CGPoint(x: from.x + dx, y: from.y + dy), from: from)
        lastPosted = to
        let type: CGEventType
        let button: CGMouseButton
        if held.contains(CGMouseButton.left.rawValue) {
            (type, button) = (.leftMouseDragged, .left)
        } else if held.contains(CGMouseButton.right.rawValue) {
            (type, button) = (.rightMouseDragged, .right)
        } else if held.contains(CGMouseButton.center.rawValue) {
            (type, button) = (.otherMouseDragged, .center)
        } else {
            (type, button) = (.mouseMoved, .left)
        }
        guard let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: to, mouseButton: button) else { return }
        event.setIntegerValueField(.mouseEventDeltaX, value: Int64((to.x - from.x).rounded()))
        event.setIntegerValueField(.mouseEventDeltaY, value: Int64((to.y - from.y).rounded()))
        event.flags = modifiers
        event.post(tap: .cghidEventTap)
    }

    /// Keeps the cursor on screen, while still letting it cross into neighbouring displays.
    private func clamp(_ point: CGPoint, from: CGPoint) -> CGPoint {
        let now = ProcessInfo.processInfo.systemUptime
        if now - displaysUpdated > 2 {
            displaysUpdated = now
            var count: UInt32 = 0
            CGGetActiveDisplayList(0, nil, &count)
            var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
            CGGetActiveDisplayList(count, &ids, &count)
            displays = ids.prefix(Int(count)).map { CGDisplayBounds($0) }
        }
        if displays.isEmpty || displays.contains(where: { $0.contains(point) }) { return point }
        func distance(_ r: CGRect) -> Double {
            hypot(max(r.minX - from.x, 0, from.x - r.maxX), max(r.minY - from.y, 0, from.y - r.maxY))
        }
        let home = displays.first { $0.contains(from) } ?? displays.min { distance($0) < distance($1) }!
        return CGPoint(x: min(max(point.x, home.minX), home.maxX - 0.01),
                       y: min(max(point.y, home.minY), home.maxY - 0.01))
    }

    // MARK: Buttons

    func mouseDown(_ button: CGMouseButton, forceSingleClick: Bool = false) {
        guard !held.contains(button.rawValue) else { return }
        let point = location
        let now = ProcessInfo.processInfo.systemUptime
        if !forceSingleClick, button.rawValue == lastClickButton, now - lastClickTime <= NSEvent.doubleClickInterval,
           hypot(point.x - lastClickPoint.x, point.y - lastClickPoint.y) <= 5 {
            clickCount += 1
        } else {
            clickCount = 1
        }
        lastClickTime = now
        lastClickPoint = point
        lastClickButton = button.rawValue
        held.insert(button.rawValue)
        heldClickState[button.rawValue] = Int64(clickCount)
        postButton(button, down: true, at: point, clickState: Int64(clickCount))
    }

    func mouseUp(_ button: CGMouseButton) {
        guard held.remove(button.rawValue) != nil else { return }
        postButton(button, down: false, at: location, clickState: heldClickState[button.rawValue] ?? 1)
    }

    func click(_ button: CGMouseButton) {
        mouseDown(button)
        mouseUp(button)
    }

    func releaseAll() {
        for raw in Array(held) { if let button = CGMouseButton(rawValue: raw) { mouseUp(button) } }
    }

    private func postButton(_ button: CGMouseButton, down: Bool, at point: CGPoint, clickState: Int64) {
        let type: CGEventType
        switch button {
        case .left: type = down ? .leftMouseDown : .leftMouseUp
        case .right: type = down ? .rightMouseDown : .rightMouseUp
        default: type = down ? .otherMouseDown : .otherMouseUp
        }
        guard let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: button) else { return }
        event.setIntegerValueField(.mouseEventClickState, value: clickState)
        event.flags = modifiers
        event.post(tap: .cghidEventTap)
    }

    // MARK: Scrolling and keys

    /// Continuous (trackpad-style) scroll in pixels. Positive dy scrolls content down, i.e. reveals what's above.
    func scroll(dx: Double, dy: Double, phase: ScrollPhase, momentum: MomentumPhase = .none) {
        if phase == .began || momentum == .begin { scrollRemainder = (0, 0) }
        scrollRemainder.x += dx
        scrollRemainder.y += dy
        let ix = scrollRemainder.x.rounded(.towardZero)
        let iy = scrollRemainder.y.rounded(.towardZero)
        scrollRemainder.x -= ix
        scrollRemainder.y -= iy
        guard let event = CGEvent(scrollWheelEvent2Source: source, units: .pixel, wheelCount: 2,
                                  wheel1: Int32(iy), wheel2: Int32(ix), wheel3: 0) else { return }
        event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        event.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase.rawValue)
        event.setIntegerValueField(.scrollWheelEventMomentumPhase, value: momentum.rawValue)
        event.flags = modifiers
        event.post(tap: .cghidEventTap)
    }

    /// Pinch-to-zoom, posted the way a Mac trackpad does: a gesture event (type 29) carrying a zoom
    /// subtype. These fields aren't in Apple's public headers. `amount` is the change in magnification.
    func magnify(_ amount: Double, phase: ScrollPhase) {
        guard let event = CGEvent(source: source),
              let gesture = CGEventType(rawValue: 29),
              let subtype = CGEventField(rawValue: 110),
              let zoom = CGEventField(rawValue: 113),
              let gesturePhase = CGEventField(rawValue: 132) else { return }
        event.type = gesture
        event.location = location
        event.setIntegerValueField(subtype, value: 8)  // kIOHIDEventTypeZoom
        event.setDoubleValueField(zoom, value: amount)
        event.setIntegerValueField(gesturePhase, value: phase.rawValue)
        event.post(tap: .cghidEventTap)
    }

    /// Smart zoom (double-tap with two fingers on a Mac trackpad). Uses the same private gesture event type.
    func smartZoom() {
        guard let event = CGEvent(source: source),
              let gesture = CGEventType(rawValue: 29),
              let subtype = CGEventField(rawValue: 110),
              let gesturePhase = CGEventField(rawValue: 132) else { return }
        event.type = gesture
        event.location = location
        event.setIntegerValueField(subtype, value: 22) // kIOHIDEventTypeSmartMagnify (observed/private)
        event.setIntegerValueField(gesturePhase, value: ScrollPhase.began.rawValue)
        event.post(tap: .cghidEventTap)
    }

    func pressKey(_ key: CGKeyCode, flags: CGEventFlags) {
        for down in [true, false] {
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: down) else { continue }
            event.flags = flags
            event.post(tap: .cghidEventTap)
        }
    }
}
