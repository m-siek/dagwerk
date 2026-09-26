//
//  OrderChecklistFactory.swift
//  Checklists
//

import Foundation
import CoreData

/// Builds a `Checklist` from an `Order` + chosen `Template`. Reuses the
/// existing `ChecklistFactory` (template→checklist snapshot) and
/// `AdHocItemFactory` (composite item per product) so all snapshotting and
/// cascade rules stay consistent with the rest of the app.
@MainActor
enum OrderChecklistFactory {

    enum FactoryError: Error, LocalizedError {
        case missingDefaultItemTemplate

        var errorDescription: String? {
            switch self {
            case .missingDefaultItemTemplate:
                return "The selected template has no default item template set."
            }
        }
    }

    @discardableResult
    static func makeChecklist(from order: Order,
                              template: Template,
                              responsible: AppUser?,
                              title: String,
                              notes: String,
                              in context: NSManagedObjectContext) throws -> Checklist {
        // 1) Standard template→checklist snapshot.
        let checklist = ChecklistFactory.makeChecklist(
            from: template,
            responsible: responsible,
            vendor: order.vendor,
            title: title,
            notes: notes,
            in: context
        )

        // 2) Tie checklist to the source order.
        checklist.order = order

        // 3) One composite item per ordered line, using the template's
        //    default item template and linking to the line's product.
        guard let itemTemplate = template.defaultItemTemplate else {
            throw FactoryError.missingDefaultItemTemplate
        }
        let lines = ((order.lines as? Set<OrderLine>) ?? [])
            .sorted { $0.sortOrder < $1.sortOrder }
        for line in lines {
            AdHocItemFactory.append(
                itemTemplate,
                product: line.product,
                orderLine: line,
                to: checklist,
                in: context
            )
        }

        try context.save()
        return checklist
    }
}
