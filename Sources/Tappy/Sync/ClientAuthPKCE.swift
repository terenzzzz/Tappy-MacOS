import Foundation
import CryptoKit
import Security

/// PKCE helpers (RFC 7636). Pure functions — no I/O, safe to unit-test.
enum ClientAuthPKCE {
    /// 32 random bytes → base64url without padding (43 chars).
    static func makeCodeVerifier() -> String {
        base64URLEncode(randomBytes(count: 32))
    }

    /// 16 random bytes → base64url without padding (~22 chars, within 8–256).
    static func makeState() -> String {
        base64URLEncode(randomBytes(count: 16))
    }

    /// `base64url(SHA256(verifier))` without padding (43 chars).
    static func codeChallenge(for verifier: String) -> String {
        let digest = SHA256.hash(data: Data(verifier.utf8))
        return base64URLEncode(Data(digest))
    }

    /// Constant-time equality for CSRF `state` comparison.
    static func secureEquals(_ a: String, _ b: String) -> Bool {
        let aBytes = Array(a.utf8)
        let bBytes = Array(b.utf8)
        guard aBytes.count == bBytes.count else { return false }
        var diff: UInt8 = 0
        for i in 0..<aBytes.count {
            diff |= aBytes[i] ^ bBytes[i]
        }
        return diff == 0
    }

    static func base64URLEncode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private static func base64URLEncode(_ bytes: [UInt8]) -> String {
        base64URLEncode(Data(bytes))
    }

    private static func randomBytes(count: Int) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: count)
        let status = SecRandomCopyBytes(kSecRandomDefault, count, &bytes)
        precondition(status == errSecSuccess, "SecRandomCopyBytes failed")
        return bytes
    }
}
