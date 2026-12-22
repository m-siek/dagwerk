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

    /// Whether the edited user's PIN may be set outright, without knowing the
    /// old one. An admin may do that for someone else. On a device where
    /// `passwordRequired` is false an admin may also do it for themselves: that
    /// device already lets anyone in without a PIN, so demanding the forgotten
    /// one protects nothing — and it is the only way back for the only admin,
    /// who otherwise cannot reach their own account again.
    static func canResetPassword(isAdmin: Bool,
                                 isEditingSelf: Bool,
                                 passwordRequired: Bool) -> Bool {
        guard isAdmin else { return false }
        return !isEditingSelf || !passwordRequired
    }
}
