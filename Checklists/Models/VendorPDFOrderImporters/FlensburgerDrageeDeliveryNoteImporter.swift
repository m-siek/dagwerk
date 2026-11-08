//
//  FlensburgerDrageeDeliveryNoteImporter.swift
//  Checklists
//

import Foundation
import CoreData

/// Parses a Flensburger Dragee-Fabrik (agilus) "Lieferschein" (delivery note).
/// Unlike their invoice, the delivery note carries no prices — but it prints a
/// second table with the per-item **batch (Chargennr.) and best-before
/// (Ablaufdatum)**, which is exactly what an `OrderLine` snapshots:
///
///     Nr.    Beschreibung                 Chargennr.  Ablaufdatum  Menge
///     591    VEGAN BLONDE CHOC. KRITZ     4012601     31.12.27     1,00
///     1204   ERDBEEREN-MIX VM/WE 2,5 KG   4010585     31.10.27     1,00
///
/// Each row yields the article number, designation, LOT, MHD, and delivered
/// quantity. The delivery note is frequently image-only (the tables render as
/// graphics, leaving only a footer text run), so the extractor's Vision-OCR
/// fallback supplies the text; OCR can garble a best-before year
/// (`30.11.2…`) — such a row is still imported, just without a best-before for
/// the user to fill in on review.
enum FlensburgerDrageeDeliveryNoteImporter: VendorOrderImporter {
    static let profileID = "FlensburgerDrageeLieferschein"
    static let displayName = "Flensburger Dragee-Fabrik"
    static let documentKind: OrderDocumentKind = .deliveryBill

    static func matches(text: String) -> Bool {
        text.range(of: "lieferschein", options: .caseInsensitive) != nil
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
        result.orderNumber = header("Auftrags-Nr\\.:\\s*(\\S+)", in: lines)
        result.customerNumber = header("Kunden-Nr\\.:\\s*(\\S+)", in: lines)
        result.orderDate = orderDate(in: lines)

        // Rows live in the batch table, which starts at its "Chargennr." header
        // and repeats on each page; collect from every such header until a
        // footer line. Dedupe on article+LOT since the header repeats.
        var candidates: [PDFOrderExtractor.CandidateLine] = []
        var seen = Set<String>()
        var collecting = false
        for line in lines {
            let lower = line.lowercased()
            if lower.contains("chargennr") { collecting = true; continue }
            guard collecting else { continue }
            if isStop(lower) { collecting = false; continue }
            guard let row = parseRow(line) else { continue }
            let key = "\(row.article)|\(row.lot)"
            guard seen.insert(key).inserted else { continue }

            let matched = PDFOrderExtractor.match(articleNumber: row.article, in: catalog)
            candidates.append(PDFOrderExtractor.CandidateLine(
                rawText: "\(row.article) \(row.name) \(row.lot) \(row.menge)",
                matchedProductID: matched.id,
                matchConfidence: matched.confidence,
                amount: ProductImporter.parseDecimal(row.menge),
                articleNumber: row.article,
                lotCode: row.lot,
                designation: row.name,
                bestBefore: row.bestBefore))
        }

        result.lines = candidates
        return result
    }

    // MARK: - Row

    private struct Row {
        let article: String
        let name: String
        let lot: String
        let menge: String
        let bestBefore: Date?
    }

    /// `<Nr.> <Beschreibung> <Chargennr.> <Ablaufdatum> <Menge>`. Anchored on the
    /// LOT (≥3 digits) and the trailing `n,nn` quantity, with a tolerant date in
    /// between — OCR can leave trailing garbage or truncate the year.
    private static func parseRow(_ line: String) -> Row? {
        let pattern = "^(\\S+)\\s+(.+?)\\s+([0-9]{3,})\\s+([0-9]{1,2}\\.[0-9]{1,2}\\.[0-9]{1,4})\\D*?([0-9]+,[0-9]{2})\\s*$"
        guard let g = capture(pattern, in: line), g.count >= 5 else { return nil }
        return Row(article: g[0],
                   name: g[1].trimmingCharacters(in: .whitespaces),
                   lot: g[2],
                   menge: g[4],
                   bestBefore: parseDate(g[3]))
    }

    private static func isStop(_ lower: String) -> Bool {
        ["lieferung aufgrund", "verladen", "diese lieferung",
         "empfangsbest", "hausanschrift"].contains { lower.contains($0) }
    }

    // MARK: - Header

    private static func header(_ pattern: String, in lines: [String]) -> String {
        for line in lines {
            if let value = capture(pattern, in: line)?.first, !value.isEmpty { return value }
        }
        return ""
    }

    private static func orderDate(in lines: [String]) -> Date? {
        // Capital-D "Datum:" is the delivery date; "Auftragsdatum:" (lowercase d)
        // won't match, so the order-placement date isn't picked by mistake.
        for line in lines {
            if let raw = capture("Datum:\\s*([0-9]{2}\\.[0-9]{2}\\.[0-9]{2,4})", in: line)?.first {
                return parseDate(raw)
            }
        }
        return nil
    }

    /// Parses `dd.MM.yy` / `dd.MM.yyyy`; returns nil for a malformed (e.g.
    /// OCR-truncated) date so the row keeps importing without a best-before.
    private static func parseDate(_ raw: String) -> Date? {
        let year = raw.split(separator: ".").last.map(String.init) ?? ""
        guard year.count == 2 || year.count == 4 else { return nil }
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = year.count == 4 ? "dd.MM.yyyy" : "dd.MM.yy"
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
