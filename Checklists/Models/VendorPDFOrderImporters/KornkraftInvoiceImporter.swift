//
//  KornkraftInvoiceImporter.swift
//  Checklists
//

import Foundation
import CoreData

/// Parses a Kornkraft Naturkost **invoice** PDF. Unlike the order
/// confirmation — a mail table flattened one cell per line, see
/// `KornkraftOrderImporter` — the invoice has a clean embedded text layer
/// that keeps each item on one line:
///
///     Artikel Menge VPE Bezeichnung BvH HK Kl IK Ld eVK(€) Einzel(€) Gesamt(€)
///     36150 3 6 x 420 g Tomaten Passata im Pfandglas UNV C% DE 2,89 1,88 33,84
///     29910 1 20 kg Schoko Cornflakes, lose *LN* C% DE 9,69 193,80
///
/// `eVK` (the retail price) is printed only for some rows, so the money
/// columns are read from the right: the last is always `Gesamt`, the one
/// before it `Einzel` — which holds for both the two- and three-column form.
/// Between the pack size and the prices sits a run of short upper-case
/// classification codes (`UNV`, `C%`, `*LN*`, `EG`, `WP`, …) ending in the
/// `Ld` country of origin; those are stripped off the description and the
/// trailing two-letter code is kept as `originCountry`.
///
/// Three kinds of row are deliberately **not** imported:
///   * `Kraftstoff-Pauschale` and other freight/service rows — not goods.
///   * the `Nicht lieferbare Artikel` block — ordered but not delivered, so
///     it must never reach a checklist.
///   * the `Pfandlieferungen` block (crates, roll containers) — packaging
///     deposits, matching how `AllerLiebeInvoiceOrderImporter` treats Pfand.
///
/// An invoice may cover several sub-orders, so an `Auftrag … geliefert am`
/// line re-opens importing after a skipped block.
enum KornkraftInvoiceImporter: VendorOrderImporter {
    static let profileID = "KornkraftInvoice"
    static let displayName = "Kornkraft Naturkost"
    static let documentKind: OrderDocumentKind = .invoice

    private static let moneyPattern = "[0-9]{1,3}(?:\\.[0-9]{3})*,[0-9]{2}"
    private static let serviceKeywords = ["pauschale", "fracht", "versand"]

    static func matches(text: String) -> Bool {
        let lower = text.lowercased()
        return lower.contains("rechnung nr.") && lower.contains("kunden nr.")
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
        result.orderNumber = capture("Rechnung\\s*Nr\\.\\s*([A-Z0-9]+)", in: lines)
        result.customerNumber = capture("Kunden\\s*Nr\\.\\s*([0-9]+)", in: lines)
        result.orderDate = date(capture("Rechnung\\s+([0-9]{2}\\.[0-9]{2}\\.[0-9]{4})", in: lines))

        // Start below the column header, so the five-digit postal code in the
        // address block above it can never be read as an article number.
        guard let header = lines.firstIndex(where: {
            $0.hasPrefix("Artikel") && $0.contains("Menge") && $0.contains("Bezeichnung")
        }) else { return result }

        var candidates: [PDFOrderExtractor.CandidateLine] = []
        var skipping = false
        var index = header + 1
        while index < lines.count {
            let line = lines[index]
            if line.range(of: "^Auftrag\\s+[0-9]+\\s+geliefert am",
                          options: .regularExpression) != nil {
                skipping = false
                index += 1
                continue
            }
            if line.hasPrefix("Nicht lieferbare") || line.hasPrefix("Pfandlieferungen") {
                skipping = true
                index += 1
                continue
            }
            guard articleNumber(of: line) != nil else { index += 1; continue }

            // An item row ends in Einzel + Gesamt. When the description column
            // wraps, those land on a following line, so pull at most two more
            // in — bounded, so a stray five-digit number cannot swallow the
            // rest of the document looking for prices.
            var body = line
            var end = index
            while moneyValues(in: body).count < 2, end + 1 < lines.count, end - index < 2 {
                end += 1
                body += " " + lines[end]
            }
            index = end + 1

            guard !skipping, let candidate = candidate(from: body, catalog: catalog) else { continue }
            candidates.append(candidate)
        }

        result.lines = candidates
        return result
    }

    // MARK: - Item row

    private static func candidate(from body: String,
                                  catalog: PDFOrderExtractor.CatalogIndex)
    -> PDFOrderExtractor.CandidateLine? {
        guard let article = articleNumber(of: body) else { return nil }
        let money = moneyValues(in: body)
        guard money.count >= 2 else { return nil }

        let rest = String(body.dropFirst(article.count))
        guard let firstMoney = rest.range(of: moneyPattern, options: .regularExpression) else { return nil }
        let head = String(rest[..<firstMoney.lowerBound]).trimmingCharacters(in: .whitespaces)

        guard let mengeRange = head.range(of: "^[0-9]+\\s", options: .regularExpression) else { return nil }
        let amount = Double(head[mengeRange].trimmingCharacters(in: .whitespaces)) ?? 1
        var remainder = String(head[mengeRange.upperBound...]).trimmingCharacters(in: .whitespaces)

        let pack = takePack(&remainder)
        let (measure, unit) = splitPack(pack)

        var tokens = remainder.split(separator: " ").map(String.init)
        var flags: [String] = []
        while let last = tokens.last,
              last.range(of: "^\\*?[A-ZÄÖÜ%#]{1,4}\\*?$", options: .regularExpression) != nil {
            flags.insert(last, at: 0)
            tokens.removeLast()
        }
        let designation = tokens.joined(separator: " ")
            .trimmingCharacters(in: CharacterSet(charactersIn: " &"))
        guard !designation.isEmpty else { return nil }

        let lowered = designation.lowercased()
        guard !serviceKeywords.contains(where: { lowered.contains($0) }) else { return nil }

        // The country is the last classification code. A description that wraps
        // can split it across lines ("M" … "G"), so only a whole two-letter
        // code is trusted; a fragment is dropped rather than stored wrong.
        let country = flags.last.flatMap {
            $0.range(of: "^[A-Z]{2}$", options: .regularExpression) != nil ? $0 : nil
        } ?? ""

        let matched = PDFOrderExtractor.match(articleNumber: article, in: catalog)
        return PDFOrderExtractor.CandidateLine(
            rawText: body,
            matchedProductID: matched.id,
            matchConfidence: matched.confidence,
            amount: amount,
            articleNumber: article,
            unit: unit,
            originCountry: country,
            designation: designation,
            measure: measure,
            unitPrice: money[money.count - 2])
    }

    /// Consumes the VPE pack token off the front: "6 x 420 g", "1 x 10 l",
    /// "2,5 kg", "1 x". The bare "<n> x" form is tried before "<n> <unit>" so
    /// the "x" is not mistaken for a unit word.
    private static func takePack(_ remainder: inout String) -> String {
        let patterns = [
            "^[0-9]+(?:,[0-9]+)?\\s*x\\s*[0-9]+(?:,[0-9]+)?\\s*[A-Za-zÄÖÜäöüß]+\\s",
            "^[0-9]+(?:,[0-9]+)?\\s*x\\s",
            "^[0-9]+(?:,[0-9]+)?\\s*[A-Za-zÄÖÜäöüß]+\\s"
        ]
        for pattern in patterns {
            guard let range = remainder.range(of: pattern, options: .regularExpression) else { continue }
            let pack = String(remainder[range]).trimmingCharacters(in: .whitespaces)
            remainder = String(remainder[range.upperBound...]).trimmingCharacters(in: .whitespaces)
            return pack
        }
        return ""
    }

    /// Splits a pack into (measure, unit) by its trailing unit word:
    /// "6 x 420 g" → ("6 x 420","g"); "20 kg" → ("20","kg").
    private static func splitPack(_ pack: String) -> (String, String) {
        guard let range = pack.range(of: "[A-Za-zÄÖÜäöüß]+$", options: .regularExpression) else {
            return (pack, "")
        }
        return (String(pack[..<range.lowerBound]).trimmingCharacters(in: .whitespaces),
                String(pack[range]))
    }

    // MARK: - Tokens

    private static func articleNumber(of line: String) -> String? {
        guard let range = line.range(of: "^[0-9]{5}\\s", options: .regularExpression) else { return nil }
        return String(line[range]).trimmingCharacters(in: .whitespaces)
    }

    private static func moneyValues(in text: String) -> [Double] {
        guard let regex = try? NSRegularExpression(pattern: moneyPattern) else { return [] }
        let ns = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).compactMap {
            Double(ns.substring(with: $0.range)
                .replacingOccurrences(of: ".", with: "")
                .replacingOccurrences(of: ",", with: "."))
        }
    }

    private static func capture(_ pattern: String, in lines: [String]) -> String {
        for line in lines {
            guard let whole = line.range(of: pattern, options: .regularExpression) else { continue }
            let text = String(line[whole])
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            let ns = text as NSString
            guard let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)),
                  match.numberOfRanges > 1 else { continue }
            return ns.substring(with: match.range(at: 1))
        }
        return ""
    }

    private static func date(_ raw: String) -> Date? {
        guard !raw.isEmpty else { return nil }
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "dd.MM.yyyy"
        return formatter.date(from: raw)
    }
}
