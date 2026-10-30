//
//  HeyhoInvoiceOrderImporter.swift
//  Checklists
//

import Foundation
import CoreData

/// Parses a HEYHO GmbH invoice PDF. The item table is
/// `Pos. Menge ArtNr Bezeichnung … MwSt% Einzelpreis Gesamtpreis`, but
/// `PDFDocument.string` reflows it: the price (`7% 112,80 112,80`) can sit on
/// the row or on its own line, and a long Bezeichnung wraps *after* the price
/// line (e.g. "Pfandeimer" / "Karton").
///
///     1 1 1505 PEANUT POWER to the PEOPLE - 10 kg
///     7% 112,80 112,80
///     Pfandeimer
///     2 1 1301-6 GOLDEN CHAICHAI - 6er Karton 7% 29,76 29,76
///
/// Each item is bounded by a `Pos Menge …` line. The ArtNr (`1505`, `1301-6`)
/// is read from the remainder and matched against the vendor catalog; the
/// designation is the row text plus any continuation lines with the price
/// stripped out. A line with no ArtNr (e.g. "klimaneutraler Händlerversand") is
/// a service/shipping row and is skipped.
enum HeyhoInvoiceOrderImporter: VendorOrderImporter {
    static let profileID = "HeyhoInvoice"
    static let displayName = "HEYHO"
    static let documentKind: OrderDocumentKind = .invoice

    private static let itemPattern = "^([0-9]+)\\s+([0-9]+)\\s+(.+)$"
    private static let articlePattern = "^([0-9]+(?:-[0-9]+)?)\\s+(.+)$"
    private static let pricePattern =
        "([0-9]+)%\\s+([0-9]+(?:\\.[0-9]{3})*,[0-9]{2})\\s+([0-9]+(?:\\.[0-9]{3})*,[0-9]{2})"

    static func extract(text: String,
                        vendor: Vendor,
                        in context: NSManagedObjectContext) -> PDFOrderExtractor.ExtractedOrder {
        let catalog = PDFOrderExtractor.catalogIndex(for: vendor)
        let lines = text
            .split(whereSeparator: { $0.isNewline })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }

        var result = PDFOrderExtractor.ExtractedOrder(lines: [])
        result.orderNumber = header("Rechnungsnummer:\\s*(\\S+)", in: lines)
        result.orderDate = orderDate(in: lines)

        let start = (lines.firstIndex { $0.contains("Einzelpreis") && $0.contains("Gesamtpreis") })
            .map { $0 + 1 } ?? 0
        let end = lines.firstIndex(where: isStop) ?? lines.count

        // Item boundaries: every "Pos Menge …" line in the table region.
        var starts: [Int] = []
        var i = start
        while i < end {
            if capture(itemPattern, in: lines[i]) != nil { starts.append(i) }
            i += 1
        }

        var candidates: [PDFOrderExtractor.CandidateLine] = []
        for (idx, s) in starts.enumerated() {
            guard let g = capture(itemPattern, in: lines[s]) else { continue }
            let amount = ProductImporter.parseDecimal(g[1])
            guard let art = capture(articlePattern, in: g[2]), !art[0].isEmpty else {
                continue  // no article number → service/shipping row
            }
            let articleNumber = art[0]
            let blockEnd = idx + 1 < starts.count ? starts[idx + 1] : end

            var designationParts: [String] = []
            var unitPrice = 0.0
            var sources = [art[1]]
            if s + 1 < blockEnd { sources += Array(lines[(s + 1)..<blockEnd]) }
            for source in sources {
                let (stripped, price) = stripPrice(from: source)
                if let price { unitPrice = price }
                if !stripped.isEmpty { designationParts.append(stripped) }
            }
            let designation = designationParts.joined(separator: " ")
            let matched = PDFOrderExtractor.match(articleNumber: articleNumber, in: catalog)

            candidates.append(PDFOrderExtractor.CandidateLine(
                rawText: "\(articleNumber) \(designation) \(g[1])",
                matchedProductID: matched.id,
                matchConfidence: matched.confidence,
                amount: amount,
                articleNumber: articleNumber,
                unit: "Stk",
                designation: designation,
                unitPrice: unitPrice))
        }

        result.lines = candidates
        return result
    }

    /// Removes the `MwSt% Einzelpreis Gesamtpreis` run from a line, returning
    /// the leftover designation text and the Einzelpreis.
    private static func stripPrice(from line: String) -> (text: String, price: Double?) {
        guard let regex = try? NSRegularExpression(pattern: pricePattern) else {
            return (line, nil)
        }
        let full = NSRange(line.startIndex..., in: line)
        guard let m = regex.firstMatch(in: line, range: full) else { return (line, nil) }
        var price: Double?
        if let r = Range(m.range(at: 2), in: line) {
            price = ProductImporter.parseDecimal(String(line[r]))
        }
        let stripped = (line as NSString).replacingCharacters(in: m.range, with: "")
            .trimmingCharacters(in: .whitespaces)
        return (stripped, price)
    }

    private static func isStop(_ line: String) -> Bool {
        line.hasPrefix("Gesamt ") || line.hasPrefix("zzgl.") || line.hasPrefix("Gesamtbetrag")
    }

    private static func header(_ pattern: String, in lines: [String]) -> String {
        for line in lines {
            if let v = capture(pattern, in: line)?.first, !v.isEmpty { return v }
        }
        return ""
    }

    private static func orderDate(in lines: [String]) -> Date? {
        for line in lines {
            if let raw = capture("([0-9]{2}\\.[0-9]{2}\\.[0-9]{4})", in: line)?.first {
                let f = DateFormatter()
                f.calendar = Calendar(identifier: .gregorian)
                f.locale = Locale(identifier: "en_US_POSIX")
                f.dateFormat = "dd.MM.yyyy"
                return f.date(from: raw)
            }
        }
        return nil
    }

    private static func capture(_ pattern: String, in text: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let m = regex.firstMatch(in: text, range: range) else { return nil }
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
