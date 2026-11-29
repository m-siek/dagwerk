//
//  ProductDetailProposal.swift
//  Checklists
//

import Foundation
import CoreData

/// One field a scanned package label offers to a `Product`, shown beside what
/// the product holds today so the user can decide.
///
/// A package label is often the richest description of a product that exists —
/// richer than the vendor's order document — so these values must be able to
/// *replace* what is stored, not merely fill blanks. That is also why the
/// decision cannot be implicit: overwriting a curated ingredient list with an
/// OCR reading is exactly the mistake to avoid, so a proposal that would
/// overwrite starts switched off and has to be chosen deliberately.
///
/// Origin *classification* is deliberately not here: `Product` has no such
/// attribute, and it does not need one — `OriginClassifier` derives
/// EU / Nicht-EU from the country wherever it is shown, so copying the
/// country is enough. Adding it would mean a Core Data change and a CloudKit
/// schema deploy for a value that can be computed.
struct ProductFieldProposal: Identifiable, Equatable {

    enum Field: String, CaseIterable {
        case ean
        case ingredients
        case allergens
        case originCountry

        /// Existing `Localizable.xcstrings` key for the field's label.
        var localizationKey: String {
            switch self {
            case .ean:                  "product.ean"
            case .ingredients:          "product.ingredients"
            case .allergens:            "product.allergens"
            case .originCountry:        "product.originCountry"
            }
        }

        var keyPath: ReferenceWritableKeyPath<Product, String?> {
            switch self {
            case .ean:                  \.ean
            case .ingredients:          \.ingredients
            case .allergens:            \.allergens
            case .originCountry:        \.originCountry
            }
        }

        func value(in fields: LabelFields) -> String? {
            switch self {
            case .ean:                  fields.ean
            case .ingredients:          fields.ingredients
            case .allergens:            fields.allergens
            case .originCountry:        fields.originCountry
            }
        }
    }

    let field: Field
    let current: String
    let scanned: String
    var isSelected: Bool

    var id: String { field.rawValue }

    /// Applying this would replace a value the product already holds.
    var overwrites: Bool { !current.isEmpty }
}

enum ProductDetailProposals {

    /// Proposals for everything the label offers that the product does not
    /// already say. A field is skipped when the scan found nothing, or when the
    /// scanned value equals what is stored — there is nothing to decide then.
    static func make(from fields: LabelFields, for product: Product?) -> [ProductFieldProposal] {
        ProductFieldProposal.Field.allCases.compactMap { field in
            let scanned = (field.value(in: fields) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !scanned.isEmpty else { return nil }
            let current = (product?[keyPath: field.keyPath] ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard current != scanned else { return nil }
            return ProductFieldProposal(field: field,
                                        current: current,
                                        scanned: scanned,
                                        // Filling a blank is safe and expected;
                                        // replacing a value is the user's call.
                                        isSelected: current.isEmpty)
        }
    }

    /// Writes the selected proposals. Returns how many fields changed.
    @discardableResult
    static func apply(_ proposals: [ProductFieldProposal], to product: Product) -> Int {
        var changed = 0
        for proposal in proposals where proposal.isSelected {
            product[keyPath: proposal.field.keyPath] = proposal.scanned
            changed += 1
        }
        if changed > 0 { product.updatedAt = Date() }
        return changed
    }
}
