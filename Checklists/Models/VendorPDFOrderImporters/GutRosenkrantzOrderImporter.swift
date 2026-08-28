//
//  GutRosenkrantzOrderImporter.swift
//  Checklists
//

import Foundation
import CoreData

/// Parses a Gut Rosenkrantz "Ausgangsrechnung" (invoice) PDF, which the shop
/// uses as its order document. `PDFDocument.string` linearizes each item into
/// a three-line block:
///
///     1 4-Kornflocken (Hafer/Gersten/Roggen/Weizenfl.)     ← pos + description
///     Bioland 20 kg                                         ← (optional wrap)
///     20,000 kg 1,88 7,00 37,60                             ← Menge ME Preis MwSt Gesamt
///     Artikelnr.: 10535 Lieferdatum 06.08.2026
///     Chargennr. GR 9022249.2 20,000 Charge: 13.02.2027; EU
///
/// A block starts at a `<Pos> <description…>` line and ends at its
/// `Chargennr.` line (or the next Pos line, for surcharge/pallet rows that
/// have no Chargennr). From each block:
///   - Menge → amount, ME → unit, Preis → unit price (German decimals).
///   - `Artikelnr.:` → article number (matched against the vendor catalog).
///   - `Charge: <lot>; <origin>` → `lotCode` = the value after `Charge:`
///     (the producer batch, per vendor convention) and an origin token.
///
/// The origin token is either a classification (`EU` / `nicht EU` /
/// `EU/nicht EU`) or an ISO country code (`DE`, `IT`, `UA`, …). A country
/// code is stored as `originCountry` and its EU-organic classification is
/// derived from EU membership; a classification token is stored directly.
/// Best-before is deliberately not mapped — it stays a label-print value.
enum GutRosenkrantzOrderImporter: VendorOrderImporter {
    static let profileID = "GutRosenkrantz"
    static let displayName = "Gut Rosenkrantz"
    static let documentKind: OrderDocumentKind = .invoice

    // Canonical EU-organic origin-classification vocabulary.
    private static let euAgri = "EU-Landwirtschaft"
    private static let nonEuAgri = "Nicht EU-Landwirtschaft"
    private static let mixedAgri = "EU-/Nicht EU-Landwirtschaft"

    /// ISO 3166-1 alpha-2 codes of the 27 EU member states.
    private static let euCountries: Set<String> = [
        "AT", "BE", "BG", "HR", "CY", "CZ", "DK", "EE", "FI", "FR", "DE",
        "GR", "HU", "IE", "IT", "LV", "LT", "LU", "MT", "NL", "PL", "PT",
        "RO", "SE", "SI", "SK", "ES"
    ]

    /// Lines that end the item table.
    private static let stopPrefixes = [
        "Nettobetrag", "Mehrwertsteuer", "Gesamtbetrag", "Wir bedanken",
        "Zahlungskonditionen", "Es gelten", "Wir ziehen"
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
        (result.orderNumber, result.orderDate) = headerBelegAndDate(in: lines)
        result.customerNumber = headerCustomerNumber(in: lines)

        var candidates: [PDFOrderExtractor.CandidateLine] = []
        var i = 0
        while i < lines.count {
            if isStop(lines[i]) { break }
            guard isPositionStart(lines[i]) else { i += 1; continue }

            // Collect the block: pos line through the Chargennr line (or up to
            // the next pos line / stop for rows without a Chargennr).
            var block = [lines[i]]
            i += 1
            while i < lines.count,
                  !isPositionStart(lines[i]),
                  !isStop(lines[i]) {
                block.append(lines[i])
                let wasChargennr = lines[i].hasPrefix("Chargennr")
                i += 1
                if wasChargennr { break }
            }

            if let candidate = parseBlock(block, catalog: catalog) {
                candidates.append(candidate)
            }
        }

        result.lines = candidates
        return result
    }

    // MARK: - Block parsing

    private static func parseBlock(_ block: [String],
                                   catalog: PDFOrderExtractor.CatalogIndex)
    -> PDFOrderExtractor.CandidateLine? {
        // Article number is required for a real item row.
        guard let artLine = block.first(where: { $0.hasPrefix("Artikelnr") }),
              let article = capture("Artikelnr\\.:\\s*([0-9]+)", in: artLine)?.first,
              !article.isEmpty else { return nil }

        // Description + amounts = block lines that aren't the Artikelnr /
        // Chargennr metadata.
        let descText = block
            .filter { !$0.hasPrefix("Artikelnr") && !$0.hasPrefix("Chargennr") }
            .joined(separator: " ")

        // Menge ME Preis MwSt Gesamt — first occurrence.
        let amountsPattern = "([0-9]+,[0-9]{3})\\s+([A-Za-z\\u00c0-\\u017f.]+)\\s+([0-9]+,[0-9]{2})\\s+[0-9]+,[0-9]{2}\\s+[0-9]+,[0-9]{2}"
        guard let (amountsRange, groups) = firstMatch(amountsPattern, in: descText),
              groups.count >= 3 else { return nil }
        let amount = ProductImporter.parseDecimal(groups[0])
        let unit = groups[1]
        let unitPrice = ProductImporter.parseDecimal(groups[2])

        // Designation = text before the amounts, minus the leading Pos number.
        var designation = String(descText[descText.startIndex..<amountsRange.lowerBound])
        designation = designation.replacingOccurrences(
            of: "^[0-9]{1,2}\\s+", with: "", options: .regularExpression)
        designation = designation.trimmingCharacters(in: .whitespaces)

        // Charge line → lot + origin (absent for surcharge/pallet rows).
        var lotCode = ""
        var originCountry = ""
        var originClassification = ""
        if let chargeLine = block.first(where: { $0.hasPrefix("Chargennr") }),
           let parts = capture("Charge:\\s*([^;]+);\\s*(.+)$", in: chargeLine),
           parts.count >= 2 {
            lotCode = parts[0].trimmingCharacters(in: .whitespaces)
            let origin = parts[1].trimmingCharacters(in: .whitespaces)
            (originCountry, originClassification) = classifyOrigin(origin)
        }

        let matched = PDFOrderExtractor.match(articleNumber: article, in: catalog)
        return PDFOrderExtractor.CandidateLine(
            rawText: "\(article) \(designation) \(groups[0]) \(unit)",
            matchedProductID: matched.id,
            matchConfidence: matched.confidence,
            amount: amount,
            articleNumber: article,
            unit: unit,
            lotCode: lotCode,
            originCountry: originCountry,
            originClassification: originClassification,
            designation: designation,
            unitPrice: unitPrice)
    }

    // MARK: - Origin classification

    /// Splits the origin token after `;` into (country, classification).
    /// A classification token (`EU` / `nicht EU` / `EU/nicht EU`) maps to the
    /// canonical vocabulary with no country. A country code is kept as-is and
    /// its classification is derived from EU membership; an unrecognized code
    /// keeps the country but leaves the classification empty.
    static func classifyOrigin(_ token: String) -> (country: String, classification: String) {
        let normalized = token
            .uppercased()
            .replacingOccurrences(of: "-", with: " ")
            .replacingOccurrences(of: " / ", with: "/")
            .replacingOccurrences(of: "  ", with: " ")
            .trimmingCharacters(in: .whitespaces)

        switch normalized {
        case "EU":
            return ("", euAgri)
        case "NICHT EU":
            return ("", nonEuAgri)
        case "EU/NICHT EU", "EU/NICHT   EU":
            return ("", mixedAgri)
        default:
            let code = token.trimmingCharacters(in: .whitespaces)
            if code.range(of: "^[A-Za-z]{2}$", options: .regularExpression) != nil {
                let upper = code.uppercased()
                return (upper, euCountries.contains(upper) ? euAgri : nonEuAgri)
            }
            // Store whatever was there; classification unclear → empty.
            return (code, "")
        }
    }

    // MARK: - Line classification

    /// A row start: `<1-2 digit Pos> <description containing letters>`. Excludes
    /// amount rows (`20,000 …`, which have a comma, not a space, after the
    /// number) and the "1 / 3" page counter (no letters in the remainder).
    private static func isPositionStart(_ line: String) -> Bool {
        guard let groups = capture("^([0-9]{1,2})\\s+(.+)$", in: line),
              groups.count >= 2 else { return false }
        let rest = groups[1]
        guard rest.count > 3 else { return false }
        return rest.range(of: "[A-Za-z\\u00c0-\\u017f]", options: .regularExpression) != nil
    }

    private static func isStop(_ line: String) -> Bool {
        stopPrefixes.contains { line.hasPrefix($0) }
    }

    // MARK: - Header

    /// The invoice header carries `Belegnummer Datum Seite` then a line like
    /// `3199665 06.08.2026 1 / 3`.
    private static func headerBelegAndDate(in lines: [String]) -> (String, Date?) {
        for line in lines {
            if let g = capture("^([0-9]{6,})\\s+([0-9]{2}\\.[0-9]{2}\\.[0-9]{4})\\s+[0-9]+\\s*/\\s*[0-9]+", in: line),
               g.count >= 2 {
                return (g[0], parseDate(g[1]))
            }
        }
        return ("", nil)
    }

    private static func headerCustomerNumber(in lines: [String]) -> String {
        guard let idx = lines.firstIndex(where: { $0.hasPrefix("Kundennummer") }) else { return "" }
        // The number sits on the same line or the next one.
        if let n = capture("Kundennummer[^0-9]*([0-9]+)", in: lines[idx])?.first, !n.isEmpty {
            return n
        }
        if idx + 1 < lines.count,
           let n = capture("^([0-9]+)$", in: lines[idx + 1])?.first {
            return n
        }
        return ""
    }

    private static func parseDate(_ s: String) -> Date? {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "dd.MM.yyyy"
        return formatter.date(from: s)
    }

    // MARK: - Regex helpers

    /// Returns the capture-group strings for the first match of `pattern`.
    private static func capture(_ pattern: String, in text: String) -> [String]? {
        guard let (_, groups) = firstMatch(pattern, in: text) else { return nil }
        return groups
    }

    /// Returns the full-match range (in `text`) and its capture groups.
    private static func firstMatch(_ pattern: String, in text: String)
    -> (range: Range<String.Index>, groups: [String])? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let full = NSRange(text.startIndex..., in: text)
        guard let m = regex.firstMatch(in: text, range: full),
              let range = Range(m.range, in: text) else { return nil }
        var groups: [String] = []
        for i in 1..<m.numberOfRanges {
            if let r = Range(m.range(at: i), in: text) {
                groups.append(String(text[r]))
            } else {
                groups.append("")
            }
        }
        return (range, groups)
    }
}
