//
//  Session.swift
//  Checklists
//

import Foundation
import CoreData
import Combine

/// Tracks the currently-logged-in user. Owned by `ChecklistsApp` as a
/// `@StateObject`, injected via `.environmentObject` to the view tree.
///
/// `currentUser` is held by `NSManagedObjectID` rather than the live
/// object so the session survives context resets. Views read
/// `currentUserObject(in:)` whenever they need the live entity.
@MainActor
final class Session: ObservableObject {

    @Published private(set) var currentUserID: NSManagedObjectID?
    @Published private(set) var unauthorizedReason: UnauthorizedReason?

    enum UnauthorizedReason {
        case wrongPassword
        case noPasswordSet
    }

    func currentUser(in context: NSManagedObjectContext) -> AppUser? {
        guard let id = currentUserID else { return nil }
        return try? context.existingObject(with: id) as? AppUser
    }

    var isLoggedIn: Bool { currentUserID != nil }

    /// Returns true if any user in the store has a password set. When
    /// false, the app should route to the first-run setup screen.
    func anyUserHasPassword(in context: NSManagedObjectContext) -> Bool {
        let request = AppUser.fetchRequest()
        request.predicate = NSPredicate(format: "passwordHash != nil")
        request.fetchLimit = 1
        return ((try? context.count(for: request)) ?? 0) > 0
    }

    /// Returns true if any user exists at all, regardless of password. Used to
    /// decide between the login picker and first-run setup when passwords are
    /// not required.
    func anyUserExists(in context: NSManagedObjectContext) -> Bool {
        let request = AppUser.fetchRequest()
        request.fetchLimit = 1
        return ((try? context.count(for: request)) ?? 0) > 0
    }

    /// Passwordless login, used when `AuthSettings.passwordRequired` is false.
    /// The picked user simply becomes the current user; no PIN is checked.
    func selectUser(_ user: AppUser) {
        currentUserID = user.objectID
        unauthorizedReason = nil
    }

    func login(user: AppUser, password: String) -> Bool {
        guard let salt = user.passwordSalt,
              let hash = user.passwordHash else {
            unauthorizedReason = .noPasswordSet
            return false
        }
        let ok = PasswordHasher.verify(password: password,
                                       salt: salt,
                                       expectedHash: hash)
        if ok {
            currentUserID = user.objectID
            unauthorizedReason = nil
        } else {
            unauthorizedReason = .wrongPassword
        }
        return ok
    }

    func logout() {
        currentUserID = nil
        unauthorizedReason = nil
    }

    /// Sets a password on the given user and saves the context. The caller
    /// is responsible for verifying the old password (via `verifyPassword`)
    /// when the operation is a self-service change.
    func setPassword(_ password: String,
                     for user: AppUser,
                     in context: NSManagedObjectContext) throws {
        let salt = PasswordHasher.generateSalt()
        let hash = PasswordHasher.hash(password: password, salt: salt)
        user.passwordSalt = salt
        user.passwordHash = hash
        try context.save()
    }

    /// Verifies that the supplied password is correct for the user.
    func verifyPassword(_ password: String, for user: AppUser) -> Bool {
        guard let salt = user.passwordSalt,
              let hash = user.passwordHash else { return false }
        return PasswordHasher.verify(password: password,
                                     salt: salt,
                                     expectedHash: hash)
    }
}
