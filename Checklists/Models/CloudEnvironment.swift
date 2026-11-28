//
//  CloudEnvironment.swift
//  Checklists
//

import Foundation
#if os(macOS)
import Security
#endif

/// Which CloudKit environment this build talks to — Development or Production.
///
/// Two separate things must agree or data is silently corrupted:
///   * **CloudKit** picks its database from the app's own *signed entitlements*
///     (`com.apple.developer.icloud-container-environment`, else the push
///     environment). Nothing in our code influences that choice.
///   * **We** pick the local store file from `current` (see `Persistence`).
///
/// When they disagree, a store holding one environment's data syncs into the
/// other environment's cloud — the October 2026 mass-duplicate incident. So
/// `current` *follows* the signed entitlement wherever it can be read, and
/// `mismatchReason` trips when a build declares an environment its signature
/// contradicts.
///
/// Do not try to read this from the embedded provisioning profile: a profile
/// stores `icloud-container-environment` as an *array* of permitted values
/// (the Apple Development profile allows both), so it says what the build
/// *may* be, never what it *is*.
enum CloudEnvironment {
    enum Kind {
        case development
        case production

        var label: String {
            switch self {
            case .development: "Development"
            case .production:  "Production"
            }
        }
    }

    /// The environment CloudKit itself will use, read from the signed
    /// entitlements. `nil` when it cannot be determined (iOS, Simulator,
    /// unsigned binaries) — absence is never treated as a mismatch.
    static let signed: Kind? = {
        guard let entitlements = signedEntitlements() else { return nil }
        if let ck = entitlements["com.apple.developer.icloud-container-environment"] as? String {
            return kind(from: ck)
        }
        if let aps = entitlements["com.apple.developer.aps-environment"] as? String {
            return kind(from: aps)
        }
        return nil
    }()

    static let current: Kind = {
        #if CLOUDKIT_PRODUCTION
        return .production
        #else
        if let signed { return signed }
        #if DEBUG
        return .development
        #else
        return .production
        #endif
        #endif
    }()

    static var isDevelopment: Bool { current == .development }

    /// Non-nil only when the signature positively contradicts `current`, i.e.
    /// the cloud database and the local store file would disagree.
    static var mismatchReason: String? {
        guard let signed, signed != current else { return nil }
        return """
            CloudKit environment mismatch: this build is signed for \
            \(signed.label) but resolves its local store as \(current.label). \
            Launching would sync \(current.label) data into the \(signed.label) \
            cloud and duplicate the shared dataset. Use the Release-Prod \
            configuration for Production, Debug/Release for Development.
            """
    }

    private static func kind(from raw: String) -> Kind? {
        let lower = raw.lowercased()
        if lower.contains("produc") { return .production }
        if lower.contains("develop") { return .development }
        return nil
    }

    private static func signedEntitlements() -> [String: Any]? {
        #if os(macOS)
        var code: SecCode?
        guard SecCodeCopySelf(SecCSFlags(rawValue: 0), &code) == errSecSuccess,
              let code else { return nil }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, SecCSFlags(rawValue: 0), &staticCode) == errSecSuccess,
              let staticCode else { return nil }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(
                staticCode,
                SecCSFlags(rawValue: kSecCSRequirementInformation),
                &info) == errSecSuccess,
              let dictionary = info as? [String: Any] else { return nil }
        return dictionary[kSecCodeInfoEntitlementsDict as String] as? [String: Any]
        #else
        return nil
        #endif
    }
}
