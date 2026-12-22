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
        case plu
        case ingredients
        case allergens
        case originCountry
        case salesPrice

        /// Existing `Localizable.xcstrings` key for the field's label.
        var localizationKey: String {
            switch self {
            case .ean:                  "product.ean"
            case .plu:                  "product.plu"
            case .ingredients:          "product.ingredients"
            case .allergens:            "product.allergens"
            case .originCountry:        "product.originCountry"
            case .salesPrice:           "product.salesPrice"
            }
        }

        /// nil for the price, which is a number rather than a text attribute
        /// and is written through `scannedPrice`.
        var keyPath: ReferenceWritableKeyPath<Product, String?>? {
            switch self {
            case .ean:                  \.ean
            case .plu:                  \.plu
            case .ingredients:          \.ingredients
            case .allergens:            \.allergens
            case .originCountry:        \.originCountry
            case .salesPrice:           nil
            }
        }

        func value(in fields: LabelFields) -> String? {
            switch self {
            case .ean:                  fields.ean
            case .plu:                  fields.plu
            case .ingredients:          fields.ingredients
            case .allergens:            fields.allergens
            case .originCountry:        fields.originCountry
            case .salesPrice:           nil
            }
        }
    }

    let field: Field
    let current: String
    let scanned: String
    /// Set only for `.salesPrice`: what gets written, already restated in the
    /// article's own Einheit. `scanned` shows it together with what the label
    /// actually printed, so a conversion can be seen before it is accepted.
    var scannedPrice: Double? = nil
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
        var proposals = ProductFieldProposal.Field.allCases.compactMap { field -> ProductFieldProposal? in
            guard let keyPath = field.keyPath else { return nil }
            let scanned = (field.value(in: fields) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !scanned.isEmpty else { return nil }
            let current = (product?[keyPath: keyPath] ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard current != scanned else { return nil }
            return ProductFieldProposal(field: field,
                                        current: current,
                                        scanned: scanned,
                                        // Filling a blank is safe and expected;
                                        // replacing a value is the user's call.
                                        isSelected: current.isEmpty)
        }
        if let price = priceProposal(from: fields, for: product) {
            proposals.append(price)
        }
        return proposals
    }

    /// The shelf label prices per kilo or per 100 g, while the catalogue holds
    /// one price per article in its own Einheit. Converting is what keeps the
    /// two comparable — and because a conversion can be wrong when the Einheit
    /// is, the row shows both numbers.
    private static func priceProposal(from fields: LabelFields,
                                      for product: Product?) -> ProductFieldProposal? {
        guard let price = fields.price, let product,
              let converted = ShopLabelRule.amount(price, inCatalogueUnit: product.unit)
        else { return nil }
        let value = NSDecimalNumber(decimal: converted).doubleValue
        guard value > 0, abs(value - product.salesPrice) >= 0.005 else { return nil }

        let printed = NSDecimalNumber(decimal: price.amount).doubleValue
        let basis = price.basis.unitText.map { " / \($0)" } ?? ""
        return ProductFieldProposal(
            field: .salesPrice,
            current: product.salesPrice > 0 ? money(product.salesPrice) : "",
            scanned: "\(money(value))  (\(money(printed))\(basis))",
            scannedPrice: value,
            isSelected: product.salesPrice <= 0)
    }

    private static func money(_ value: Double) -> String {
        String(format: "%.2f", value).replacingOccurrences(of: ".", with: ",")
    }

    /// Writes the selected proposals. Returns how many fields changed.
    @discardableResult
    static func apply(_ proposals: [ProductFieldProposal], to product: Product) -> Int {
        var changed = 0
        for proposal in proposals where proposal.isSelected {
            if let keyPath = proposal.field.keyPath {
                product[keyPath: keyPath] = proposal.scanned
            } else if let price = proposal.scannedPrice {
                product.salesPrice = price
            } else {
                continue
            }
            changed += 1
        }
        if changed > 0 { product.updatedAt = Date() }
        return changed
    }
}
