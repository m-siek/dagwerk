//
//  GutRosenkrantzOrderImporter.swift
//  Checklists
//

import Foundation
import CoreData

/// Parses a Gut Rosenkrantz order document. The shop sends the same order two
/// ways: a text "Ausgangsrechnung" (invoice, mailed) and a scanned
/// "Lieferschein" (delivery note, image-only → OCR). Both share the item-block
/// layout, so this one importer handles either. Only the delivery note prints
/// the best-before per line (`… | MHD: <date>`), and the invoice has price
/// columns the delivery note lacks — both differences are handled below.
///
/// `PDFDocument.string` reflows this multi-column invoice unpredictably: the
/// `Charge:` value lands on its own line (separate from `Chargennr. GR`), the
/// `Artikelnr.:` token sometimes rides on the description line and sometimes
/// stands alone, the amounts row floats, one item can lose its position number
/// and another gain a doubled one. So this parser does NOT rely on line
/// position/order. Instead it segments the item table on the reliable
/// per-item `Charge:` line and, within each segment, extracts fields by
/// pattern:
///   - `Artikelnr.: <n>` → article number (matched against the vendor catalog).
///   - `<Menge> <ME> <Preis> <MwSt> <Gesamt>` (invoice) or `<Menge> <ME>`
///     (delivery note, no prices) → amount / unit / unit price.
///   - `Charge: <lot>; <origin>` → `lotCode` = the value after `Charge:` (the
///     producer batch, per vendor convention) and an origin token.
///   - `MHD: <date>` (delivery note only) → `bestBefore`.
///
/// The origin token is either a classification (`EU` / `nicht EU` /
/// `EU/nicht EU`) or an ISO country code (`DE`, `IT`, `UA`, …). A country code
/// is stored as `originCountry` and its EU-organic classification is derived
/// from EU membership; a classification token is stored directly. Surcharge/pallet
/// rows have an `Artikelnr.:` but no `Charge:` line and are handled as a tail.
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

    /// `Menge ME Preis MwSt Gesamt` — e.g. "20,000 kg 1,88 7,00 37,60".
    private static let amountsPattern =
        "([0-9]+,[0-9]{3})\\s+([A-Za-z\\u00c0-\\u017f.]+)\\s+([0-9]+,[0-9]{2})\\s+[0-9]+,[0-9]{2}\\s+[0-9]+,[0-9]{2}"

    /// Repeated page header / footer / boilerplate that must be ignored.
    private static let noisePrefixes = [
        "CKSPRINT", "Ausgangsrechnung", "Belegnummer", "Preis", "Beschreibung",
        "Gesamt EUR", "Übertrag", "Handelsgesellschaft", "Gut Rosenkrantz",
        "Oderstraße", "Tel.:", "Fax.:", "E-Mail:", "www.", "Förde", "BIC:",
        "IBAN:", "VR Bank", "Geschäftsführung", "Stefan Sutter", "Louisa",
        "Ernst-Friedemann", "Handelsregister", "Steuernummer", "USt.-Id.",
        "DE-ÖKO"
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

        // Items begin after the column header. The invoice ends it with
        // "…Gesamt EUR"; the delivery note has no price columns, so fall back
        // to the "Basierend auf …" lead-in (both docs) or the "Beschreibung"
        // header before starting from the top.
        let anchor = lines.firstIndex { $0.hasPrefix("Gesamt EUR") }
            ?? lines.firstIndex { $0.hasPrefix("Basierend auf") }
            ?? lines.firstIndex { $0.hasPrefix("Beschreibung") }
        let start = anchor.map { $0 + 1 } ?? 0

        var candidates: [PDFOrderExtractor.CandidateLine] = []
        var buffer: [String] = []
        var i = start
        while i < lines.count {
            let line = lines[i]
            if isStop(line) { break }
            i += 1
            if isNoise(line) { continue }
            buffer.append(line)
            if line.contains("Charge:") {
                if let candidate = parseBlock(buffer, catalog: catalog) {
                    candidates.append(candidate)
                }
                buffer = []
            }
        }
        // Tail: rows with an Artikelnr. but no Charge line (surcharge, pallet).
        for segment in splitByPositionLines(buffer) {
            if let candidate = parseBlock(segment, catalog: catalog) {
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
        guard let artIdx = block.firstIndex(where: { $0.contains("Artikelnr") }),
              let article = capture("Artikelnr\\.:\\s*([0-9]+)", in: block[artIdx])?.first,
              !article.isEmpty else { return nil }

        let joined = block.joined(separator: " ")

        // Invoice carries `Menge ME Preis MwSt Gesamt`; the delivery note has
        // no price columns, so fall back to just `Menge ME`.
        let amount: Double
        let unit: String
        let unitPrice: Double
        if let a = capture(amountsPattern, in: joined), a.count >= 3 {
            amount = ProductImporter.parseDecimal(a[0])
            unit = a[1]
            unitPrice = ProductImporter.parseDecimal(a[2])
        } else if let a = capture(deliveryAmountsPattern, in: joined), a.count >= 2 {
            amount = ProductImporter.parseDecimal(a[0])
            unit = a[1]
            unitPrice = 0
        } else {
            return nil
        }

        var lotCode = ""
        var originCountry = ""
        var originClassification = ""
        if let charge = capture("Charge:\\s*([^;]+);\\s*(.+)$", in: joined), charge.count >= 2 {
            lotCode = charge[0].trimmingCharacters(in: .whitespaces)
            (originCountry, originClassification) =
                classifyOrigin(charge[1].trimmingCharacters(in: .whitespaces))
        }

        var bestBefore: Date?
        if let mhd = capture("MHD:?\\s*([0-9]{1,2})\\.\\s*([A-Za-z\\u00c4\\u00d6\\u00dc\\u00e4\\u00f6\\u00fc]{3,})\\.?\\s*([0-9]{4})", in: joined),
           mhd.count >= 3 {
            bestBefore = parseGermanShortDate(day: mhd[0], mon: mhd[1], year: mhd[2])
        }

        let designation = description(block: block, artIdx: artIdx)
        let matched = PDFOrderExtractor.match(articleNumber: article, in: catalog)
        return PDFOrderExtractor.CandidateLine(
            rawText: "\(article) \(designation) \(amount) \(unit)",
            matchedProductID: matched.id,
            matchConfidence: matched.confidence,
            amount: amount,
            articleNumber: article,
            unit: unit,
            lotCode: lotCode,
            originCountry: originCountry,
            originClassification: originClassification,
            designation: designation,
            unitPrice: unitPrice,
            bestBefore: bestBefore)
    }

    /// `Menge ME` with no trailing price columns (delivery note). The unit is
    /// restricted to real unit tokens so the reflowed `<qty> Charge:` further
    /// down the line can't be mistaken for one.
    private static let deliveryAmountsPattern =
        "([0-9]+,[0-9]{3})\\s+((?i:kg|g|St|Stk|St\\u00fcck|l|ml|Ltr|Pkg|Dose|Glas|Bund|Btl|Kart|Krt|Ktn|Paar|Sack|Eimer))"

    /// German abbreviated month names as GR prints them (`30.Apr.2027`,
    /// `18.Mrz.2029`). Unknown months yield nil so a mis-OCR never becomes a
    /// wrong best-before.
    private static let monthByAbbrev: [String: Int] = [
        "jan": 1, "feb": 2, "mrz": 3, "mär": 3, "mar": 3, "apr": 4, "mai": 5,
        "jun": 6, "jul": 7, "aug": 8, "sep": 9, "okt": 10, "nov": 11, "dez": 12
    ]

    private static func parseGermanShortDate(day: String, mon: String, year: String) -> Date? {
        let key = String(mon.lowercased().prefix(3))
        guard let d = Int(day), let m = monthByAbbrev[key], let y = Int(year) else { return nil }
        var comps = DateComponents()
        comps.year = y
        comps.month = m
        comps.day = d
        return Calendar(identifier: .gregorian).date(from: comps)
    }

    /// Reconstructs the product name. It is either the prefix before
    /// `Artikelnr.:` on that line, or (when the Artikelnr. line stands alone)
    /// the description line(s) immediately preceding it, back to and including
    /// the position-numbered line. Amounts and the leading position number are
    /// stripped.
    private static func description(block: [String], artIdx: Int) -> String {
        var raw = ""
        if let r = block[artIdx].range(of: "Artikelnr") {
            let prefix = String(block[artIdx][..<r.lowerBound])
                .trimmingCharacters(in: .whitespaces)
            if prefix.range(of: "[A-Za-z\\u00c0-\\u017f]", options: .regularExpression) != nil {
                raw = prefix
            }
        }
        if raw.isEmpty {
            var collected: [String] = []
            var i = artIdx - 1
            while i >= 0 {
                let line = block[i]
                if isNoise(line) { i -= 1; continue }
                collected.insert(line, at: 0)
                if isPositionLine(line) { break }
                i -= 1
            }
            raw = collected.joined(separator: " ")
        }
        raw = raw.replacingOccurrences(
            of: "^(?:[0-9]{1,2}\\s+)+", with: "", options: .regularExpression)
        if let (range, _) = firstMatch(amountsPattern, in: raw)
            ?? firstMatch(deliveryAmountsPattern, in: raw) {
            raw = String(raw[raw.startIndex..<range.lowerBound])
        }
        return raw.trimmingCharacters(in: .whitespaces)
    }

    /// Splits a residual buffer (no-Charge tail) into one segment per
    /// position-numbered line.
    private static func splitByPositionLines(_ buffer: [String]) -> [[String]] {
        var segments: [[String]] = []
        for line in buffer {
            if isPositionLine(line) || segments.isEmpty {
                segments.append([line])
            } else {
                segments[segments.count - 1].append(line)
            }
        }
        return segments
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
        case "EU/NICHT EU":
            return ("", mixedAgri)
        default:
            let code = token.trimmingCharacters(in: .whitespaces)
            if code.range(of: "^[A-Za-z]{2}$", options: .regularExpression) != nil {
                let upper = code.uppercased()
                return (upper, euCountries.contains(upper) ? euAgri : nonEuAgri)
            }
            return (code, "")
        }
    }

    // MARK: - Line classification

    /// A `<1-2 digit Pos> <substantial description>` line. Excludes amount rows
    /// (`20,000 …` — comma, not space, after the number) and wrapped pack sizes
    /// like "1 kg" (remainder too short to be a description).
    private static func isPositionLine(_ line: String) -> Bool {
        guard let g = capture("^([0-9]{1,2})\\s+(.+)$", in: line), g.count >= 2 else { return false }
        let rest = g[1].trimmingCharacters(in: .whitespaces)
        guard rest.count >= 4 else { return false }
        return rest.range(of: "[A-Za-z\\u00c0-\\u017f]", options: .regularExpression) != nil
    }

    private static func isNoise(_ line: String) -> Bool {
        if noisePrefixes.contains(where: { line.hasPrefix($0) }) { return true }
        // Bare page counter / Belegnummer / date / carried-over money value.
        let barePatterns = [
            "^[0-9]+\\s*/\\s*[0-9]+$",
            "^[0-9]{6,}$",
            "^[0-9]{2}\\.[0-9]{2}\\.[0-9]{4}$",
            "^[0-9]{1,3}(\\.[0-9]{3})*,[0-9]{2}$"
        ]
        return barePatterns.contains { line.range(of: $0, options: .regularExpression) != nil }
    }

    private static func isStop(_ line: String) -> Bool {
        stopPrefixes.contains { line.hasPrefix($0) }
    }

    // MARK: - Header

    /// The header prints `Belegnummer Datum Seite` then the value, date and
    /// page counter on their own lines.
    private static func headerBelegAndDate(in lines: [String]) -> (String, Date?) {
        guard let idx = lines.firstIndex(where: { $0.hasPrefix("Belegnummer") }) else { return ("", nil) }
        let beleg = (idx + 1 < lines.count ? capture("^([0-9]+)", in: lines[idx + 1])?.first : nil) ?? ""
        let date = idx + 2 < lines.count ? parseDate(lines[idx + 2]) : nil
        return (beleg, date)
    }

    private static func headerCustomerNumber(in lines: [String]) -> String {
        guard let idx = lines.firstIndex(where: { $0.hasPrefix("Kundennummer") }) else { return "" }
        if let n = capture("Kundennummer[^0-9]*([0-9]+)", in: lines[idx])?.first, !n.isEmpty {
            return n
        }
        if idx + 1 < lines.count, let n = capture("^([0-9]+)$", in: lines[idx + 1])?.first {
            return n
        }
        return ""
    }

    private static func parseDate(_ s: String) -> Date? {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "dd.MM.yyyy"
        return formatter.date(from: s.trimmingCharacters(in: .whitespaces))
    }

    // MARK: - Regex helpers

    private static func capture(_ pattern: String, in text: String) -> [String]? {
        guard let (_, groups) = firstMatch(pattern, in: text) else { return nil }
        return groups
    }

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
