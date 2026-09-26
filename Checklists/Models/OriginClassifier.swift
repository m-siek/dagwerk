//
//  OriginClassifier.swift
//  Checklists
//

import Foundation

/// Canonical EU-organic origin-classification vocabulary and the mapping from
/// an ISO 3166-1 alpha-2 country code to its classification. Shared so the
/// order importers and the order→checklist mapping agree on the exact strings
/// and the EU member list.
enum OriginClassifier {
    static let euAgri = "EU-Landwirtschaft"
    static let nonEuAgri = "Nicht EU-Landwirtschaft"
    static let mixedAgri = "EU-/Nicht EU-Landwirtschaft"

    /// The 27 EU member states.
    static let euCountries: Set<String> = [
        "AT", "BE", "BG", "HR", "CY", "CZ", "DK", "EE", "FI", "FR", "DE",
        "GR", "HU", "IE", "IT", "LV", "LT", "LU", "MT", "NL", "PL", "PT",
        "RO", "SE", "SI", "SK", "ES"
    ]

    /// Derives the EU-organic classification from a country code, or nil when
    /// the token isn't a recognizable two-letter code (so callers can leave the
    /// field untouched rather than guess).
    static func classification(forCountry code: String) -> String? {
        let upper = code.trimmingCharacters(in: .whitespaces).uppercased()
        guard upper.range(of: "^[A-Z]{2}$", options: .regularExpression) != nil else {
            return nil
        }
        return euCountries.contains(upper) ? euAgri : nonEuAgri
    }
}
