import Foundation

/// App-wide endpoints. Defaults are local dev; override via `.env` (see `.env.example`).
enum AppConfig {
    /// Web dashboard (tappy-web).
    static let dashboardURL = DotEnv.string(
        "TAPPY_DASHBOARD_URL",
        default: "http://127.0.0.1:5173"
    )

    /// Backend API (tappy-backend).
    static let apiBaseURL = DotEnv.string(
        "TAPPY_API_BASE_URL",
        default: "http://127.0.0.1:3847"
    )
}

/// Minimal dotenv loader. Priority: process env → App Support → bundle Resources.
enum DotEnv {
    private static let values: [String: String] = load()

    static func string(_ key: String, default fallback: String) -> String {
        if let value = ProcessInfo.processInfo.environment[key]?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !value.isEmpty {
            return value
        }
        if let value = values[key], !value.isEmpty {
            return value
        }
        return fallback
    }

    private static func load() -> [String: String] {
        var merged: [String: String] = [:]
        for url in candidateURLs() {
            guard let parsed = parseFile(at: url), !parsed.isEmpty else { continue }
            for (key, value) in parsed {
                if merged[key] == nil {
                    merged[key] = value
                }
            }
        }
        return merged
    }

    private static func candidateURLs() -> [URL] {
        var urls: [URL] = []
        // User override after install
        urls.append(Database.supportDirectory().appendingPathComponent(".env"))
        // Embedded at build time
        if let resource = Bundle.main.resourceURL?.appendingPathComponent(".env") {
            urls.append(resource)
        }
        if let bundled = Bundle.main.url(forResource: ".env", withExtension: nil) {
            urls.append(bundled)
        }
        return urls
    }

    private static func parseFile(at url: URL) -> [String: String]? {
        guard let raw = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        var result: [String: String] = [:]
        for line in raw.split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            guard let eq = trimmed.firstIndex(of: "=") else { continue }
            let key = String(trimmed[..<eq]).trimmingCharacters(in: .whitespaces)
            var value = String(trimmed[trimmed.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
            if (value.hasPrefix("\"") && value.hasSuffix("\""))
                || (value.hasPrefix("'") && value.hasSuffix("'")) {
                value = String(value.dropFirst().dropLast())
            }
            if !key.isEmpty {
                result[key] = value
            }
        }
        return result
    }
}
