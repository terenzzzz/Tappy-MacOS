import Foundation
import Network
import AppKit

/// Loopback + PKCE desktop login (RFC 8252 / RFC 7636).
/// Opens the system browser to `{dashboard}/connect`, listens on 127.0.0.1 only,
/// then exchanges the one-time code at `{api}/api/v1/client_auth/exchange`.
final class ClientAuthLogin {
    struct Success {
        let apiKey: String
        let username: String
        let email: String?
    }

    enum Failure: Error, Equatable {
        case cancelled
        case timeout
        case invalidCode
        case invalidVerifier
        case redirectMismatch
        case invalidRequest
        case apiKeyUnavailable
        case network
        case server(String)
        case internalError(String)

        var userMessage: String {
            switch self {
            case .cancelled:
                return "已取消登录"
            case .timeout:
                return "登录超时，请重试"
            case .invalidCode, .invalidVerifier, .redirectMismatch:
                return "授权已失效，请重新点击「通过网页登录」"
            case .invalidRequest:
                return "登录失败，请重试"
            case .apiKeyUnavailable:
                return "账号尚无可用的 API Key。请到网页「账号设置」重新生成一次，或改用手动粘贴。"
            case .network:
                return "无法连接服务器"
            case .server(let message):
                return message.isEmpty ? "登录失败，请重试" : message
            case .internalError:
                return "登录失败，请重试"
            }
        }
    }

    private let queue = DispatchQueue(label: "com.tappy.client-auth")
    private var listener: NWListener?
    private var codeVerifier: String?
    private var expectedState: String?
    private var redirectURI: String?
    private var handledCallback = false
    private var finished = false
    /// True after a valid callback while the code→API-key exchange is in flight.
    /// Cancel must not discard a successful exchange that is already underway.
    private var exchanging = false
    private var timeoutItem: DispatchWorkItem?
    private var completion: ((Result<Success, Failure>) -> Void)?

    private(set) var isInProgress = false

    private let timeoutInterval: TimeInterval = 180

    func start(completion: @escaping (Result<Success, Failure>) -> Void) {
        queue.async { [weak self] in
            guard let self else { return }
            self.resetSession(notifyPrevious: true)
            self.finished = false
            self.handledCallback = false
            self.exchanging = false
            self.isInProgress = true
            self.completion = completion

            let verifier = ClientAuthPKCE.makeCodeVerifier()
            let state = ClientAuthPKCE.makeState()
            let challenge = ClientAuthPKCE.codeChallenge(for: verifier)
            self.codeVerifier = verifier
            self.expectedState = state
            self.pendingChallenge = challenge
            self.pendingState = state

            do {
                try self.startLoopbackServer()
            } catch {
                NSLog("Tappy client-auth: failed to start loopback server: %@", error.localizedDescription)
                self.finishLocked(.failure(.internalError("loopback")))
            }
        }
    }

    func cancel() {
        queue.async { [weak self] in
            guard let self else { return }
            guard self.isInProgress, !self.finished else {
                self.resetSession(notifyPrevious: false)
                return
            }
            // Authorization code already received — let exchange finish so a valid key is not dropped.
            if self.exchanging {
                return
            }
            self.finishLocked(.failure(.cancelled))
        }
    }

    // MARK: - Private state for deferred browser open

    private var pendingChallenge: String?
    private var pendingState: String?

    private func startLoopbackServer() throws {
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        parameters.requiredLocalEndpoint = NWEndpoint.hostPort(
            host: NWEndpoint.Host("127.0.0.1"),
            port: 0
        )

        let listener = try NWListener(using: parameters)
        self.listener = listener

        listener.newConnectionHandler = { [weak self] connection in
            self?.handle(connection: connection)
        }
        listener.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            self.queue.async {
                switch state {
                case .ready:
                    guard let port = self.listener?.port?.rawValue else {
                        self.finishLocked(.failure(.internalError("no port")))
                        return
                    }
                    self.redirectURI = "http://127.0.0.1:\(port)/callback"
                    self.openBrowserIfReady()
                    self.scheduleTimeout()
                case .failed(let error):
                    NSLog("Tappy client-auth: listener failed: %@", error.localizedDescription)
                    self.finishLocked(.failure(.internalError("listener failed")))
                default:
                    break
                }
            }
        }
        listener.start(queue: queue)
    }

    private func openBrowserIfReady() {
        guard let redirectURI,
              let challenge = pendingChallenge,
              let state = pendingState,
              !finished else { return }

        pendingChallenge = nil
        pendingState = nil

        var components = URLComponents(string: "\(AppConfig.dashboardURL.trimmingCharacters(in: CharacterSet(charactersIn: "/")))/connect")
        components?.queryItems = [
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256")
        ]
        guard let url = components?.url else {
            finishLocked(.failure(.internalError("bad connect url")))
            return
        }

        DispatchQueue.main.async {
            NSWorkspace.shared.open(url)
        }
    }

    private func scheduleTimeout() {
        timeoutItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self, !self.finished else { return }
            self.finishLocked(.failure(.timeout))
        }
        timeoutItem = item
        queue.asyncAfter(deadline: .now() + timeoutInterval, execute: item)
    }

    private func handle(connection: NWConnection) {
        connection.start(queue: queue)
        receive(on: connection, buffer: Data())
    }

    private func receive(on connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
            guard let self else {
                connection.cancel()
                return
            }
            if error != nil {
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
                connection.send(content: response.data, completion: .contentProcessed { _ in
                    connection.cancel()
                })
                if let outcome = response.outcome {
                    self.queue.async {
                        self.handleCallbackOutcome(outcome)
                    }
                }
                return
            }
            if isComplete {
                connection.cancel()
                return
            }
            self.receive(on: connection, buffer: buffer)
        }
    }

    private struct CallbackResponse {
        let data: Data
        /// Non-nil only for the first valid `/callback` (state matched).
        let outcome: CallbackOutcome?
    }

    private enum CallbackOutcome {
        case cancelled
        case code(String)
    }

    private func response(for request: String) -> CallbackResponse {
        let lines = request.split(separator: "\r\n", omittingEmptySubsequences: false)
        guard let requestLine = lines.first else {
            return CallbackResponse(data: httpResponse(status: 400, body: plainBody("Bad Request")), outcome: nil)
        }
        let parts = requestLine.split(separator: " ")
        guard parts.count >= 2 else {
            return CallbackResponse(data: httpResponse(status: 400, body: plainBody("Bad Request")), outcome: nil)
        }
        guard parts[0] == "GET" else {
            return CallbackResponse(data: httpResponse(status: 405, body: plainBody("Method Not Allowed")), outcome: nil)
        }

        let rawPath = String(parts[1])
        let urlComponents = URLComponents(string: "http://127.0.0.1\(rawPath)")
        let path = urlComponents?.path ?? rawPath
        let queryItems = urlComponents?.queryItems ?? []
        var query: [String: String] = [:]
        for item in queryItems {
            if let value = item.value {
                query[item.name] = value
            }
        }

        guard path == "/callback" else {
            return CallbackResponse(data: httpResponse(status: 404, body: plainBody("Not Found")), outcome: nil)
        }

        // Only one valid callback; subsequent hits get a simple page.
        if handledCallback || finished {
            return CallbackResponse(
                data: httpHTML(status: 200, title: "Tappy", message: "可以关闭此页面，回到 Tappy。"),
                outcome: nil
            )
        }

        let returnedState = query["state"] ?? ""
        guard let expectedState, ClientAuthPKCE.secureEquals(returnedState, expectedState) else {
            // Ignore CSRF / mismatched state — do not consume the session.
            return CallbackResponse(
                data: httpHTML(status: 400, title: "无效请求", message: "校验失败，请回到 Tappy 重试。"),
                outcome: nil
            )
        }

        handledCallback = true

        if let error = query["error"], !error.isEmpty {
            return CallbackResponse(
                data: httpHTML(status: 200, title: "已取消", message: "已取消授权，可以关闭此页面，回到 Tappy。"),
                outcome: .cancelled
            )
        }

        guard let code = query["code"], !code.isEmpty else {
            return CallbackResponse(
                data: httpHTML(status: 400, title: "登录失败", message: "缺少授权码，请回到 Tappy 重试。"),
                outcome: .cancelled
            )
        }

        return CallbackResponse(
            data: httpHTML(status: 200, title: "登录成功", message: "登录成功，可以回到 Tappy 了。"),
            outcome: .code(code)
        )
    }

    private func handleCallbackOutcome(_ outcome: CallbackOutcome) {
        guard !finished else { return }
        // Stop accepting further callbacks immediately.
        stopListener()
        timeoutItem?.cancel()
        timeoutItem = nil

        switch outcome {
        case .cancelled:
            finishLocked(.failure(.cancelled))
        case .code(let code):
            exchanging = true
            exchange(code: code)
        }
    }

    private func exchange(code: String) {
        guard let codeVerifier, let redirectURI else {
            exchanging = false
            finishLocked(.failure(.internalError("missing pkce state")))
            return
        }

        let base = AppConfig.apiBaseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: "\(base)/api/v1/client_auth/exchange") else {
            finishLocked(.failure(.internalError("bad exchange url")))
            return
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 20

        let body: [String: String] = [
            "code": code,
            "code_verifier": codeVerifier,
            "redirect_uri": redirectURI
        ]
        do {
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        } catch {
            finishLocked(.failure(.internalError("encode")))
            return
        }

        // Clear verifier from memory ASAP after building the request body.
        self.codeVerifier = nil

        let task = URLSession.shared.dataTask(with: request) { [weak self] data, response, error in
            guard let self else { return }
            self.queue.async {
                if let error {
                    NSLog("Tappy client-auth: exchange network error: %@", error.localizedDescription)
                    self.finishLocked(.failure(.network))
                    return
                }
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                let payload = Self.parseJSON(data)

                if status == 200 {
                    let apiKey = payload["api_key"] as? String ?? ""
                    let username = payload["username"] as? String ?? ""
                    let email = payload["email"] as? String
                    if apiKey.isEmpty {
                        NSLog("Tappy client-auth: exchange 200 but missing api_key")
                        self.finishLocked(.failure(.invalidRequest))
                        return
                    }
                    self.finishLocked(.success(Success(apiKey: apiKey, username: username, email: email)))
                    return
                }

                let errorCode = payload["error"] as? String ?? ""
                let message = payload["message"] as? String ?? ""

                switch (status, errorCode) {
                case (400, "invalid_request"):
                    NSLog("Tappy client-auth: invalid_request (client bug)")
                    self.finishLocked(.failure(.invalidRequest))
                case (400, "invalid_code"):
                    self.finishLocked(.failure(.invalidCode))
                case (400, "invalid_verifier"):
                    self.finishLocked(.failure(.invalidVerifier))
                case (400, "redirect_uri_mismatch"):
                    self.finishLocked(.failure(.redirectMismatch))
                case (409, "api_key_unavailable"):
                    self.finishLocked(.failure(.apiKeyUnavailable))
                default:
                    if status == 0 || (200..<600).contains(status) == false {
                        self.finishLocked(.failure(.network))
                    } else if !message.isEmpty {
                        self.finishLocked(.failure(.server(message)))
                    } else {
                        NSLog("Tappy client-auth: unexpected exchange status %d", status)
                        self.finishLocked(.failure(.server("登录失败，请重试")))
                    }
                }
            }
        }
        task.resume()
    }

    /// Tear down loopback + secrets. Optionally deliver `.cancelled` to a previous in-flight completion.
    private func resetSession(notifyPrevious: Bool) {
        timeoutItem?.cancel()
        timeoutItem = nil
        stopListener()
        codeVerifier = nil
        expectedState = nil
        redirectURI = nil
        pendingChallenge = nil
        pendingState = nil
        handledCallback = false
        exchanging = false

        let previous = completion
        completion = nil
        let shouldNotify = notifyPrevious && isInProgress && !finished
        isInProgress = false
        finished = true
        if shouldNotify, let previous {
            DispatchQueue.main.async {
                previous(.failure(.cancelled))
            }
        }
    }

    private func finishLocked(_ result: Result<Success, Failure>) {
        guard !finished else { return }
        finished = true
        isInProgress = false
        exchanging = false
        timeoutItem?.cancel()
        timeoutItem = nil
        stopListener()
        codeVerifier = nil
        expectedState = nil
        redirectURI = nil
        pendingChallenge = nil
        pendingState = nil

        let cb = completion
        completion = nil
        DispatchQueue.main.async {
            cb?(result)
        }
    }

    private func stopListener() {
        listener?.cancel()
        listener = nil
    }

    private static func parseJSON(_ data: Data?) -> [String: Any] {
        guard let data,
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return [:]
        }
        return obj
    }

    private func plainBody(_ text: String) -> Data {
        Data(text.utf8)
    }

    private func httpHTML(status: Int, title: String, message: String) -> Data {
        let html = """
        <!DOCTYPE html>
        <html lang="zh-Hans">
        <head><meta charset="utf-8"><title>\(title)</title>
        <style>
          body{font-family:-apple-system,BlinkMacSystemFont,sans-serif;background:#F5F5F7;color:#1D1D1F;
          display:flex;min-height:100vh;align-items:center;justify-content:center;margin:0}
          main{max-width:420px;text-align:center;padding:40px}
          h1{font-weight:600;font-size:22px;margin:0 0 12px}
          p{color:#86868B;line-height:1.5;margin:0}
        </style></head>
        <body><main>
          <h1>\(title)</h1>
          <p>\(message)</p>
        </main></body></html>
        """
        return httpResponse(status: status, contentType: "text/html; charset=utf-8", body: Data(html.utf8))
    }

    private func httpResponse(status: Int, contentType: String = "text/plain; charset=utf-8", body: Data) -> Data {
        let reason: String
        switch status {
        case 200: reason = "OK"
        case 400: reason = "Bad Request"
        case 404: reason = "Not Found"
        case 405: reason = "Method Not Allowed"
        default: reason = "Error"
        }
        let header = """
        HTTP/1.1 \(status) \(reason)\r
        Content-Type: \(contentType)\r
        Content-Length: \(body.count)\r
        Connection: close\r
        Cache-Control: no-store\r
        \r

        """
        var response = Data(header.utf8)
        response.append(body)
        return response
    }
}
