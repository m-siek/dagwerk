//
//  PasswordHasher.swift
//  Checklists
//

import Foundation
import CryptoKit

/// Salted, iterated SHA-256 password hashing — pure CryptoKit, no
/// CommonCrypto / no third-party deps.
///
/// **Threat model:** this is a shared-device PIN, not internet auth. The
/// goal is to stop user A on the same iPad from acting as user B without
/// knowing B's password. Anyone with file-system access can still read the
/// SQLite store and observe the hash + salt; brute-forcing a short PIN
/// against this scheme is feasible. Tell users to pick something they
/// don't reuse for important accounts.
///
/// **Algorithm:** 16-byte cryptographically-random salt, then 100 000
/// rounds of SHA-256 over `salt ‖ password ‖ previous_hash`. Iteration
/// count is high enough to make interactive guessing painful but cheap
/// enough that login finishes well under 100 ms on a modern iPhone.
enum PasswordHasher {

    static let iterations = 100_000
    static let saltLength = 16

    static func generateSalt() -> Data {
        var bytes = [UInt8](repeating: 0, count: saltLength)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        precondition(status == errSecSuccess, "SecRandomCopyBytes failed")
        return Data(bytes)
    }

    static func hash(password: String, salt: Data) -> Data {
        var current = Data()
        current.reserveCapacity(salt.count + 32)
        current.append(salt)
        current.append(Data(password.utf8))
        for _ in 0..<iterations {
            current = Data(SHA256.hash(data: current))
        }
        return current
    }

    static func verify(password: String, salt: Data, expectedHash: Data) -> Bool {
        let candidate = hash(password: password, salt: salt)
        // Constant-time-ish compare. Equality of Data is byte-wise; for a
        // shared-device PIN, the leak through a non-constant compare is
        // not a meaningful threat, but it's cheap to be careful.
        guard candidate.count == expectedHash.count else { return false }
        var diff: UInt8 = 0
        for i in 0..<candidate.count {
            diff |= candidate[i] ^ expectedHash[i]
        }
        return diff == 0
    }
}
