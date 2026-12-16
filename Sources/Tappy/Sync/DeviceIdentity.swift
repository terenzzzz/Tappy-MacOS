import Foundation

/// Stable local device identity for cloud sync (persisted under Application Support).
enum DeviceIdentity {
    private static let fileName = "device.json"
    private static let lock = NSLock()
    private static var cached: Stored?

    struct Stored: Codable, Equatable {
        var deviceId: String
        var deviceName: String
    }

    static var current: Stored {
        lock.lock()
        defer { lock.unlock() }
        if let cached { return cached }
        let value = loadOrCreate()
        cached = value
        return value
    }

    static var deviceId: String { current.deviceId }
    static var deviceName: String { current.deviceName }
    static let platform = "macos"

    /// Refresh computer name if it changed; keep the same deviceId.
    static func refreshNameIfNeeded() {
        lock.lock()
        defer { lock.unlock() }
        var value = cached ?? loadOrCreate()
        let name = Self.resolvedComputerName()
        guard value.deviceName != name else {
            cached = value
            return
        }
        value.deviceName = name
        save(value)
        cached = value
    }

    private static var fileURL: URL {
        Database.supportDirectory().appendingPathComponent(fileName)
    }

    private static func loadOrCreate() -> Stored {
        if let data = try? Data(contentsOf: fileURL),
           let stored = try? JSONDecoder().decode(Stored.self, from: data),
           isValidDeviceId(stored.deviceId) {
            var value = stored
            let name = resolvedComputerName()
            if value.deviceName != name {
                value.deviceName = name
                save(value)
            }
            return value
        }

        let value = Stored(
            deviceId: makeDeviceId(),
            deviceName: resolvedComputerName()
        )
        save(value)
        return value
    }

    private static func save(_ value: Stored) {
        let dir = Database.supportDirectory()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(value) {
            try? data.write(to: fileURL, options: [.atomic])
        }
    }

    private static func makeDeviceId() -> String {
        // Backend allows [a-zA-Z0-9._:-], max 128.
        "mac-\(UUID().uuidString.lowercased())"
    }

    private static func isValidDeviceId(_ raw: String) -> Bool {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.count <= 128 else { return false }
        return value.range(of: #"^[a-zA-Z0-9._:-]+$"#, options: .regularExpression) != nil
    }

    private static func resolvedComputerName() -> String {
        let name = Host.current().localizedName?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if let name, !name.isEmpty {
            return String(name.prefix(128))
        }
        return "Mac"
    }
}
