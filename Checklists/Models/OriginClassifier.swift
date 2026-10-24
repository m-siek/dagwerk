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

    /// EU member country names (German + English, lowercased) that can appear
    /// spelled out on a package label ("Hergestellt in Deutschland").
    static let euCountryNames: [String] = [
        "deutschland", "germany", "italien", "italy", "frankreich", "france",
        "spanien", "spain", "niederlande", "netherlands", "holland",
        "österreich", "osterreich", "austria", "belgien", "belgium",
        "polen", "poland", "portugal", "griechenland", "greece",
        "schweden", "sweden", "dänemark", "danemark", "denmark",
        "finnland", "finland", "irland", "ireland", "tschechien", "czech",
        "ungarn", "hungary", "rumänien", "rumanien", "romania",
        "bulgarien", "bulgaria", "kroatien", "croatia", "slowakei", "slovakia",
        "slowenien", "slovenia", "litauen", "lithuania", "lettland", "latvia",
        "estland", "estonia", "luxemburg", "luxembourg", "malta",
        "zypern", "cyprus"
    ]

    /// Common non-EU origin country names seen on labels.
    static let nonEuCountryNames: [String] = [
        "ukraine", "china", "kasachstan", "kazakhstan", "indien", "india",
        "peru", "türkei", "turkei", "turkey", "usa", "vereinigte staaten",
        "schweiz", "switzerland", "england", "großbritannien", "grossbritannien",
        "united kingdom", "norwegen", "norway", "argentinien", "argentina",
        "brasilien", "brazil", "kanada", "canada", "russland", "russia",
        "vietnam", "thailand", "marokko", "morocco", "ägypten", "agypten",
        "egypt", "sri lanka", "iran", "pakistan", "mexiko", "mexico",
        "bolivien", "bolivia", "madagaskar", "madagascar"
    ]

    /// Derives the EU-organic classification from a country code or a spelled-out
    /// country name, or nil when neither is recognized (so callers can leave the
    /// field untouched rather than guess).
    static func classification(forCountry code: String) -> String? {
        let trimmed = code.trimmingCharacters(in: .whitespaces)
        let upper = trimmed.uppercased()
        if upper.range(of: "^[A-Z]{2}$", options: .regularExpression) != nil {
            return euCountries.contains(upper) ? euAgri : nonEuAgri
        }
        let key = trimmed.lowercased()
        guard !key.isEmpty else { return nil }
        if euCountryNames.contains(where: { key.contains($0) }) { return euAgri }
        if nonEuCountryNames.contains(where: { key.contains($0) }) { return nonEuAgri }
        return nil
    }
}
