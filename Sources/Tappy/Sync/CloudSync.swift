import Foundation

final class CloudSync {
    private let store: KeyCountStore
    private var timer: DispatchSourceTimer?
    private let queue = DispatchQueue(label: "com.tappy.sync", qos: .utility)
    private(set) var lastError: String?
    private(set) var lastSyncAt: Date?
    private(set) var lastSyncedCount: Int = 0

    var onStateChange: (() -> Void)?

    init(store: KeyCountStore) {
        self.store = store
    }

    func start() {
        stop()
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 5, repeating: 30)
        timer.setEventHandler { [weak self] in
            self?.syncNow()
        }
        timer.resume()
        self.timer = timer
        queue.async { [weak self] in self?.syncNow() }
    }

    func stop() {
        timer?.cancel()
        timer = nil
    }

    func syncNow() {
        let config = SyncConfig.load()
        guard config.isReady else {
            lastError = nil
            return
        }

        let day = KeyCountStore.todayString()
        let keys = store.counts(day: day)
        let combos = store.comboCounts(day: day)
        let mouse = store.mouseStats(day: day)
        guard !keys.isEmpty || !combos.isEmpty || mouse.hasActivity else {
            lastError = nil
            notify()
            return
        }

        guard let url = URL(string: "\(config.normalizedBaseURL)/api/v1/heartbeats") else {
            lastError = "服务器 URL 无效"
            notify()
            return
        }

        DeviceIdentity.refreshNameIfNeeded()
        let device = DeviceIdentity.current

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(config.apiKey, forHTTPHeaderField: "X-Api-Key")
        request.setValue("Bearer \(config.apiKey)", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 15

        var payload: [String: Any] = [
            "day": day,
            "client": "macos/\(AppVersion.current)",
            "deviceId": device.deviceId,
            "deviceName": device.deviceName,
            "platform": DeviceIdentity.platform,
            "keys": keys.map { [
                "keyCode": $0.keyCode,
                "keyName": $0.keyName,
                "count": $0.count
            ] },
            "combos": combos.map { [
                "comboId": $0.comboId,
                "comboName": $0.comboName,
                "count": $0.count
            ] }
        ]
        if mouse.hasActivity {
            payload["mouse"] = mouse.asHeartbeatDictionary()
        }

        do {
            request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        } catch {
            lastError = "编码失败"
            notify()
            return
        }

        let sem = DispatchSemaphore(value: 0)
        var syncError: String?
        var synced = 0

        let task = URLSession.shared.dataTask(with: request) { data, response, error in
            defer { sem.signal() }
            if let error {
                syncError = error.localizedDescription
                return
            }
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            if code == 401 {
                syncError = "API Key 无效"
                return
            }
            if code < 200 || code >= 300 {
                let body = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
                syncError = "同步失败 (\(code)) \(body)"
                return
            }
            synced = keys.count
        }
        task.resume()
        _ = sem.wait(timeout: .now() + 20)

        if let syncError {
            lastError = syncError
            NSLog("Tappy sync error: %@", syncError)
        } else {
            lastError = nil
            lastSyncAt = Date()
            lastSyncedCount = synced
            NSLog(
                "Tappy synced %d keys, %d combos, mouse=%@ for %@",
                synced,
                combos.count,
                mouse.hasActivity ? "yes" : "no",
                day
            )
        }
        notify()
    }

    private func notify() {
        DispatchQueue.main.async { [weak self] in
            self?.onStateChange?()
        }
    }
}
