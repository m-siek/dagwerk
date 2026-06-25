import Foundation

/// Throttles the open-repeating-tasks login prompt to at most once per
/// calendar day, per user. State lives in `UserDefaults` keyed by the
/// user's UUID; the stored value is a `yyyy-MM-dd` day stamp so the gate
/// reopens at midnight.
enum RepeatingPromptGate {
    private static func key(for userID: UUID) -> String {
        "OpenRepeatingTasksPrompt.lastShownDay.\(userID.uuidString)"
    }

    private static func today(_ now: Date) -> String {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: now)
    }

    static func shouldShow(for userID: UUID, now: Date = Date()) -> Bool {
        UserDefaults.standard.string(forKey: key(for: userID)) != today(now)
    }

    static func markShown(for userID: UUID, now: Date = Date()) {
        UserDefaults.standard.set(today(now), forKey: key(for: userID))
    }
}
