//
//  SevenTeaInvoiceOrderImporter.swift
//  Checklists
//

import Foundation
import CoreData

/// Parses a 7Tea (Kieler Handelskontor) invoice — a Shopify order-receipt email
/// exported as `.rtf`. `PDFOrderExtractor` flattens it via `NSAttributedString`
/// before this runs. Each item is a short block:
///
///     N°401 | Weihnachtsgold - konventionell × 12
///     Glas 130 g
///       BENUTZERDEFINIERTER RABATT (-€35,28)      ← discount, ignored
///     €126,00                                      ← before discount
///     €90,72                                       ← line total paid
///     €80,77/kg                                    ← per-kg, ignored
///
/// 7Tea documents carry **no article number usable as a catalog key** — the
/// `N°` repeats across pack variants (the same N°401 is both "Glas 130 g" and
/// "Nachfüllbeutel 250 g"). So identity is the **name + variant**, and matching
/// is by product designation (`PDFOrderExtractor.matchByDesignation`). The
/// variant line is folded into the designation so the two N°401 rows map to
/// different products.
enum SevenTeaInvoiceOrderImporter: VendorOrderImporter {
    static let profileID = "SevenTeaInvoice"
    static let displayName = "7Tea"
    static let documentKind: OrderDocumentKind = .invoice

    /// `N° <sku> | <name> × <qty>` — the `×` is U+00D7.
    private static let itemPattern = "^N°\\s*\\S+\\s*\\|\\s*(.+?)\\s*\\u00d7\\s*([0-9]+)$"
    private static let moneyPattern = "€\\s*([0-9]+(?:\\.[0-9]{3})*,[0-9]{2})"

    static func extract(text: String,
                        vendor: Vendor,
                        in context: NSManagedObjectContext) -> PDFOrderExtractor.ExtractedOrder {
        let lines = text
            .split(whereSeparator: { $0.isNewline })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }

        var result = PDFOrderExtractor.ExtractedOrder(lines: [])
        result.orderNumber = orderNumber(in: lines)
        result.orderDate = orderDate(in: lines)

        var candidates: [PDFOrderExtractor.CandidateLine] = []
        var i = 0
        while i < lines.count {
            guard let head = capture(itemPattern, in: lines[i]) else { i += 1; continue }
            let name = head[0].trimmingCharacters(in: .whitespaces)
            let qty = Double(head[1]) ?? 0

            var variant = ""
            var prices: [Double] = []
            var free = false
            var j = i + 1
            while j < lines.count,
                  capture(itemPattern, in: lines[j]) == nil,
                  !isStop(lines[j]) {
                let line = lines[j]
                if variant.isEmpty,
                   !line.contains("RABATT"),
                   !line.contains("€"),
                   line.caseInsensitiveCompare("Kostenlos") != .orderedSame {
                    variant = line
                }
                if line.caseInsensitiveCompare("Kostenlos") == .orderedSame { free = true }
                if !line.contains("RABATT"),
                   !line.contains("/kg"),
                   let m = capture(moneyPattern, in: line) {
                    prices.append(ProductImporter.parseDecimal(m[0]))
                }
                j += 1
            }

            // Prices (newest format): first = before-discount, last = paid.
            // "Kostenlos" means the line was free.
            let paidTotal = free ? 0 : (prices.last ?? 0)
            let unitPrice = qty > 0 ? paidTotal / qty : 0
            let designation = variant.isEmpty ? name : "\(name) \(variant)"
            let matched = PDFOrderExtractor.matchByDesignation(designation, in: vendor)

            candidates.append(PDFOrderExtractor.CandidateLine(
                rawText: "\(name) \(variant) × \(head[1])",
                matchedProductID: matched.id,
                matchConfidence: matched.confidence,
                amount: qty,
                unit: "Stk",
                designation: designation,
                measure: variant,
                unitPrice: unitPrice))
            i = j
        }

        result.lines = candidates
        return result
    }

    // MARK: - Header

    private static func orderNumber(in lines: [String]) -> String {
        for line in lines {
            if let n = capture("(?i)rechnung\\s*#\\s*(\\S+)", in: line)?.first, !n.isEmpty {
                return n
            }
        }
        return ""
    }

    private static func orderDate(in lines: [String]) -> Date? {
        guard let line = lines.first(where: { $0.hasPrefix("Date:") }),
              let g = capture("([0-9]{1,2})\\.\\s+([A-Za-z]+)\\s+([0-9]{4})", in: line),
              g.count >= 3 else { return nil }
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "d MMMM yyyy"
        return formatter.date(from: "\(g[0]) \(g[1]) \(g[2])")
    }

    private static func isStop(_ line: String) -> Bool {
        ["Zwischensumme", "Versand", "Gesamt", "Kundeninformationen", "Geschätzte Steuern"]
            .contains { line.hasPrefix($0) }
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
}
