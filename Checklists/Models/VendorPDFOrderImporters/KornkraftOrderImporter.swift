//
//  KornkraftOrderImporter.swift
//  Checklists
//

import Foundation
import CoreData

/// Parses a Kornkraft Naturkost order-confirmation email exported as rich
/// text (`.rtf`). `PDFOrderExtractor` flattens the HTML/RTF table via
/// `NSAttributedString` first — which puts **each table cell on its own
/// line** (cell-internal wraps too). So the columns
/// `ArtNr | Beschreibung | Einzelpreis | Gebinde | Anzahl | Preis` arrive as
/// a flat run of lines per product:
///
///     20165                          ← ArtNr (anchor)
///     Quinoa, Kornkraft Hausmarke    ← Beschreibung line 1 (the name)
///     Bolivien / EG-Bio-Verordnung   ← Beschreibung line 2 (origin/cert)
///     5,59 €                         ← Einzelpreis
///     5 kg                           ← Gebinde
///     1                              ← Anzahl (ordered quantity)
///     27,95 €                        ← Preis (line total)
///
/// A block runs from an ArtNr line to the next ArtNr (or the footer). Its
/// last four lines are always Einzelpreis / Gebinde / Anzahl / Preis; the
/// remaining lines are the Beschreibung (first line = the product name).
/// The `Nettowarenwert` / `Versandkosten` / `Gesamtpreis` footer rows and
/// the `Lieferung` / `Mitteilung` prose are skipped.
enum KornkraftOrderImporter: VendorOrderImporter {
    static let profileID = "Kornkraft"
    static let displayName = "Kornkraft Naturkost"
    static let documentKind: OrderDocumentKind = .orderConfirmation

    /// Distinguishes the mail order confirmation from the invoice PDF, which
    /// `KornkraftInvoiceImporter` claims via "Rechnung Nr." — neither phrase
    /// appears in the other document, so the two never collide.
    static func matches(text: String) -> Bool {
        let lower = text.lowercased()
        return lower.contains("bestellung vom")
            || (lower.contains("artnr") && lower.contains("gebinde"))
    }

    private static let headerLabels: Set<String> = [
        "ArtNr", "Beschreibung", "Einzelpreis", "Gebinde", "Anzahl", "Preis"
    ]
    private static let footerPrefixes = [
        "Nettowarenwert", "Versandkosten", "Gesamtpreis", "Lieferung",
        "Mitteilung", "Kontakt", "Kontrollstelle"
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
        result.customerNumber = customerNumber(in: lines)
        result.orderDate = orderDate(in: lines)

        // Table body starts after the six column-header cells.
        guard var index = lines.firstIndex(of: "ArtNr") else { return result }
        while index < lines.count, headerLabels.contains(lines[index]) { index += 1 }

        var candidates: [PDFOrderExtractor.CandidateLine] = []
        while index < lines.count {
            if isFooter(lines[index]) { break }
            guard isArticleNumber(lines[index]) else { index += 1; continue }

            let article = lines[index]
            var block: [String] = []
            var j = index + 1
            while j < lines.count, !isArticleNumber(lines[j]), !isFooter(lines[j]) {
                block.append(lines[j]); j += 1
            }
            index = j

            // Trailing four cells: Einzelpreis, Gebinde, Anzahl, Preis.
            guard block.count >= 4 else { continue }
            let einzelpreis = block[block.count - 4]
            let gebinde = block[block.count - 3]
            let anzahl = block[block.count - 2]
            let preis = block[block.count - 1]
            guard money(einzelpreis) != nil, isInteger(anzahl), money(preis) != nil else { continue }

            let designation = block.first ?? ""
            let (measure, unit) = splitPack(gebinde)
            let matched = PDFOrderExtractor.match(articleNumber: article, in: catalog)
            candidates.append(PDFOrderExtractor.CandidateLine(
                rawText: "\(article) \(designation) \(gebinde) \(anzahl)",
                matchedProductID: matched.id,
                matchConfidence: matched.confidence,
                amount: Double(anzahl) ?? 1,
                articleNumber: article,
                unit: unit,
                designation: designation,
                measure: measure,
                unitPrice: money(einzelpreis) ?? 0))
        }

        result.lines = candidates
        return result
    }

    // MARK: - Header

    private static func customerNumber(in lines: [String]) -> String {
        guard let k = lines.firstIndex(of: "Kundennummer"), k + 1 < lines.count,
              let r = lines[k + 1].range(of: "[0-9]+", options: .regularExpression) else { return "" }
        return String(lines[k + 1][r])
    }

    private static func orderDate(in lines: [String]) -> Date? {
        for line in lines where line.contains("Bestellung vom") {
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

    // MARK: - Token classifiers

    private static func isArticleNumber(_ s: String) -> Bool {
        s.range(of: "^[0-9]{5,6}$", options: .regularExpression) != nil
    }

    private static func isInteger(_ s: String) -> Bool {
        s.range(of: "^[0-9]+$", options: .regularExpression) != nil
    }

    /// A EUR amount like "5,59 €"; returns the numeric value.
    private static func money(_ s: String) -> Double? {
        guard s.contains("€"),
              let r = s.range(of: "[0-9]+,[0-9]{2}", options: .regularExpression) else { return nil }
        return Double(String(s[r]).replacingOccurrences(of: ",", with: "."))
    }

    /// Splits a Gebinde into (measure, unit) by its trailing unit word:
    /// "5 kg" → ("5","kg"); "1 x 10 l" → ("1 x 10","l");
    /// "1 x 24Rollen" → ("1 x 24","Rollen"); "8 x 0,5 kg" → ("8 x 0,5","kg").
    private static func splitPack(_ gebinde: String) -> (String, String) {
        let trimmed = gebinde.trimmingCharacters(in: .whitespaces)
        guard let r = trimmed.range(of: "[A-Za-zÄÖÜäöüß]+$", options: .regularExpression) else {
            return (trimmed, "")
        }
        return (String(trimmed[..<r.lowerBound]).trimmingCharacters(in: .whitespaces),
                String(trimmed[r]))
    }

    private static func isFooter(_ s: String) -> Bool {
        footerPrefixes.contains { s.hasPrefix($0) }
    }
}
