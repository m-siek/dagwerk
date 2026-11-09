//
//  AllerLiebeInvoiceOrderImporter.swift
//  Checklists
//

import Foundation
import CoreData

/// Parses an AllerLiebe GmbH invoice PDF. The item table is
/// `Pos. Art-Nr. Artikel-Bezeichnung + Mge. Einh. St. E-Preis Ges.-Preis`, and
/// `PDFDocument.string` reflows it heavily:
///
///     2. AP00048 Tomaten gestückelt 420g für Unverpackt
///     3 6er Kasten 7% 12,00 36,00
///     e.V.
///     P90007 Pfand Circujar Glas 440ml 18 Stk 7% 0,25 4,50
///     4. 10002 ALLERLIEBE BIOLAND Kräuter-
///     2 Kasten 7% 26,40 52,80
///     Walnuss-Pesto 175g
///
/// Each real order line starts with a position number (`2.`, `4.`, …). The rows
/// *without* one are the packaging deposits (Pfand), which this skips. A line's
/// `Mge. Einh. St. E-Preis Ges.-Preis` tail lands either inline on the position
/// line or on its own line (and, across a page break, on the line *above* the
/// position it belongs to — handled as a carried-forward price). The designation
/// wraps onto following lines, hyphenated ("Kräuter-" + "Walnuss-Pesto 175g" →
/// "Kräuter-Walnuss-Pesto 175g"); those fragments precede the deposit rows, so
/// collection for a line stops at its first Pfand row.
enum AllerLiebeInvoiceOrderImporter: VendorOrderImporter {
    static let profileID = "AllerLiebeInvoice"
    static let displayName = "AllerLiebe"
    static let documentKind: OrderDocumentKind = .invoice

    static func matches(text: String) -> Bool {
        text.range(of: "allerliebe", options: .caseInsensitive) != nil
            && text.range(of: "rechnung", options: .caseInsensitive) != nil
    }

    // Position row: "<n>. <article-with-a-digit> <rest>".
    private static let positionPattern = "^([0-9]+)\\.\\s+([A-Z0-9]*[0-9][A-Z0-9]*)\\s+(.+)$"
    // Menge / Einheit / MwSt% / E-Preis / Ges-Preis tail, anchored to line end so
    // it can be sliced off a longer (inline) designation line.
    private static let priceTailPattern =
        "([0-9]+)\\s+(.+?)\\s+[0-9]+%\\s+([0-9.]*,[0-9]{2})\\s+[0-9.]*,[0-9]{2}\\s*$"
    // Quantity / unit tail with no price (e.g. "Europalette 1 Stk").
    private static let qtyUnitTailPattern =
        "([0-9]+)\\s+(Stk|Stück|Kasten|Karton|Palette)\\s*$"

    static func extract(text: String,
                        vendor: Vendor,
                        in context: NSManagedObjectContext) -> PDFOrderExtractor.ExtractedOrder {
        let catalog = PDFOrderExtractor.catalogIndex(for: vendor)
        let lines = text
            .split(whereSeparator: { $0.isNewline })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }

        var result = PDFOrderExtractor.ExtractedOrder(lines: [])
        result.orderNumber = header("Rechnung.{0,4}Nr\\.\\s*([A-Z0-9]+)", in: lines)
        result.orderDate = orderDate(in: lines)
        result.lines = reconstruct(lines: lines, catalog: catalog)
        return result
    }

    // MARK: - Row reconstruction

    private struct Item {
        var article: String
        var designationParts: [String] = []
        var amount: Double = 1
        var unit: String = ""
        var unitPrice: Double = 0
        var hasPrice = false
        var closed = false
    }

    private static func reconstruct(lines: [String],
                                    catalog: PDFOrderExtractor.CatalogIndex) -> [PDFOrderExtractor.CandidateLine] {
        var items: [Item] = []
        var pendingPrice: (amount: Double, unit: String, price: Double)?

        for line in lines {
            if let g = capture(positionPattern, in: line) {
                var item = Item(article: g[1])
                let (desig, price) = splitPriceTail(g[2])
                if !desig.isEmpty { item.designationParts.append(desig) }
                if let price {
                    item.amount = price.amount; item.unit = price.unit
                    item.unitPrice = price.price; item.hasPrice = true
                } else if let pend = pendingPrice {
                    item.amount = pend.amount; item.unit = pend.unit
                    item.unitPrice = pend.price; item.hasPrice = true
                    pendingPrice = nil
                }
                items.append(item)
                continue
            }

            guard !items.isEmpty else { continue }   // skip the invoice preamble

            if isPfand(line) { items[items.count - 1].closed = true; continue }
            if isStop(line) { items[items.count - 1].closed = true; continue }

            if let price = parsePriceLine(line) {
                if var last = items.last, !last.closed, !last.hasPrice {
                    last.amount = price.amount; last.unit = price.unit
                    last.unitPrice = price.price; last.hasPrice = true
                    items[items.count - 1] = last
                } else {
                    pendingPrice = price   // carried forward to the next position
                }
                continue
            }

            if !items[items.count - 1].closed {
                items[items.count - 1].designationParts.append(line)
            }
        }

        return items.map { item in
            let designation = joinDesignation(item.designationParts)
            let matched = PDFOrderExtractor.match(articleNumber: item.article, in: catalog)
            return PDFOrderExtractor.CandidateLine(
                rawText: "\(item.article) \(designation) \(formatted(item.amount))",
                matchedProductID: matched.id,
                matchConfidence: matched.confidence,
                amount: item.amount,
                articleNumber: item.article,
                unit: item.unit,
                designation: designation,
                unitPrice: item.unitPrice)
        }
    }

    /// Rejoins wrapped designation fragments. A fragment ending in a hyphen is a
    /// mid-word break ("Kräuter-" + "Walnuss…" → "Kräuter-Walnuss…"); otherwise
    /// fragments join with a space.
    private static func joinDesignation(_ parts: [String]) -> String {
        var result = ""
        for raw in parts {
            let part = raw.trimmingCharacters(in: .whitespaces)
            guard !part.isEmpty else { continue }
            if result.isEmpty { result = part }
            else if result.hasSuffix("-") { result += part }
            else { result += " " + part }
        }
        return result
    }

    /// Splits a `Mge. Einh. St. E-Preis Ges-Preis` tail off the end of `text`,
    /// returning the leading designation and the parsed quantity/unit/E-Preis.
    /// Falls back to a price-less `Mge. Einh.` tail. Nil price when neither fits.
    private static func splitPriceTail(_ text: String)
        -> (designation: String, price: (amount: Double, unit: String, price: Double)?) {
        if let (range, g) = match(priceTailPattern, in: text) {
            let designation = String(text[..<range.lowerBound])
                .trimmingCharacters(in: .whitespaces)
            return (designation, (ProductImporter.parseDecimal(g[0]),
                                  g[1].trimmingCharacters(in: .whitespaces),
                                  ProductImporter.parseDecimal(g[2])))
        }
        if let (range, g) = match(qtyUnitTailPattern, in: text) {
            let designation = String(text[..<range.lowerBound])
                .trimmingCharacters(in: .whitespaces)
            return (designation, (ProductImporter.parseDecimal(g[0]), g[1], 0))
        }
        return (text, nil)
    }

    /// A standalone price line (`3 6er Kasten 7% 12,00 36,00`).
    private static func parsePriceLine(_ line: String)
        -> (amount: Double, unit: String, price: Double)? {
        guard let g = capture("^" + priceTailPattern, in: line) else { return nil }
        return (ProductImporter.parseDecimal(g[0]),
                g[1].trimmingCharacters(in: .whitespaces),
                ProductImporter.parseDecimal(g[2]))
    }

    private static func isPfand(_ line: String) -> Bool {
        line.range(of: "Pfand", options: .caseInsensitive) != nil
    }

    private static func isStop(_ line: String) -> Bool {
        let lower = line.lowercased()
        return ["gesamt", "übertrag", "rechnungsbetrag", "pos. art", "de-öko",
                "allerliebe gmbh", "am moorberg", "geschäftsführer",
                "bleiben bis", "bitte zahlen", "vielen dank", "der neue bio"]
            .contains { lower.contains($0) }
    }

    private static func formatted(_ amount: Double) -> String {
        amount == amount.rounded() ? String(Int(amount)) : String(amount)
    }

    // MARK: - Header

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

    // MARK: - Regex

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

    /// First match plus its range in `text` and captured groups.
    private static func match(_ pattern: String, in text: String)
        -> (range: Range<String.Index>, groups: [String])? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let full = NSRange(text.startIndex..., in: text)
        guard let m = regex.firstMatch(in: text, range: full),
              let whole = Range(m.range, in: text) else { return nil }
        var groups: [String] = []
        for i in 1..<m.numberOfRanges {
            if let r = Range(m.range(at: i), in: text) {
                groups.append(String(text[r]))
            } else {
                groups.append("")
            }
        }
        return (whole, groups)
    }
}
