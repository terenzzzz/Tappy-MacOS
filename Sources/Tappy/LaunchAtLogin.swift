import Foundation
import ServiceManagement

/// Login item via `SMAppService` (macOS 13+). First run enables it once by default.
enum LaunchAtLogin {
    private static let configuredKey = "LaunchAtLogin.configured"

    static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    /// Call once at launch: first install enables login item; later launches leave user choice alone.
    static func applyDefaultIfNeeded() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: configuredKey) else { return }
        defaults.set(true, forKey: configuredKey)
        setEnabled(true)
    }

    static func setEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(true, forKey: configuredKey)
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            NSLog("Tappy: launch at login failed: %@", error.localizedDescription)
        }

        // Pending approval in System Settings → Login Items.
        if enabled, SMAppService.mainApp.status == .requiresApproval {
            SMAppService.openSystemSettingsLoginItems()
        }
    }

    static func toggle() {
        setEnabled(!isEnabled)
    }
}
