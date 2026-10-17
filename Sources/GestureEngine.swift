import CoreGraphics
import Foundation

/// Turns touch frames into Mac trackpad behaviour:
///   1 finger moves the pointer, pressing the pad clicks (two fingers together = right click),
///   tap to click (2-finger tap = right click, 3-finger tap = middle click), tap then drag,
///   2 fingers scroll with momentum or pinch to zoom, 3+ finger swipes switch spaces / open Mission Control / App Exposé.
final class GestureEngine {
    private let out: EventOutput
    private var tuning = Tuning.load()

    private struct Touch {
        var x: Double, y: Double
        var startX: Double, startY: Double
        var start: Double
        var travel = 0.0
    }
    private var touches: [Int: Touch] = [:]
    private var palms: Set<Int> = []
    private var resting: [Int: (x: Double, y: Double)] = [:]  // contacts parked on the bottom edge
    private var lastCount = 0
    private var lastFrameTime = 0.0
    private var lastButtons = 0

    // A session runs from the first finger down until the last finger lifts.
    private var inSession = false
    private var sessionStart = 0.0
    private var sessionFingers = 0
    private var sessionTravel = 0.0
    private var sessionHadClick = false
    private var sessionHadGesture = false

    // Pointing
    private var pointerArmed = false
    private var pointerFrozenUntil = 0.0
    private var smoothedSpeed = 0.0

    // Clicking
    private var padPressed = false
    private var padButton: CGMouseButton?
    private var extraButtons = 0
    private var lastTapTime = -10.0
    private var tapDragEligible = false
    private var tapDragging = false

    // Scrolling
    private var scrolling = false
    private var scrollAnchor = (x: 0.0, y: 0.0)
    private var scrollPending = (x: 0.0, y: 0.0)
    private var scrollAxis: (x: Double, y: Double) = (1, 1)  // zeroed on the axis a scroll is locked away from
    private var scrollSamples: [(t: Double, x: Double, y: Double)] = []
    private var liftVelocity: (t: Double, x: Double, y: Double)?
    private var momentumTimer: Timer?
    private var momentum = (x: 0.0, y: 0.0)
    private var momentumStarted = false
    private var lastMomentumTick = 0.0

    // Pinching
    private var pinching = false
    private var pinchAnchor = 0.0      // finger spacing when the second finger landed
    private var pinchLast = 0.0

    // Swiping
    private var swipeOrigin: (x: Double, y: Double)?
    private var swipeFired = false

    init(output: EventOutput) {
        out = output
    }

    // MARK: Frames

    func process(_ frame: Frame) {
        let now = frame.time
        lastFrameTime = now
        lastButtons = frame.buttons

        // A contact the pad flags as "not a finger" (palm, thumb resting on the edge) stays ignored until lifted.
        for contact in frame.contacts where contact.tip && !contact.confident { palms.insert(contact.id) }
        let down = Set(frame.contacts.filter { $0.tip }.map { $0.id })
        palms.formIntersection(down)

        // A thumb or palm resting on the bottom edge is ignored until it clearly moves.
        resting = resting.filter { down.contains($0.key) }
        for contact in frame.contacts where contact.tip && touches[contact.id] == nil && resting[contact.id] == nil
            && frame.height > 0 && contact.y > frame.height - tuning.restingEdge {
            resting[contact.id] = (contact.x, contact.y)
        }
        for contact in frame.contacts {
            if let start = resting[contact.id], hypot(contact.x - start.x, contact.y - start.y) > 4 { resting[contact.id] = nil }
        }
        let active = frame.contacts.filter { $0.tip && $0.confident && !palms.contains($0.id) && resting[$0.id] == nil }

        var moved: [Int: (dx: Double, dy: Double)] = [:]
        var next: [Int: Touch] = [:]
        for contact in active {
            if var touch = touches[contact.id] {
                moved[contact.id] = (contact.x - touch.x, contact.y - touch.y)
                touch.x = contact.x
                touch.y = contact.y
                touch.travel = max(touch.travel, hypot(contact.x - touch.startX, contact.y - touch.startY))
                next[contact.id] = touch
            } else {
                next[contact.id] = Touch(x: contact.x, y: contact.y, startX: contact.x, startY: contact.y, start: now)
            }
        }
        touches = next
        let count = touches.count

        if count > 0 && !inSession { beginSession(now) }
        if inSession {
            sessionFingers = max(sessionFingers, count)
            if count > 1 { tapDragEligible = false }
            sessionTravel = max(sessionTravel, touches.values.map(\.travel).max() ?? 0)
        }

        handleButtons(frame.buttons, count: count, now: now)

        if count != lastCount {
            fingerCountChanged(from: lastCount, to: count, now: now)
            lastCount = count
        }

        if count == 1 || (count >= 2 && (padButton != nil || tapDragging)) {
            // Point, or drag with whichever finger is moving (the other one is usually holding the click).
            let best = moved.max { hypot($0.value.dx, $0.value.dy) < hypot($1.value.dx, $1.value.dy) }
            if let best { point(id: best.key, delta: best.value, dt: frame.dt, now: now) }
        } else if count == 2 {
            scroll(dt: frame.dt, now: now)
        } else if count >= 3 {
            swipe()
        }

        if count == 0 && inSession { endSession(now) }
    }

    /// Treats touches as lifted if the pad goes quiet (e.g. a lost Bluetooth packet).
    func watchdog(now: Double) {
        guard !touches.isEmpty, now - lastFrameTime > tuning.liftTimeout else { return }
        Log.info("no reports for \(Int((now - lastFrameTime) * 1000)) ms, releasing touches")
        process(Frame(contacts: [], buttons: lastButtons, time: now, dt: 0.01))
    }

    func reset() {
        stopMomentum()
        process(Frame(contacts: [], buttons: 0, time: ProcessInfo.processInfo.systemUptime, dt: 0.01))
        out.releaseAll()
    }

    // MARK: Sessions

    private func beginSession(_ now: Double) {
        tuning = Tuning.load()
        inSession = true
        sessionStart = now
        sessionFingers = 0
        sessionTravel = 0
        sessionHadClick = padPressed
        sessionHadGesture = false
        pointerArmed = false
        smoothedSpeed = 0
        tapDragEligible = tuning.tapToClick && now - lastTapTime < 0.3
        swipeFired = false
        liftVelocity = nil
        stopMomentum()
    }

    private func endSession(_ now: Double) {
        inSession = false
        if let lift = liftVelocity, now - lift.t < 0.12, !sessionHadClick { startMomentum(x: lift.x, y: lift.y) }
        liftVelocity = nil

        if tapDragging {
            tapDragging = false
            out.mouseUp(.left)
            debug("tap-drag end")
            return
        }
        let duration = now - sessionStart
        let maxTime = tuning.tapMaxTime + (sessionFingers > 1 ? 0.08 : 0)
        guard tuning.tapToClick, !sessionHadClick, !sessionHadGesture,
              duration <= maxTime, sessionTravel <= tuning.tapMaxTravel else { return }
        switch sessionFingers {
        case 1:
            out.click(.left)
            lastTapTime = now
        case 2: out.click(.right)
        case 3: out.click(.center)
        default: break
        }
        debug(String(format: "tap with %d finger(s), %.0f ms, %.1f mm", sessionFingers, duration * 1000, sessionTravel))
    }

    private func fingerCountChanged(from old: Int, to new: Int, now: Double) {
        if old == 2 && scrolling && new != 2 { endScroll(now: now) }
        if old == 2 && pinching && new != 2 { endPinch() }
        if new < old && old >= 2 { pointerFrozenUntil = max(pointerFrozenUntil, now + 0.15) }
        if new == 2 { resetScrollAnchor() }
        if new >= 3 {
            swipeOrigin = centroid()  // re-anchor when a 4th finger lands so the centroid doesn't jump
        } else {
            swipeOrigin = nil
        }
    }

    // MARK: Buttons

    private func handleButtons(_ mask: Int, count: Int, now: Double) {
        let pressed = mask & 1 != 0
        if pressed != padPressed {
            padPressed = pressed
            pointerFrozenUntil = max(pointerFrozenUntil, now + 0.05)  // pressing the pad wiggles the finger
            if pressed {
                sessionHadClick = true
                stopMomentum()
                if scrolling { endScroll(now: now) }
                if pinching { endPinch() }
                if tapDragging {
                    tapDragging = false
                    out.mouseUp(.left)
                }
                let button: CGMouseButton = count == 2 && fingerSpread() <= tuning.rightClickMaxSpread ? .right : .left
                padButton = button
                out.mouseDown(button)
                debug("pad click down (\(button == .right ? "right" : "left"), \(count) finger(s))")
            } else if let button = padButton {
                padButton = nil
                out.mouseUp(button)
                resetScrollAnchor()
                debug("pad click up")
            }
        }

        // Touchpads with separate physical buttons.
        let extras = mask & ~1
        if extras != extraButtons {
            for (bit, button) in [(2, CGMouseButton.right), (4, CGMouseButton.center)] where (extras ^ extraButtons) & bit != 0 {
                if extras & bit != 0 { out.mouseDown(button) } else { out.mouseUp(button) }
            }
            extraButtons = extras
        }
    }

    // MARK: Pointing

    private func point(id: Int, delta: (dx: Double, dy: Double), dt: Double, now: Double) {
        guard let touch = touches[id] else { return }
        if tapDragEligible && !tapDragging && padButton == nil && sessionFingers == 1 && touch.travel >= 0.6 {
            tapDragEligible = false
            tapDragging = true
            out.mouseDown(.left, forceSingleClick: true)
            debug("tap-drag start")
        }
        guard now >= pointerFrozenUntil else { return }
        if !pointerArmed {
            // Ignore the first fraction of a millimetre so taps and clicks don't nudge the cursor.
            guard touch.travel >= 0.6 || now - touch.start > 0.2 || padButton != nil || tapDragging else { return }
            pointerArmed = true
        }
        let distance = hypot(delta.dx, delta.dy)
        smoothedSpeed = smoothedSpeed * 0.6 + (distance / dt) * 0.4
        let gain = tuning.pointerSpeed * min(tuning.pointerMaxGain, tuning.pointerMinGain + tuning.pointerAccel * smoothedSpeed)
        out.moveBy(dx: delta.dx * gain, dy: delta.dy * gain)
    }

    // MARK: Scrolling

    private func resetScrollAnchor() {
        scrollAnchor = centroid()
        scrollPending = (0, 0)
        pinchAnchor = fingerSpread()
    }

    private func scroll(dt: Double, now: Double) {
        guard sessionFingers < 3 else { return }  // fingers lifting after a swipe shouldn't scroll
        let c = centroid()
        let dx = c.x - scrollAnchor.x, dy = c.y - scrollAnchor.y
        scrollAnchor = c
        let spread = fingerSpread()
        if pinching {
            pinch(to: spread, phase: .changed)
            return
        }
        if !scrolling {
            scrollPending.x += dx
            scrollPending.y += dy
            // Fingers moving together scroll; fingers moving apart or together pinch. A one-finger pinch also
            // moves the centroid by half the change in spacing, hence the 1.2 ratio rather than a larger one.
            let travel = hypot(scrollPending.x, scrollPending.y)
            let stretch = abs(spread - pinchAnchor)
            if tuning.pinchToZoom && stretch >= tuning.pinchStart && stretch > travel * 1.2 && pinchAnchor.isFinite && pinchAnchor > 0 {
                pinching = true
                sessionHadGesture = true
                pinchLast = pinchAnchor
                pinch(to: spread, phase: .began)
                debug(String(format: "pinch begin at %.1f mm", pinchAnchor))
                return
            }
            guard travel >= 1.0 && (stretch < travel * 0.7 || travel >= 4.0) else { return }
            // Lock to one axis when the scroll starts clearly vertical or horizontal.
            let ax = abs(scrollPending.x), ay = abs(scrollPending.y)
            scrollAxis = ay > ax * 2 ? (0, 1) : ax > ay * 2 ? (1, 0) : (1, 1)
            scrolling = true
            sessionHadGesture = true
            scrollSamples = []
            emitScroll(dx: scrollPending.x, dy: scrollPending.y, speed: 0, now: now, phase: .began)
            scrollPending = (0, 0)
            debug("scroll begin")
        } else {
            emitScroll(dx: dx, dy: dy, speed: hypot(dx, dy) / dt, now: now, phase: .changed)
        }
    }

    private func emitScroll(dx: Double, dy: Double, speed: Double, now: Double, phase: EventOutput.ScrollPhase) {
        let gain = tuning.scrollSpeed * min(tuning.scrollMaxGain, tuning.scrollMinGain + tuning.scrollAccel * speed)
        // Natural: content follows the fingers. The pad's y axis points down, the same way as content moving down.
        let sign = tuning.naturalScrolling ? 1.0 : -1.0
        let px = dx * gain * sign * scrollAxis.x, py = dy * gain * sign * scrollAxis.y
        out.scroll(dx: px, dy: py, phase: phase)
        scrollSamples.append((now, px, py))
        scrollSamples.removeAll { now - $0.t > 0.1 }
    }

    private func pinch(to spread: Double, phase: EventOutput.ScrollPhase) {
        // Zoom by the relative change in spacing, so doubling the gap zooms about as much from any start.
        let amount = (spread - pinchLast) / max(pinchLast, 5) * tuning.pinchGain
        pinchLast = spread
        out.magnify(amount, phase: phase)
    }

    private func endPinch() {
        pinching = false
        out.magnify(0, phase: .ended)
        resetScrollAnchor()
        debug("pinch end")
    }

    private func endScroll(now: Double) {
        scrolling = false
        out.scroll(dx: 0, dy: 0, phase: .ended)
        // Velocity over the last ~80 ms decides whether to coast once all fingers are up.
        let recent = scrollSamples.filter { now - $0.t <= 0.08 }
        if let first = recent.first, let last = recent.last, last.t - first.t > 0.015 {
            let span = last.t - first.t
            let sx = recent.dropFirst().reduce(0) { $0 + $1.x }, sy = recent.dropFirst().reduce(0) { $0 + $1.y }
            liftVelocity = (now, sx / span, sy / span)
        }
        scrollSamples = []
        debug("scroll end")
    }

    private func startMomentum(x: Double, y: Double) {
        let speed = hypot(x, y)
        guard speed > 150 else { return }
        let scale = min(1, tuning.momentumMaxSpeed / speed)
        momentum = (x * scale, y * scale)
        momentumStarted = false
        lastMomentumTick = ProcessInfo.processInfo.systemUptime
        let timer = Timer(timeInterval: 1.0 / 120.0, repeats: true) { [weak self] _ in self?.momentumTick() }
        RunLoop.main.add(timer, forMode: .common)
        momentumTimer = timer
        debug(String(format: "momentum %.0f, %.0f px/s", momentum.x, momentum.y))
    }

    private func momentumTick() {
        let now = ProcessInfo.processInfo.systemUptime
        let dt = min(now - lastMomentumTick, 0.05)
        lastMomentumTick = now
        let decay = exp(-tuning.momentumFriction * dt)
        momentum.x *= decay
        momentum.y *= decay
        guard hypot(momentum.x, momentum.y) >= 20 else { stopMomentum(); return }
        out.scroll(dx: momentum.x * dt, dy: momentum.y * dt, phase: .none, momentum: momentumStarted ? .continue : .begin)
        momentumStarted = true
    }

    private func stopMomentum() {
        guard let timer = momentumTimer else { return }
        timer.invalidate()
        momentumTimer = nil
        if momentumStarted { out.scroll(dx: 0, dy: 0, phase: .none, momentum: .end) }
    }

    // MARK: Swipes

    private func swipe() {
        guard tuning.threeFingerSwipes, !swipeFired, let origin = swipeOrigin else { return }
        let c = centroid()
        let dx = c.x - origin.x, dy = c.y - origin.y
        let needed = tuning.swipeDistance
        if abs(dx) >= needed && abs(dx) > abs(dy) * 1.5 {
            fire(dx < 0 ? 124 : 123, dx < 0 ? "left" : "right")   // swipe left → space on the right (⌃→)
        } else if abs(dy) >= needed * 0.8 && abs(dy) > abs(dx) * 1.5 {
            fire(dy < 0 ? 126 : 125, dy < 0 ? "up" : "down")      // up → Mission Control (⌃↑), down → App Exposé (⌃↓)
        }
    }

    private func fire(_ key: CGKeyCode, _ name: String) {
        swipeFired = true
        sessionHadGesture = true
        out.pressKey(key, flags: [.maskControl, .maskSecondaryFn])
        debug("swipe \(name)")
    }

    // MARK: Helpers

    private func centroid() -> (x: Double, y: Double) {
        guard !touches.isEmpty else { return (0, 0) }
        let n = Double(touches.count)
        return (touches.values.reduce(0) { $0 + $1.x } / n, touches.values.reduce(0) { $0 + $1.y } / n)
    }

    private func fingerSpread() -> Double {
        let points = Array(touches.values)
        var best = Double.infinity
        for i in points.indices {
            for j in points.indices where j > i {
                best = min(best, hypot(points[i].x - points[j].x, points[i].y - points[j].y))
            }
        }
        return best
    }

    private func debug(_ message: @autoclosure () -> String) {
        if Log.debug { Log.info("gesture: \(message())") }
    }
}
