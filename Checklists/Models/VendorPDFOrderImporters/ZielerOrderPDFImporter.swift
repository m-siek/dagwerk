//
//  ZielerOrderPDFImporter.swift
//  Checklists
//

import Foundation
import CoreData

/// Parses Zieler's "Proforma-Rechnung" / order-confirmation PDFs.
///
/// PDFKit linearizes the same proforma into **three** different shapes for
/// the product header line, depending on cell text-run order:
///
///   Format A: `<artNr> <gesamt> <designation…> <menge> <unit> <preis>`
///   Format B: `<artNr> <menge> <unit> <gesamt> <designation…> <preis>`
///   Split:   `<artNr> [trailing junk OR Charge:]` then later
///            `<menge> <unit> <gesamt> <designation…> <preis>` (or just
///            `<unit> <preis>` for Muster) on a subsequent line.
///
/// The parser anchors on two simple invariants that hold across all three:
///
///   1. The **menge** is the decimal token immediately preceding the
///      unit token. Muster rows have none — they get amount = 0 and are
///      filtered at finalize.
///   2. The **designation** is every non-decimal, non-unit token in the
///      data row, in document order.
///
/// `Charge:` lines drift forward by 0–2 product blocks in the linearized
/// stream. Attach to the current block if it's priced; otherwise fall
/// back to the most recent priced block — but never overwrite an
/// already-set lot, so a Muster's later Charge can't clobber a real one.
enum ZielerOrderPDFImporter: VendorOrderImporter {
    static let profileID = "Zieler"
    static let displayName = "Zieler"

    /// Tokens accepted as the VE / unit column. Case-insensitive.
    private static let unitTokens: Set<String> = [
        "kg", "g", "stck", "stck.", "stk", "stk.", "st.", "stück",
        "beutel", "sack", "karton", "ml", "fl."
    ]

    static func extract(text: String,
                        vendor: Vendor,
                        in context: NSManagedObjectContext) -> PDFOrderExtractor.ExtractedOrder {

        let productByArticle = catalogIndex(vendor: vendor)

        let lines = text
            .split(whereSeparator: { $0.isNewline })
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }

        var out: [PDFOrderExtractor.CandidateLine] = []
        var current: PartialBlock?

        for line in lines {
            guard !line.isEmpty else { continue }

            // Anchor: line starts with a 6–7 digit article number.
            if let (articleNumber, tail) = peelArticleNumber(line) {
                // The tail can be (a) a Charge that drifted forward from
                // the previous block, (b) the inline data row for the new
                // block, or (c) noise like "1 Karton" / "Hinweis: …".
                let trailingCharge = parseChargeValue(tail)
                if let lot = trailingCharge {
                    attachCharge(lot, current: &current, history: &out)
                }
                pushIfFinished(current: &current,
                               into: &out,
                               productByArticle: productByArticle)

                var newBlock = PartialBlock(articleNumber: articleNumber,
                                            rawText: line)
                if trailingCharge == nil {
                    let tailTokens = tokens(of: tail)
                    if let dataRow = parseDataRow(tokens: tailTokens) {
                        newBlock.applyDataRow(dataRow)
                    }
                }
                current = newBlock
                continue
            }

            // Free-standing `Charge: …` line.
            if let lot = parseChargeValue(line) {
                attachCharge(lot, current: &current, history: &out)
                continue
            }

            // Split-block data row: the unit + price are on a later line
            // than the article number. Only apply when the current block
            // still lacks a data row.
            if var cur = current, !cur.hasData {
                if let dataRow = parseDataRow(tokens: tokens(of: line)) {
                    cur.applyDataRow(dataRow)
                    cur.rawText.append("\n")
                    cur.rawText.append(line)
                    current = cur
                }
            }
        }
        pushIfFinished(current: &current,
                       into: &out,
                       productByArticle: productByArticle)
        return PDFOrderExtractor.ExtractedOrder(lines: out)
    }

    // MARK: - Block accumulator

    private struct DataRow {
        let designation: String
        let amount: Double
        let unit: String
    }

    private struct PartialBlock {
        var articleNumber: String
        var designation: String = ""
        var amount: Double = 0
        var unit: String = ""
        var lotCode: String = ""
        var hasData: Bool = false
        var rawText: String

        mutating func applyDataRow(_ row: DataRow) {
            designation = row.designation
            amount = row.amount
            unit = row.unit
            hasData = true
        }
    }

    // MARK: - Line classification

    private static func peelArticleNumber(_ line: String) -> (String, String)? {
        if let spaceIndex = line.firstIndex(of: " ") {
            let head = String(line[line.startIndex..<spaceIndex])
            guard isArticleNumber(head) else { return nil }
            let tail = String(line[line.index(after: spaceIndex)...])
                .trimmingCharacters(in: .whitespaces)
            return (head, tail)
        }
        return isArticleNumber(line) ? (line, "") : nil
    }

    /// Parses a token list as a data row, returning nil if it doesn't
    /// have the `<…> <unit> <… preis>` shape.
    private static func parseDataRow(tokens: [String]) -> DataRow? {
        guard tokens.count >= 2 else { return nil }
        guard let unitIndex = tokens.firstIndex(where: { isUnit($0) }) else { return nil }
        guard let last = tokens.last, isDecimal(last) else { return nil }

        // Menge = first decimal token immediately before the unit, if any.
        let amount: Double
        if unitIndex > 0, isDecimal(tokens[unitIndex - 1]) {
            amount = ProductImporter.parseDecimal(tokens[unitIndex - 1])
        } else {
            amount = 0
        }

        // Designation = every other non-decimal token, in document order.
        let designation = tokens.enumerated()
            .filter { idx, token in idx != unitIndex && !isDecimal(token) }
            .map { $0.element }
            .joined(separator: " ")
        guard !designation.isEmpty else { return nil }

        return DataRow(
            designation: designation,
            amount: amount,
            unit: tokens[unitIndex].lowercased()
        )
    }

    private static func parseChargeValue(_ s: String) -> String? {
        let trimmed = s.trimmingCharacters(in: .whitespaces)
        let prefix = "Charge:"
        guard trimmed.hasPrefix(prefix) else { return nil }
        let value = trimmed
            .dropFirst(prefix.count)
            .trimmingCharacters(in: .whitespaces)
        return value.isEmpty ? nil : String(value)
    }

    // MARK: - Mutation helpers

    /// Attaches a Charge to the most appropriate block: the current one if
    /// it's already priced, otherwise the most recent priced block in
    /// `history`. Never overwrites an existing lot code — a Muster's
    /// late-arriving Charge can't clobber a real product's already-set
    /// value.
    private static func attachCharge(_ lot: String,
                                     current: inout PartialBlock?,
                                     history: inout [PDFOrderExtractor.CandidateLine]) {
        if var cur = current, cur.hasData, cur.lotCode.isEmpty {
            cur.lotCode = lot
            current = cur
            return
        }
        if let lastIdx = history.indices.last,
           history[lastIdx].lotCode.isEmpty {
            history[lastIdx].lotCode = lot
        }
    }

    /// Finalizes the current block: emits it as a CandidateLine when it
    /// has data and a non-zero amount; otherwise drops it (incomplete or
    /// Muster row — user-confirmed not to be imported).
    private static func pushIfFinished(current: inout PartialBlock?,
                                       into out: inout [PDFOrderExtractor.CandidateLine],
                                       productByArticle: [String: NSManagedObjectID]) {
        guard let pending = current else { return }
        defer { current = nil }
        guard pending.hasData, pending.amount > 0 else { return }

        let key = pending.articleNumber.lowercased()
        let matchedID = productByArticle[key]
        out.append(PDFOrderExtractor.CandidateLine(
            rawText: pending.rawText,
            matchedProductID: matchedID,
            matchConfidence: matchedID != nil ? .articleNumber : .none,
            amount: pending.amount,
            articleNumber: pending.articleNumber,
            unit: pending.unit,
            lotCode: pending.lotCode
        ))
    }

    // MARK: - Token primitives

    private static func tokens(of s: String) -> [String] {
        s.split(whereSeparator: { $0.isWhitespace }).map(String.init)
    }

    /// True for 6–7 digit numeric tokens. Restrictive enough to avoid
    /// false positives like the 5-digit customer number (`38589`) and
    /// 8-digit Tarif-Nr. (`08134095`).
    private static func isArticleNumber(_ s: String) -> Bool {
        guard s.count == 6 || s.count == 7 else { return false }
        return s.unicodeScalars.allSatisfy { CharacterSet.decimalDigits.contains($0) }
    }

    private static func isDecimal(_ s: String) -> Bool {
        s.range(of: #"^\d+(?:[,.]\d+)?$"#, options: .regularExpression) != nil
    }

    private static func isUnit(_ s: String) -> Bool {
        unitTokens.contains(s.lowercased())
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
