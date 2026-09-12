//
//  AuthSettings.swift
//  Checklists
//

import Foundation

/// Per-device authentication mode.
///
/// - `true` (default): the login screen gates every user behind their PIN,
///   exactly as before.
/// - `false`: the login screen is just a user picker — no password field. The
///   chosen user is logged in directly; the selection only presets the current
///   user for task assignment.
///
/// Stored in `UserDefaults`, so it is a per-device / kiosk choice and is not
/// synced across devices. The `@AppStorage(AuthSettings.passwordRequiredKey)`
/// property wrapper reads the same value reactively in views.
enum AuthSettings {
    static let passwordRequiredKey = "auth.passwordRequired"

    /// Non-view read access (e.g. from `Session`). Absent ⇒ true.
    static var passwordRequired: Bool {
        UserDefaults.standard.object(forKey: passwordRequiredKey) as? Bool ?? true
    }
}
