import Foundation

enum AppVersion {
    /// `CFBundleShortVersionString`, e.g. `1.0.0`.
    static var current: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
            ?? "0.0.0"
    }

    /// True when `remote` is a higher major.minor.patch than `local`.
    static func isNewer(_ remote: String, than local: String) -> Bool {
        let r = parts(remote)
        let l = parts(local)
        let n = max(r.count, l.count)
        for i in 0..<n {
            let rv = i < r.count ? r[i] : 0
            let lv = i < l.count ? l[i] : 0
            if rv != lv { return rv > lv }
        }
        return false
    }

    private static func parts(_ version: String) -> [Int] {
        version.split(separator: ".").map { Int($0) ?? 0 }
    }
}
