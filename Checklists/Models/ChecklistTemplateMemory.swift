//
//  ChecklistTemplateMemory.swift
//  Checklists
//

import Foundation

/// Remembers, per device, which template was used for the most recently
/// created checklist so the next creation (general or from an order)
/// pre-selects it. Stored as the template's UUID string via `@AppStorage`.
enum ChecklistTemplateMemory {
    static let key = "checklists.lastUsedTemplateID"
}
