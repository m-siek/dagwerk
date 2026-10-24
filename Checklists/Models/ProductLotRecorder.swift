//
//  ProductLotRecorder.swift
//  Checklists
//

import Foundation
import CoreData

/// Collects the LOT numbers seen on checklists into a per-article history
/// (`Product.lots`). One entry per (article, LOT): re-seeing a LOT fills in a
/// best-before if the entry lacked one but never touches the user-entered
/// "in use since" date. The source of the LOT (order import, package scan, or a
/// manual edit) doesn't matter — all funnel through here.
enum ProductLotRecorder {

    /// Upserts a LOT on the product. No-op when the lot is blank or there's no
    /// product. Returns the (new or existing) entry.
    @discardableResult
    static func record(lotCode: String?,
                       bestBefore: Date?,
                       for product: Product?,
                       in context: NSManagedObjectContext) -> ProductLot? {
        guard let product else { return nil }
        let raw = (lotCode ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return nil }

        let existing = (product.lots as? Set<ProductLot>) ?? []
        if let match = existing.first(where: {
            ($0.lotCode ?? "").compare(raw, options: .caseInsensitive) == .orderedSame
        }) {
            if match.bestBefore == nil, let bestBefore { match.bestBefore = bestBefore }
            return match
        }

        let lot = ProductLot(context: context)
        lot.id = UUID()
        lot.lotCode = raw
        lot.bestBefore = bestBefore
        lot.createdAt = Date()
        lot.product = product
        return lot
    }

    /// Records the LOT (and best-before) carried by a checklist item's composite
    /// fields, for the item's product. Used for manual edits and backfill.
    static func recordFromFields(of item: ChecklistItem, in context: NSManagedObjectContext) {
        guard let product = item.product else { return }
        let (lot, bestBefore) = batchFields(of: item)
        record(lotCode: lot, bestBefore: bestBefore, for: product, in: context)
    }

    /// Extracts (lot, best-before) from a composite item's fields by matching
    /// the field labels against the shared batch keywords.
    static func batchFields(of item: ChecklistItem) -> (lot: String?, bestBefore: Date?) {
        var lot: String?
        var bestBefore: Date?
        for field in (item.fields as? Set<ChecklistItemField>) ?? [] {
            switch OrderFieldNeedles.target(forLabel: field.label) {
            case .lot:
                if let value = field.textValue, !value.isEmpty { lot = value }
            case .bestBefore:
                if field.kind == CheckKind.date.rawValue, let date = field.dateValue {
                    bestBefore = date
                }
            default:
                break
            }
        }
        return (lot, bestBefore)
    }
}
