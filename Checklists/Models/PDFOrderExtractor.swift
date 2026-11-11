//
//  PDFOrderExtractor.swift
//  Checklists
//

import Foundation
import CoreData
import PDFKit
#if canImport(AppKit)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif

/// Pulls plain text out of a vendor's order-confirmation PDF and maps each
/// candidate line to the strongest-matching `Product` from the vendor's
/// catalog. The result feeds an interactive review UI; nothing is persisted
/// here.
@MainActor
enum PDFOrderExtractor {

    /// Strength of the auto-match. Higher value = higher confidence.
    enum Confidence: Int, Comparable {
        case none = 0
        case designation
        case mfgArticleNumber
        case articleNumber
        case ean

        static func < (lhs: Confidence, rhs: Confidence) -> Bool {
            lhs.rawValue < rhs.rawValue
        }
    }

    struct CandidateLine: Identifiable, Equatable {
        let id: UUID
        var rawText: String
        var matchedProductID: NSManagedObjectID?
        var matchConfidence: Confidence
        var amount: Double
        /// Article number captured from the source line, even when no
        /// vendor catalog match was found. Vendor-specific PDF importers
        /// populate this; the generic extractor leaves it empty.
        var articleNumber: String
        /// Per-line unit token ("kg", "Stck", ...). Vendor-specific only.
        var unit: String
        /// `Charge:` lot code lifted from a continuation line. Propagated
        /// to `OrderLine.lotCode` on commit when non-empty.
        var lotCode: String
        /// Country of origin captured from the source line (ISO code, e.g.
        /// "IT"). Propagated to `OrderLine.originCountry` on commit when
        /// non-empty. Vendor-specific importers populate this.
        var originCountry: String
        /// EU-organic origin classification captured or derived from the
        /// source line ("EU-Landwirtschaft", "Nicht EU-Landwirtschaft",
        /// "EU-/Nicht EU-Landwirtschaft"). Propagated to
        /// `OrderLine.originClassification` on commit when non-empty.
        var originClassification: String
        /// Product name captured from the source line. Lets the review UI
        /// show unmatched lines and drives inline "add to catalog".
        var designation: String
        /// Pack size captured from the source line ("1kg", "6x400g", ...).
        var measure: String
        /// Carton pack captured from the source line; seeds a quick-created
        /// product's `carton` field. Vendor-specific importers populate this.
        var carton: String
        /// Unit price captured from the source line; seeds a quick-created
        /// product's purchase price. 0 when not available.
        var unitPrice: Double
        /// Best-before / MHD date captured from the source document (e.g. the
        /// Gut Rosenkrantz delivery note prints `MHD: <date>` per line).
        /// Propagated to `OrderLine.bestBefore` on commit when present, winning
        /// over the product default. Nil when the document carries no MHD.
        var bestBefore: Date?
        /// Set when the line's article number matched no vendor/manufacturer
        /// number but *does* equal a catalog product's warehouse article number.
        /// A vendor document never carries the warehouse (internal) number, so
        /// this is a data-entry warning — not a product match — surfaced in the
        /// review UI for manual correction of the catalog.
        var warehouseCollision: Bool

        init(rawText: String,
             matchedProductID: NSManagedObjectID? = nil,
             matchConfidence: Confidence = .none,
             amount: Double = 1,
             articleNumber: String = "",
             unit: String = "",
             lotCode: String = "",
             originCountry: String = "",
             originClassification: String = "",
             designation: String = "",
             measure: String = "",
             carton: String = "",
             unitPrice: Double = 0,
             bestBefore: Date? = nil,
             warehouseCollision: Bool = false) {
            self.id = UUID()
            self.rawText = rawText
            self.matchedProductID = matchedProductID
            self.matchConfidence = matchConfidence
            self.amount = amount
            self.articleNumber = articleNumber
            self.unit = unit
            self.lotCode = lotCode
            self.originCountry = originCountry
            self.originClassification = originClassification
            self.designation = designation
            self.measure = measure
            self.carton = carton
            self.unitPrice = unitPrice
            self.bestBefore = bestBefore
            self.warehouseCollision = warehouseCollision
        }
    }

    /// A parsed order: header metadata plus the candidate line items. Header
    /// fields are empty/nil when the importer (or the generic fallback)
    /// doesn't capture them.
    struct ExtractedOrder {
        var orderNumber: String = ""
        var orderDate: Date? = nil
        var customerNumber: String = ""
        var lines: [CandidateLine]
        /// The text the parse actually ran on (OCR output when the pages were
        /// rendered). Surfaced in the review UI so a mis-parse can be diagnosed.
        var fullText: String = ""
    }

    /// Extracts an order from a vendor's confirmation file. Supports PDF
    /// (`PDFDocument.string`, with Vision OCR fallback for image-only PDFs)
    /// and rich text (`.rtf` / `.rtfd`, read via `NSAttributedString`).
    ///
    /// Returns nil when the file yields no usable text; an `ExtractedOrder`
    /// with an empty `lines` array when there's text but nothing order-like.
    static func extract(_ url: URL,
                        vendor: Vendor,
                        in context: NSManagedObjectContext) async -> ExtractedOrder? {
        guard let (document, layer) = readText(from: url) else { return nil }
        let trimmed = layer.trimmingCharacters(in: .whitespacesAndNewlines)

        // OCR the rendered pages up front when the embedded text can't be
        // trusted:
        //  - the importer matching the layer asks for it (image-based / scrambled
        //    bolt-on OCR layer), or
        //  - the layer is too thin to be a real order (a mostly-image PDF often
        //    carries only a short footer text run; a genuine order has far more),
        //    so the generic parser can't mistake that footer for line items.
        // Routing by signature means this fires even when the vendor has no
        // assigned profile — the OCR text carries the document's keywords.
        let matchingImporter = VendorOrderImporterRegistry.importer(for: vendor, matching: layer)
        let layerTooThin = document != nil && trimmed.count < 400
        if let document,
           (layerTooThin || matchingImporter?.prefersRenderedText == true),
           let ocr = await PDFOCRFallback.recognize(document: document) {
            let viaOCR = order(fromText: ocr, vendor: vendor, in: context)
            if !viaOCR.lines.isEmpty { return viaOCR }
        }

        if !trimmed.isEmpty {
            let parsed = order(fromText: layer, vendor: vendor, in: context)
            if !parsed.lines.isEmpty { return parsed }
            // Text layer present but nothing parseable — e.g. a mostly-image
            // PDF whose only real text is a footer run, or a bolt-on OCR layer
            // that linearizes the item table into scrambled columns. Vision OCR
            // of the rendered pages reads cleaner, so retry on it.
            if let document, let ocr = await PDFOCRFallback.recognize(document: document) {
                let viaOCR = order(fromText: ocr, vendor: vendor, in: context)
                if !viaOCR.lines.isEmpty { return viaOCR }
            }
            // Return the (empty) text-layer parse so the caller reports it.
            return parsed
        }
        // No text layer at all — scanned / image-only PDF.
        guard let document, let ocr = await PDFOCRFallback.recognize(document: document) else {
            return nil
        }
        return order(fromText: ocr, vendor: vendor, in: context)
    }

    /// Reads a vendor file's text without parsing it: the embedded PDF text
    /// layer (plus the `PDFDocument` for optional OCR), or a rich-text / xlsx
    /// file's flattened text. Returns nil when the file can't be opened at all.
    /// Lets the auto-detect flow identify the vendor before committing to a parse.
    static func readText(from url: URL) -> (document: PDFDocument?, text: String)? {
        switch url.pathExtension.lowercased() {
        case "rtf", "rtfd":
            guard let text = readRichText(url) else { return nil }
            return (nil, text)
        case "xlsx":
            guard let rows = XLSXReader.firstSheetRows(at: url) else { return nil }
            // Flatten the first sheet to tab-separated rows (cell newlines/tabs
            // folded to spaces) so a vendor importer can read it by column.
            let text = rows.map { row in
                row.map { $0.replacingOccurrences(of: "\n", with: " ")
                            .replacingOccurrences(of: "\t", with: " ") }
                    .joined(separator: "\t")
            }.joined(separator: "\n")
            return (nil, text)
        default:
            guard let document = PDFDocument(url: url) else { return nil }
            return (document, document.string ?? "")
        }
    }

    /// Picks the parser for `text` and runs it. A registered vendor profile wins
    /// over the generic fallback; among a vendor's own importers (same
    /// `displayName`) the one whose `matches(text:)` signature fits is chosen, so
    /// a vendor that sends both invoices and delivery notes parses either without
    /// the user switching the profile.
    static func order(fromText text: String,
                      vendor: Vendor,
                      in context: NSManagedObjectContext) -> ExtractedOrder {
        var result: ExtractedOrder
        if let chosen = VendorOrderImporterRegistry.importer(for: vendor, matching: text) {
            result = chosen.extract(text: text, vendor: vendor, in: context)
        } else {
            result = ExtractedOrder(lines: extractFromText(text, vendor: vendor))
        }
        flagWarehouseCollisions(&result.lines, for: vendor)
        result.fullText = text
        return result
    }

    /// Flags any unmatched line whose article number equals a catalog product's
    /// warehouse (internal) number. A vendor document never prints the warehouse
    /// number, so such a collision means the catalog data is mixed up (e.g. the
    /// warehouse number was entered in the vendor-number field). It is reported,
    /// not matched — the user fixes the product and re-imports.
    private static func flagWarehouseCollisions(_ lines: inout [CandidateLine],
                                                for vendor: Vendor) {
        let index = catalogIndex(for: vendor)
        guard !index.byWarehouse.isEmpty else { return }
        for i in lines.indices where lines[i].matchedProductID == nil {
            let key = lines[i].articleNumber
                .trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !key.isEmpty, index.byWarehouse[key] != nil {
                lines[i].warehouseCollision = true
            }
        }
    }

    /// Flattens a rich-text file (`.rtf` bundle or `.rtfd` package) to plain
    /// text. The image cells Apple Mail embeds surface as U+FFFC object
    /// replacement characters; importers strip those.
    private static func readRichText(_ url: URL) -> String? {
        guard let attributed = try? NSAttributedString(
            url: url, options: [:], documentAttributes: nil) else { return nil }
        return attributed.string
    }

    // MARK: - Vendor catalog matching (article number, manufacturer fallback)

    /// Article-number lookup tables for one vendor's catalog.
    struct CatalogIndex {
        var byArticle: [String: NSManagedObjectID] = [:]
        var byManufacturer: [String: NSManagedObjectID] = [:]
        /// Warehouse (internal) numbers. Never used to *match* an imported line —
        /// vendor documents don't carry them — only to flag a data-entry error
        /// when a document number collides with one (see `warehouseCollision`).
        var byWarehouse: [String: NSManagedObjectID] = [:]
    }

    static func catalogIndex(for vendor: Vendor) -> CatalogIndex {
        var index = CatalogIndex()
        guard let products = vendor.products as? Set<Product> else { return index }
        for product in products where !product.isArchived {
            let article = (product.articleNumber ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !article.isEmpty, index.byArticle[article] == nil {
                index.byArticle[article] = product.objectID
            }
            let manufacturer = (product.manufacturerArticleNumber ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !manufacturer.isEmpty, index.byManufacturer[manufacturer] == nil {
                index.byManufacturer[manufacturer] = product.objectID
            }
            let warehouse = (product.warehouseArticleNumber ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !warehouse.isEmpty, index.byWarehouse[warehouse] == nil {
                index.byWarehouse[warehouse] = product.objectID
            }
        }
        return index
    }

    /// Matches an order line's article number against a vendor's catalog:
    /// first the product article number (strong), then the manufacturer
    /// article number (fallback). The fallback fires when the vendor's order
    /// number is stored on the catalog product as its manufacturer article
    /// number — the display names then usually differ, so the review UI
    /// treats it as a suggestion for the user to confirm.
    static func match(articleNumber: String,
                      in index: CatalogIndex) -> (id: NSManagedObjectID?, confidence: Confidence) {
        let key = articleNumber.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !key.isEmpty else { return (nil, .none) }
        if let id = index.byArticle[key] { return (id, .articleNumber) }
        if let id = index.byManufacturer[key] { return (id, .mfgArticleNumber) }
        return (nil, .none)
    }

    /// Name-based match for vendors whose documents carry no usable article
    /// number (e.g. 7Tea): matches the given line text against the vendor's
    /// catalog by EAN / article number / product designation tokens. Returns a
    /// `.designation`-confidence hit for a name match, which the review UI shows
    /// as a suggestion to confirm.
    static func matchByDesignation(_ text: String,
                                   in vendor: Vendor) -> (id: NSManagedObjectID?, confidence: Confidence) {
        let products = (vendor.products as? Set<Product>)?.filter { !$0.isArchived } ?? []
        return bestMatch(for: text, in: products)
    }

    /// Pure-text variant — useful for unit tests and for the OCR pipeline.
    static func extractFromText(_ raw: String,
                                vendor: Vendor) -> [CandidateLine] {
        let logicalLines = mergeContinuationLines(
            raw
                .split(whereSeparator: { $0.isNewline })
                .map { $0.trimmingCharacters(in: .whitespaces) }
        )
            .filter { isPlausibleOrderLine($0.merged) }

        let products: [Product] = (vendor.products as? Set<Product>).map { set in
            Array(set.filter {
                !$0.isArchived
                    && (!($0.designation ?? "").isEmpty || !($0.articleNumber ?? "").isEmpty)
            })
        } ?? []

        return logicalLines.map { logical in
            let (productID, confidence) = bestMatch(for: logical.merged,
                                                    in: products)
            let amount = extractAmount(from: logical.head)
            return CandidateLine(
                rawText: logical.display,
                matchedProductID: productID,
                matchConfidence: confidence,
                amount: amount
            )
        }
    }

    // MARK: - Continuation-line merging

    private struct LogicalLine {
        /// First physical line (the one with the description + index +
        /// usually the quantity columns). Used for amount extraction.
        let head: String
        /// Full merged text — used for matching (article number on the
        /// continuation line is now visible to the matcher).
        let merged: String
        /// User-visible string. Same as `merged` but with newline
        /// separators between the merged pieces so the review UI can keep
        /// it readable.
        let display: String
    }

    /// Groups physical lines into logical product-block lines. A line is a
    /// continuation of the previous one when it starts with "Artikelnr",
    /// "Art-Nr", "Art.-Nr", or similar — i.e. the metadata for the
    /// preceding description row.
    private static func mergeContinuationLines(_ physical: [String]) -> [LogicalLine] {
        var result: [LogicalLine] = []
        for line in physical {
            guard !line.isEmpty else { continue }
            if isContinuation(line), let previous = result.popLast() {
                result.append(LogicalLine(
                    head: previous.head,
                    merged: previous.merged + " " + line,
                    display: previous.display + "\n" + line
                ))
            } else {
                result.append(LogicalLine(head: line, merged: line, display: line))
            }
        }
        return result
    }

    /// True if this line is metadata that belongs to the preceding line —
    /// e.g. "Artikelnr.: 10523".
    private static func isContinuation(_ line: String) -> Bool {
        let lower = line.lowercased()
        let needles = ["artikelnr", "art-nr", "art.-nr", "art.nr", "sku:", "ean:"]
        return needles.contains { lower.hasPrefix($0) }
    }

    // MARK: - Filtering

    /// Heuristic: drop empty / very short lines and obvious headers.
    private static func isPlausibleOrderLine(_ line: String) -> Bool {
        guard line.count > 3 else { return false }
        // Lines that are entirely uppercase letters + spaces are usually
        // section headers.
        let alphaOnly = line.unicodeScalars.allSatisfy {
            CharacterSet.letters.contains($0) || $0 == " " || $0 == "-"
        }
        if alphaOnly && line == line.uppercased() && line.count > 6 {
            return false
        }
        return true
    }

    // MARK: - Matching

    private static func bestMatch(for line: String,
                                  in products: [Product])
    -> (NSManagedObjectID?, Confidence) {
        let lowerLine = line.lowercased()
        var best: (Product, Confidence)? = nil

        for product in products {
            let confidence = matchConfidence(line: line,
                                             lowerLine: lowerLine,
                                             product: product)
            guard confidence != .none else { continue }
            if best == nil || confidence > best!.1 {
                best = (product, confidence)
            }
        }
        return (best?.0.objectID, best?.1 ?? .none)
    }

    private static func matchConfidence(line: String,
                                        lowerLine: String,
                                        product: Product) -> Confidence {
        if let ean = product.ean,
           ean.count >= 8,
           line.contains(ean) {
            return .ean
        }
        if let nr = product.articleNumber,
           !nr.isEmpty,
           wholeWordContains(line, needle: nr) {
            return .articleNumber
        }
        if let mfgNr = product.manufacturerArticleNumber,
           !mfgNr.isEmpty,
           wholeWordContains(line, needle: mfgNr) {
            return .mfgArticleNumber
        }
        if let designation = product.designation,
           !designation.isEmpty {
            // Tokenize and require all tokens > 3 chars to appear in the
            // line (case-insensitive). Stops "Tomate" from matching
            // "Tomatensaft" rows when "Tomatensaft" is also a product, but
            // "Tomatensaft" matches a "Tomatensaft 0,5l" line.
            let tokens = designation
                .lowercased()
                .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
                .filter { $0.count > 3 }
            guard !tokens.isEmpty else { return .none }
            if tokens.allSatisfy({ lowerLine.contains($0) }) {
                return .designation
            }
        }
        return .none
    }

    /// Substring match that requires the needle to be a stand-alone token
    /// (bordered by non-alphanumerics) — keeps "10523" from matching inside
    /// "1052301".
    private static func wholeWordContains(_ haystack: String,
                                          needle: String) -> Bool {
        let pattern = "(?<![0-9A-Za-z])" + NSRegularExpression.escapedPattern(for: needle) + "(?![0-9A-Za-z])"
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return haystack.contains(needle)
        }
        let range = NSRange(haystack.startIndex..., in: haystack)
        return regex.firstMatch(in: haystack, range: range) != nil
    }

    // MARK: - Amount heuristic

    /// Looks for a quantity in the head line. Strategy:
    ///   1. First "<number> <unit>" pair (kg, g, l, Liter, Stk, Stück,
    ///      Karton, Pkg, ml). Highest signal — that IS the quantity.
    ///   2. Fallback: walk numeric tokens, skipping the leading row index,
    ///      EAN/SKU-length numbers, and 1900..2100 years.
    ///   3. Final fallback: 1 (the most common "1 Karton" case).
    private static func extractAmount(from line: String) -> Double {
        if let qty = extractQuantityWithUnit(from: line) {
            return qty
        }

        let pattern = "[0-9]+([\\.,][0-9]+)?"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return 1 }
        let range = NSRange(line.startIndex..., in: line)
        let matches = regex.matches(in: line, range: range)

        for (index, match) in matches.enumerated() {
            guard let r = Range(match.range, in: line) else { continue }
            let token = String(line[r])
            // Skip the very first numeric token if it sits at the very
            // start of the line — that's almost always a row index in PDF
            // tables ("1 Haferflocken …").
            if index == 0, match.range.location <= 1 {
                continue
            }
            // Skip very long numerics — likely EAN / SKU / phone / IBAN.
            if token.replacingOccurrences(of: ",", with: "")
                .replacingOccurrences(of: ".", with: "")
                .count >= 7 {
                continue
            }
            // Skip 4-digit numbers that look like years (1900..2100).
            if token.count == 4, let v = Int(token), v >= 1900, v <= 2100 {
                continue
            }
            let value = ProductImporter.parseDecimal(token)
            if value > 0 { return value }
        }
        return 1
    }

    /// Looks for the LAST `<number> <unit>` pair on the line. In a tabular
    /// PDF row like
    ///     "1 Haferflocken fein Bioland 25 kg 75,000 kg 1,57 7,00 117,75"
    /// the package size ("25 kg") sits inside the description and the
    /// order quantity ("75,000 kg") sits in the rightmost data column —
    /// always after the description. Picking the last match dodges the
    /// description's embedded number reliably.
    ///
    /// Recognises common German units used in order PDFs.
    private static func extractQuantityWithUnit(from line: String) -> Double? {
        let units = ["kg", "g", "Stk", "Stück", "St\u{00fc}ck", "Stk.",
                     "Karton", "Pkg", "Paket",
                     "Liter", "ml", "l"]
        let unitAlt = units.map { NSRegularExpression.escapedPattern(for: $0) }.joined(separator: "|")
        let pattern = "([0-9]+(?:[\\.,][0-9]+)?)\\s*(?:\(unitAlt))(?:[^A-Za-z\u{00c0}-\u{017f}]|$)"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(line.startIndex..., in: line)
        let matches = regex.matches(in: line, range: range)
        guard let match = matches.last,
              match.numberOfRanges >= 2,
              let numRange = Range(match.range(at: 1), in: line) else {
            return nil
        }
        let token = String(line[numRange])
        let value = ProductImporter.parseDecimal(token)
        return value > 0 ? value : nil
    }
}
