//
//  GutRosenkrantzPDFImporter.swift
//  Checklists
//

import Foundation
import CoreData

/// Parses the "Gut Rosenkrantz – Preisliste Unverpackt" product-list PDF.
///
/// PDFKit linearizes this catalogue in a structured-scramble pattern the
/// generic `PDFProductExtractor` can't handle: whenever a description wraps
/// to a second line, that row's article number detaches from its data row
/// and **clumps** into a run — either ahead of the section's rows, or (on
/// some pages) after them, glued onto the next section header. Article
/// numbers and data rows always stay in the same relative order, though.
///
/// The parser exploits that invariant with a per-section two-pass: collect
/// each section's ordered article numbers and ordered data rows
/// independently, then zip them by index. This is robust to top-clumped,
/// bottom-clumped, inline, or split article numbers. A single physical line
/// can also carry several products concatenated together (some oil rows), so
/// each line is split on *every* price token, with the previous row's
/// trailing origin/packaging columns stripped off the front of each
/// following segment.
///
/// The seven source columns are Art.Nr. | Beschreibung | Gebinde | Preis
/// (EUR/kg) | Herkunft | Verpackung | Kunststoff. Only the first four map to
/// `Product`; the price is the purchase price (EK). There is no EAN column.
///
/// Best-effort by design — the import review screen is the safety net for
/// the handful of double-wrapped descriptions that keep a cosmetic artifact,
/// and for the source's two reused article numbers (14161, 16063).
enum GutRosenkrantzPDFImporter: VendorPDFProductImporter {
    static let profileID = "GutRosenkrantz"
    static let displayName = "Gut Rosenkrantz"

    // MARK: - Vocabulary (specific to this vendor's layout)

    private static let sections: Set<String> = [
        "flocken, müsli und pops", "süssungsmittel", "pasta", "hülsenfrüchte",
        "reis und ähnliches", "nüsse", "mehle", "backmittel", "getreide",
        "trockenfrüchte und -gemüse", "vegane spezialitäten", "saaten",
        "schokolade", "brotbelag", "süsses", "öle, fette und essig", "grieß",
        "sonstiges", "gewürzmischungen"
    ]

    private static let columnWords: Set<String> = [
        "preis", "gebinde", "beschreibung", "herkunft", "verpackung", "kunststoff"
    ]

    private static let unitTokens: Set<String> = [
        "kg", "g", "ml", "l", "liter", "stk", "stk.", "stück", "btl", "btl."
    ]

    private static let packagingSubstrings: [String] = [
        "papiersack", "papier", "beutel", "karton", "kunststoff", "folie",
        "gewebes", "kanister", "glas", "eimer", "vakuum", "schraub", "lagig",
        "flasche", "tüte", "tute", "sack", "standboden", "siegelrand",
        "squeeze", "weißblech", "beschichtet", "kraftpapier", "innenf",
        "innenb", "bag-in-box"
    ]

    private static let plasticCodes: Set<String> = [
        "pe", "pp", "ldpe", "hdpe", "pet", "bopa", "evoh", "alu", "keiner",
        "opp", "lldpe", "pe-hd", "pa"
    ]

    // MARK: - Token classifiers

    private static func matches(_ token: String, _ pattern: String) -> Bool {
        token.range(of: pattern, options: .regularExpression) != nil
    }

    private static func isArticle(_ t: String) -> Bool { matches(t, "^[0-9]{5}$") }
    private static func isNumber(_ t: String) -> Bool { matches(t, "^[0-9]+([.,][0-9]+)?$") }
    private static func isUnit(_ t: String) -> Bool { unitTokens.contains(t.lowercased()) }

    /// A EUR/kg price: 1–3 digits, comma, 2 digits, optional `/Stück` suffix.
    private static func priceValue(_ t: String) -> Double? {
        guard matches(t, "^[0-9]{1,3},[0-9]{2}(/(Stück|Stk\\.?))?$") else { return nil }
        let core = t.split(separator: "/").first.map(String.init) ?? t
        return Double(core.replacingOccurrences(of: ",", with: "."))
    }

    private static func isPackagingWord(_ t: String) -> Bool {
        let n = t.lowercased()
        if packagingSubstrings.contains(where: { n.contains($0) }) { return true }
        return plasticCodes.contains(n) || n.contains("/")
    }

    /// A line made up entirely of packaging/plastic tokens, or containing a
    /// packaging keyword — a wrapped Verpackung/Kunststoff tail to discard.
    private static func isPackagingLine(_ s: String) -> Bool {
        let toks = s.split(separator: " ").map(String.init)
        if !toks.isEmpty && toks.allSatisfy({ isPackagingWord($0) }) { return true }
        let n = s.lowercased()
        return packagingSubstrings.contains(where: { n.contains($0) })
    }

    private static func isOrigin(_ t: String) -> Bool {
        if ["EU", "Nicht", "nicht", "oder", "EU/nicht", "IN"].contains(t) { return true }
        return matches(t, "^[A-Z]{2}(/[A-Z]{2})?$")
    }

    private static func isSectionHeader(_ s: String) -> Bool {
        let n = s.lowercased().trimmingCharacters(in: .whitespaces)
        return sections.contains(n) || n.hasPrefix("gewürze teil")
    }

    private static func isBoilerplate(_ s: String) -> Bool {
        let n = s.lowercased()
        if n.contains("preisliste gut rosenkrantz") || n.contains("seite ")
            || n.contains("in eur/kg") || n.contains("preisänderungen")
            || n.contains("in fetter schrift") { return true }
        if n.hasPrefix("art. nr.") { return true }
        return columnWords.contains(n.trimmingCharacters(in: .whitespaces))
    }

    /// Drops leading origin/packaging tokens bled in from the previous row's
    /// trailing columns on a concatenated line.
    private static func stripLeadingColumns(_ tokens: [String]) -> [String] {
        var t = tokens
        while let f = t.first, isOrigin(f) || isPackagingWord(f) { t.removeFirst() }
        return t
    }

    // MARK: - Parse

    private struct DraftRow { var measure: String; var unit: String; var price: Double; var designation: String }

    static func extract(text: String,
                        vendor: Vendor,
                        in context: NSManagedObjectContext) -> [PDFProductExtractor.CandidateRow] {
        let lines = text
            .split(whereSeparator: { $0.isNewline })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }

        var group = ""
        var sectionArticles: [String] = []
        var sectionRows: [DraftRow] = []
        var pendingDescription: [String] = []
        var out: [PDFProductExtractor.CandidateRow] = []

        func flushSection() {
            for (i, row) in sectionRows.enumerated() {
                let article = i < sectionArticles.count ? sectionArticles[i] : ""
                out.append(PDFProductExtractor.CandidateRow(
                    rawText: "\(article) \(row.designation) \(row.measure) \(row.unit) \(row.price)"
                        .trimmingCharacters(in: .whitespaces),
                    articleNumber: article,
                    designation: row.designation,
                    ean: "",
                    measure: row.measure,
                    unit: row.unit,
                    purchasePrice: row.price,
                    carton: "",
                    productGroup: group))
            }
            sectionArticles.removeAll()
            sectionRows.removeAll()
            pendingDescription.removeAll()
        }

        // Indices of tokens that end a data row (a price whose next token is
        // neither a number nor a unit — i.e. not a Gebinde measure).
        func priceIndices(_ toks: [String]) -> [Int] {
            var result: [Int] = []
            for (i, t) in toks.enumerated() where priceValue(t) != nil {
                let boundary = (i == toks.count - 1)
                    || (!isNumber(toks[i + 1]) && !isUnit(toks[i + 1]))
                if boundary { result.append(i) }
            }
            return result
        }

        func makeRows(_ toks: [String]) {
            let prices = priceIndices(toks)
            if prices.isEmpty {
                let joined = toks.joined(separator: " ")
                if !isPackagingLine(joined) { pendingDescription.append(joined) }
                return
            }
            var start = 0
            for (k, p) in prices.enumerated() {
                let segment = Array(toks[start...p])
                let price = priceValue(segment.last!)!
                var unit = ""
                var measure: [String] = []
                var j = segment.count - 2
                if j >= 0 && isUnit(segment[j]) { unit = segment[j]; j -= 1 }
                if segment.last!.contains("/") { unit = "Stück" }
                while j >= 0 {
                    let t = segment[j]
                    if isNumber(t) || t.lowercased() == "x" { measure.insert(t, at: 0); j -= 1 } else { break }
                }
                var descTokens = Array(segment[0..<max(0, j + 1)])
                if k == 0 {
                    descTokens = pendingDescription + descTokens
                    pendingDescription.removeAll()
                } else {
                    descTokens = stripLeadingColumns(descTokens)
                }
                sectionRows.append(DraftRow(
                    measure: measure.joined(separator: " "),
                    unit: unit,
                    price: price,
                    designation: descTokens.joined(separator: " ").trimmingCharacters(in: .whitespaces)))
                start = p + 1
            }
        }

        for line in lines {
            var toks = line.split(separator: " ").map(String.init)
            var lineArticles: [String] = []
            while let f = toks.first, isArticle(f) { lineArticles.append(f); toks.removeFirst() }
            let rest = toks.joined(separator: " ")
            let hasPrice = toks.contains { priceValue($0) != nil }

            // Section boundary. Articles on the header line belong to the
            // outgoing section if it still needs them (rows > articles so
            // far); otherwise to the incoming section.
            if !rest.isEmpty && !hasPrice && isSectionHeader(rest) {
                if sectionArticles.count < sectionRows.count {
                    sectionArticles.append(contentsOf: lineArticles)
                    flushSection()
                    group = rest
                } else {
                    flushSection()
                    group = rest
                    sectionArticles.append(contentsOf: lineArticles)
                }
                continue
            }

            sectionArticles.append(contentsOf: lineArticles)
            if rest.isEmpty || isBoilerplate(rest) { continue }
            if !hasPrice {
                if !isPackagingLine(rest) { pendingDescription.append(rest) }
                continue
            }
            makeRows(toks)
        }
        flushSection()
        return out
    }
}
