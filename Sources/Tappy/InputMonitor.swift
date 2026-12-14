import Foundation
import CoreGraphics
import AppKit

final class InputMonitor {
    private let store: KeyCountStore
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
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

        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
            | CGEventMask(1 << CGEventType.flagsChanged.rawValue)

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

            guard !monitor.isPaused else {
                return Unmanaged.passUnretained(event)
            }

            if type == .keyDown {
                // Ignore key-repeat so long-press does not inflate counts.
                if event.getIntegerValueField(.keyboardEventAutorepeat) == 0 {
                    let keyCode = Int(event.getIntegerValueField(.keyboardEventKeycode))
                    monitor.store.record(keyCode: keyCode)
                    if let combo = KeyNames.combo(flags: event.flags, keyCode: keyCode) {
                        monitor.store.recordCombo(id: combo.id, name: combo.name)
                    }
                }
            } else if type == .flagsChanged {
                // Modifier key down edges only (ignore release).
                let keyCode = Int(event.getIntegerValueField(.keyboardEventKeycode))
                if keyMonitorModifierIsDown(event: event, keyCode: keyCode) {
                    monitor.store.record(keyCode: keyCode)
                }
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
            lastError = "无法创建按键监听（请检查辅助功能 / 输入监控权限）"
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
        lastError = nil
        onStateChange?()
        return true
    }

    func stop() {
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
        }
        if let runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        }
        eventTap = nil
        runLoopSource = nil
        isRunning = false
        onStateChange?()
    }

    func togglePaused() {
        isPaused.toggle()
        onStateChange?()
    }

    func setPaused(_ paused: Bool) {
        isPaused = paused
        onStateChange?()
    }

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
