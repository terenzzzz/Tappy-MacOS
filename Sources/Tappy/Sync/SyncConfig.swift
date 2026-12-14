import Foundation

struct SyncConfig: Codable, Equatable {
    var enabled: Bool
    var serverURL: String
    var apiKey: String

    static let `default` = SyncConfig(
        enabled: false,
        serverURL: AppConfig.apiBaseURL,
        apiKey: ""
    )

    var normalizedBaseURL: String {
        let raw = serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let value = raw.isEmpty ? AppConfig.apiBaseURL : raw
        return value.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    var isReady: Bool {
        enabled && !normalizedBaseURL.isEmpty && !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private static var fileURL: URL {
        Database.supportDirectory().appendingPathComponent("sync.json")
    }

    static func load() -> SyncConfig {
        let url = fileURL
        guard let data = try? Data(contentsOf: url),
              let config = try? JSONDecoder().decode(SyncConfig.self, from: data) else {
            return .default
        }
        return config
    }

    func save() {
        let dir = Database.supportDirectory()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(self) {
            try? data.write(to: Self.fileURL, options: [.atomic])
        }
    }
}
