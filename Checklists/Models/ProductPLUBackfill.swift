//
//  ProductPLUBackfill.swift
//  Checklists
//

import Foundation
import CoreData

/// One-shot, additive backfill: copy each product's warehouse article number
/// into its `plu` field when the PLU is still empty. The warehouse number is the
/// shop-floor / till code, so it is the natural PLU source. Non-destructive — a
/// PLU that already has a value is left untouched. Gated by a `UserDefaults`
/// flag. (Going forward, the BNN price import fills the PLU as it seeds the
/// warehouse number, so newly-matched products get one too.)
enum ProductPLUBackfill {

    private static let flagKey = "ProductPLUBackfill.didRun.v1"

    @MainActor
    static func runIfNeeded(in context: NSManagedObjectContext) {
        guard !UserDefaults.standard.bool(forKey: flagKey) else { return }

        var changed = 0
        if let all = try? context.fetch(Product.fetchRequest()) {
            for product in all {
                let warehouse = (product.warehouseArticleNumber ?? "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let plu = (product.plu ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if !warehouse.isEmpty, plu.isEmpty {
                    product.plu = warehouse
                    changed += 1
                }
            }
        }

        if changed > 0 {
            try? context.save()
            NSLog("ProductPLUBackfill: set PLU on \(changed) product(s).")
        }
        UserDefaults.standard.set(true, forKey: flagKey)
    }
}
