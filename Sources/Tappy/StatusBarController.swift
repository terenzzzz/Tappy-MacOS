import AppKit

final class StatusBarController: NSObject {
    private let store: KeyCountStore
    private let monitor: InputMonitor
    private let cloudSync: CloudSync
    private let statusItem: NSStatusItem

    init(store: KeyCountStore, monitor: InputMonitor, cloudSync: CloudSync) {
        self.store = store
        self.monitor = monitor
        self.cloudSync = cloudSync
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()

        if let button = statusItem.button {
            button.image = Self.statusBarImage()
            button.imagePosition = .imageLeading
            button.title = formatCount(store.todayTotal)
        }

        store.onTodayTotalChange = { [weak self] total in
            self?.statusItem.button?.title = self?.formatCount(total) ?? ""
        }
        monitor.onStateChange = { [weak self] in
            self?.rebuildMenu()
        }
        cloudSync.onStateChange = { [weak self] in
            self?.rebuildMenu()
        }

        rebuildMenu()
    }

    func showPermissionNeeded() {
        rebuildMenu()
    }

    func rebuildMenuPublic() {
        rebuildMenu()
    }

    private func rebuildMenu() {
        let menu = NSMenu()

        let totalItem = NSMenuItem(
            title: "今日 \(formatCount(store.todayTotal)) 次",
            action: nil,
            keyEquivalent: ""
        )
        totalItem.isEnabled = false
        menu.addItem(totalItem)

        DeviceIdentity.refreshNameIfNeeded()
        let device = DeviceIdentity.current
        let deviceNameItem = NSMenuItem(
            title: "设备：\(device.deviceName)",
            action: nil,
            keyEquivalent: ""
        )
        deviceNameItem.isEnabled = false
        menu.addItem(deviceNameItem)

        let deviceIdItem = NSMenuItem(
            title: "设备 ID：\(device.deviceId)",
            action: nil,
            keyEquivalent: ""
        )
        deviceIdItem.isEnabled = false
        menu.addItem(deviceIdItem)
        menu.addItem(.separator())

        if !AccessibilityPermission.isTrusted() || !monitor.isRunning {
            let statusTitle: String
            if !AccessibilityPermission.isTrusted() {
                statusTitle = "状态：权限未生效"
            } else if let err = monitor.lastError {
                statusTitle = "状态：\(err)"
            } else {
                statusTitle = "状态：未在监听"
            }
            let status = NSMenuItem(title: statusTitle, action: nil, keyEquivalent: "")
            status.isEnabled = false
            menu.addItem(status)

            let perm = NSMenuItem(
                title: "打开辅助功能设置…",
                action: #selector(openPermissionSettings),
                keyEquivalent: ""
            )
            perm.target = self
            menu.addItem(perm)

            let recheck = NSMenuItem(
                title: "重新检测权限并开始统计",
                action: #selector(recheckPermission),
                keyEquivalent: "r"
            )
            recheck.target = self
            menu.addItem(recheck)
            menu.addItem(.separator())
        } else {
            let pauseTitle = monitor.isPaused ? "继续统计" : "暂停统计"
            let pause = NSMenuItem(title: pauseTitle, action: #selector(togglePause), keyEquivalent: "")
            pause.target = self
            menu.addItem(pause)
            menu.addItem(.separator())
        }

        let config = SyncConfig.load()
        let syncTitle: String
        if !config.enabled {
            syncTitle = "云同步：关闭"
        } else if let err = cloudSync.lastError {
            syncTitle = "云同步：失败（\(err)）"
        } else if cloudSync.lastSyncAt != nil {
            syncTitle = "云同步：已开启"
        } else {
            syncTitle = "云同步：等待首次同步"
        }
        let syncStatus = NSMenuItem(title: syncTitle, action: nil, keyEquivalent: "")
        syncStatus.isEnabled = false
        menu.addItem(syncStatus)

        let syncSettings = NSMenuItem(
            title: "配置 API Key…",
            action: #selector(configureSync),
            keyEquivalent: ","
        )
        syncSettings.target = self
        menu.addItem(syncSettings)

        let syncNow = NSMenuItem(
            title: "立即同步",
            action: #selector(syncNowAction),
            keyEquivalent: "s"
        )
        syncNow.target = self
        menu.addItem(syncNow)
        menu.addItem(.separator())

        let dash = NSMenuItem(title: "打开仪表盘", action: #selector(openDashboard), keyEquivalent: "o")
        dash.target = self
        menu.addItem(dash)

        menu.addItem(.separator())

        let quit = NSMenuItem(title: "退出 Tappy", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)

        statusItem.menu = menu
    }

    @objc private func openPermissionSettings() {
        AccessibilityPermission.openSystemSettings()
    }

    @objc private func recheckPermission() {
        if AccessibilityPermission.isTrusted() {
            monitor.start()
            rebuildMenu()
        } else {
            AccessibilityPermission.promptIfNeeded()
            AccessibilityPermission.openSystemSettings()
            rebuildMenu()
        }
    }

    @objc private func togglePause() {
        monitor.togglePaused()
        rebuildMenu()
    }

    @objc private func openDashboard() {
        guard let url = URL(string: AppConfig.dashboardURL) else { return }
        NSWorkspace.shared.open(url)
    }

    @objc private func syncNowAction() {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            self?.cloudSync.syncNow()
        }
    }

    @objc private func configureSync() {
        let current = SyncConfig.load()

        let alert = NSAlert()
        alert.messageText = "云同步设置"
        alert.informativeText = "在网页注册后粘贴 API Key。仅上传按键次数，不上传输入内容。"
        alert.addButton(withTitle: "保存")
        alert.addButton(withTitle: "取消")

        let width: CGFloat = 320
        let content = NSView(frame: NSRect(x: 0, y: 0, width: width, height: 118))

        let enableButton = NSButton(
            checkboxWithTitle: "启用云同步",
            target: nil,
            action: nil
        )
        enableButton.state = current.enabled ? .on : .off
        enableButton.frame = NSRect(x: 0, y: 90, width: width, height: 22)
        content.addSubview(enableButton)

        let serverLabel = NSTextField(labelWithString: "服务器  \(AppConfig.apiBaseURL)")
        serverLabel.font = .systemFont(ofSize: 12)
        serverLabel.textColor = .secondaryLabelColor
        serverLabel.lineBreakMode = .byTruncatingMiddle
        serverLabel.frame = NSRect(x: 0, y: 64, width: width, height: 18)
        content.addSubview(serverLabel)

        let keyLabel = NSTextField(labelWithString: "API Key")
        keyLabel.font = .systemFont(ofSize: 12)
        keyLabel.frame = NSRect(x: 0, y: 36, width: width, height: 16)
        content.addSubview(keyLabel)

        let keyField = NSTextField(string: current.apiKey)
        keyField.placeholderString = "tp_…"
        keyField.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        keyField.frame = NSRect(x: 0, y: 4, width: width, height: 24)
        content.addSubview(keyField)

        alert.accessoryView = content

        let response = alert.runModal()
        guard response == .alertFirstButtonReturn else { return }

        var next = current
        next.enabled = enableButton.state == .on
        next.serverURL = AppConfig.apiBaseURL
        next.apiKey = keyField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        next.save()

        DispatchQueue.global(qos: .utility).async { [weak self] in
            self?.cloudSync.syncNow()
        }
        rebuildMenu()
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    private func formatCount(_ value: Int) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        return formatter.string(from: NSNumber(value: value)) ?? "\(value)"
    }

    private static func statusBarImage() -> NSImage {
        // Prefer monochrome template asset so macOS tints it like other menu bar icons.
        if let image = Bundle.main.image(forResource: "StatusBarIcon") {
            let pointSize = NSSize(width: 18, height: 18)
            let sized = NSImage(size: pointSize)
            sized.lockFocus()
            NSGraphicsContext.current?.imageInterpolation = .high
            image.draw(
                in: NSRect(origin: .zero, size: pointSize),
                from: .zero,
                operation: .sourceOver,
                fraction: 1
            )
            sized.unlockFocus()
            sized.isTemplate = true
            sized.accessibilityDescription = "Tappy"
            return sized
        }
        let fallback = NSImage(systemSymbolName: "keyboard", accessibilityDescription: "Tappy")
            ?? NSImage(size: NSSize(width: 18, height: 18))
        fallback.isTemplate = true
        return fallback
    }
}
