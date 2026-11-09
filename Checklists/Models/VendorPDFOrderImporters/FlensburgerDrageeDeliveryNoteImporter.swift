//
//  FlensburgerDrageeDeliveryNoteImporter.swift
//  Checklists
//

import Foundation
import CoreData

/// Parses a Flensburger Dragee-Fabrik (agilus) "Lieferschein" (delivery note).
/// Unlike their invoice, the delivery note carries no prices — but it prints a
/// batch table with the per-item article number, LOT (Chargennr.) and
/// best-before (Ablaufdatum), which is exactly what an `OrderLine` snapshots:
///
///     Nr.    Beschreibung                 Chargennr.  Ablaufdatum  Menge
///     591    VEGAN BLONDE CHOC. KRITZ     4012601     31.12.27     1,00
///
/// These notes are image-only (the tables render as graphics), so the text comes
/// from Vision OCR — see `prefersRenderedText`. OCR doesn't keep a table row on
/// one line: a row's LOT / date / quantity routinely lands on the line above or
/// below its article number. So rather than match a whole row with one regex,
/// this classifies each line's tokens by *type* (article number, LOT, date,
/// quantity, name) and reassembles rows, pulling an orphaned LOT/date/name line
/// into the adjacent row that's missing it. Article number, LOT and best-before
/// come out reliably; the quantity column is the jittery one, so the review
/// screen lets the user fix amounts before import.
enum FlensburgerDrageeDeliveryNoteImporter: VendorOrderImporter {
    static let profileID = "FlensburgerDrageeLieferschein"
    static let displayName = "Flensburger Dragee-Fabrik"
    static let documentKind: OrderDocumentKind = .deliveryBill
    static let prefersRenderedText = true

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
        result.lines = reconstruct(lines: lines, catalog: catalog)
        return result
    }

    // MARK: - Row reconstruction

    private struct Fields {
        var article: String?
        var name: String = ""
        var lot: String?
        var sawDate = false
        var bestBefore: Date?
        var menge: String?
    }

    private static func reconstruct(lines: [String],
                                    catalog: PDFOrderExtractor.CatalogIndex) -> [PDFOrderExtractor.CandidateLine] {
        var rows: [Fields] = []
        var pendingForward: Fields?
        var collecting = false
        var seenArticles = Set<String>()

        for line in lines {
            let lower = line.lowercased()
            if lower.contains("chargennr") { collecting = true; continue }
            guard collecting else { continue }
            if isStop(lower) { collecting = false; continue }

            let f = classify(line)

            if let article = f.article {
                guard seenArticles.insert(article).inserted else { continue }
                var row = f
                if let p = pendingForward {
                    fill(&row, from: p)
                    pendingForward = nil
                }
                rows.append(row)
            } else if rows.isEmpty == false, fillLast(&rows, from: f) {
                // merged backward into the current row
            } else if f.lot != nil || !f.name.isEmpty || f.sawDate || f.menge != nil {
                pendingForward = f
            }
        }

        return rows.compactMap { row in
            guard row.lot != nil || !row.name.isEmpty, let article = row.article else { return nil }
            let matched = PDFOrderExtractor.match(articleNumber: article, in: catalog)
            let amount = row.menge.map(ProductImporter.parseDecimal) ?? 1
            // Drop the pack size printed in the name ("PUNSCH KRITZ 2,5 KG" →
            // "PUNSCH KRITZ") so a product created from the line gets a clean
            // designation; the quantity is the Menge column.
            let designation = FlensburgerScanRule.strippedDesignation(row.name)
            return PDFOrderExtractor.CandidateLine(
                rawText: "\(article) \(row.name) \(row.lot ?? "")",
                matchedProductID: matched.id,
                matchConfidence: matched.confidence,
                amount: amount > 0 ? amount : 1,
                articleNumber: article,
                lotCode: row.lot ?? "",
                designation: designation,
                bestBefore: row.bestBefore)
        }
    }

    /// Fills a row's empty fields from an orphan line's fields.
    private static func fill(_ row: inout Fields, from f: Fields) {
        if row.lot == nil { row.lot = f.lot }
        if !row.sawDate, f.sawDate { row.sawDate = true; row.bestBefore = f.bestBefore }
        if row.menge == nil { row.menge = f.menge }
        if row.name.isEmpty { row.name = f.name }
    }

    /// Merges an orphan line backward into the last row, where that row is
    /// missing the field. Returns true if anything was filled.
    private static func fillLast(_ rows: inout [Fields], from f: Fields) -> Bool {
        guard var row = rows.last else { return false }
        var filled = false
        if row.lot == nil, let lot = f.lot { row.lot = lot; filled = true }
        if !row.sawDate, f.sawDate { row.sawDate = true; row.bestBefore = f.bestBefore; filled = true }
        if row.name.isEmpty, !f.name.isEmpty { row.name = f.name; filled = true }
        if row.menge == nil, let m = f.menge { row.menge = m; filled = true }
        if filled { rows[rows.count - 1] = row }
        return filled
    }

    /// Classifies a line's whitespace-separated tokens by type. The leading
    /// token is the article number when it looks like one; a 6–8 digit run is the
    /// LOT; a `dd.mm.yy(yy)` token is the best-before (kept as "seen" even when
    /// OCR garbles the year, so it isn't mistaken for the name); `n,nn` is the
    /// quantity; everything else is the name.
    private static func classify(_ line: String) -> Fields {
        var f = Fields()
        var nameTokens: [String] = []
        for (i, token) in line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init).enumerated() {
            if i == 0, f.article == nil, matchesWhole("(?:[0-9]{2,4}|[A-Z][0-9]{3,}[A-Z]?)", token) {
                f.article = token
            } else if f.lot == nil, matchesWhole("[0-9]{6,8}", token) {
                f.lot = token
            } else if !f.sawDate, token.range(of: "^[0-9]{1,2}\\.[0-9]{1,2}\\.[0-9]{1,4}", options: .regularExpression) != nil {
                f.sawDate = true
                f.bestBefore = parseDate(token)
            } else if f.menge == nil, matchesWhole("[0-9]+,[0-9]{2}", token) {
                f.menge = token
            } else {
                nameTokens.append(token)
            }
        }
        f.name = nameTokens.joined(separator: " ").trimmingCharacters(in: .whitespaces)
        return f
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

    /// Parses `dd.MM.yy` / `dd.MM.yyyy` from the start of a token; returns nil for
    /// a malformed (e.g. OCR-truncated) date so the row imports without a
    /// best-before.
    private static func parseDate(_ raw: String) -> Date? {
        guard let m = raw.range(of: "^[0-9]{1,2}\\.[0-9]{1,2}\\.(?:[0-9]{2}|[0-9]{4})",
                                options: .regularExpression) else { return nil }
        let clean = String(raw[m])
        let year = clean.split(separator: ".").last.map(String.init) ?? ""
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = year.count == 4 ? "dd.MM.yyyy" : "dd.MM.yy"
        return formatter.date(from: clean)
    }

    // MARK: - Regex

    private static func matchesWhole(_ pattern: String, _ text: String) -> Bool {
        text.range(of: "^(?:\(pattern))$", options: .regularExpression) != nil
    }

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
