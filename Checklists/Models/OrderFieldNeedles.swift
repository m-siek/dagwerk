//
//  OrderFieldNeedles.swift
//  Checklists
//

import Foundation

/// Recognizes which batch/origin value a checklist item-template field is meant
/// to hold, by matching its label against keyword sets. Used to pre-fill the
/// composite fields of order-generated checklists from the `OrderLine` snapshot
/// (lot, best-before, country of origin, EU-organic classification, …). Match
/// is case- and diacritic-insensitive substring, matching the app's search
/// convention and `LabelPDFView`'s needle sets.
enum OrderFieldNeedles {
    enum Target {
        case bestBefore, lot, ingredients, allergens, originClassification, originCountry
    }

    static let bestBefore = ["mhd", "haltbar", "best before", "bestbefore", "mindesthaltbarkeit"]
    static let lot = ["lot", "charge", "chargen"]
    static let ingredients = ["inhaltsstoffe", "inhalt", "ingredient", "zutaten"]
    static let allergens = ["allergen"]
    static let originClassification = ["landwirtschaft", "klassifiz", "eu/nicht", "eu-/nicht"]
    static let originCountry = ["herkunftsland", "herkunft", "ursprung", "origin"]

    /// The value a field with this label should receive, or nil if it isn't a
    /// recognized batch/origin field. Order matters: `originClassification` is
    /// tested before `originCountry` because a "Herkunftsklassifizierung" label
    /// contains "Herkunft".
    static func target(forLabel label: String?) -> Target? {
        if matches(label, bestBefore) { return .bestBefore }
        if matches(label, lot) { return .lot }
        if matches(label, originClassification) { return .originClassification }
        if matches(label, originCountry) { return .originCountry }
        if matches(label, ingredients) { return .ingredients }
        if matches(label, allergens) { return .allergens }
        return nil
    }

    static func matches(_ label: String?, _ needles: [String]) -> Bool {
        guard let label, !label.isEmpty else { return false }
        return needles.contains {
            label.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
    }
}
