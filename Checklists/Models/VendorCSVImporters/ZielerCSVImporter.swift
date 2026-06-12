//
//  ZielerCSVImporter.swift
//  Checklists
//

import Foundation
import CoreData

/// Parses Zieler's product price-list CSV (German Excel export,
/// semicolon-separated, UTF-8 with BOM).
///
/// Quirks:
/// - Header row's first cell is "Kategorie"; scan for it and tolerate
///   a leading BOM that survives the Latin-1 mojibake recovery.
/// - Price column ("5,70 €") is often empty when the row carries a
///   status note ("ausverkauft", "Tagespreis", "auf Anfrage", "Juli/Aug.").
///   We still emit the row with `purchasePrice = 0` so the user can fill
///   it in during review.
/// - Article numbers repeat across categories (e.g. `0108501` shows up
///   under "Nüsse" and again under "Knabbereien"). First occurrence wins.
/// - Bio status lives in its own column but `Kategorie` already encodes
///   the "konventionell" vs "kbA" / BIO bucket, so we just take Kategorie
///   verbatim as `productGroup`.
/// - `Gebinde` (packaging label like "10x500 g") and `Hinweis` are not
///   plumbed through `CSVCandidateRow` today and are dropped.
enum ZielerCSVImporter: VendorCSVProductImporter {
    static let profileID = "Zieler"
    static let displayName = "Zieler"

    /// 0-based column indices in the data rows.
    private enum Col {
        static let kategorie = 0
        static let articleNumber = 1
        static let designation = 2
        // 3: Gebinde — dropped (no sink in CSVCandidateRow)
        // 4: Bio/kbA — already encoded into Kategorie
        static let price = 5
        static let einheit = 6
        // 7: Hinweis — dropped
    }

    static func parse(csv: String,
                      vendor: Vendor,
                      in context: NSManagedObjectContext) -> [CSVCandidateRow] {
        let rows = CSVParser.parse(csv)

        guard let headerIndex = rows.firstIndex(where: { fields in
            !fields.isEmpty && headerKey(fields[0]) == "kategorie"
        }) else {
            return []
        }
        let dataRows = rows.dropFirst(headerIndex + 1)

        var out: [CSVCandidateRow] = []
        var seenArticles = Set<String>()
        for fields in dataRows {
            let articleNumber = cell(fields, Col.articleNumber)
            let designation = cell(fields, Col.designation)
            guard !articleNumber.isEmpty, !designation.isEmpty else { continue }

            let key = articleNumber.lowercased()
            guard seenArticles.insert(key).inserted else { continue }

            let kategorie = cell(fields, Col.kategorie)
            let purchasePrice = parsePrice(cell(fields, Col.price))
            let unit = normaliseUnit(cell(fields, Col.einheit))

            out.append(CSVCandidateRow(
                articleNumber: articleNumber,
                designation: designation,
                ean: "",
                measure: "",
                unit: unit,
                ingredients: "",
                allergens: "",
                productGroup: kategorie,
                purchasePrice: purchasePrice,
                listPrice: 0
            ))
        }

        return annotateExistingProducts(out, vendor: vendor, in: context)
    }

    // MARK: - Helpers

    private static func cell(_ fields: [String], _ idx: Int) -> String {
        guard idx < fields.count else { return "" }
        return fields[idx].trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Trim + lowercase, plus eat any leading U+FEFF BOM. The import
    /// sheet's Latin-1 mojibake recovery turns a UTF-8 BOM into a real
    /// `\u{FEFF}` character, which `.whitespacesAndNewlines` doesn't strip.
    private static func headerKey(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.first == "\u{FEFF}" { s.removeFirst() }
        return s.lowercased()
    }

    private static func parsePrice(_ raw: String) -> Double {
        let stripped = raw
            .replacingOccurrences(of: "€", with: "")
            .replacingOccurrences(of: "EUR", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return ProductImporter.parseDecimal(stripped)
    }

    /// "je kg" → "kg", "je Stck" → "Stck", "je Fl." → "Fl.", …
    private static func normaliseUnit(_ raw: String) -> String {
        let lower = raw.lowercased()
        let stripped = lower.hasPrefix("je ") ? String(lower.dropFirst(3)) : lower
        switch stripped {
        case "kg":                                  return "kg"
        case "g":                                   return "g"
        case "stck", "st.", "stk.", "stück":        return "Stck"
        case "fl.":                                 return "Fl."
        case "ml":                                  return "ml"
        case "l":                                   return "l"
        default:                                    return raw
        }
    }
}
