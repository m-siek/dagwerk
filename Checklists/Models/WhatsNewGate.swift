//
//  WhatsNewGate.swift
//  Checklists
//

import Foundation

/// Throttles the "what's new" login prompt to once per user per app version.
/// Mirrors `RepeatingPromptGate`, but stores the last-seen version string
/// (keyed by the user's UUID) instead of a day stamp. UserDefaults is
/// per-device, so a user first seeing a version on a new device is prompted
/// again there — acceptable.
enum WhatsNewGate {
    private static func key(for userID: UUID) -> String {
        "WhatsNewPrompt.lastSeenVersion.\(userID.uuidString)"
    }

    static func shouldShow(version: String, for userID: UUID) -> Bool {
        guard !version.isEmpty else { return false }
        return UserDefaults.standard.string(forKey: key(for: userID)) != version
    }

    static func markSeen(version: String, for userID: UUID) {
        UserDefaults.standard.set(version, forKey: key(for: userID))
    }
}
