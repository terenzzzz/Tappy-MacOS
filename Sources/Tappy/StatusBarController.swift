import AppKit

final class StatusBarController: NSObject, NSMenuDelegate {
    private let store: KeyCountStore
    private let monitor: InputMonitor
    private let cloudSync: CloudSync
    private let updateChecker: UpdateChecker
    private let statusItem: NSStatusItem
    private let clientAuth = ClientAuthLogin()
    private weak var keysMenuItem: NSMenuItem?
    private weak var mouseMenuItem: NSMenuItem?

    /// Accessory controls for the sync settings alert (valid while the alert is open).
    private weak var syncEnableButton: NSButton?
    private weak var syncKeyField: NSTextField?
    private weak var syncLoginButton: NSButton?
    private weak var syncCancelLoginButton: NSButton?
    private weak var syncLogoutButton: NSButton?
    private weak var syncAccountLabel: NSTextField?
    private weak var syncHintLabel: NSTextField?

    init(store: KeyCountStore, monitor: InputMonitor, cloudSync: CloudSync, updateChecker: UpdateChecker) {
        self.store = store
        self.monitor = monitor
        self.cloudSync = cloudSync
        self.updateChecker = updateChecker
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()

        if let button = statusItem.button {
            button.image = Self.statusBarImage()
            button.imagePosition = .imageLeading
            button.title = statusTitle(
                keys: store.todayTotal,
                mouseClicks: store.todayMouseClicks
            )
        }

        store.onTodayTotalChange = { [weak self] total in
            guard let self else { return }
            self.refreshLiveCounts(keys: total, mouseClicks: self.store.todayMouseClicks, mouseScroll: self.store.todayMouseScroll)
        }
        store.onTodayMouseChange = { [weak self] clicks, scroll in
            guard let self else { return }
            self.refreshLiveCounts(keys: self.store.todayTotal, mouseClicks: clicks, mouseScroll: scroll)
        }
        monitor.onStateChange = { [weak self] in
            self?.rebuildMenu()
        }
        cloudSync.onStateChange = { [weak self] in
            self?.rebuildMenu()
        }
        updateChecker.onStateChange = { [weak self] in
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

        let totalItem = makeInfoMenuItem(keysMenuTitle(store.todayTotal))
        menu.addItem(totalItem)
        keysMenuItem = totalItem

        let mouseItem = makeInfoMenuItem(
            mouseMenuTitle(clicks: store.todayMouseClicks, scroll: store.todayMouseScroll)
        )
        menu.addItem(mouseItem)
        mouseMenuItem = mouseItem

        if let updateItem = makeUpdateMenuItem() {
            menu.addItem(updateItem)
        }

        menu.addItem(.separator())

        DeviceIdentity.refreshNameIfNeeded()
        let device = DeviceIdentity.current
        menu.addItem(makeCopyMenuItem(
            title: "设备：\(device.deviceName)",
            value: device.deviceName,
            tip: "点击复制设备名称"
        ))
        menu.addItem(makeCopyMenuItem(
            title: "设备 ID：\(device.deviceId)",
            value: device.deviceId,
            tip: "点击复制设备 ID"
        ))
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
            menu.addItem(makeInfoMenuItem(statusTitle))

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
        menu.addItem(makeInfoMenuItem(syncTitle))

        let syncSettings = NSMenuItem(
            title: "云同步设置…",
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

        let launchAtLogin = NSMenuItem(
            title: "开机自启",
            action: #selector(toggleLaunchAtLogin),
            keyEquivalent: ""
        )
        launchAtLogin.target = self
        launchAtLogin.state = LaunchAtLogin.isEnabled ? .on : .off
        menu.addItem(launchAtLogin)

        menu.addItem(.separator())

        let quit = NSMenuItem(title: "退出 Tappy", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)

        menu.delegate = self
        statusItem.menu = menu
    }

    func menuWillOpen(_ menu: NSMenu) {
        refreshLiveCounts(
            keys: store.todayTotal,
            mouseClicks: store.todayMouseClicks,
            mouseScroll: store.todayMouseScroll
        )
    }

    private func refreshLiveCounts(keys: Int, mouseClicks: Int, mouseScroll: Int) {
        statusItem.button?.title = statusTitle(keys: keys, mouseClicks: mouseClicks)
        setInfoMenuItemTitle(keysMenuItem, keysMenuTitle(keys))
        setInfoMenuItemTitle(mouseMenuItem, mouseMenuTitle(clicks: mouseClicks, scroll: mouseScroll))
    }

    /// Black label text that aligns with system items; action is a no-op.
    private func makeInfoMenuItem(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(
            title: title,
            action: #selector(ignoreInfoMenuAction(_:)),
            keyEquivalent: ""
        )
        item.target = self
        item.attributedTitle = Self.menuLabel(title)
        return item
    }

    private func makeCopyMenuItem(title: String, value: String, tip: String) -> NSMenuItem {
        let item = NSMenuItem(
            title: title,
            action: #selector(copyMenuValue(_:)),
            keyEquivalent: ""
        )
        item.target = self
        item.representedObject = value
        item.toolTip = tip
        item.attributedTitle = Self.menuLabel(title)
        return item
    }

    private func setInfoMenuItemTitle(_ item: NSMenuItem?, _ title: String) {
        item?.attributedTitle = Self.menuLabel(title)
    }

    private static func menuLabel(_ title: String) -> NSAttributedString {
        NSAttributedString(string: title, attributes: [
            .font: NSFont.menuFont(ofSize: 0),
            .foregroundColor: NSColor.labelColor
        ])
    }

    @objc private func ignoreInfoMenuAction(_ sender: Any?) {}

    @objc private func copyMenuValue(_ sender: NSMenuItem) {
        guard let value = sender.representedObject as? String, !value.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
    }

    private func statusTitle(keys: Int, mouseClicks: Int) -> String {
        "\(formatCount(keys)) · \(formatCount(mouseClicks))"
    }

    private func keysMenuTitle(_ keys: Int) -> String {
        "今日按键 \(formatCount(keys)) 次"
    }

    private func mouseMenuTitle(clicks: Int, scroll: Int) -> String {
        "今日鼠标 \(formatCount(clicks)) 击 · 滚轮 \(formatCount(scroll))"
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

    @objc private func toggleLaunchAtLogin() {
        LaunchAtLogin.toggle()
        rebuildMenu()
    }

    @objc private func installUpdateAction() {
        updateChecker.installPendingUpdate()
    }

    private func makeUpdateMenuItem() -> NSMenuItem? {
        switch updateChecker.phase {
        case .idle, .checking:
            return nil
        case .available(let release):
            let item = NSMenuItem(
                title: "有新版本 \(release.version) — 点击更新",
                action: #selector(installUpdateAction),
                keyEquivalent: ""
            )
            item.target = self
            return item
        case .downloading(let version, _):
            return makeInfoMenuItem("正在下载 \(version)…")
        case .installing(let version):
            return makeInfoMenuItem("正在安装 \(version)…")
        case .failed(let message):
            let item = NSMenuItem(
                title: "更新失败 — 点击重试",
                action: #selector(installUpdateAction),
                keyEquivalent: ""
            )
            item.target = self
            item.toolTip = message
            return item
        }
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
        alert.informativeText = "可通过网页登录自动获取 API Key，或手动粘贴。仅上传按键与鼠标聚合计数，不上传输入内容或坐标。"
        alert.addButton(withTitle: "保存")
        alert.addButton(withTitle: "取消")

        let width: CGFloat = 340
        let content = NSView(frame: NSRect(x: 0, y: 0, width: width, height: 128))

        let enableButton = NSButton(
            checkboxWithTitle: "启用云同步",
            target: nil,
            action: nil
        )
        enableButton.state = current.enabled ? .on : .off
        enableButton.frame = NSRect(x: 0, y: 104, width: width, height: 22)
        content.addSubview(enableButton)

        let serverLabel = NSTextField(labelWithString: "服务器  \(AppConfig.apiBaseURL)")
        serverLabel.font = .systemFont(ofSize: 12)
        serverLabel.textColor = .secondaryLabelColor
        serverLabel.lineBreakMode = .byTruncatingMiddle
        serverLabel.frame = NSRect(x: 0, y: 84, width: width, height: 16)
        content.addSubview(serverLabel)

        let loginButton = NSButton(
            title: "通过网页登录",
            target: self,
            action: #selector(webLoginAction)
        )
        loginButton.bezelStyle = .rounded
        loginButton.frame = NSRect(x: 0, y: 50, width: 120, height: 28)
        content.addSubview(loginButton)

        let cancelLoginButton = NSButton(
            title: "取消",
            target: self,
            action: #selector(cancelWebLoginAction)
        )
        cancelLoginButton.bezelStyle = .rounded
        cancelLoginButton.frame = NSRect(x: 128, y: 50, width: 64, height: 28)
        cancelLoginButton.isHidden = true
        content.addSubview(cancelLoginButton)

        let logoutButton = NSButton(
            title: "退出登录",
            target: self,
            action: #selector(logoutAction)
        )
        logoutButton.bezelStyle = .rounded
        logoutButton.frame = NSRect(x: 128, y: 50, width: 80, height: 28)
        content.addSubview(logoutButton)

        // Status sits on the same row as the login buttons to avoid an empty gap.
        let accountLabel = NSTextField(labelWithString: "")
        accountLabel.font = .systemFont(ofSize: 12)
        accountLabel.textColor = .secondaryLabelColor
        accountLabel.lineBreakMode = .byTruncatingTail
        accountLabel.frame = NSRect(x: 216, y: 54, width: width - 216, height: 20)
        content.addSubview(accountLabel)

        let hintLabel = NSTextField(labelWithString: "或手动填写 API Key")
        hintLabel.font = .systemFont(ofSize: 12)
        hintLabel.textColor = .secondaryLabelColor
        hintLabel.frame = NSRect(x: 0, y: 30, width: width, height: 16)
        content.addSubview(hintLabel)

        let keyField = NSTextField(string: current.apiKey)
        keyField.placeholderString = "tp_…"
        keyField.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        keyField.frame = NSRect(x: 0, y: 4, width: width, height: 24)
        content.addSubview(keyField)

        syncEnableButton = enableButton
        syncKeyField = keyField
        syncLoginButton = loginButton
        syncCancelLoginButton = cancelLoginButton
        syncLogoutButton = logoutButton
        syncAccountLabel = accountLabel
        syncHintLabel = hintLabel
        refreshSyncAccessoryUI(config: current, loginInProgress: clientAuth.isInProgress)

        alert.accessoryView = content

        let response = alert.runModal()

        // Closing the dialog cancels any in-flight browser login.
        clientAuth.cancel()
        clearSyncAccessoryRefs()

        guard response == .alertFirstButtonReturn else { return }

        var next = SyncConfig.load()
        next.enabled = enableButton.state == .on
        next.serverURL = AppConfig.apiBaseURL
        let pasted = keyField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        // If the user edited the key field away from the logged-in value, drop username.
        if pasted != next.apiKey {
            next.username = ""
        }
        next.apiKey = pasted
        next.save()

        DispatchQueue.global(qos: .utility).async { [weak self] in
            self?.cloudSync.syncNow()
        }
        rebuildMenu()
    }

    @objc private func webLoginAction() {
        guard let loginButton = syncLoginButton else { return }
        loginButton.title = "等待网页授权…"
        loginButton.isEnabled = false
        syncCancelLoginButton?.isHidden = false
        syncLogoutButton?.isHidden = true
        syncAccountLabel?.stringValue = ""
        syncHintLabel?.stringValue = "请在浏览器中完成登录与授权"
        syncHintLabel?.textColor = .secondaryLabelColor

        clientAuth.start { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let success):
                var next = SyncConfig.load()
                next.enabled = true
                next.serverURL = AppConfig.apiBaseURL
                next.apiKey = success.apiKey
                next.username = success.username
                next.save()

                self.syncKeyField?.stringValue = success.apiKey
                self.syncEnableButton?.state = .on
                self.refreshSyncAccessoryUI(config: next, loginInProgress: false)

                DispatchQueue.global(qos: .utility).async { [weak self] in
                    self?.cloudSync.syncNow()
                }
                self.rebuildMenu()

            case .failure(let failure):
                self.refreshSyncAccessoryUI(config: SyncConfig.load(), loginInProgress: false)
                self.syncHintLabel?.stringValue = failure.userMessage
                self.syncHintLabel?.textColor = .systemRed
            }
        }
    }

    @objc private func cancelWebLoginAction() {
        clientAuth.cancel()
        refreshSyncAccessoryUI(config: SyncConfig.load(), loginInProgress: false)
        syncHintLabel?.stringValue = "已取消登录"
        syncHintLabel?.textColor = .secondaryLabelColor
    }

    @objc private func logoutAction() {
        var next = SyncConfig.load()
        next.apiKey = ""
        next.username = ""
        next.save()
        syncKeyField?.stringValue = ""
        refreshSyncAccessoryUI(config: next, loginInProgress: false)
        rebuildMenu()
    }

    private func refreshSyncAccessoryUI(config: SyncConfig, loginInProgress: Bool) {
        let hasKey = !config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let loggedInName = config.username.trimmingCharacters(in: .whitespacesAndNewlines)

        if loginInProgress {
            syncLoginButton?.title = "等待网页授权…"
            syncLoginButton?.isEnabled = false
            syncCancelLoginButton?.isHidden = false
            syncLogoutButton?.isHidden = true
            return
        }

        syncLoginButton?.title = "通过网页登录"
        syncLoginButton?.isEnabled = true
        syncCancelLoginButton?.isHidden = true
        syncLogoutButton?.isHidden = !hasKey

        // Short status beside buttons; longer copy stays on the hint line.
        if !loggedInName.isEmpty {
            syncAccountLabel?.stringValue = "已登录：\(loggedInName)"
            syncAccountLabel?.textColor = .secondaryLabelColor
        } else if hasKey {
            syncAccountLabel?.stringValue = "已保存 Key"
            syncAccountLabel?.textColor = .secondaryLabelColor
        } else {
            syncAccountLabel?.stringValue = ""
        }
        syncHintLabel?.stringValue = "或手动填写 API Key"
        syncHintLabel?.textColor = .secondaryLabelColor
    }

    private func clearSyncAccessoryRefs() {
        syncEnableButton = nil
        syncKeyField = nil
        syncLoginButton = nil
        syncCancelLoginButton = nil
        syncLogoutButton = nil
        syncAccountLabel = nil
        syncHintLabel = nil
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
