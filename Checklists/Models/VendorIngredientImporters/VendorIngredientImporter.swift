//
//  VendorIngredientImporter.swift
//  Checklists
//

import Foundation
import CoreData

/// One product's parsed ingredient specification. `articleCandidates` are the
/// vendor article numbers to try against the catalog, in priority order (the
/// first that hits a product wins); the rest are the fields to write onto that
/// product.
struct ParsedIngredientSpec {
    var articleCandidates: [String]
    var productName: String?
    var ingredients: String
    var allergens: String
    var originCountry: String
}

/// Per-vendor ingredient-spec importer. Each conformer parses one vendor's
/// product specification sheet (ingredients / allergens / origin) into a
/// `ParsedIngredientSpec`. Keyed by `Vendor.ingredientImportProfile` — a field
/// distinct from the product-list `importProfile` and the order
/// `orderImportProfile`, because a vendor's spec-sheet layout is unrelated to
/// either. Adding a vendor is one new file + one line in the registry.
@MainActor
protocol VendorIngredientImporter {
    /// Stable identifier matched against `Vendor.ingredientImportProfile`.
    static var profileID: String { get }

    /// Vendor label shown in the ingredient-profile Picker.
    static var displayName: String { get }

    /// Parses one spec document (already flattened to plain text) plus its file
    /// name (which may carry the article number). Returns nil when the text
    /// isn't a recognisable spec for this vendor.
    static func parse(text: String, fileName: String) -> ParsedIngredientSpec?
}

@MainActor
enum VendorIngredientImporterRegistry {
    /// Registered importers. Adding a new vendor parser is one line here.
    static let all: [any VendorIngredientImporter.Type] = [
        FlensburgerDrageeIngredientImporter.self
    ]

    static func importer(forProfile id: String?) -> (any VendorIngredientImporter.Type)? {
        guard let trimmed = id?.trimmingCharacters(in: .whitespaces),
              !trimmed.isEmpty else { return nil }
        return all.first { $0.profileID == trimmed }
    }

    static func importer(for vendor: Vendor) -> (any VendorIngredientImporter.Type)? {
        importer(forProfile: vendor.ingredientImportProfile)
    }
}
