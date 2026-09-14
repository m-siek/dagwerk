//
//  WhatsNewGate.swift
//  Checklists
//

import Foundation

/// Throttles the "what's new" login prompt to once per user per **build**
/// (`CFBundleVersion`), and only once the user has explicitly confirmed
/// reading it — `markSeen` is called on confirmation, not on display, so an
/// unconfirmed prompt reappears on the next app start. Mirrors
/// `RepeatingPromptGate`; stores the last confirmed build per user UUID.
enum WhatsNewGate {
    private static func key(for userID: UUID) -> String {
        "WhatsNewPrompt.lastSeenBuild.\(userID.uuidString)"
    }

    /// The running build number, e.g. "5". Empty if unavailable.
    static var currentBuild: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""
    }

    static func shouldShow(build: String, for userID: UUID) -> Bool {
        guard !build.isEmpty else { return false }
        return UserDefaults.standard.string(forKey: key(for: userID)) != build
    }

    static func markSeen(build: String, for userID: UUID) {
        UserDefaults.standard.set(build, forKey: key(for: userID))
    }
}
