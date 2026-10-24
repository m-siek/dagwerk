//
//  CloudEnvironment.swift
//  Checklists
//

import Foundation

/// Which CloudKit environment this build talks to — Development or Production.
///
/// The environment is fixed by the build's signing/provisioning (push)
/// environment, which is also what `NSPersistentCloudKitContainer` uses:
/// development-signed builds (run from Xcode, or a locally-installed dev build)
/// hit the **Development** public database; TestFlight / App Store builds hit
/// **Production**. The two databases are entirely separate, so a dev build never
/// sees TestFlight data and vice versa — this flag lets the UI warn about it.
///
/// Detection reads the embedded provisioning profile's environment, falling back
/// to the `DEBUG` compile flag when no profile can be read (e.g. the Simulator).
enum CloudEnvironment {
    enum Kind {
        case development
        case production
    }

    static var current: Kind {
        if let raw = rawEnvironmentString()?.lowercased() {
            if raw.contains("develop") { return .development }
            if raw.contains("produc") { return .production }
        }
        #if DEBUG
        return .development
        #else
        return .production
        #endif
    }

    static var isDevelopment: Bool { current == .development }

    // MARK: - Provisioning profile

    private static func rawEnvironmentString() -> String? {
        guard let entitlements = embeddedEntitlements() else { return nil }
        if let ck = entitlements["com.apple.developer.icloud-container-environment"] as? String {
            return ck
        }
        if let aps = entitlements["aps-environment"] as? String {
            return aps
        }
        return nil
    }

    private static func embeddedEntitlements() -> [String: Any]? {
        #if os(macOS)
        let url = Bundle.main.bundleURL.appendingPathComponent("Contents/embedded.provisionprofile")
        #else
        let url = Bundle.main.bundleURL.appendingPathComponent("embedded.mobileprovision")
        #endif
        guard let data = try? Data(contentsOf: url),
              // The profile is a CMS blob with an embedded XML plist; map every
              // byte to a character so the <plist>…</plist> slice round-trips.
              let text = String(data: data, encoding: .isoLatin1),
              let start = text.range(of: "<plist"),
              let end = text.range(of: "</plist>") else {
            return nil
        }
        let plistText = String(text[start.lowerBound..<end.upperBound])
        guard let plistData = plistText.data(using: .isoLatin1),
              let plist = try? PropertyListSerialization.propertyList(
                from: plistData, options: [], format: nil) as? [String: Any],
              let entitlements = plist["Entitlements"] as? [String: Any] else {
            return nil
        }
        return entitlements
    }
}
