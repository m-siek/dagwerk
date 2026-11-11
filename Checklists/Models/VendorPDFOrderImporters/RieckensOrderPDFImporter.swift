//
//  RieckensOrderPDFImporter.swift
//  Checklists
//

import Foundation
import CoreData

/// Parses a rieckens landmilch "Lieferschein" (delivery note) PDF, which
/// doubles as the order confirmation. `PDFDocument.string` linearizes it
/// cleanly, one row per line:
///
///     Pos. Artikelnr. Bezeichnung Chargennr. Menge   ← column header
///     1 10601 Pfandflasche 1 l Vollmilch 2
///     6 30039 Pfandbecher 500 g Holunder-             ← wrapped description…
///     Zitronenjoghurt
///     1                                               ← …with Menge on its own line
///
/// Each row is anchored by `<Pos> <5-digit Artikelnr>`; the trailing integer
/// is the Menge, everything between is the Bezeichnung. Wrapped rows spill
/// onto following lines (the Menge may land on its own line). The Chargennr.
/// column is empty on these notes. Deposit/return items (`→`/`←`, article
/// 99xxx) and zero quantities are kept verbatim — the review screen lets the
/// user drop them (zero-Menge lines are skipped at commit anyway).
enum RieckensOrderPDFImporter: VendorOrderImporter {
    static let profileID = "Rieckens"
    static let displayName = "Rieckens Landmilch"
    static let documentKind: OrderDocumentKind = .deliveryBill

    /// Distinguishes the Lieferschein from the standing-order confirmation mail
    /// (`RieckensOrderConfirmationImporter`), so either routes to the right
    /// parser regardless of which Rieckens profile the vendor is set to.
    static func matches(text: String) -> Bool {
        let lower = text.lowercased()
        return lower.contains("lieferschein")
            || (lower.contains("pos.") && lower.contains("menge"))
    }

    private static let footerPrefixes = [
        "Alle Artikel", "Die gelieferte", "landmilch GmbH", "Sie möchten",
        "Spendenkonto", "Eichhof", "Telefon", "Seite:", "service@",
        "GLS Bank", "Geschäftsführende", "Zertifiziert", "Steuernummer",
        "BIC:", "Handelsregister", "Dieses Dokument"
    ]

    static func extract(text: String,
                        vendor: Vendor,
                        in context: NSManagedObjectContext) -> PDFOrderExtractor.ExtractedOrder {
        let catalog = PDFOrderExtractor.catalogIndex(for: vendor)
        let lines = text
            .split(whereSeparator: { $0.isNewline })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }

        var result = PDFOrderExtractor.ExtractedOrder(lines: [])
        result.orderNumber = headerNumber(in: lines, prefix: "Bestellnr")
        result.customerNumber = headerNumber(in: lines, prefix: "Kundennr")
        result.orderDate = headerDate(in: lines)

        // Table rows live after the "Pos. … Menge" column header.
        var index = lines.firstIndex { $0.hasPrefix("Pos.") && $0.contains("Menge") }
            .map { $0 + 1 } ?? 0
        var candidates: [PDFOrderExtractor.CandidateLine] = []

        while index < lines.count {
            if isFooter(lines[index]) { break }
            guard let anchor = anchor(lines[index]) else { index += 1; continue }

            // Collect the row's fragments up to the next anchor / footer.
            var fragments = anchor.rest.isEmpty ? [] : [anchor.rest]
            var j = index + 1
            while j < lines.count, self.anchor(lines[j]) == nil, !isFooter(lines[j]) {
                fragments.append(lines[j]); j += 1
            }
            index = j

            // Join, re-attaching words split across a hyphenated line break.
            var joined = ""
            for fragment in fragments {
                if joined.isEmpty { joined = fragment }
                else if joined.hasSuffix("-") { joined += fragment }
                else { joined += " " + fragment }
            }

            // Trailing integer is the Menge; the rest is the Bezeichnung.
            var tokens = joined.split(separator: " ").map(String.init)
            var amount = 0.0
            if let last = tokens.last, isInteger(last) {
                amount = Double(last) ?? 0
                tokens.removeLast()
            }
            let designation = tokens.joined(separator: " ").trimmingCharacters(in: .whitespaces)

            let matched = PDFOrderExtractor.match(articleNumber: anchor.article, in: catalog)
            candidates.append(PDFOrderExtractor.CandidateLine(
                rawText: "\(anchor.pos) \(anchor.article) \(designation) \(Int(amount))",
                matchedProductID: matched.id,
                matchConfidence: matched.confidence,
                amount: amount,
                articleNumber: anchor.article,
                designation: designation))
        }

        result.lines = candidates
        return result
    }

    // MARK: - Row anchor

    /// A row start: `<1-2 digit Pos> <5-digit Artikelnr> [rest]`.
    private static func anchor(_ line: String) -> (pos: String, article: String, rest: String)? {
        let parts = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true).map(String.init)
        guard parts.count >= 2,
              parts[0].range(of: "^[0-9]{1,2}$", options: .regularExpression) != nil,
              parts[1].range(of: "^[0-9]{5}$", options: .regularExpression) != nil else { return nil }
        return (parts[0], parts[1], parts.count >= 3 ? parts[2] : "")
    }

    private static func isFooter(_ line: String) -> Bool {
        footerPrefixes.contains { line.hasPrefix($0) }
    }

    private static func isInteger(_ s: String) -> Bool {
        s.range(of: "^[0-9]+$", options: .regularExpression) != nil
    }

    // MARK: - Header

    private static func headerNumber(in lines: [String], prefix: String) -> String {
        for line in lines where line.contains(prefix) {
            if let r = line.range(of: prefix + "[^0-9]*[0-9]+", options: .regularExpression),
               let n = line[r].range(of: "[0-9]+", options: .regularExpression) {
                return String(line[r][n])
            }
        }
        return ""
    }

    private static func headerDate(in lines: [String]) -> Date? {
        for line in lines where line.contains("Datum") {
            guard let r = line.range(of: "[0-9]{2}\\.[0-9]{2}\\.[0-9]{4}",
                                     options: .regularExpression) else { continue }
            let formatter = DateFormatter()
            formatter.calendar = Calendar(identifier: .gregorian)
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "dd.MM.yyyy"
            return formatter.date(from: String(line[r]))
        }
        return nil
    }
}
