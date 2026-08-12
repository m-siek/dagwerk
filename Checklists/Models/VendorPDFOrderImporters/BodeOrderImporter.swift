//
//  BodeOrderImporter.swift
//  Checklists
//

import Foundation
import CoreData

/// Parses a Bode Naturkost order-confirmation email exported from Apple Mail
/// as rich text (`.rtfd`). `PDFOrderExtractor` flattens the HTML table via
/// `NSAttributedString` before this runs.
///
/// The flattened table (`Produkt-Nr. | Produktbild | Bezeichnung | Menge |
/// Preis | Summe`) yields one block per product, each anchored by a pure
/// 4–6 digit Produkt-Nr. line:
///
///     75066                 ← article number (anchor)
///     ￼                     ← product image cell (U+FFFC, dropped)
///     Aprikosen bio 1kg      ← Bezeichnung
///     Size: 1kg              ← pack size
///     1                      ← Menge
///     19,04 €                ← Preis (unit)
///     19,04 €                ← Summe (line total, ignored)
///
/// The header carries `Auftragsnummer`, `Kundennummer`, and the order date
/// (`Bestellung vom DD.MM.YYYY`). A trailing `Rabatt` discount block and the
/// footer have no article number and are skipped.
enum BodeOrderImporter: VendorOrderImporter {
    static let profileID = "Bode"
    static let displayName = "Bode Naturkost"

    private static let stopPrefixes = [
        "Rabatt", "Versandkosten:", "Gesamtkosten", "Bestellkommentar",
        "Zwischensumme", "Gewählte"
    ]

    static func extract(text: String,
                        vendor: Vendor,
                        in context: NSManagedObjectContext) -> PDFOrderExtractor.ExtractedOrder {
        let productByArticle = catalogIndex(vendor: vendor)

        // Strip the object-replacement characters Apple Mail leaves where
        // inline images sat, then keep non-empty logical lines.
        let lines = text
            .split(whereSeparator: { $0.isNewline })
            .map { $0.replacingOccurrences(of: "\u{FFFC}", with: "")
                     .trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }

        var result = PDFOrderExtractor.ExtractedOrder(lines: [])
        result.orderNumber = firstNumber(in: lines, afterPrefix: "Auftragsnummer")
        result.customerNumber = firstNumber(in: lines, afterPrefix: "Kundennummer")
        result.orderDate = orderDate(in: lines)

        // Product rows live after the "Summe" column header.
        var index = lines.firstIndex(of: "Summe").map { $0 + 1 } ?? 0
        var candidates: [PDFOrderExtractor.CandidateLine] = []
        while index < lines.count {
            let line = lines[index]
            if stopPrefixes.contains(where: { line.hasPrefix($0) }) { break }
            guard isArticleNumber(line) else { index += 1; continue }

            let article = line
            var designation: [String] = []
            var size = ""
            var amount = 0.0
            var unitPrice = 0.0
            var priceSeen = 0
            var rawParts = [line]

            var j = index + 1
            while j < lines.count, !isArticleNumber(lines[j]) {
                let token = lines[j]
                if stopPrefixes.contains(where: { token.hasPrefix($0) }) { break }
                rawParts.append(token)
                if token.hasPrefix("Size:") {
                    size = token.dropFirst("Size:".count).trimmingCharacters(in: .whitespaces)
                } else if let price = priceValue(token) {
                    if priceSeen == 0 { unitPrice = price }   // Preis; second € is Summe
                    priceSeen += 1
                } else if isInteger(token) {
                    amount = Double(token) ?? 0
                } else {
                    designation.append(token)
                }
                j += 1
            }
            index = j

            let (measure, unit) = splitPack(size)
            let key = article.lowercased()
            let matchedID = productByArticle[key]
            candidates.append(PDFOrderExtractor.CandidateLine(
                rawText: rawParts.joined(separator: "\n"),
                matchedProductID: matchedID,
                matchConfidence: matchedID != nil ? .articleNumber : .none,
                amount: amount > 0 ? amount : 1,
                articleNumber: article,
                unit: unit,
                designation: designation.joined(separator: " "),
                measure: measure,
                unitPrice: unitPrice))
        }

        result.lines = candidates
        return result
    }

    // MARK: - Header

    private static func firstNumber(in lines: [String], afterPrefix prefix: String) -> String {
        for line in lines where line.hasPrefix(prefix) {
            if let r = line.range(of: "[0-9]+", options: .regularExpression) {
                return String(line[r])
            }
        }
        return ""
    }

    private static func orderDate(in lines: [String]) -> Date? {
        for line in lines {
            guard let r = line.range(of: "[0-9]{2}\\.[0-9]{2}\\.[0-9]{4}",
                                     options: .regularExpression) else { continue }
            let formatter = DateFormatter()
            formatter.calendar = Calendar(identifier: .gregorian)
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "dd.MM.yyyy"
            if let date = formatter.date(from: String(line[r])) { return date }
        }
        return nil
    }

    // MARK: - Token classifiers

    private static func isArticleNumber(_ s: String) -> Bool {
        s.range(of: "^[0-9]{4,6}$", options: .regularExpression) != nil
    }

    private static func isInteger(_ s: String) -> Bool {
        s.range(of: "^[0-9]+$", options: .regularExpression) != nil
    }

    /// The unit price / line total ("19,04 €"). Handles the negative Rabatt
    /// amounts defensively even though that block is skipped upstream.
    private static func priceValue(_ s: String) -> Double? {
        guard s.contains("€"),
              let r = s.range(of: "-?[0-9]+,[0-9]{2}", options: .regularExpression) else { return nil }
        return Double(String(s[r]).replacingOccurrences(of: ",", with: "."))
    }

    /// Splits a Bode pack string into (measure, unit): "1kg" → ("1","kg"),
    /// "6x400g" → ("6x400","g"), "5L" → ("5","L"), "12.50kg" → ("12.50","kg").
    private static func splitPack(_ size: String) -> (String, String) {
        let trimmed = size.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return ("", "") }
        guard let r = trimmed.range(of: "[A-Za-zµ]+$", options: .regularExpression) else {
            return (trimmed, "")
        }
        return (String(trimmed[..<r.lowerBound]), String(trimmed[r]))
    }

    // MARK: - Vendor catalog

    private static func catalogIndex(vendor: Vendor) -> [String: NSManagedObjectID] {
        guard let products = vendor.products as? Set<Product> else { return [:] }
        var map: [String: NSManagedObjectID] = [:]
        for product in products {
            let key = (product.articleNumber ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            if !key.isEmpty { map[key] = product.objectID }
        }
        return map
    }
}
