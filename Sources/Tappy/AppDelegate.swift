import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusBar: StatusBarController?
    private var store: KeyCountStore?
    private var monitor: InputMonitor?
    private var server: LocalServer?
    private var cloudSync: CloudSync?
    private var updateChecker: UpdateChecker?
    private var permissionTimer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        LaunchAtLogin.applyDefaultIfNeeded()

        let store = KeyCountStore()
        self.store = store

        let monitor = InputMonitor(store: store)
        self.monitor = monitor

        let server = LocalServer(store: store, monitor: monitor)
        self.server = server
        server.start()

        let cloudSync = CloudSync(store: store)
        self.cloudSync = cloudSync
        cloudSync.start()

        let updateChecker = UpdateChecker()
        self.updateChecker = updateChecker
        updateChecker.start()

        statusBar = StatusBarController(
            store: store,
            monitor: monitor,
            cloudSync: cloudSync,
            updateChecker: updateChecker
        )

        tryStartMonitoring()
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] timer in
            guard let self, let monitor = self.monitor else {
                timer.invalidate()
                return
            }
            if monitor.isRunning {
                timer.invalidate()
                self.permissionTimer = nil
                return
            }
            self.tryStartMonitoring()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        permissionTimer?.invalidate()
        updateChecker?.stop()
        cloudSync?.syncNow()
        cloudSync?.stop()
        monitor?.stop()
        store?.flush()
        server?.stop()
    }

    private func tryStartMonitoring() {
        guard let monitor else { return }
        if AccessibilityPermission.isTrusted() {
            if monitor.start() {
                statusBar?.rebuildMenuPublic()
            } else {
                statusBar?.showPermissionNeeded()
            }
        } else {
            // Ad-hoc rebuilds change the code signature; macOS often drops trust until
            // the user re-approves. Prompt once so the system dialog / settings appear.
            AccessibilityPermission.promptIfNeeded()
            statusBar?.showPermissionNeeded()
        }
    }
}
