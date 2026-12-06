//
//  ChecklistResponsibility.swift
//  Checklists
//

import Foundation
import CoreData

/// Who may process a checklist, claim it, or put it on someone else's name.
///
/// These are the app's tightest access rules and they were written out twice,
/// in the detail view and the item editor. One definition means a change to
/// the rule cannot reach one screen and miss the other.
enum ChecklistResponsibility {
    /// When a responsible user is assigned, only that user can edit items,
    /// mark the checklist done or delete items. **Admin status deliberately
    /// does not override this** — the gate exists precisely so nobody else
    /// touches another employee's work. Unassigned, anyone logged in may
    /// process it.
    static func canProcess(_ checklist: Checklist?, as user: AppUser?) -> Bool {
        guard let responsible = checklist?.responsible else { return true }
        guard let user else { return false }
        return user.objectID == responsible.objectID
    }

    /// An open checklist nobody has claimed can be taken by any logged-in
    /// user, admin or not.
    static func canClaim(_ checklist: Checklist, as user: AppUser?) -> Bool {
        guard !checklist.isDone, checklist.responsible == nil else { return false }
        return user != nil
    }

    /// Bookkeeping for colleagues: putting a checklist on the person who
    /// actually did the work, whether nobody claimed it or the wrong person
    /// did. Admin-only, because `canProcess` follows the assignment — letting
    /// anyone reassign would be a way around the gate above. A processed
    /// checklist stays immutable, as everywhere else in the app.
    static func canAssignToOthers(_ checklist: Checklist, as user: AppUser?) -> Bool {
        guard !checklist.isDone else { return false }
        return user?.isAdmin == true
    }
}
