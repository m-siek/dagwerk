//
//  BodeInvoiceOrderImporter.swift
//  Checklists
//

import Foundation
import CoreData

/// Parses a Bode Naturkost "Rechnung" (invoice) PDF. Unlike the order
/// confirmation, the invoice prints per-line batch data — lot, MHD and country
/// of origin — so it's the richer document for goods receipt.
///
/// `PDFDocument.string` reflows the item table: the article number + prices,
/// the designation (which can wrap onto several lines), the `Gesamt:` quantity
/// and the `Charge.Split-Nr.` line all land separately, and a wrapped
/// designation pushes the article number into the middle of its block. So this
/// parser does NOT rely on line order. It anchors each item on the reliable
/// per-item `BN<n>.<split>` charge line — which carries lot, MHD, the delivered
/// quantity and often the origin — and attributes it to the nearest preceding
/// article/price line:
///
///     75051 2,000Beutel 19,79000 39,58 (H)   ← article + Menge + Einzelpreis + Wert
///     Paranuss-Stücke bio 1kg                 ← Bezeichnung
///     Gesamt: 2,000 BT
///     BN60981.0 26.03.28 2,000 Beutel Ursprung: Bolivien   ← lot · MHD · qty · origin
///     Zolltarifnummer: 08012200               ← ignored
///
/// The origin token may trail the charge line or sit on the next
/// `Ursprung:/Herkunft:` line; its EU/non-EU classification is derived from the
/// country name. The `Versandpauschale` fee has no charge line and is skipped.
enum BodeInvoiceOrderImporter: VendorOrderImporter {
    static let profileID = "BodeInvoice"
    static let displayName = "Bode Naturkost"
    static let documentKind: OrderDocumentKind = .invoice

    /// `<article> [<Menge>] <Einzelpreis(5dp)> <Wert(2dp)>` — the article/price
    /// line. Menge is optional (kg items print it on its own `1Kolli` line) and
    /// the trailing `(H)/(V)` can wrap away, so neither is required here.
    private static let articlePattern =
        "^([0-9]{4,6})\\s+(?:[0-9]+,[0-9]{3}\\S*\\s+)?([0-9]+,[0-9]{5})\\s+[0-9]{1,3}(?:\\.[0-9]{3})*,[0-9]{2}"

    /// `BN<n>.<split> <DD.MM.YY> <qty> <unit> [Ursprung/Herkunft: <country>]`.
    private static let chargePattern =
        "^(BN[0-9]+\\.[0-9]+)\\s+([0-9]{2}\\.[0-9]{2}\\.[0-9]{2})\\s+([0-9]+,[0-9]{3})\\s*([A-Za-z\\u00e4\\u00f6\\u00fc]+)(?:\\s+(?:Ursprung|Herkunft):\\s*(.+))?$"

    private static let originPattern = "^(?:Ursprung|Herkunft):\\s*(.+)$"

    static func extract(text: String,
                        vendor: Vendor,
                        in context: NSManagedObjectContext) -> PDFOrderExtractor.ExtractedOrder {
        let catalog = PDFOrderExtractor.catalogIndex(for: vendor)
        let lines = text
            .split(whereSeparator: { $0.isNewline })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }

        var result = PDFOrderExtractor.ExtractedOrder(lines: [])
        result.orderNumber = labelledValue("Auftrag-Nr.:", in: lines)
        result.customerNumber = labelledValue("Kunden-Nr.:", in: lines)
        result.orderDate = headerDate(in: lines)

        var candidates: [PDFOrderExtractor.CandidateLine] = []
        var article = ""
        var unitPrice = 0.0
        var designation: [String] = []
        var collecting = false

        for (index, line) in lines.enumerated() {
            if let g = capture(articlePattern, in: line) {
                article = g[0]
                unitPrice = ProductImporter.parseDecimal(g[1])
                designation = designationBefore(articleIndex: index, in: lines)
                collecting = true
                continue
            }
            if line.hasPrefix("Gesamt:") { collecting = false }

            if let g = capture(chargePattern, in: line) {
                collecting = false
                guard !article.isEmpty else { continue }
                var origin = g.count >= 5 ? g[4].trimmingCharacters(in: .whitespaces) : ""
                if origin.isEmpty, index + 1 < lines.count,
                   let next = capture(originPattern, in: lines[index + 1])?.first {
                    origin = next.trimmingCharacters(in: .whitespaces)
                }
                let classification = OriginClassifier.classification(forCountry: origin) ?? ""
                let matched = PDFOrderExtractor.match(articleNumber: article, in: catalog)
                let name = designation.joined(separator: " ")
                candidates.append(PDFOrderExtractor.CandidateLine(
                    rawText: "\(article) \(name) \(g[2]) \(g[3])",
                    matchedProductID: matched.id,
                    matchConfidence: matched.confidence,
                    amount: ProductImporter.parseDecimal(g[2]),
                    articleNumber: article,
                    unit: g[3],
                    lotCode: g[0],
                    originCountry: origin,
                    originClassification: classification,
                    designation: name,
                    unitPrice: unitPrice,
                    bestBefore: LabelDateParser.firstDate(in: g[1])))
                continue
            }

            if collecting, isDesignationLine(line) {
                designation.append(line)
            }
        }

        result.lines = candidates
        return result
    }

    /// A Bezeichnung fragment: has a letter and isn't a `1Kolli`/`1Verkaufseinheit`
    /// quantity token, a lone `(H)`/`(V)` tax marker, or other table noise.
    private static func isDesignationLine(_ line: String) -> Bool {
        if line.range(of: "[A-Za-z]", options: .regularExpression) == nil { return false }
        if isProductNote(line) { return false }
        if line.range(of: "^\\([A-Z]\\)$", options: .regularExpression) != nil { return false }
        if line.range(of: "^[0-9]+\\s*(Kolli|Verkaufse|Packung|Beutel)", options: .regularExpression) != nil {
            return false
        }
        let noise = ["Zolltarifnummer", "Gesamt", "Ursprung", "Herkunft", "Artikel",
                     "Bezeichnung", "Charge", "MHD", "Horst Bode", "Rechnung"]
        return !noise.contains { line.hasPrefix($0) }
    }

    /// A free-text product note printed between items, e.g. "Diese Hanfsamen
    /// dürfen nicht zur Aussaat verwendet werden." It belongs to no article, but
    /// sits exactly where a wrapped designation would, so `designationBefore`
    /// would otherwise sweep it into the *next* item's name. Notes are whole
    /// sentences and designation fragments are not, so a closing full stop plus
    /// several words tells them apart.
    private static func isProductNote(_ line: String) -> Bool {
        line.hasSuffix(".") && line.split(separator: " ").count >= 4
    }

    /// Reconstructs the designation fragment that reflows *above* the article
    /// line. This only happens when a long name wraps, in which case the Menge
    /// column (`1Kolli`) sits directly before the article number — so requiring
    /// that token keeps stray lines (e.g. a product note printed before the next
    /// item) out.
    private static func designationBefore(articleIndex: Int, in lines: [String]) -> [String] {
        guard articleIndex >= 1, isMengeToken(lines[articleIndex - 1]) else { return [] }
        var parts: [String] = []
        var i = articleIndex - 2
        while i >= 0, isDesignationLine(lines[i]) {
            parts.insert(lines[i], at: 0)
            i -= 1
        }
        return parts
    }

    private static func isMengeToken(_ line: String) -> Bool {
        line.range(of: "^[0-9]+(?:,[0-9]{3})?\\s*(Kolli|Verkaufse\\w*|Beutel|Packung|St\\u00fcck|Dose|Glas|Karton|Kiste)",
                   options: .regularExpression) != nil
    }

    // MARK: - Header

    private static func labelledValue(_ label: String, in lines: [String]) -> String {
        for (i, line) in lines.enumerated() where line.hasPrefix(label) {
            if let inline = capture("\(NSRegularExpression.escapedPattern(for: label))\\s*([0-9][0-9.]*)", in: line)?.first,
               !inline.isEmpty {
                return inline
            }
            if i + 1 < lines.count,
               lines[i + 1].range(of: "^[0-9]+$", options: .regularExpression) != nil {
                return lines[i + 1]
            }
        }
        return ""
    }

    private static func headerDate(in lines: [String]) -> Date? {
        guard let line = lines.first(where: { $0.hasPrefix("Rechnungsdatum") }),
              let raw = capture("([0-9]{2}\\.[0-9]{2}\\.[0-9]{2,4})", in: line)?.first
        else { return nil }
        return LabelDateParser.firstDate(in: raw)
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
