//
//  PDFProductExtractor.swift
//  Checklists
//

import Foundation
import CoreData
import PDFKit

/// Parses a vendor's price-list PDF into draft `Product` rows. Best-effort
/// — the review UI is the safety net for layouts the heuristic mishandles.
@MainActor
enum PDFProductExtractor {

    struct CandidateRow: Identifiable, Equatable {
        let id: UUID
        var rawText: String
        var articleNumber: String
        var designation: String
        var ean: String
        var measure: String
        var unit: String
        var purchasePrice: Double
        var carton: String
        var productGroup: String
        var existingProductID: NSManagedObjectID?

        init(rawText: String,
             articleNumber: String = "",
             designation: String = "",
             ean: String = "",
             measure: String = "",
             unit: String = "",
             purchasePrice: Double = 0,
             carton: String = "",
             productGroup: String = "",
             existingProductID: NSManagedObjectID? = nil) {
            self.id = UUID()
            self.rawText = rawText
            self.articleNumber = articleNumber
            self.designation = designation
            self.ean = ean
            self.measure = measure
            self.unit = unit
            self.purchasePrice = purchasePrice
            self.carton = carton
            self.productGroup = productGroup
            self.existingProductID = existingProductID
        }
    }

    /// Returns nil only when neither PDF text nor OCR yields anything.
    static func extract(_ url: URL,
                        vendor: Vendor,
                        in context: NSManagedObjectContext) async -> [CandidateRow]? {
        guard let document = PDFDocument(url: url) else { return nil }
        var raw = document.string ?? ""
        if raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            guard let ocrText = await PDFOCRFallback.recognize(document: document) else {
                return nil
            }
            raw = ocrText
        }
        let rows: [CandidateRow]
        if let importer = VendorPDFProductImporterRegistry.importer(for: vendor) {
            rows = importer.extract(text: raw, vendor: vendor, in: context)
        } else {
            rows = extractFromText(raw)
        }
        return await annotateExistingProducts(rows, vendor: vendor, in: context)
    }

    /// Pure-text variant — useful for unit tests and the OCR pipeline.
    static func extractFromText(_ raw: String) -> [CandidateRow] {
        let physical = raw
            .split(whereSeparator: { $0.isNewline })
            .map { $0.trimmingCharacters(in: .whitespaces) }

        var rows: [CandidateRow] = []
        var currentGroup: String = ""

        for line in physical {
            if line.isEmpty { continue }
            if shouldStripBoilerplate(line) { continue }

            if let parsed = parseRow(line, productGroup: currentGroup) {
                rows.append(parsed)
                continue
            }

            // Description sub-line: attach to the previous row when it
            // looks like a continuation ("mit weißer Schokolade", etc.).
            if !rows.isEmpty, looksLikeContinuation(line) {
                let lastIndex = rows.count - 1
                let joined = rows[lastIndex].designation.isEmpty
                    ? line
                    : (rows[lastIndex].designation + " · " + line)
                rows[lastIndex].designation = joined
                rows[lastIndex].rawText += "\n" + line
                continue
            }

            // Section header heuristic.
            if looksLikeSectionHeader(line) {
                currentGroup = line
            }
        }

        return rows
    }

    // MARK: - Existing product lookup

    @MainActor
    private static func annotateExistingProducts(
        _ rows: [CandidateRow],
        vendor: Vendor,
        in context: NSManagedObjectContext
    ) async -> [CandidateRow] {
        let request = Product.fetchRequest()
        request.predicate = NSPredicate(format: "vendor == %@", vendor)
        guard let existing = try? context.fetch(request) else { return rows }
        var byArticle: [String: NSManagedObjectID] = [:]
        for product in existing {
            let key = (product.articleNumber ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            if !key.isEmpty { byArticle[key] = product.objectID }
        }
        return rows.map { row in
            var copy = row
            let key = row.articleNumber.lowercased()
            copy.existingProductID = byArticle[key]
            return copy
        }
    }

    // MARK: - Boilerplate / header heuristics

    private static let boilerplateNeedles: [String] = [
        "agilus-dragees.de",
        "fdf",
        "flensburger dragee",
        "postfach",
        "hamishof",
        "tel.: 04",
        "fax 04",
        "confiserie-netto-preisliste",
        "confiserie netto-preisliste",
        "confiserie-netto preisliste",
        "die vorherigen preislisten",
        "iln 40",
        "iln 4000382",
        "der verkauf erfolgt",
        "art.nr.",
        "artikel-bezeichnung",
        "artikelbezeichnung",
        "einzel-",
        "karton-",
        "verbraucher-",
        "ean-nr",
        "ean nr",
        "kg/btl",
        "kg/btl./stck",
        "verpackungs-",
        "ilN ",
        "gültig ab",
        "gultig ab"
    ]

    private static func shouldStripBoilerplate(_ line: String) -> Bool {
        let lower = line.lowercased()
        for needle in boilerplateNeedles where lower.contains(needle) {
            return true
        }
        return false
    }

    /// True if line looks like a category header — short-ish, more than
    /// half letters, doesn't begin with a digit, has at least one capital
    /// letter, isn't a row.
    private static func looksLikeSectionHeader(_ line: String) -> Bool {
        guard line.count >= 4, line.count <= 80 else { return false }
        guard let first = line.unicodeScalars.first,
              !CharacterSet.decimalDigits.contains(first) else { return false }
        let letters = line.unicodeScalars.filter { CharacterSet.letters.contains($0) }.count
        guard letters >= 4 else { return false }
        // Letters must be more than half of total characters — keeps
        // "Tel.: 04321-9900" (3 letters in 16) out, but accepts headers
        // like "Bio & vegan - lose Ware-" (16 letters in 24).
        guard letters * 2 > line.count else { return false }
        // Don't treat description fragments ("mit Vollmilchschokolade") as
        // section headers — they typically start lowercase.
        if let firstChar = line.first, firstChar.isLowercase {
            return false
        }
        return true
    }

    private static func looksLikeContinuation(_ line: String) -> Bool {
        // Description sub-lines start lowercase ("mit weißer Schokolade")
        // OR start with non-letter punctuation. Conservative.
        guard let first = line.first else { return false }
        if first.isLowercase { return true }
        // Some second-lines start with another word capitalized but are
        // still part of the description, e.g. "Bioland 20 kg" continuing
        // a description that ran out of column width. Keep these out for
        // now — they need full row detection logic that's harder to
        // sniff. The user can fix in the review UI.
        return false
    }

    // MARK: - Row parser

    /// First whitespace token on the line is the article number — accepts
    /// shapes like "9600", "B9104V", "GZ641", "HZ680", "9961/4", "B9120V".
    /// Returns the matched article number prefix length (in characters of
    /// the original line) on success, nil on failure.
    private static func detectArticleNumberPrefix(_ line: String) -> (article: String, restStart: String.Index)? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        // Skip lines whose first token is just a small line index (like
        // "1 Haferflocken …") — those are order PDFs, not product PDFs.
        // Heuristic: require either letters in the article OR length >= 4
        // digits.
        let pattern = "^([A-Z]{1,3}[0-9]+(?:[VW])?(?:[/-][0-9]+)?|[0-9]{4,}(?:[VW])?(?:[/-][0-9]+)?)\\b"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(trimmed.startIndex..., in: trimmed)
        guard let match = regex.firstMatch(in: trimmed, range: range),
              match.numberOfRanges >= 2,
              let articleRange = Range(match.range(at: 1), in: trimmed) else {
            return nil
        }
        let article = String(trimmed[articleRange])
        // The "rest" continues from after the match in the *original* line.
        // Normalise on the trimmed copy so caller deals with that consistently.
        let after = trimmed.index(articleRange.upperBound, offsetBy: 0)
        return (article, after)
    }

    private static func parseRow(_ line: String, productGroup: String) -> CandidateRow? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        // Try direct article-number-first parse.
        if let parsed = parseRowFromArticleStart(trimmed, productGroup: productGroup) {
            return parsed
        }
        // Try EAN-prefixed shape: "00929 1 9531 Salz Karamell Crisp 1 kg ..."
        // First two tokens form an EAN check-digit pair, third is article.
        let parts = trimmed.split(separator: " ", maxSplits: 3, omittingEmptySubsequences: true)
        if parts.count >= 4,
           parts[0].allSatisfy({ $0.isNumber }),
           parts[0].count >= 5,
           parts[1].allSatisfy({ $0.isNumber }),
           parts[1].count == 1 {
            let prefixEAN = String(parts[0]) + " " + String(parts[1])
            let rest = parts.dropFirst(2).joined(separator: " ")
            if var parsed = parseRowFromArticleStart(rest, productGroup: productGroup) {
                parsed.ean = prefixEAN
                parsed.rawText = trimmed
                return parsed
            }
        }
        return nil
    }

    /// Parses a line that starts with an article number followed by
    /// description and the right-hand numeric columns.
    private static func parseRowFromArticleStart(_ trimmed: String,
                                                  productGroup: String) -> CandidateRow? {
        guard let (articleNumber, restStart) = detectArticleNumberPrefix(trimmed) else {
            return nil
        }
        var rest = String(trimmed[restStart...]).trimmingCharacters(in: .whitespaces)

        // Walk numeric tokens from the right.
        // Expected pattern (right-to-left):
        //   [Karton-Preis] [Karton-Inhalt] [Einzel-Preis] [Einheit] [Einzel-Gewicht] ...description...
        // Trailing EAN like "09192 0" appears AFTER the prices in some
        // tables — handle by sniffing the last 1-2 tokens before parsing.
        var trailingEAN = ""
        if let eanMatch = trailingEANMatch(in: rest) {
            trailingEAN = eanMatch.text
            rest = String(rest[..<eanMatch.range.lowerBound]).trimmingCharacters(in: .whitespaces)
        }

        var tokens = rest.split(separator: " ", omittingEmptySubsequences: true).map(String.init)

        // Pop right: Karton-Preis (skip), Karton-Inhalt (capture), Einzel-Preis (capture).
        var kartonInhalt: String = ""
        var einzelPreis: Double = 0
        var einheit: String = ""
        var menge: String = ""

        if let last = tokens.last, isNumericToken(last) {
            tokens.removeLast()             // Karton-Preis (skip)
        }
        if let last = tokens.last, isNumericToken(last) {
            kartonInhalt = last
            tokens.removeLast()
        }
        if let last = tokens.last, isNumericToken(last) {
            einzelPreis = ProductImporter.parseDecimal(last)
            tokens.removeLast()
        }
        // Now Einheit (kg / g / Liter / l / Stk / Stk.).
        if let last = tokens.last, isUnitToken(last) {
            einheit = last
            tokens.removeLast()
            if let last = tokens.last, isNumericToken(last) {
                menge = last
                tokens.removeLast()
            }
        }

        let designation = tokens.joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)

        // Reject if the residue looks empty (no description left) — that's
        // a sign we mis-parsed a non-product line.
        guard !designation.isEmpty else { return nil }

        return CandidateRow(
            rawText: trimmed,
            articleNumber: articleNumber,
            designation: designation,
            ean: trailingEAN,
            measure: menge,
            unit: einheit,
            purchasePrice: einzelPreis,
            carton: kartonInhalt,
            productGroup: productGroup
        )
    }

    /// EANs sometimes appear as a 5-digit + 1-digit pair at the end of the
    /// line ("17360 2"). Detect and return the slice.
    private static func trailingEANMatch(in line: String) -> (text: String, range: Range<String.Index>)? {
        let pattern = "([0-9]{5,6})\\s([0-9])\\s*$"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(line.startIndex..., in: line)
        guard let match = regex.firstMatch(in: line, range: range),
              let r = Range(match.range, in: line) else { return nil }
        let text = line[r].trimmingCharacters(in: .whitespaces)
        return (text, r)
    }

    private static func isNumericToken(_ token: String) -> Bool {
        let core = token.trimmingCharacters(in: CharacterSet(charactersIn: ",.€"))
        guard !core.isEmpty else { return false }
        return core.allSatisfy { $0.isNumber || $0 == "," || $0 == "." }
    }

    private static func isUnitToken(_ token: String) -> Bool {
        let lower = token.lowercased()
        let units: Set<String> = ["kg", "g", "ml", "l", "liter", "stk", "stk.", "stück", "karton", "btl", "btl."]
        return units.contains(lower)
    }
}

