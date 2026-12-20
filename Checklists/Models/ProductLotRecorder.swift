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

    /// A LOT entry typed in by hand instead of seen on a checklist. It starts
    /// blank, so it deliberately skips the non-empty guard `record` applies to
    /// scanned codes — the user fills it in afterwards.
    static func createBlank(for product: Product,
                            in context: NSManagedObjectContext) -> ProductLot {
        let lot = ProductLot(context: context)
        lot.id = UUID()
        lot.lotCode = ""
        lot.createdAt = Date()
        lot.product = product
        return lot
    }

    /// Folded form used to compare LOT codes; `record` dedups case- and
    /// whitespace-insensitively, so hand-typed codes must match that rule.
    static func folded(_ code: String?) -> String {
        (code ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// Codes carried by more than one entry of the same article. `record` can
    /// never produce one; typing a code by hand can, and a duplicate LOT is a
    /// data error worth showing rather than silently merging.
    static func duplicateCodes(among lots: [ProductLot]) -> Set<String> {
        var counts: [String: Int] = [:]
        for lot in lots {
            let key = folded(lot.lotCode)
            guard !key.isEmpty else { continue }
            counts[key, default: 0] += 1
        }
        return Set(counts.filter { $0.value > 1 }.keys)
    }

    /// Ordered the way the shop thinks about a LOT: by the day the batch went
    /// into the sales room, newest first. Creation order is no use once LOTs
    /// are backfilled from older orders, because a batch sold last year can be
    /// entered today. Entries with no such day lead the list — they are the
    /// ones still waiting for one, and it puts a freshly created entry in
    /// sight. `createdAt` only breaks ties.
    static func sortedByUsage(_ lots: [ProductLot]) -> [ProductLot] {
        lots.sorted { left, right in
            let l = left.usageStartDate ?? .distantFuture
            let r = right.usageStartDate ?? .distantFuture
            guard l == r else { return l > r }
            return (left.createdAt ?? .distantPast) > (right.createdAt ?? .distantPast)
        }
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
