//
//  ProductLotBackfill.swift
//  Checklists
//

import Foundation
import CoreData

/// One-shot, additive backfill of the per-article LOT history from data that
/// already exists: the LOT (and best-before) on every checklist item's fields,
/// and every stored package scan. Creates `ProductLot` entries via the shared
/// recorder, which dedupes per (article, LOT) — so it only ever adds records,
/// never changes or deletes anything. Gated by a `UserDefaults` flag.
enum ProductLotBackfill {

    private static let flagKey = "ProductLotBackfill.didRun.v1"

    @MainActor
    static func runIfNeeded(in context: NSManagedObjectContext) {
        guard !UserDefaults.standard.bool(forKey: flagKey) else { return }

        var added = 0

        // LOTs captured on checklist item fields (order imports + manual edits).
        let itemRequest = ChecklistItem.fetchRequest()
        itemRequest.predicate = NSPredicate(format: "product != nil")
        if let items = try? context.fetch(itemRequest) {
            for item in items {
                let before = (item.product?.lots as? Set<ProductLot>)?.count ?? 0
                ProductLotRecorder.recordFromFields(of: item, in: context)
                let after = (item.product?.lots as? Set<ProductLot>)?.count ?? 0
                added += max(0, after - before)
            }
        }

        // LOTs captured by package scans.
        let scanRequest = PackageScan.fetchRequest()
        scanRequest.predicate = NSPredicate(format: "item.product != nil")
        if let scans = try? context.fetch(scanRequest) {
            for scan in scans {
                let product = scan.item?.product
                let before = (product?.lots as? Set<ProductLot>)?.count ?? 0
                ProductLotRecorder.record(lotCode: scan.lotCode,
                                          bestBefore: scan.bestBefore,
                                          for: product,
                                          in: context)
                let after = (product?.lots as? Set<ProductLot>)?.count ?? 0
                added += max(0, after - before)
            }
        }

        if added > 0 {
            try? context.save()
            NSLog("ProductLotBackfill: added \(added) article LOT entr(y/ies).")
        }
        UserDefaults.standard.set(true, forKey: flagKey)
    }
}
