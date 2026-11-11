//
//  RieckensOrderConfirmationImporter.swift
//  Checklists
//

import Foundation
import CoreData

/// Parses a rieckens landmilch standing-order confirmation ("Änderung
/// Dauerbestellung") — the mail rieckens sends back when the order changes,
/// which is effectively the order for the next delivery. Importing it before
/// the goods arrive seeds the checklist so it can be processed the moment the
/// delivery is in the shop.
///
/// The mail is saved as `.rtf`; `PDFOrderExtractor` flattens it to plain text.
/// Each item is one line of the form
///
///     5 × Pfandflasche 1 l Vollmilch (10601)
///
/// i.e. `<Menge> × <Bezeichnung> (<5-stellige Artikelnr.>)`. Apple Mail joins
/// the quantity, the `×` and the description with non-breaking spaces, so the
/// text is normalised first. "Pfand…" here is the returnable packaging type,
/// not a deposit-only line — every item row is a real product. The only date
/// in the mail is the next-delivery date ("Nächste Bestellung"), captured as
/// the order date.
enum RieckensOrderConfirmationImporter: VendorOrderImporter {
    static let profileID = "RieckensOrderConfirmation"
    static let displayName = "Rieckens Landmilch"
    static let documentKind: OrderDocumentKind = .orderConfirmation

    static func matches(text: String) -> Bool {
        let lower = text.lowercased()
        return lower.contains("dauerbestellung")
            || lower.contains("folgende waren haben sie bestellt")
    }

    static func extract(text: String,
                        vendor: Vendor,
                        in context: NSManagedObjectContext) -> PDFOrderExtractor.ExtractedOrder {
        let catalog = PDFOrderExtractor.catalogIndex(for: vendor)
        let lines = text
            .replacingOccurrences(of: "\u{00A0}", with: " ")
            .split(whereSeparator: { $0.isNewline })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }

        var result = PDFOrderExtractor.ExtractedOrder(lines: [])
        result.orderDate = firstDate(in: lines)

        var candidates: [PDFOrderExtractor.CandidateLine] = []
        for line in lines {
            guard let item = item(line) else { continue }
            let matched = PDFOrderExtractor.match(articleNumber: item.article, in: catalog)
            candidates.append(PDFOrderExtractor.CandidateLine(
                rawText: "\(Int(item.amount)) × \(item.designation) (\(item.article))",
                matchedProductID: matched.id,
                matchConfidence: matched.confidence,
                amount: item.amount,
                articleNumber: item.article,
                designation: item.designation))
        }

        result.lines = candidates
        return result
    }

    // MARK: - Item line

    /// `<Menge> × <Bezeichnung> (<5-stellige Artikelnr.>)`.
    private static func item(_ line: String) -> (amount: Double, designation: String, article: String)? {
        let pattern = "^([0-9]+)\\s*[\u{00D7}xX]\\s*(.+?)\\s*\\(([0-9]{5})\\)\\s*$"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(line.startIndex..., in: line)
        guard let m = regex.firstMatch(in: line, range: range),
              let qtyR = Range(m.range(at: 1), in: line),
              let desigR = Range(m.range(at: 2), in: line),
              let artR = Range(m.range(at: 3), in: line) else { return nil }
        let amount = Double(line[qtyR]) ?? 0
        let designation = String(line[desigR]).trimmingCharacters(in: .whitespaces)
        return (amount, designation, String(line[artR]))
    }

    private static func firstDate(in lines: [String]) -> Date? {
        for line in lines {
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
