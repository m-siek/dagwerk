//
//  SomaTofuOrderImporter.swift
//  Checklists
//

import Foundation
import CoreData

/// Parses a Soma Tofu order spreadsheet (`.xlsx`). `PDFOrderExtractor` reads the
/// first sheet via `XLSXReader` and hands it over as tab-separated rows. The
/// template is a product list with the ordered quantity in the "Stück
/// Bestellungen" column (the one filled in); rows with 0 aren't ordered.
///
///     Produkt  Gewicht pro Stk.  …  Stück Bestellungen …  …  EK pro Kg  EK Summe
///     Natur    0.25              …  4                     …  8.4        8.4
///     …
///     Zwischensumme …
///
/// Soma documents carry no article number, so matching is by product name
/// (`PDFOrderExtractor.matchByDesignation`). Numbers are raw xlsx values
/// (dot-decimal), so parsed with `Double`, not the German-comma `parseDecimal`.
enum SomaTofuOrderImporter: VendorOrderImporter {
    static let profileID = "SomaTofu"
    static let displayName = "Soma Tofu"
    static let documentKind: OrderDocumentKind = .orderConfirmation

    static func extract(text: String,
                        vendor: Vendor,
                        in context: NSManagedObjectContext) -> PDFOrderExtractor.ExtractedOrder {
        let rows = text
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.components(separatedBy: "\t") }

        var result = PDFOrderExtractor.ExtractedOrder(lines: [])
        result.orderDate = orderDate(in: rows)

        guard let headerIdx = rows.firstIndex(where: {
            ($0.first?.trimmingCharacters(in: .whitespaces)) == "Produkt"
        }) else { return result }

        let header = rows[headerIdx]
        func column(matching needles: [String], default fallback: Int) -> Int {
            header.firstIndex { cell in
                let l = cell.lowercased()
                return needles.allSatisfy { l.contains($0) }
            } ?? fallback
        }
        let nameCol = 0
        let qtyCol = column(matching: ["stück"], default: 3)
        let sumCol = column(matching: ["summe"], default: 7)

        var candidates: [PDFOrderExtractor.CandidateLine] = []
        for r in rows[(headerIdx + 1)...] {
            let name = cell(r, nameCol).trimmingCharacters(in: .whitespaces)
            if name.isEmpty { continue }
            if name.hasPrefix("Zwischensumme") || name.hasPrefix("Gesamt") { break }

            let qty = Double(cell(r, qtyCol).trimmingCharacters(in: .whitespaces)) ?? 0
            guard qty > 0 else { continue }

            let sum = Double(cell(r, sumCol).trimmingCharacters(in: .whitespaces)) ?? 0
            let unitPrice = qty > 0 ? sum / qty : 0
            let matched = PDFOrderExtractor.matchByDesignation(name, in: vendor)

            candidates.append(PDFOrderExtractor.CandidateLine(
                rawText: "\(name) × \(Int(qty))",
                matchedProductID: matched.id,
                matchConfidence: matched.confidence,
                amount: qty,
                unit: "Stk",
                designation: name,
                unitPrice: unitPrice))
        }

        result.lines = candidates
        return result
    }

    private static func cell(_ row: [String], _ index: Int) -> String {
        index >= 0 && index < row.count ? row[index] : ""
    }

    /// Reads the "Datum" row's serial value (Excel 1900 date system) into a Date.
    private static func orderDate(in rows: [[String]]) -> Date? {
        guard let row = rows.first(where: {
            ($0.first?.trimmingCharacters(in: .whitespaces)) == "Datum"
        }), row.count > 1, let serial = Double(row[1].trimmingCharacters(in: .whitespaces)) else {
            return nil
        }
        // Excel serial 25569 == 1970-01-01 (1900 system incl. the 1900 leap bug).
        return Date(timeIntervalSince1970: (serial - 25569) * 86400)
    }
}
