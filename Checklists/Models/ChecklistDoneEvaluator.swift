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

enum AdHocItemFactory {

    /// Instantiates a new `ChecklistItem` from an `ItemTemplate` and appends
    /// it to the given checklist. The name and field definitions are
    /// snapshotted so later edits to the template don't disturb history.
    @discardableResult
    static func append(_ template: ItemTemplate,
                       product: Product? = nil,
                       to checklist: Checklist,
                       in context: NSManagedObjectContext) -> ChecklistItem {
        let now = Date()

        let existing = (checklist.items as? Set<ChecklistItem>) ?? []
        let nextOrder = (existing.map { $0.order }.max() ?? -1) + 1

        let item = ChecklistItem(context: context)
        item.id = UUID()
        item.order = nextOrder
        item.itemDescription = template.name ?? ""
        item.kind = CheckKind.composite.rawValue
        item.isAdHoc = true
        item.boolValue = false
        item.textValue = nil
        item.dateValue = nil
        item.resolvedAt = nil
        item.checklist = checklist
        item.product = product

        let templateFields = ((template.fields as? Set<ItemTemplateField>) ?? [])
            .sorted { $0.order < $1.order }
        for source in templateFields {
            let field = ChecklistItemField(context: context)
            field.id = UUID()
            field.label = source.label ?? ""
            field.kind = source.kind ?? CheckKind.text.rawValue
            field.order = source.order
            field.boolValue = false
            field.textValue = nil
            field.dateValue = nil
            field.item = item
        }

        checklist.updatedAt = now
        return item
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
        checklist.defaultItemTemplate = template.defaultItemTemplate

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
