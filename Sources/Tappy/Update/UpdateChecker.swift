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
final class UpdateChecker {
    private let queue = DispatchQueue(label: "com.tappy.update", qos: .utility)
    private var timer: DispatchSourceTimer?
    private(set) var phase: UpdatePhase = .idle
    private var pending: AppRelease?

    var onStateChange: (() -> Void)?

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
            self.downloadAndInstall(release)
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

    private func downloadAndInstall(_ release: AppRelease) {
        setPhase(.downloading(version: release.version, fraction: nil))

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

        let sem = DispatchSemaphore(value: 0)
        var downloadError: String?

        let task = URLSession.shared.downloadTask(with: release.url) { location, response, error in
            defer { sem.signal() }
            if let error {
                downloadError = error.localizedDescription
                return
            }
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            if code > 0 && (code < 200 || code >= 300) {
                downloadError = "下载失败 (\(code))"
                return
            }
            guard let location else {
                downloadError = "下载失败"
                return
            }
            do {
                if FileManager.default.fileExists(atPath: packageURL.path) {
                    try FileManager.default.removeItem(at: packageURL)
                }
                try FileManager.default.moveItem(at: location, to: packageURL)
            } catch {
                downloadError = "保存安装包失败"
            }
        }
        task.resume()
        _ = sem.wait(timeout: .now() + 600)

        if let downloadError {
            NSLog("Tappy update download failed: %@", downloadError)
            try? FileManager.default.removeItem(at: tempDir)
            pending = release
            setPhase(.failed("无法下载更新"))
            return
        }

        setPhase(.installing(version: release.version))

        do {
            let appURL = try UpdateInstaller.install(packageAt: packageURL, workDirectory: tempDir)
            try? FileManager.default.removeItem(at: tempDir)
            pending = nil
            setPhase(.idle)
            NSLog("Tappy update installed to %@", appURL.path)
            DispatchQueue.main.async {
                NSWorkspace.shared.open(appURL)
                NSApp.terminate(nil)
            }
        } catch {
            NSLog("Tappy update install failed: %@", error.localizedDescription)
            try? FileManager.default.removeItem(at: tempDir)
            setPhase(.failed(error.localizedDescription))
        }
    }

    private func setPhase(_ phase: UpdatePhase) {
        self.phase = phase
        DispatchQueue.main.async { [weak self] in
            self?.onStateChange?()
        }
    }
}
