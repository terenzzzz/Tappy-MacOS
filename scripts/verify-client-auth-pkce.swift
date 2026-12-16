#!/usr/bin/env swift
/**
 * Lightweight PKCE self-check (no XCTest). Run:
 *   swiftc -framework CryptoKit -framework Security -o /tmp/verify-pkce scripts/verify-client-auth-pkce.swift && /tmp/verify-pkce
 */
import Foundation
import CryptoKit
import Security

enum ClientAuthPKCE {
    static func makeCodeVerifier() -> String {
        base64URLEncode(randomBytes(count: 32))
    }

    static func makeState() -> String {
        base64URLEncode(randomBytes(count: 16))
    }

    static func codeChallenge(for verifier: String) -> String {
        let digest = SHA256.hash(data: Data(verifier.utf8))
        return base64URLEncode(Data(digest))
    }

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
        precondition(status == errSecSuccess)
        return bytes
    }
}

func assertTrue(_ condition: Bool, _ message: String) {
    if !condition {
        fputs("FAIL: \(message)\n", stderr)
        exit(1)
    }
    print("OK: \(message)")
}

let verifier = ClientAuthPKCE.makeCodeVerifier()
assertTrue(verifier.count == 43, "code_verifier length is 43")
assertTrue(verifier.range(of: "[^A-Za-z0-9\\-._~]", options: .regularExpression) == nil, "code_verifier charset")

let challenge = ClientAuthPKCE.codeChallenge(for: verifier)
assertTrue(challenge.count == 43, "code_challenge length is 43")
assertTrue(!challenge.contains("="), "code_challenge has no padding")

let state = ClientAuthPKCE.makeState()
assertTrue((8...256).contains(state.count), "state length in 8...256")

assertTrue(ClientAuthPKCE.secureEquals(state, state), "secureEquals identical")
assertTrue(!ClientAuthPKCE.secureEquals(state, state + "x"), "secureEquals rejects different length")
assertTrue(!ClientAuthPKCE.secureEquals("abc", "abd"), "secureEquals rejects different value")

// Known vector: SHA256("test") base64url
let known = ClientAuthPKCE.codeChallenge(for: "test")
let expectedDigest = SHA256.hash(data: Data("test".utf8))
let expected = Data(expectedDigest).base64EncodedString()
    .replacingOccurrences(of: "+", with: "-")
    .replacingOccurrences(of: "/", with: "_")
    .replacingOccurrences(of: "=", with: "")
assertTrue(known == expected, "code_challenge matches SHA256 base64url")

print("All PKCE checks passed.")
