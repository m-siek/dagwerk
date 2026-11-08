//
//  FlensburgerDrageeOrderImporter.swift
//  Checklists
//

import Foundation
import CoreData

/// Parses a Flensburger Dragee-Fabrik (agilus) "Vorauszahlungsrechnung"
/// (prepayment invoice) PDF. `PDFDocument.string` linearizes the item table
/// one row per line:
///
///     Menge Artikel-Nr. Artikelbezeichnung Anzahl Einheit Einzelpreis EUR Betrag EUR
///     1 1206 HIMBEEREN DOUBLE 2,5 KG 1 KRT 72,10 72,10
///     1 B9330V 1 KRT 51,75 51,75            ← BIO rows can lose their name entirely
///
/// Per row: **Menge** is the ordered quantity (of cartons), the article number
/// is numeric or alphanumeric (`B9104V`), and the pack size (`2,5 KG`) is
/// printed inside the name. The name is split into `designation` + `measure`
/// (2,5) + `unit` (KG) + `carton` (= the pack), which seed a quick-created
/// product. `Einheit` (KRT) and the `Betrag` column are not stored.
///
/// Note: on BIO lines the vendor's `DE-ÖKO-003` sub-line breaks text
/// extraction — the pack mangles (2,5 → 2) or the whole name drops out — so
/// those rows import with a partial/empty name for the user to fix in review.
enum FlensburgerDrageeOrderImporter: VendorOrderImporter {
    static let profileID = "FlensburgerDragee"
    static let displayName = "Flensburger Dragee-Fabrik"
    static let documentKind: OrderDocumentKind = .invoice

    static func matches(text: String) -> Bool {
        text.range(of: "rechnung", options: .caseInsensitive) != nil
            && text.range(of: "lieferschein", options: .caseInsensitive) == nil
    }

    static func extract(text: String,
                        vendor: Vendor,
                        in context: NSManagedObjectContext) -> PDFOrderExtractor.ExtractedOrder {
        let catalog = PDFOrderExtractor.catalogIndex(for: vendor)
        let lines = text
            .split(whereSeparator: { $0.isNewline })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }

        var result = PDFOrderExtractor.ExtractedOrder(lines: [])
        result.orderNumber = header("Auftragsnr\\.:\\s*(\\S+)", in: lines)
        result.customerNumber = header("Kunden-Nr\\.:\\s*(\\S+)", in: lines)
        result.orderDate = orderDate(in: lines)

        // Items live after the column header, up to the totals row.
        var index = (lines.firstIndex { $0.hasPrefix("Menge") && $0.contains("Anzahl") })
            .map { $0 + 1 } ?? 0
        var candidates: [PDFOrderExtractor.CandidateLine] = []
        while index < lines.count {
            let line = lines[index]
            index += 1
            if isStop(line) { break }
            guard let row = parseRow(line) else { continue }

            var (designation, measure, unit) = splitName(row.name)
            // BIO rows can lose their name entirely in the PDF text; keep the
            // row (it has a valid quantity + price) and label it by its article
            // number so it's identifiable in the review screen.
            if designation.isEmpty { designation = row.article }
            let matched = PDFOrderExtractor.match(articleNumber: row.article, in: catalog)
            candidates.append(PDFOrderExtractor.CandidateLine(
                rawText: "\(row.article) \(row.name) \(Int(row.menge)) \(row.einheit)",
                matchedProductID: matched.id,
                matchConfidence: matched.confidence,
                amount: row.menge,
                articleNumber: row.article,
                unit: unit,
                designation: designation,
                measure: measure,
                carton: measure,
                unitPrice: row.unitPrice))
        }

        result.lines = candidates
        return result
    }

    // MARK: - Row

    private struct Row {
        let menge: Double
        let article: String
        let name: String
        let einheit: String
        let unitPrice: Double
    }

    /// `<Menge> <Artikel-Nr.> [<Bezeichnung>] <Anzahl> <Einheit> <Einzelpreis> <Betrag>`.
    /// The Bezeichnung is optional (BIO rows can drop it); the two trailing
    /// decimals are Einzelpreis and Betrag.
    private static func parseRow(_ line: String) -> Row? {
        let pattern = "^([0-9]+)\\s+(\\S+)(?:\\s+(.+?))?\\s+[0-9]+\\s+([A-Za-z\\u00c0-\\u017f.]+)\\s+([0-9]+,[0-9]{2})\\s+[0-9]+,[0-9]{2}$"
        guard let g = capture(pattern, in: line), g.count >= 5 else { return nil }
        return Row(menge: ProductImporter.parseDecimal(g[0]),
                   article: g[1],
                   name: g[2].trimmingCharacters(in: .whitespaces),
                   einheit: g[3],
                   unitPrice: ProductImporter.parseDecimal(g[4]))
    }

    /// Splits "HIMBEEREN DOUBLE 2,5 KG" → ("HIMBEEREN DOUBLE", "2,5", "KG").
    /// A trailing number without a unit ("… 2,5") yields an empty unit; a name
    /// with no trailing pack is returned unchanged with empty measure/unit.
    private static func splitName(_ name: String) -> (designation: String, measure: String, unit: String) {
        guard !name.isEmpty else { return ("", "", "") }
        let pattern = "^(.*?)\\s+([0-9]+(?:,[0-9]+)?)(?:\\s+([A-Za-z\\u00c0-\\u017f]+))?$"
        guard let g = capture(pattern, in: name), g.count >= 2 else {
            return (name, "", "")
        }
        let designation = g[0].trimmingCharacters(in: .whitespaces)
        let unit = g.count >= 3 ? g[2] : ""
        return (designation, g[1], unit)
    }

    private static func isStop(_ line: String) -> Bool {
        if line.range(of: "^[0-9]+\\s*%", options: .regularExpression) != nil { return true }
        return ["Endbetrag", "Zahlung", "MwSt", "Entgeltminderung", "MWST", "Bemessungs"]
            .contains { line.hasPrefix($0) }
    }

    // MARK: - Header

    private static func header(_ pattern: String, in lines: [String]) -> String {
        for line in lines {
            if let value = capture(pattern, in: line)?.first, !value.isEmpty { return value }
        }
        return ""
    }

    private static func orderDate(in lines: [String]) -> Date? {
        guard let line = lines.first(where: { $0.hasPrefix("Datum:") }),
              let raw = capture("Datum:\\s*([0-9]{2}\\.[0-9]{2}\\.[0-9]{2,4})", in: line)?.first
        else { return nil }
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = raw.count == 10 ? "dd.MM.yyyy" : "dd.MM.yy"
        return formatter.date(from: raw)
    }

    // MARK: - Regex

    private static func capture(_ pattern: String, in text: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let full = NSRange(text.startIndex..., in: text)
        guard let m = regex.firstMatch(in: text, range: full) else { return nil }
        var groups: [String] = []
        for i in 1..<m.numberOfRanges {
            if let r = Range(m.range(at: i), in: text) {
                groups.append(String(text[r]))
            } else {
                groups.append("")
            }
        }
        return groups
    }
}
