//
//  VendorCSVProductImporter.swift
//  Checklists
//

import Foundation
import CoreData

/// One row of product data parsed from a vendor-specific CSV, prior to
/// commit. The review sheet hands these to the user for editing before
/// upserting into Core Data. Mirrors `PDFProductExtractor.CandidateRow`
/// but carries the richer field set CSV importers can populate.
struct CSVCandidateRow: Identifiable, Equatable {
    let id: UUID
    var articleNumber: String
    var designation: String
    var ean: String
    var measure: String
    var unit: String
    var ingredients: String
    var allergens: String
    var productGroup: String
    var purchasePrice: Double
    var listPrice: Double
    var existingProductID: NSManagedObjectID?

    init(id: UUID = UUID(),
         articleNumber: String = "",
         designation: String = "",
         ean: String = "",
         measure: String = "",
         unit: String = "",
         ingredients: String = "",
         allergens: String = "",
         productGroup: String = "",
         purchasePrice: Double = 0,
         listPrice: Double = 0,
         existingProductID: NSManagedObjectID? = nil) {
        self.id = id
        self.articleNumber = articleNumber
        self.designation = designation
        self.ean = ean
        self.measure = measure
        self.unit = unit
        self.ingredients = ingredients
        self.allergens = allergens
        self.productGroup = productGroup
        self.purchasePrice = purchasePrice
        self.listPrice = listPrice
        self.existingProductID = existingProductID
    }
}

/// Per-vendor CSV product importer. Each conformer parses one vendor's
/// CSV dialect into normalised candidate rows. The registry below maps
/// `Vendor.importProfile` → concrete importer; adding a vendor means
/// adding one file + one line in `VendorCSVImporterRegistry.all`.
protocol VendorCSVProductImporter {
    /// Stable identifier persisted on `Vendor.importProfile`.
    static var profileID: String { get }

    /// Human-readable label shown in the Vendor editor's profile Picker.
    static var displayName: String { get }

    static func parse(csv: String,
                      vendor: Vendor,
                      in context: NSManagedObjectContext) -> [CSVCandidateRow]
}

enum VendorCSVImporterRegistry {
    /// Registered importers. Adding a new vendor parser is one line here.
    static let all: [any VendorCSVProductImporter.Type] = [
        SevenTeaCSVImporter.self,
        SomatofuCSVImporter.self,
        ZielerCSVImporter.self
    ]

    static func importer(forProfile id: String?) -> (any VendorCSVProductImporter.Type)? {
        guard let trimmed = id?.trimmingCharacters(in: .whitespaces),
              !trimmed.isEmpty else { return nil }
        return all.first { $0.profileID == trimmed }
    }

    static func importer(for vendor: Vendor) -> (any VendorCSVProductImporter.Type)? {
        importer(forProfile: vendor.importProfile)
    }
}

/// Shared annotation helper: tags candidate rows with the existing
/// `Product.objectID` for the vendor scope so the review UI can render
/// "Will insert" vs "Will update". Importers call this at the end of
/// `parse(...)` so behaviour stays consistent across vendors.
extension VendorCSVProductImporter {
    static func annotateExistingProducts(_ rows: [CSVCandidateRow],
                                         vendor: Vendor,
                                         in context: NSManagedObjectContext) -> [CSVCandidateRow] {
        let request = Product.fetchRequest()
        request.predicate = NSPredicate(format: "vendor == %@", vendor)
        guard let existing = try? context.fetch(request) else { return rows }
        var byArticle: [String: NSManagedObjectID] = [:]
        for product in existing {
            let key = (product.articleNumber ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            if !key.isEmpty { byArticle[key] = product.objectID }
        }
        return rows.map { row in
            var copy = row
            let key = row.articleNumber
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            copy.existingProductID = byArticle[key]
            return copy
        }
    }
}
