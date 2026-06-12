//
//  SomatofuCSVImporter.swift
//  Checklists
//

import Foundation
import CoreData

/// Parses Somatofu's order-form CSV (also serving as their product
/// catalogue — there's no separate catalogue document).
///
/// Quirks vs. a typical vendor CSV:
/// - The file's first ~10 rows are metadata (Unternehmen, Ansprechperson,
///   Datum, Versand, …) before the column-headers row. We scan for the
///   header row by its first cell containing "Produkt".
/// - Footer rows (`Zwischensumme`, `Mehrwegpauschale`, `Gesamt`) live
///   alongside the data rows and must be skipped.
/// - There is **no article-number column**. Numbers are generated
///   `SOMA-001`, `SOMA-002`, … in parse order, stable as long as the
///   row order in the CSV stays stable across re-imports.
/// - `Gewicht pro Stk.` is in kilograms (e.g. `"0,250"` = 250 g);
///   stored as grams in `measure` so the label price formula
///   (per-kg-vs-per-100g threshold) reads it correctly.
/// - No standalone `purchasePrice` per piece in the file; we compute it
///   as `EK pro Kg × Gewicht pro Stk.` so the per-piece view is correct.
enum SomatofuCSVImporter: VendorCSVProductImporter {
    static let profileID = "Somatofu"
    static let displayName = "Somatofu"

    /// 0-based column indices in the data rows.
    private enum Col {
        static let produkt = 0
        static let gewichtProStkKg = 1
        // 2: Stück Bestellungen — order qty, ignored
        // 3: Bestellungmenge in Kg — order qty, ignored
        // 4: empty separator
        static let ekProKg = 5
        // 6: EK Summe — order total, ignored
    }

    static func parse(csv: String,
                      vendor: Vendor,
                      in context: NSManagedObjectContext) -> [CSVCandidateRow] {
        let rows = CSVParser.parse(csv)

        // Find the header row: first column == "Produkt".
        guard let headerIndex = rows.firstIndex(where: { fields in
            !fields.isEmpty &&
            fields[0]
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased() == "produkt"
        }) else {
            return []
        }
        let dataRows = rows.dropFirst(headerIndex + 1)

        var out: [CSVCandidateRow] = []
        var counter = 1
        for fields in dataRows {
            let designation = cell(fields, Col.produkt)
            guard !designation.isEmpty else { continue }
            guard !isFooter(designation) else { continue }

            let weightKg = ProductImporter.parseDecimal(cell(fields, Col.gewichtProStkKg))
            let (measure, unit): (String, String) = {
                guard weightKg > 0 else { return ("", "") }
                // Kilograms → grams. Round to nearest gram so a 0.045 kg
                // entry comes out as "45 g" (not "44" via float drift).
                let grams = Int((weightKg * 1000).rounded())
                return (String(grams), "g")
            }()

            let ekPerKg = parsePrice(cell(fields, Col.ekProKg))
            // Per-piece purchase price = price per kg × weight per piece.
            let purchasePrice = (ekPerKg > 0 && weightKg > 0) ? ekPerKg * weightKg : 0

            let articleNumber = String(format: "SOMA-%03d", counter)
            counter += 1

            out.append(CSVCandidateRow(
                articleNumber: articleNumber,
                designation: designation,
                ean: "",
                measure: measure,
                unit: unit,
                ingredients: "",
                allergens: "",
                productGroup: "",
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

    private static func isFooter(_ raw: String) -> Bool {
        let lower = raw.lowercased()
        return lower.contains("zwischensumme")
            || lower.contains("mehrwegpauschale")
            || lower == "gesamt"
            || lower.hasPrefix("gesamt ")
    }

    private static func parsePrice(_ raw: String) -> Double {
        let stripped = raw
            .replacingOccurrences(of: "€", with: "")
            .replacingOccurrences(of: "EUR", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return ProductImporter.parseDecimal(stripped)
    }
}
