//
//  ChecklistDoneEvaluator.swift
//  Checklists
//

import Foundation
import CoreData

enum ChecklistDoneEvaluator {

    static func isResolved(_ item: ChecklistItem) -> Bool {
        item.resolvedAt != nil
    }

    static func allResolved(_ items: [ChecklistItem]) -> Bool {
        guard !items.isEmpty else { return false }
        return items.allSatisfy { $0.resolvedAt != nil }
    }

    static func allResolved(_ checklist: Checklist) -> Bool {
        let items = (checklist.items as? Set<ChecklistItem>) ?? []
        return allResolved(Array(items))
    }
}

enum ChecklistFactory {

    /// Snapshots a Template into a fresh Checklist, copying name + each
    /// TemplateItem's description/kind/order so later edits to the template
    /// don't disturb history.
    @discardableResult
    static func makeChecklist(from template: Template,
                              responsible: AppUser?,
                              vendor: Vendor? = nil,
                              title: String,
                              notes: String,
                              in context: NSManagedObjectContext) -> Checklist {
        let now = Date()
        let checklist = Checklist(context: context)
        checklist.id = UUID()
        checklist.title = title
        checklist.notes = notes
        checklist.templateName = template.name ?? ""
        checklist.createdAt = now
        checklist.updatedAt = now
        checklist.completedAt = nil
        checklist.isDone = false
        checklist.template = template
        checklist.responsible = responsible
        checklist.vendor = vendor

        let templateItems = ((template.items as? Set<TemplateItem>) ?? [])
            .sorted { $0.order < $1.order }

        for source in templateItems {
            let item = ChecklistItem(context: context)
            item.id = UUID()
            item.order = source.order
            item.itemDescription = source.itemDescription ?? ""
            item.kind = source.kind ?? CheckKind.toggle.rawValue
            item.boolValue = false
            item.textValue = nil
            item.dateValue = nil
            item.resolvedAt = nil
            item.checklist = checklist
        }

        return checklist
    }
}
