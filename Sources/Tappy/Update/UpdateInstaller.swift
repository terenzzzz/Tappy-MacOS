import Foundation

enum UpdateInstallerError: LocalizedError {
    case unsupportedPackage
    case mountFailed(String)
    case appNotFound
    case installFailed(String)
    case invalidDestination

    var errorDescription: String? {
        switch self {
        case .unsupportedPackage:
            return "不支持的安装包格式（需要 .dmg 或 .zip）"
        case .mountFailed(let detail):
            return detail.isEmpty ? "无法打开安装包" : "无法打开安装包：\(detail)"
        case .appNotFound:
            return "安装包中未找到 Tappy.app"
        case .installFailed(let detail):
            return detail.isEmpty ? "覆盖安装失败" : "覆盖安装失败：\(detail)"
        case .invalidDestination:
            return "安装目标无效"
        }
    }
}

enum UpdateInstaller {
    /// Extract/mount the package, copy `Tappy.app` over the running install, strip quarantine.
    static func install(packageAt packageURL: URL, workDirectory: URL) throws -> URL {
        let destination = installDestination()
        guard destination.pathExtension == "app" else {
            throw UpdateInstallerError.invalidDestination
        }

        let sourceApp: URL
        let ext = packageURL.pathExtension.lowercased()
        switch ext {
        case "dmg":
            sourceApp = try appFromDMG(packageURL, workDirectory: workDirectory)
        case "zip":
            sourceApp = try appFromZip(packageURL, workDirectory: workDirectory)
        default:
            throw UpdateInstallerError.unsupportedPackage
        }

        // Remove quarantine on the payload before copy when possible.
        _ = try? run("/usr/bin/xattr", ["-dr", "com.apple.quarantine", sourceApp.path])

        let parent = destination.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)

        // Stage then swap so a partial copy is less likely to leave a broken install.
        let staged = parent.appendingPathComponent("Tappy.app.tappy-update")
        try? FileManager.default.removeItem(at: staged)

        let ditto = try run("/usr/bin/ditto", [sourceApp.path, staged.path])
        guard ditto.status == 0 else {
            try? FileManager.default.removeItem(at: staged)
            throw UpdateInstallerError.installFailed(ditto.output.trimmingCharacters(in: .whitespacesAndNewlines))
        }

        if FileManager.default.fileExists(atPath: destination.path) {
            // Overwrite in place (path-stable). Delete+replace can confuse LaunchServices/TCC.
            let replace = try run("/usr/bin/ditto", [staged.path, destination.path])
            try? FileManager.default.removeItem(at: staged)
            guard replace.status == 0 else {
                throw UpdateInstallerError.installFailed(replace.output.trimmingCharacters(in: .whitespacesAndNewlines))
            }
        } else {
            try FileManager.default.moveItem(at: staged, to: destination)
        }

        _ = try? run("/usr/bin/xattr", ["-dr", "com.apple.quarantine", destination.path])
        return destination
    }

    /// Relaunch after this process exits — opening then terminating immediately often fails
    /// because the running bundle was just overwritten.
    static func relaunchAfterExit(appAt appURL: URL) {
        let pid = ProcessInfo.processInfo.processIdentifier
        let escaped = appURL.path.replacingOccurrences(of: "'", with: "'\\''")
        let script = """
        while /bin/kill -0 \(pid) 2>/dev/null; do /bin/sleep 0.1; done
        /bin/sleep 0.2
        /usr/bin/open '\(escaped)'
        """
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", script]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            NSLog("Tappy relaunch helper failed: %@", error.localizedDescription)
        }
    }

    /// Prefer the running bundle when it is `Tappy.app`; otherwise `/Applications/Tappy.app`.
    static func installDestination() -> URL {
        let bundle = Bundle.main.bundleURL
        if bundle.lastPathComponent == "Tappy.app" {
            return bundle.standardizedFileURL
        }
        return URL(fileURLWithPath: "/Applications/Tappy.app")
    }

    private static func appFromDMG(_ dmgURL: URL, workDirectory: URL) throws -> URL {
        let mountPoint = workDirectory.appendingPathComponent("mount", isDirectory: true)
        try FileManager.default.createDirectory(at: mountPoint, withIntermediateDirectories: true)

        let attach = try run("/usr/bin/hdiutil", [
            "attach", dmgURL.path,
            "-nobrowse",
            "-readonly",
            "-noverify",
            "-mountpoint", mountPoint.path
        ])
        guard attach.status == 0 else {
            throw UpdateInstallerError.mountFailed(attach.output.trimmingCharacters(in: .whitespacesAndNewlines))
        }

        defer {
            _ = try? run("/usr/bin/hdiutil", ["detach", mountPoint.path, "-force"])
        }

        guard let app = findTappyApp(in: mountPoint) else {
            throw UpdateInstallerError.appNotFound
        }
        // Copy out of the mount before detach (caller uses this path after return — copy to work dir).
        let copied = workDirectory.appendingPathComponent("Tappy.app")
        try? FileManager.default.removeItem(at: copied)
        let ditto = try run("/usr/bin/ditto", [app.path, copied.path])
        guard ditto.status == 0 else {
            throw UpdateInstallerError.mountFailed(ditto.output)
        }
        return copied
    }

    private static func appFromZip(_ zipURL: URL, workDirectory: URL) throws -> URL {
        let extractDir = workDirectory.appendingPathComponent("unzipped", isDirectory: true)
        try FileManager.default.createDirectory(at: extractDir, withIntermediateDirectories: true)
        let unzip = try run("/usr/bin/ditto", ["-x", "-k", zipURL.path, extractDir.path])
        guard unzip.status == 0 else {
            throw UpdateInstallerError.mountFailed(unzip.output)
        }
        guard let app = findTappyApp(in: extractDir) else {
            throw UpdateInstallerError.appNotFound
        }
        return app
    }

    private static func findTappyApp(in directory: URL) -> URL? {
        let fm = FileManager.default
        let preferred = directory.appendingPathComponent("Tappy.app")
        if fm.fileExists(atPath: preferred.path) {
            return preferred
        }
        guard let enumerator = fm.enumerator(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return nil }

        for case let url as URL in enumerator {
            if url.lastPathComponent == "Tappy.app" {
                return url
            }
            // Don't descend into other .app bundles.
            if url.pathExtension == "app" {
                enumerator.skipDescendants()
            }
        }
        return nil
    }

    private static func run(_ launchPath: String, _ arguments: [String]) throws -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: launchPath)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        process.waitUntilExit()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        let output = String(data: data, encoding: .utf8) ?? ""
        return (process.terminationStatus, output)
    }
}
