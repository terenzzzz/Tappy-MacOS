import Foundation
import AppKit

struct AppRelease: Equatable {
    let version: String
    let url: URL
    let notes: String
}

enum UpdatePhase: Equatable {
    case idle
    case checking
    case available(AppRelease)
    case downloading(version: String, fraction: Double?)
    case installing(version: String)
    case failed(String)
}

/// Polls `GET /api/v1/releases/latest?platform=macos` and drives download/install.
final class UpdateChecker: NSObject, URLSessionDownloadDelegate {
    private let queue = DispatchQueue(label: "com.tappy.update", qos: .utility)
    private var timer: DispatchSourceTimer?
    private(set) var phase: UpdatePhase = .idle
    private var pending: AppRelease?

    private lazy var downloadSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 60
        config.timeoutIntervalForResource = 600
        let opQueue = OperationQueue()
        opQueue.name = "com.tappy.update.session"
        opQueue.maxConcurrentOperationCount = 1
        return URLSession(configuration: config, delegate: self, delegateQueue: opQueue)
    }()

    private var activeRelease: AppRelease?
    private var downloadDestination: URL?
    private var downloadWorkDirectory: URL?
    private var downloadError: String?
    private var lastReportedFraction: Double = -1
    private var lastProgressReportAt: CFAbsoluteTime = 0

    var onStateChange: (() -> Void)?

    /// Version string for in-progress / retry UI (available, downloading, installing, or last pending).
    var uiVersion: String? {
        switch phase {
        case .available(let release):
            return release.version
        case .downloading(let version, _):
            return version
        case .installing(let version):
            return version
        case .failed:
            return pending?.version
        case .idle, .checking:
            return pending?.version
        }
    }

    func start() {
        stop()
        let timer = DispatchSource.makeTimerSource(queue: queue)
        // First check shortly after launch, then every 6 hours.
        timer.schedule(deadline: .now() + 8, repeating: 6 * 60 * 60)
        timer.setEventHandler { [weak self] in
            self?.checkNow()
        }
        timer.resume()
        self.timer = timer
    }

    func stop() {
        timer?.cancel()
        timer = nil
    }

    func checkNow() {
        queue.async { [weak self] in
            self?.checkLocked()
        }
    }

    /// Menu action: download the pending release and overwrite the installed app.
    func installPendingUpdate() {
        queue.async { [weak self] in
            guard let self else { return }
            let release: AppRelease?
            switch self.phase {
            case .available(let value):
                release = value
            case .failed:
                release = self.pending
            default:
                release = nil
            }
            guard let release else { return }
            self.beginDownload(release)
        }
    }

    private func checkLocked() {
        switch phase {
        case .downloading, .installing:
            return
        default:
            break
        }

        setPhase(.checking)

        let base = AppConfig.apiBaseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: "\(base)/api/v1/releases/latest?platform=macos") else {
            setPhase(.idle)
            return
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 15
        request.setValue("Tappy/\(AppVersion.current) (macOS)", forHTTPHeaderField: "User-Agent")

        let sem = DispatchSemaphore(value: 0)
        var release: AppRelease?
        var checkError: String?

        let task = URLSession.shared.dataTask(with: request) { data, response, error in
            defer { sem.signal() }
            if let error {
                checkError = error.localizedDescription
                return
            }
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            if code == 404 {
                // No release published yet.
                return
            }
            if code == 400 || code < 200 || code >= 300 {
                checkError = "检查更新失败 (\(code))"
                return
            }
            guard let data,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let version = json["version"] as? String,
                  let urlString = json["url"] as? String,
                  let downloadURL = URL(string: urlString),
                  ["http", "https"].contains(downloadURL.scheme?.lowercased() ?? "") else {
                checkError = "更新信息无效"
                return
            }
            let notes = json["notes"] as? String ?? ""
            release = AppRelease(version: version, url: downloadURL, notes: notes)
        }
        task.resume()
        _ = sem.wait(timeout: .now() + 20)

        if let checkError {
            NSLog("Tappy update check: %@", checkError)
            // Keep showing a previously known available update.
            if let pending {
                setPhase(.available(pending))
            } else {
                setPhase(.idle)
            }
            return
        }

        guard let release else {
            pending = nil
            setPhase(.idle)
            return
        }

        guard AppVersion.isNewer(release.version, than: AppVersion.current) else {
            pending = nil
            setPhase(.idle)
            return
        }

        pending = release
        setPhase(.available(release))
        NSLog("Tappy update available: %@ → %@", AppVersion.current, release.version)
    }

    private func beginDownload(_ release: AppRelease) {
        switch phase {
        case .downloading, .installing:
            return
        default:
            break
        }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("tappy-update-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        } catch {
            setPhase(.failed("无法创建临时目录"))
            return
        }

        let ext = release.url.pathExtension.lowercased().isEmpty ? "dmg" : release.url.pathExtension.lowercased()
        let packageURL = tempDir.appendingPathComponent("Tappy-update.\(ext)")

        activeRelease = release
        downloadDestination = packageURL
        downloadWorkDirectory = tempDir
        downloadError = nil
        lastReportedFraction = -1
        lastProgressReportAt = 0
        setPhase(.downloading(version: release.version, fraction: 0))

        var request = URLRequest(url: release.url)
        request.setValue("Tappy/\(AppVersion.current) (macOS)", forHTTPHeaderField: "User-Agent")
        downloadSession.downloadTask(with: request).resume()
    }

    private func finishDownload() {
        let release = activeRelease
        let packageURL = downloadDestination
        let tempDir = downloadWorkDirectory
        let error = downloadError

        activeRelease = nil
        downloadDestination = nil
        downloadWorkDirectory = nil
        downloadError = nil

        guard let release, let packageURL, let tempDir else {
            setPhase(.failed("无法下载更新"))
            return
        }

        if let error {
            NSLog("Tappy update download failed: %@", error)
            try? FileManager.default.removeItem(at: tempDir)
            pending = release
            setPhase(.failed("无法下载更新"))
            return
        }

        guard FileManager.default.fileExists(atPath: packageURL.path) else {
            try? FileManager.default.removeItem(at: tempDir)
            pending = release
            setPhase(.failed("无法下载更新"))
            return
        }

        setPhase(.downloading(version: release.version, fraction: 1))
        setPhase(.installing(version: release.version))

        do {
            let appURL = try UpdateInstaller.install(packageAt: packageURL, workDirectory: tempDir)
            try? FileManager.default.removeItem(at: tempDir)
            pending = nil
            setPhase(.idle)
            NSLog("Tappy update installed to %@", appURL.path)
            UpdateInstaller.relaunchAfterExit(appAt: appURL)
            DispatchQueue.main.async {
                NSApp.terminate(nil)
            }
        } catch {
            NSLog("Tappy update install failed: %@", error.localizedDescription)
            try? FileManager.default.removeItem(at: tempDir)
            pending = release
            setPhase(.failed(error.localizedDescription))
        }
    }

    private func reportDownloadProgress(_ fraction: Double) {
        guard let version = activeRelease?.version else { return }
        let clamped = min(max(fraction, 0), 1)
        let now = CFAbsoluteTimeGetCurrent()
        let delta = clamped - lastReportedFraction
        // Throttle UI churn: ≥1% change or ≥0.25s, always report first / complete.
        let shouldReport =
            lastReportedFraction < 0
            || clamped >= 1
            || delta >= 0.01
            || now - lastProgressReportAt >= 0.25
        guard shouldReport else { return }
        lastReportedFraction = clamped
        lastProgressReportAt = now
        setPhase(.downloading(version: version, fraction: clamped))
    }

    // MARK: - URLSessionDownloadDelegate

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        queue.async { [weak self] in
            guard let self else { return }
            if totalBytesExpectedToWrite > 0 {
                self.reportDownloadProgress(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite))
                return
            }
            // Unknown Content-Length: show an indeterminate bar once.
            guard let version = self.activeRelease?.version else { return }
            if case .downloading(_, .none) = self.phase { return }
            self.setPhase(.downloading(version: version, fraction: nil))
        }
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        // Destination is set before the task starts and cleared only after completion.
        guard let destination = downloadDestination else {
            queue.async { [weak self] in self?.downloadError = "下载失败" }
            return
        }
        do {
            if FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.removeItem(at: destination)
            }
            // Must copy before this method returns — temp file is deleted after.
            try FileManager.default.copyItem(at: location, to: destination)
            queue.async { [weak self] in
                self?.reportDownloadProgress(1)
            }
        } catch {
            queue.async { [weak self] in
                self?.downloadError = "保存安装包失败"
            }
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let statusCode = (task.response as? HTTPURLResponse)?.statusCode ?? 0
        queue.async { [weak self] in
            guard let self else { return }
            if let error {
                self.downloadError = error.localizedDescription
            } else if statusCode > 0 && (statusCode < 200 || statusCode >= 300) {
                self.downloadError = "下载失败 (\(statusCode))"
            }
            self.finishDownload()
        }
    }

    private func setPhase(_ phase: UpdatePhase) {
        self.phase = phase
        DispatchQueue.main.async { [weak self] in
            self?.onStateChange?()
        }
    }
}
