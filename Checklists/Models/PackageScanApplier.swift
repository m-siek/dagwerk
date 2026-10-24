//
//  PackageScanApplier.swift
//  Checklists
//

import Foundation
import CoreData

/// Persists a package-label scan and, when it matched a checklist item, fills
/// that item's batch/origin fields from the (user-reviewed) extracted values.
///
/// Every scan is kept as its own `PackageScan` record under the checklist, so
/// multiple packages of one article (each with its own lot/best-before) are all
/// retained. The matched item's own composite fields are only filled when still
/// empty — the first/primary package wins there; later packages live on as
/// their own scan records.
enum PackageScanApplier {

    @discardableResult
    static func apply(fields: LabelFields,
                      fullText: String,
                      imageData: Data?,
                      articleNumber: String?,
                      productName: String?,
                      to item: ChecklistItem?,
                      in checklist: Checklist,
                      context: NSManagedObjectContext) -> PackageScan {
        let scan = PackageScan(context: context)
        scan.id = UUID()
        scan.capturedAt = Date()
        scan.fullText = fullText
        scan.imageData = imageData
        scan.articleNumber = articleNumber ?? ""
        scan.productName = productName ?? ""
        scan.lotCode = fields.lotCode ?? ""
        scan.bestBefore = fields.bestBefore
        scan.originCountry = fields.originCountry ?? ""
        scan.originClassification = fields.originClassification ?? ""
        scan.matched = item != nil
        scan.checklist = checklist
        scan.item = item

        if let item {
            fill(item, with: fields)
            // Record the LOT into the article's history.
            ProductLotRecorder.record(lotCode: fields.lotCode,
                                      bestBefore: fields.bestBefore,
                                      for: item.product,
                                      in: context)
        }
        checklist.updatedAt = Date()
        return scan
    }

    private static func fill(_ item: ChecklistItem, with fields: LabelFields) {
        let composite = (item.fields as? Set<ChecklistItemField>) ?? []
        for field in composite {
            switch OrderFieldNeedles.target(forLabel: field.label) {
            case .bestBefore:
                if field.kind == CheckKind.date.rawValue,
                   field.dateValue == nil,
                   let date = fields.bestBefore {
                    field.dateValue = date
                }
            case .lot: setIfEmpty(field, fields.lotCode)
            case .originClassification: setIfEmpty(field, fields.originClassification)
            case .originCountry: setIfEmpty(field, fields.originCountry)
            case .ingredients, .allergens, .none: break
            }
        }
    }

    private static func setIfEmpty(_ field: ChecklistItemField, _ value: String?) {
        guard let value, !value.isEmpty else { return }
        if let existing = field.textValue, !existing.isEmpty { return }
        field.textValue = value
    }
}
