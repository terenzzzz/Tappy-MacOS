import Foundation
import CoreGraphics
import AppKit

final class InputMonitor {
    private let store: KeyCountStore
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var lastMouseLocation: CGPoint?
    private var distanceRemainder: CGFloat = 0
    /// Batched in the tap callback so mouseMoved does not flood the store queue / disable the tap.
    private var pendingDistancePx: Int = 0
    private var distanceFlushTimer: DispatchSourceTimer?
    private(set) var isRunning = false
    private(set) var isPaused = false
    private(set) var lastError: String?

    var onStateChange: (() -> Void)?

    init(store: KeyCountStore) {
        self.store = store
    }

    @discardableResult
    func start() -> Bool {
        if isRunning {
            onStateChange?()
            return true
        }

        guard AccessibilityPermission.isTrusted() else {
            lastError = "辅助功能权限未生效"
            NSLog("Tappy: accessibility not trusted, tap not started")
            onStateChange?()
            return false
        }

        let eventTypes: [CGEventType] = [
            .keyDown, .flagsChanged,
            .leftMouseDown, .rightMouseDown, .otherMouseDown,
            .scrollWheel,
            .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged
        ]
        let mask = eventTypes.reduce(CGEventMask(0)) { partial, type in
            partial | CGEventMask(1 << type.rawValue)
        }

        let callback: CGEventTapCallBack = { proxy, type, event, refcon in
            guard let refcon else { return Unmanaged.passUnretained(event) }
            let monitor = Unmanaged<InputMonitor>.fromOpaque(refcon).takeUnretainedValue()

            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                NSLog("Tappy: event tap disabled (%d), re-enabling", type.rawValue)
                if let tap = monitor.eventTap {
                    CGEvent.tapEnable(tap: tap, enable: true)
                }
                return Unmanaged.passUnretained(event)
            }

            if monitor.isPaused {
                // Keep cursor baseline so resume does not invent a large jump.
                if inputMonitorIsMouseMotion(type) {
                    monitor.lastMouseLocation = event.location
                    monitor.distanceRemainder = 0
                }
                return Unmanaged.passUnretained(event)
            }

            switch type {
            case .keyDown:
                // Ignore key-repeat so long-press does not inflate counts.
                if event.getIntegerValueField(.keyboardEventAutorepeat) == 0 {
                    let keyCode = Int(event.getIntegerValueField(.keyboardEventKeycode))
                    monitor.store.record(keyCode: keyCode)
                    if let combo = KeyNames.combo(flags: event.flags, keyCode: keyCode) {
                        monitor.store.recordCombo(id: combo.id, name: combo.name)
                    }
                }

            case .flagsChanged:
                // Modifier key down edges only (ignore release).
                let keyCode = Int(event.getIntegerValueField(.keyboardEventKeycode))
                if keyMonitorModifierIsDown(event: event, keyCode: keyCode) {
                    monitor.store.record(keyCode: keyCode)
                }

            case .leftMouseDown:
                monitor.store.recordMouseClick(button: .left)
                // System click count: 2 = double-click gesture (second down). Still counted in left.
                if event.getIntegerValueField(.mouseEventClickState) == 2 {
                    monitor.store.recordMouseDoubleClick()
                }

            case .rightMouseDown:
                monitor.store.recordMouseClick(button: .right)

            case .otherMouseDown:
                // macOS: 2 = middle, 3 = back, 4 = forward (matches Windows XBUTTON1/2), 5+ = other.
                let button = event.getIntegerValueField(.mouseEventButtonNumber)
                let kind: MouseClickButton
                switch button {
                case 2: kind = .middle
                case 3: kind = .back
                case 4: kind = .forward
                default: kind = .other
                }
                monitor.store.recordMouseClick(button: kind)

            case .scrollWheel:
                if let up = inputMonitorScrollIsUp(event) {
                    monitor.store.recordMouseScroll(up: up)
                }

            case .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
                monitor.recordMouseMotion(at: event.location)

            default:
                break
            }

            return Unmanaged.passUnretained(event)
        }

        let refcon = UnsafeMutableRawPointer(Unmanaged.passUnretained(self).toOpaque())

        // Prefer HID tap; fall back to session tap. Use defaultTap (not listenOnly)
        // so macOS reliably delivers events after Accessibility is granted.
        let locations: [CGEventTapLocation] = [.cghidEventTap, .cgSessionEventTap]
        var created: CFMachPort?
        for location in locations {
            if let tap = CGEvent.tapCreate(
                tap: location,
                place: .headInsertEventTap,
                options: .defaultTap,
                eventsOfInterest: mask,
                callback: callback,
                userInfo: refcon
            ) {
                created = tap
                NSLog("Tappy: event tap created at location \(location.rawValue)")
                break
            }
        }

        guard let tap = created else {
            lastError = "无法创建输入监听（请检查辅助功能 / 输入监控权限）"
            NSLog("Tappy: failed to create event tap")
            onStateChange?()
            return false
        }

        eventTap = tap
        runLoopSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        if let runLoopSource {
            CFRunLoopAddSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        }
        CGEvent.tapEnable(tap: tap, enable: true)
        isRunning = true
        isPaused = false
        lastMouseLocation = nil
        distanceRemainder = 0
        pendingDistancePx = 0
        startDistanceFlushTimer()
        lastError = nil
        onStateChange?()
        return true
    }

    func stop() {
        flushPendingDistance()
        stopDistanceFlushTimer()
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
        }
        if let runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        }
        eventTap = nil
        runLoopSource = nil
        lastMouseLocation = nil
        distanceRemainder = 0
        isRunning = false
        onStateChange?()
    }

    func togglePaused() {
        isPaused.toggle()
        if isPaused {
            flushPendingDistance()
            lastMouseLocation = nil
            distanceRemainder = 0
        }
        onStateChange?()
    }

    func setPaused(_ paused: Bool) {
        isPaused = paused
        if paused {
            flushPendingDistance()
            lastMouseLocation = nil
            distanceRemainder = 0
        }
        onStateChange?()
    }

    private func recordMouseMotion(at location: CGPoint) {
        defer { lastMouseLocation = location }
        guard let previous = lastMouseLocation else { return }
        let dx = location.x - previous.x
        let dy = location.y - previous.y
        let distance = hypot(dx, dy) + distanceRemainder
        let whole = Int(distance)
        distanceRemainder = distance - CGFloat(whole)
        if whole > 0 {
            pendingDistancePx += whole
            // Flush early if a large move batches up, so distance stays timely without per-event store hops.
            if pendingDistancePx >= 64 {
                flushPendingDistance()
            }
        }
    }

    private func startDistanceFlushTimer() {
        stopDistanceFlushTimer()
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + 0.25, repeating: 0.25)
        timer.setEventHandler { [weak self] in
            self?.flushPendingDistance()
        }
        timer.resume()
        distanceFlushTimer = timer
    }

    private func stopDistanceFlushTimer() {
        distanceFlushTimer?.cancel()
        distanceFlushTimer = nil
    }

    private func flushPendingDistance() {
        let pixels = pendingDistancePx
        guard pixels > 0 else { return }
        pendingDistancePx = 0
        store.recordMouseDistance(pixels: pixels)
    }

}

private func inputMonitorIsMouseMotion(_ type: CGEventType) -> Bool {
    switch type {
    case .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
        return true
    default:
        return false
    }
}

/// Trackpads often report 0 line delta and only pixel/fixed-point deltas.
private func inputMonitorScrollIsUp(_ event: CGEvent) -> Bool? {
    let point = event.getDoubleValueField(.scrollWheelEventPointDeltaAxis1)
    if point != 0 { return point > 0 }
    let fixed = event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1)
    if fixed != 0 { return fixed > 0 }
    let lines = event.getDoubleValueField(.scrollWheelEventDeltaAxis1)
    if lines != 0 { return lines > 0 }
    return nil
}

private func keyMonitorModifierIsDown(event: CGEvent, keyCode: Int) -> Bool {
    let flags = event.flags
    switch keyCode {
    case 55, 54: // Cmd L/R
        return flags.contains(.maskCommand)
    case 56, 60: // Shift L/R
        return flags.contains(.maskShift)
    case 58, 61: // Option L/R
        return flags.contains(.maskAlternate)
    case 59, 62: // Control L/R
        return flags.contains(.maskControl)
    case 63: // Fn
        return flags.contains(.maskSecondaryFn)
    case 57: // Caps Lock — count on toggle to on
        return flags.contains(.maskAlphaShift)
    default:
        return false
    }
}
