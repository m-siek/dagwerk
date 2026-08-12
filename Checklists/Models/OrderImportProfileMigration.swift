//
//  OrderImportProfileMigration.swift
//  Checklists
//

import Foundation
import CoreData

/// One-shot migration for the split of order-confirmation import into its
/// own `Vendor.orderImportProfile` field. Before the split, order PDF import
/// (Zieler) shared the single `importProfile` string with product imports.
/// This copies `importProfile` → `orderImportProfile` for any vendor whose
/// `importProfile` matches a registered order importer, so existing
/// order-import vendors keep working after the key moved.
///
/// Gated by a `UserDefaults` flag so it runs exactly once per install.
enum OrderImportProfileMigration {

    private static let flagKey = "OrderImportProfileMigration.didRun.v1"

    @MainActor
    static func runIfNeeded(in context: NSManagedObjectContext) {
        guard !UserDefaults.standard.bool(forKey: flagKey) else { return }

        let request = Vendor.fetchRequest()
        request.predicate = NSPredicate(format: "importProfile != nil AND importProfile != ''")
        guard let vendors = try? context.fetch(request) else { return }

        var migrated = 0
        for vendor in vendors {
            let profile = (vendor.importProfile ?? "").trimmingCharacters(in: .whitespaces)
            guard !profile.isEmpty,
                  (vendor.orderImportProfile ?? "").isEmpty,
                  VendorOrderImporterRegistry.importer(forProfile: profile) != nil else { continue }
            vendor.orderImportProfile = profile
            migrated += 1
        }

        if migrated > 0 {
            try? context.save()
            NSLog("OrderImportProfileMigration: copied importProfile → orderImportProfile for \(migrated) vendor(s).")
        }

        UserDefaults.standard.set(true, forKey: flagKey)
    }
}
