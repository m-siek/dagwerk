//
//  SevenTeaCSVImporter.swift
//  Checklists
//

import Foundation
import CoreData

/// Parses 7Tea's price-list CSV.
///
/// The file uses German Excel conventions (UTF-8 BOM, `;` delimiter,
/// `,` decimals, ` €` suffix on prices) and has two columns both literally
/// labelled "Inhaltsstoffe" — a short summary at index 5 and the full
/// declarable ingredient list at index 8. Because header names collide,
/// this importer walks rows by **column index**, not header lookup.
///
/// Layout (1-based for readability; code uses 0-based offsets):
///
/// | Idx | CSV column            | Maps to                  |
/// | --- | --------------------- | ------------------------ |
/// |  1  | Artikel-Nr.           | articleNumber (key)      |
/// |  2  | GTIN                  | ean                      |
/// |  3  | Name                  | designation              |
/// |  4  | Tee Art               | productGroup             |
/// |  5  | Inhaltsstoffe (short) | ignored                  |
/// |  6  | Bio                   | ignored (vendor-level)   |
/// |  7  | Allergene             | ignored                  |
/// |  8  | Inhaltsstoffe (full)  | ingredients              |
/// |  9  | Saison                | ignored                  |
/// | 10  | Inhalt in g           | measure (n) + unit ("g") |
/// | 11  | Brutto-gewicht in g   | ignored                  |
/// | 12  | UVP brutto            | listPrice                |
/// | 13  | UVP 100g              | ignored                  |
/// | 14  | Abgabe-preis Vollgut  | purchasePrice            |
/// | 15+ | margins / Menge / EK  | ignored                  |
///
/// Rows whose first useful cell (Artikel-Nr.) is empty are dropped —
/// this filters out the footer Summe / 7% MwSt / Gesamt rows.
enum SevenTeaCSVImporter: VendorCSVProductImporter {
    static let profileID = "7Tea"
    static let displayName = "7Tea"

    /// 0-based column indices.
    private enum Col {
        static let articleNumber = 1
        static let gtin = 2
        static let name = 3
        static let teeArt = 4
        static let allergens = 7
        static let ingredientsFull = 8
        static let inhaltInG = 10
        static let uvpBrutto = 12
        static let abgabepreis = 14
    }

    static func parse(csv: String,
                      vendor: Vendor,
                      in context: NSManagedObjectContext) -> [CSVCandidateRow] {
        let rows = CSVParser.parse(csv)
        // Drop the header row, then map.
        let dataRows = rows.dropFirst()
        var out: [CSVCandidateRow] = []
        for fields in dataRows {
            let article = cell(fields, Col.articleNumber)
            guard !article.isEmpty else { continue }  // skips footer summary rows

            let inhalt = cell(fields, Col.inhaltInG)
            let (measure, unit) = splitInhalt(inhalt)

            // "Allergene" column: "keine" / "none" / empty all mean "no allergens",
            // store empty so the label doesn't render a useless badge.
            let rawAllergens = cell(fields, Col.allergens)
            let allergens: String
            switch rawAllergens.lowercased() {
            case "", "keine", "none", "-": allergens = ""
            default: allergens = rawAllergens
            }

            let candidate = CSVCandidateRow(
                articleNumber: article,
                designation: cell(fields, Col.name),
                ean: cell(fields, Col.gtin),
                measure: measure,
                unit: unit,
                ingredients: cell(fields, Col.ingredientsFull),
                allergens: allergens,
                productGroup: cell(fields, Col.teeArt),
                purchasePrice: parsePrice(cell(fields, Col.abgabepreis)),
                listPrice: parsePrice(cell(fields, Col.uvpBrutto))
            )
            out.append(candidate)
        }
        return annotateExistingProducts(out, vendor: vendor, in: context)
    }

    // MARK: - Helpers

    private static func cell(_ fields: [String], _ idx: Int) -> String {
        guard idx < fields.count else { return "" }
        return fields[idx].trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Splits "Inhalt in g" cells:
    ///  - `"50"`     → ("50",   "g")
    ///  - `"1.000"`  → ("1000", "g")  (German thousands separator)
    ///  - `""`       → ("",     "")
    private static func splitInhalt(_ raw: String) -> (String, String) {
        guard !raw.isEmpty else { return ("", "") }
        // Drop thousands dots so "1.000" → "1000". Keep commas as decimals
        // in the unlikely case 7Tea ever emits fractional grams.
        let normalised = raw.replacingOccurrences(of: ".", with: "")
        return (normalised, "g")
    }

    /// Strips currency symbols and whitespace before delegating to
    /// `ProductImporter.parseDecimal` for German/US/EU number parsing.
    private static func parsePrice(_ raw: String) -> Double {
        let stripped = raw
            .replacingOccurrences(of: "€", with: "")
            .replacingOccurrences(of: "EUR", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return ProductImporter.parseDecimal(stripped)
    }
}
