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
    private weak var updateMenuItem: NSMenuItem?
    private weak var updateProgressLabel: NSTextField?
    private weak var updateProgressBar: NSProgressIndicator?
    private var showingDownloadProgress = false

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
            self.refreshLiveCounts(
                keys: total,
                mouseClicks: self.store.todayMouseClicks,
                mouseScroll: self.store.todayMouseScroll,
                mouseDouble: self.store.todayMouseDouble
            )
        }
        store.onTodayMouseChange = { [weak self] clicks, scroll, double in
            guard let self else { return }
            self.refreshLiveCounts(
                keys: self.store.todayTotal,
                mouseClicks: clicks,
                mouseScroll: scroll,
                mouseDouble: double
            )
        }
        monitor.onStateChange = { [weak self] in
            self?.rebuildMenuUnlessUpdating()
        }
        cloudSync.onStateChange = { [weak self] in
            self?.rebuildMenuUnlessUpdating()
        }
        updateChecker.onStateChange = { [weak self] in
            self?.handleUpdateStateChange()
        }

        rebuildMenu()
    }

    func showPermissionNeeded() {
        rebuildMenu()
    }

    func rebuildMenuPublic() {
        rebuildMenu()
    }

    /// Avoid tearing down an open menu while an update is downloading/installing.
    private func rebuildMenuUnlessUpdating() {
        switch updateChecker.phase {
        case .downloading, .installing:
            return
        default:
            rebuildMenu()
        }
    }

    private func rebuildMenu() {
        let menu = NSMenu()

        menu.addItem(makeHeaderMenuItem())
        menu.addItem(.separator())

        let totalItem = makeInfoMenuItem(keysMenuTitle(store.todayTotal))
        menu.addItem(totalItem)
        keysMenuItem = totalItem

        let mouseItem = makeInfoMenuItem(
            mouseMenuTitle(
                clicks: store.todayMouseClicks,
                double: store.todayMouseDouble,
                scroll: store.todayMouseScroll
            )
        )
        menu.addItem(mouseItem)
        mouseMenuItem = mouseItem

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
            mouseScroll: store.todayMouseScroll,
            mouseDouble: store.todayMouseDouble
        )
        // Custom NSMenuItem.view does not auto-expand; stretch to full menu width so
        // trailing text lines up with ⌘ shortcuts on standard items.
        syncCustomMenuViewWidths(in: menu)
        DispatchQueue.main.async { [weak self] in
            self?.syncCustomMenuViewWidths(in: menu)
        }
    }

    private func syncCustomMenuViewWidths(in menu: NSMenu) {
        let width = menu.size.width
        guard width > 1 else { return }
        for item in menu.items {
            guard let view = item.view else { continue }
            if abs(view.frame.width - width) > 0.5 {
                view.setFrameSize(NSSize(width: width, height: view.frame.height))
            }
            view.needsLayout = true
            view.layoutSubtreeIfNeeded()
        }
    }

    private func refreshLiveCounts(keys: Int, mouseClicks: Int, mouseScroll: Int, mouseDouble: Int) {
        statusItem.button?.title = composedStatusTitle(keys: keys, mouseClicks: mouseClicks)
        setInfoMenuItemTitle(keysMenuItem, keysMenuTitle(keys))
        setInfoMenuItemTitle(
            mouseMenuItem,
            mouseMenuTitle(clicks: mouseClicks, double: mouseDouble, scroll: mouseScroll)
        )
    }

    private func handleUpdateStateChange() {
        switch updateChecker.phase {
        case .downloading(let version, let fraction):
            // Prefer in-place updates so an open menu stays open.
            if showingDownloadProgress, updateProgressLabel != nil, updateProgressBar != nil {
                applyDownloadProgress(version: version, fraction: fraction)
            } else if updateMenuItem?.menu != nil {
                replaceUpdateItemWithProgress(version: version, fraction: fraction)
            } else {
                rebuildMenu()
            }
            statusItem.button?.title = composedStatusTitle(
                keys: store.todayTotal,
                mouseClicks: store.todayMouseClicks
            )
        case .installing(let version):
            if updateMenuItem?.menu != nil, updateProgressLabel != nil {
                applyInstallingState(version: version)
            } else {
                showingDownloadProgress = false
                rebuildMenu()
            }
            statusItem.button?.title = composedStatusTitle(
                keys: store.todayTotal,
                mouseClicks: store.todayMouseClicks
            )
        default:
            showingDownloadProgress = false
            updateProgressLabel = nil
            updateProgressBar = nil
            rebuildMenu()
            statusItem.button?.title = composedStatusTitle(
                keys: store.todayTotal,
                mouseClicks: store.todayMouseClicks
            )
        }
    }

    private func composedStatusTitle(keys: Int, mouseClicks: Int) -> String {
        switch updateChecker.phase {
        case .downloading(_, let fraction):
            if let fraction {
                return "↓\(Int((fraction * 100).rounded()))%"
            }
            return "↓…"
        case .installing:
            return "安装中…"
        default:
            return statusTitle(keys: keys, mouseClicks: mouseClicks)
        }
    }

    private func applyDownloadProgress(version: String, fraction: Double?) {
        updateProgressBar?.isHidden = false
        if let fraction {
            let percent = Int((fraction * 100).rounded())
            updateProgressLabel?.stringValue = "下载 \(version)… \(percent)%"
            updateProgressBar?.isIndeterminate = false
            updateProgressBar?.stopAnimation(nil)
            updateProgressBar?.doubleValue = fraction
        } else {
            updateProgressLabel?.stringValue = "下载 \(version)…"
            updateProgressBar?.isIndeterminate = true
            updateProgressBar?.startAnimation(nil)
        }
        updateProgressLabel?.superview?.needsLayout = true
    }

    private func applyInstallingState(version: String) {
        updateProgressLabel?.stringValue = "安装 \(version)…"
        updateProgressLabel?.textColor = .systemRed
        if let bar = updateProgressBar {
            bar.isIndeterminate = false
            bar.stopAnimation(nil)
            bar.doubleValue = 1
        }
        updateProgressLabel?.superview?.needsLayout = true
    }

    /// Swap the existing header row to a progress view without rebuilding the menu.
    private func replaceUpdateItemWithProgress(version: String, fraction: Double?) {
        guard let item = updateMenuItem else { return }
        let view = makeHeaderProgressView(version: version, fraction: fraction)
        item.isEnabled = false
        item.title = ""
        item.action = nil
        item.target = nil
        item.view = view
        showingDownloadProgress = true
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

    private static func menuLabel(_ title: String, color: NSColor = .labelColor) -> NSAttributedString {
        NSAttributedString(string: title, attributes: [
            .font: NSFont.menuFont(ofSize: 0),
            .foregroundColor: color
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

    private func mouseMenuTitle(clicks: Int, double: Int, scroll: Int) -> String {
        "今日鼠标 \(formatCount(clicks)) 击 · 双击 \(formatCount(double)) · 滚轮 \(formatCount(scroll))"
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
        // Show progress immediately in the open menu (custom view click does not dismiss).
        if let version = updateChecker.uiVersion {
            replaceUpdateItemWithProgress(version: version, fraction: 0)
            statusItem.button?.title = "↓0%"
        }
        updateChecker.installPendingUpdate()
    }

    /// Top menu row: version on the left; update action / progress on the right.
    private func makeHeaderMenuItem() -> NSMenuItem {
        showingDownloadProgress = false
        updateProgressLabel = nil
        updateProgressBar = nil
        updateMenuItem = nil

        let versionText = "Tappy \(AppVersion.current)"
        switch updateChecker.phase {
        case .idle, .checking:
            return makeInfoMenuItem(versionText)
        case .available(let release):
            let item = makeVersionActionRow(
                versionText: versionText,
                actionText: "有新版本 \(release.version) — 点击更新",
                clickable: true
            )
            updateMenuItem = item
            return item
        case .downloading(let version, let fraction):
            let item = NSMenuItem()
            item.isEnabled = false
            item.view = makeHeaderProgressView(version: version, fraction: fraction)
            updateMenuItem = item
            showingDownloadProgress = true
            return item
        case .installing(let version):
            let item = makeVersionActionRow(
                versionText: versionText,
                actionText: "正在安装 \(version)…",
                clickable: false
            )
            updateMenuItem = item
            return item
        case .failed(let message):
            let item = makeVersionActionRow(
                versionText: versionText,
                actionText: "更新失败 — 点击重试",
                clickable: true
            )
            item.toolTip = message
            updateMenuItem = item
            return item
        }
    }

    /// Insets inside the full-width custom view.
    /// Standard NSMenuItem titles sit after the state/checkmark column (~20pt+);
    /// key equivalents keep ~16–20pt from the trailing edge. Custom views draw
    /// edge-to-edge for highlight, so text needs these larger insets to match.
    private static let menuPadLeading: CGFloat = 22
    private static let menuPadTrailing: CGFloat = 18
    private static let menuViewWidth: CGFloat = 300

    /// One row: version (leading) + action (trailing). Layout in `layout()` so NSMenu width changes stay aligned.
    private func makeVersionActionRow(versionText: String, actionText: String, clickable: Bool) -> NSMenuItem {
        let row = HeaderMenuRowView(
            frame: NSRect(x: 0, y: 0, width: Self.menuViewWidth, height: 22),
            versionText: versionText,
            actionText: actionText,
            padLeading: Self.menuPadLeading,
            padTrailing: Self.menuPadTrailing
        )
        row.autoresizingMask = [.width]
        if clickable {
            row.onClick = { [weak self] in
                self?.installUpdateAction()
            }
            row.toolTip = "点击更新"
        }

        let item = NSMenuItem()
        item.view = row
        return item
    }

    private func makeHeaderProgressView(version: String, fraction: Double?) -> NSView {
        let row = HeaderMenuProgressView(
            frame: NSRect(x: 0, y: 0, width: Self.menuViewWidth, height: 40),
            versionText: "Tappy \(AppVersion.current)",
            padLeading: Self.menuPadLeading,
            padTrailing: Self.menuPadTrailing
        )
        row.autoresizingMask = [.width]
        updateProgressLabel = row.statusLabel
        updateProgressBar = row.progressBar
        applyDownloadProgress(version: version, fraction: fraction)
        return row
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

/// Header row with space-between layout. Uses `layout()` because NSMenu resizes item views by frame.
private final class HeaderMenuRowView: NSView {
    var onClick: (() -> Void)?
    private let versionLabel: NSTextField
    private let actionLabel: NSTextField
    private let padLeading: CGFloat
    private let padTrailing: CGFloat
    private var hovered = false
    private let versionColor = NSColor.labelColor
    private let actionColor = NSColor.systemRed

    init(
        frame: NSRect,
        versionText: String,
        actionText: String,
        padLeading: CGFloat,
        padTrailing: CGFloat
    ) {
        self.padLeading = padLeading
        self.padTrailing = padTrailing
        versionLabel = NSTextField(labelWithString: versionText)
        versionLabel.font = .menuFont(ofSize: 0)
        versionLabel.textColor = versionColor
        versionLabel.lineBreakMode = .byTruncatingTail

        actionLabel = NSTextField(labelWithString: actionText)
        actionLabel.font = .menuFont(ofSize: 0)
        actionLabel.textColor = actionColor
        actionLabel.alignment = .right
        actionLabel.lineBreakMode = .byTruncatingTail

        super.init(frame: frame)
        addSubview(versionLabel)
        addSubview(actionLabel)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var intrinsicContentSize: NSSize { NSSize(width: 300, height: 22) }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        syncWidthToEnclosingMenu()
    }

    private func syncWidthToEnclosingMenu() {
        guard let menu = enclosingMenuItem?.menu else { return }
        let width = menu.size.width
        guard width > 1, abs(frame.width - width) > 0.5 else { return }
        setFrameSize(NSSize(width: width, height: frame.height))
        needsLayout = true
    }

    override func layout() {
        super.layout()
        syncWidthToEnclosingMenu()

        let labelH: CGFloat = 18
        let y = (bounds.height - labelH) / 2
        let gap: CGFloat = 10
        let contentW = max(0, bounds.width - padLeading - padTrailing)

        versionLabel.sizeToFit()
        actionLabel.sizeToFit()
        var actionW = min(actionLabel.bounds.width, contentW * 0.75)
        var versionW = min(versionLabel.bounds.width, contentW - actionW - gap)
        if versionW + actionW + gap > contentW {
            versionW = min(versionLabel.bounds.width, contentW * 0.32)
            actionW = max(0, contentW - versionW - gap)
        }

        versionLabel.frame = NSRect(x: padLeading, y: y, width: versionW, height: labelH)
        actionLabel.frame = NSRect(
            x: bounds.width - padTrailing - actionW,
            y: y,
            width: actionW,
            height: labelH
        )
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        ))
    }

    override func mouseEntered(with event: NSEvent) {
        guard onClick != nil else { return }
        hovered = true
        versionLabel.textColor = .selectedMenuItemTextColor
        actionLabel.textColor = .selectedMenuItemTextColor
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        hovered = false
        versionLabel.textColor = versionColor
        actionLabel.textColor = actionColor
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        if hovered {
            NSColor.controlAccentColor.setFill()
            bounds.fill()
        }
        super.draw(dirtyRect)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        onClick == nil ? super.hitTest(point) : (bounds.contains(point) ? self : nil)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseUp(with event: NSEvent) {
        onClick?()
    }
}

/// Download/install progress under the same padded space-between header.
private final class HeaderMenuProgressView: NSView {
    let statusLabel: NSTextField
    let progressBar: NSProgressIndicator
    private let versionLabel: NSTextField
    private let padLeading: CGFloat
    private let padTrailing: CGFloat

    init(frame: NSRect, versionText: String, padLeading: CGFloat, padTrailing: CGFloat) {
        self.padLeading = padLeading
        self.padTrailing = padTrailing
        versionLabel = NSTextField(labelWithString: versionText)
        versionLabel.font = .menuFont(ofSize: 0)
        versionLabel.textColor = .labelColor
        versionLabel.lineBreakMode = .byTruncatingTail

        statusLabel = NSTextField(labelWithString: "")
        statusLabel.font = .menuFont(ofSize: 0)
        statusLabel.textColor = .systemRed
        statusLabel.alignment = .right
        statusLabel.lineBreakMode = .byTruncatingTail

        progressBar = NSProgressIndicator()
        progressBar.style = .bar
        progressBar.controlSize = .small
        progressBar.isDisplayedWhenStopped = true
        progressBar.minValue = 0
        progressBar.maxValue = 1

        super.init(frame: frame)
        addSubview(versionLabel)
        addSubview(statusLabel)
        addSubview(progressBar)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var intrinsicContentSize: NSSize { NSSize(width: 300, height: 40) }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        syncWidthToEnclosingMenu()
    }

    private func syncWidthToEnclosingMenu() {
        guard let menu = enclosingMenuItem?.menu else { return }
        let width = menu.size.width
        guard width > 1, abs(frame.width - width) > 0.5 else { return }
        setFrameSize(NSSize(width: width, height: frame.height))
        needsLayout = true
    }

    override func layout() {
        super.layout()
        syncWidthToEnclosingMenu()

        let labelH: CGFloat = 18
        let gap: CGFloat = 10
        let contentW = max(0, bounds.width - padLeading - padTrailing)

        versionLabel.sizeToFit()
        statusLabel.sizeToFit()
        var statusW = min(max(statusLabel.bounds.width, 80), contentW * 0.75)
        var versionW = min(versionLabel.bounds.width, contentW - statusW - gap)
        if versionW + statusW + gap > contentW {
            versionW = min(versionLabel.bounds.width, contentW * 0.32)
            statusW = max(0, contentW - versionW - gap)
        }

        versionLabel.frame = NSRect(x: padLeading, y: 20, width: versionW, height: labelH)
        statusLabel.frame = NSRect(
            x: bounds.width - padTrailing - statusW,
            y: 20,
            width: statusW,
            height: labelH
        )
        progressBar.frame = NSRect(x: padLeading, y: 6, width: contentW, height: 10)
    }
}
