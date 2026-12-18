import Foundation
import Network

final class LocalServer {
    static let preferredPort: UInt16 = 19283

    private let store: KeyCountStore
    private weak var monitor: InputMonitor?
    private var listener: NWListener?
    private(set) var port: UInt16 = LocalServer.preferredPort
    private let webRoot: URL?

    var dashboardURL: URL? {
        URL(string: "http://127.0.0.1:\(port)/")
    }

    init(store: KeyCountStore, monitor: InputMonitor? = nil) {
        self.store = store
        self.monitor = monitor
        self.webRoot = Self.resolveWebRoot()
    }

    func start() {
        do {
            let params = NWParameters.tcp
            params.allowLocalEndpointReuse = true
            let listener = try NWListener(using: params, on: NWEndpoint.Port(rawValue: Self.preferredPort)!)
            self.listener = listener
            self.port = Self.preferredPort

            listener.newConnectionHandler = { [weak self] connection in
                self?.handle(connection: connection)
            }
            listener.stateUpdateHandler = { [weak self] state in
                if case .failed = state {
                    self?.listener?.cancel()
                    self?.startOnEphemeralPort()
                }
            }
            listener.start(queue: .global(qos: .userInitiated))
            NSLog("Tappy: dashboard at http://127.0.0.1:\(port)/")
        } catch {
            startOnEphemeralPort()
        }
    }

    private func startOnEphemeralPort() {
        do {
            let params = NWParameters.tcp
            let listener = try NWListener(using: params, on: .any)
            self.listener = listener
            listener.newConnectionHandler = { [weak self] connection in
                self?.handle(connection: connection)
            }
            listener.stateUpdateHandler = { [weak self] state in
                if case .ready = state, let port = self?.listener?.port?.rawValue {
                    self?.port = port
                    NSLog("Tappy: dashboard at http://127.0.0.1:\(port)/")
                }
            }
            listener.start(queue: .global(qos: .userInitiated))
        } catch {
            NSLog("Tappy: failed to start local server: \(error)")
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
    }

    private func handle(connection: NWConnection) {
        connection.start(queue: .global(qos: .userInitiated))
        receive(on: connection, buffer: Data())
    }

    private func receive(on connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
            guard let self else {
                connection.cancel()
                return
            }
            if let error {
                NSLog("Tappy: connection error \(error)")
                connection.cancel()
                return
            }
            var buffer = buffer
            if let data {
                buffer.append(data)
            }
            if let range = buffer.range(of: Data("\r\n\r\n".utf8)) {
                let headerData = buffer.subdata(in: buffer.startIndex..<range.lowerBound)
                let request = String(data: headerData, encoding: .utf8) ?? ""
                let response = self.response(for: request)
                connection.send(content: response, completion: .contentProcessed { _ in
                    connection.cancel()
                })
                return
            }
            if isComplete {
                connection.cancel()
                return
            }
            self.receive(on: connection, buffer: buffer)
        }
    }

    private func response(for request: String) -> Data {
        let lines = request.split(separator: "\r\n", omittingEmptySubsequences: false)
        guard let requestLine = lines.first else {
            return httpResponse(status: 400, contentType: "text/plain", body: Data("Bad Request".utf8))
        }
        let parts = requestLine.split(separator: " ")
        guard parts.count >= 2, parts[0] == "GET" else {
            return httpResponse(status: 405, contentType: "text/plain", body: Data("Method Not Allowed".utf8))
        }

        let rawPath = String(parts[1])
        let urlComponents = URLComponents(string: "http://127.0.0.1\(rawPath)")
        let path = urlComponents?.path ?? rawPath
        let query = Dictionary(uniqueKeysWithValues: (urlComponents?.queryItems ?? []).compactMap { item -> (String, String)? in
            guard let value = item.value else { return nil }
            return (item.name, value)
        })

        if path.hasPrefix("/api/") {
            return apiResponse(path: path, query: query)
        }

        return staticFileResponse(path: path)
    }

    private func apiResponse(path: String, query: [String: String]) -> Data {
        let today = KeyCountStore.todayString()

        if path == "/api/summary" {
            let day = query["day"] ?? today
            let topN = Int(query["top"] ?? "10") ?? 10
            let summary = store.summary(day: day, top: topN)
            let payload: [String: Any] = [
                "day": day,
                "total": summary.total,
                "top": summary.top.map { ["keyCode": $0.keyCode, "keyName": $0.keyName, "count": $0.count] }
            ]
            return jsonResponse(payload)
        }

        if path == "/api/counts" {
            let day = query["day"] ?? today
            let counts = store.counts(day: day)
            let payload: [String: Any] = [
                "day": day,
                "keys": counts.map { ["keyCode": $0.keyCode, "keyName": $0.keyName, "count": $0.count] }
            ]
            return jsonResponse(payload)
        }

        if path == "/api/history" {
            let to = query["to"] ?? today
            let from = query["from"] ?? Self.dateOffset(from: to, days: -29)
            let rows = store.history(from: from, to: to)
            let payload: [String: Any] = [
                "from": from,
                "to": to,
                "days": rows.map { ["day": $0.day, "total": $0.total] }
            ]
            return jsonResponse(payload)
        }

        if path == "/api/mouse" {
            let day = query["day"] ?? today
            var payload = store.mouseStats(day: day).asAPIDictionary()
            payload["day"] = day
            return jsonResponse(payload)
        }

        if path == "/api/mouse/history" {
            let to = query["to"] ?? today
            let from = query["from"] ?? Self.dateOffset(from: to, days: -29)
            let rows = store.mouseHistory(from: from, to: to)
            let payload: [String: Any] = [
                "from": from,
                "to": to,
                "days": rows.map { row -> [String: Any] in
                    [
                        "day": row.day,
                        "clicks": row.stats.clicksTotal,
                        "clicksLeft": row.stats.clicksLeft,
                        "clicksRight": row.stats.clicksRight,
                        "clicksMiddle": row.stats.clicksMiddle,
                        "clicksForward": row.stats.clicksForward,
                        "clicksBack": row.stats.clicksBack,
                        "clicksOther": row.stats.clicksOther,
                        "clicksDouble": row.stats.clicksDouble,
                        "scroll": row.stats.scrollTotal,
                        "scrollUp": row.stats.scrollUp,
                        "scrollDown": row.stats.scrollDown,
                        "distancePx": row.stats.distancePx
                    ]
                }
            ]
            return jsonResponse(payload)
        }

        if path.hasPrefix("/api/key/"), path.hasSuffix("/history") {
            let trimmed = path
                .replacingOccurrences(of: "/api/key/", with: "")
                .replacingOccurrences(of: "/history", with: "")
            guard let keyCode = Int(trimmed) else {
                return httpResponse(status: 400, contentType: "text/plain", body: Data("Invalid key".utf8))
            }
            let to = query["to"] ?? today
            let from = query["from"] ?? Self.dateOffset(from: to, days: -29)
            let rows = store.keyHistory(keyCode: keyCode, from: from, to: to)
            let payload: [String: Any] = [
                "keyCode": keyCode,
                "keyName": KeyNames.name(for: keyCode),
                "from": from,
                "to": to,
                "days": rows.map { ["day": $0.day, "count": $0.count] }
            ]
            return jsonResponse(payload)
        }

        if path == "/api/health" || path == "/api/status" {
            let trusted = AccessibilityPermission.isTrusted()
            let running = monitor?.isRunning ?? false
            let paused = monitor?.isPaused ?? false
            let todayTotal = store.snapshotTodayTotal()
            let mouse = store.mouseStats(day: today)
            var payload: [String: Any] = [
                "ok": true,
                "day": today,
                "accessibilityTrusted": trusted,
                "monitoring": running,
                "paused": paused,
                "todayTotal": todayTotal,
                "todayMouseClicks": mouse.clicksTotal,
                "todayMouseScroll": mouse.scrollTotal,
                "todayMouseDistancePx": mouse.distancePx
            ]
            if let err = monitor?.lastError {
                payload["error"] = err
            }
            return jsonResponse(payload)
        }

        return httpResponse(status: 404, contentType: "application/json", body: Data("{\"error\":\"not found\"}".utf8))
    }

    private func staticFileResponse(path: String) -> Data {
        guard let webRoot else {
            let html = """
            <!DOCTYPE html>
            <html lang="zh-Hans">
            <head><meta charset="utf-8"><title>Tappy</title>
            <style>
              body{font-family:-apple-system,BlinkMacSystemFont,sans-serif;background:#F5F5F7;color:#1D1D1F;
              display:flex;min-height:100vh;align-items:center;justify-content:center;margin:0}
              main{max-width:420px;text-align:center;padding:40px}
              h1{font-weight:600;font-size:28px;margin:0 0 12px}
              p{color:#86868B;line-height:1.5}
              code{background:#fff;padding:2px 6px;border-radius:6px}
            </style></head>
            <body><main>
              <h1>Tappy</h1>
              <p>本地 API 已运行。请打开独立 Web 仪表盘：<br><code>\(AppConfig.dashboardURL)</code></p>
              <p>云同步后端：<code>\(AppConfig.apiBaseURL)</code></p>
            </main></body></html>
            """
            return httpResponse(status: 200, contentType: "text/html; charset=utf-8", body: Data(html.utf8))
        }

        let relative = path == "/" ? "index.html" : String(path.dropFirst())
        if relative.contains("..") {
            return httpResponse(status: 403, contentType: "text/plain", body: Data("Forbidden".utf8))
        }

        var fileURL = webRoot.appendingPathComponent(relative)
        if !FileManager.default.fileExists(atPath: fileURL.path) {
            // SPA fallback
            fileURL = webRoot.appendingPathComponent("index.html")
        }
        guard let body = try? Data(contentsOf: fileURL) else {
            return httpResponse(status: 404, contentType: "text/plain", body: Data("Not Found".utf8))
        }
        return httpResponse(status: 200, contentType: contentType(for: fileURL.path), body: body)
    }

    private func jsonResponse(_ object: [String: Any]) -> Data {
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data("{}".utf8)
        return httpResponse(status: 200, contentType: "application/json; charset=utf-8", body: data)
    }

    private func httpResponse(status: Int, contentType: String, body: Data) -> Data {
        let reason: String
        switch status {
        case 200: reason = "OK"
        case 400: reason = "Bad Request"
        case 403: reason = "Forbidden"
        case 404: reason = "Not Found"
        case 405: reason = "Method Not Allowed"
        default: reason = "Error"
        }
        let header = """
        HTTP/1.1 \(status) \(reason)\r
        Content-Type: \(contentType)\r
        Content-Length: \(body.count)\r
        Connection: close\r
        Access-Control-Allow-Origin: *\r
        Cache-Control: no-cache\r
        \r

        """
        var response = Data(header.utf8)
        response.append(body)
        return response
    }

    private func contentType(for path: String) -> String {
        switch (path as NSString).pathExtension.lowercased() {
        case "html": return "text/html; charset=utf-8"
        case "js": return "text/javascript; charset=utf-8"
        case "css": return "text/css; charset=utf-8"
        case "svg": return "image/svg+xml"
        case "png": return "image/png"
        case "jpg", "jpeg": return "image/jpeg"
        case "json": return "application/json"
        case "ico": return "image/x-icon"
        case "woff": return "font/woff"
        case "woff2": return "font/woff2"
        default: return "application/octet-stream"
        }
    }

    private static func resolveWebRoot() -> URL? {
        // Only use assets bundled into this app (optional). Web frontend is a separate project.
        let candidates: [URL] = [
            Bundle.main.resourceURL?.appendingPathComponent("web"),
            Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/web")
        ].compactMap { $0 }

        for url in candidates {
            let index = url.appendingPathComponent("index.html")
            if FileManager.default.fileExists(atPath: index.path) {
                return url
            }
        }
        return nil
    }

    private static func dateOffset(from day: String, days: Int) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar.current
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd"
        guard let date = formatter.date(from: day),
              let shifted = Calendar.current.date(byAdding: .day, value: days, to: date) else {
            return day
        }
        return formatter.string(from: shifted)
    }
}
