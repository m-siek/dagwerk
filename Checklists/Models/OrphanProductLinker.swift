//
//  OrphanProductLinker.swift
//  Checklists
//

import Foundation
import CoreData

/// One-shot migration that retroactively links `Product` rows imported
/// before the vendor/product unification (where only the denormalized
/// `manufacturer` string was set, never `Product.vendor`).
///
/// On every launch we look for products with `vendor == nil` but a
/// non-empty `manufacturer` string, build a case-insensitive lookup of
/// existing `Vendor` records by `companyName`, and link the matches.
/// Idempotent — once linked, the product no longer matches the predicate.
@MainActor
enum OrphanProductLinker {

    static func linkAll(in context: NSManagedObjectContext) {
        let request = Product.fetchRequest()
        request.predicate = NSPredicate(
            format: "vendor == nil AND manufacturer != nil AND manufacturer != ''")
        guard let orphans = try? context.fetch(request),
              !orphans.isEmpty else { return }

        let vendorRequest = Vendor.fetchRequest()
        guard let vendors = try? context.fetch(vendorRequest) else { return }

        var byName: [String: Vendor] = [:]
        for vendor in vendors {
            // Match against both the legal companyName and the user-edited
            // displayName so renamed vendors still link up.
            for raw in [vendor.companyName, vendor.displayName] {
                let key = canonical(raw)
                if !key.isEmpty, byName[key] == nil { byName[key] = vendor }
            }
        }
        guard !byName.isEmpty else { return }

        var changed = false
        for product in orphans {
            let key = canonical(product.manufacturer)
            if let vendor = byName[key] {
                product.vendor = vendor
                changed = true
            }
        }
        if changed {
            try? context.save()
        }
    }

    private static func canonical(_ raw: String?) -> String {
        (raw ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
    }
}
