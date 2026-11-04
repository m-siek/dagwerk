//
//  ProductImporter.swift
//  Checklists
//

import Foundation
import CoreData

enum ProductImporter {

    struct ProductResult {
        var inserted: Int = 0
        var updated: Int = 0
        var skipped: Int = 0
        var unknownVendors: Set<String> = []
    }

    struct VendorResult {
        var inserted: Int = 0
        var updated: Int = 0
        /// Map from external number (the `hersteller` column in the
        /// Hersteller CSV) to the upserted Vendor entity. Pass this directly
        /// into `importProducts(_:vendors:into:)`.
        var byNumber: [String: Vendor] = [:]
    }

    enum ImportError: Error, LocalizedError {
        case missingHeader
        case noColumnsRecognized

        var errorDescription: String? {
            switch self {
            case .missingHeader:        return "CSV is empty or has no header row."
            case .noColumnsRecognized:  return "Couldn't recognize any expected columns in the header row."
            }
        }
    }

    /// Upserts `Vendor` rows from the Hersteller CSV. Match key is
    /// `externalNumber`; existing matches have their `companyName`
    /// refreshed but other fields (address, emails, certificates, etc.)
    /// are untouched. Returns the number → Vendor map for use in the
    /// product import.
    @MainActor
    static func importVendors(_ csv: String,
                              into context: NSManagedObjectContext) throws -> VendorResult {
        let rows = CSVParser.parse(csv)
        guard rows.count > 1 else { throw ImportError.missingHeader }

        let header = rows[0].map { canonicalize($0) }
        let numberIdx = header.firstIndex(where: { $0 == "hersteller" || $0 == "nr" || $0 == "nummer" })
        let nameIdx   = header.firstIndex(where: { $0 == "name" || $0 == "bezeichnung" })

        guard let numberIdx, let nameIdx else { throw ImportError.noColumnsRecognized }

        // Pre-load existing vendors keyed by externalNumber.
        let existing = try fetchVendorsByExternalNumber(in: context)

        var result = VendorResult()
        let now = Date()

        for row in rows.dropFirst() {
            let number = field(row, numberIdx).trimmingCharacters(in: .whitespacesAndNewlines)
            let name   = field(row, nameIdx).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !number.isEmpty else { continue }

            let vendor: Vendor
            if let match = existing[number] {
                vendor = match
                result.updated += 1
            } else {
                vendor = Vendor(context: context)
                vendor.id = UUID()
                vendor.createdAt = now
                vendor.isActive = true
                vendor.externalNumber = number
                result.inserted += 1
            }
            vendor.companyName = name
            result.byNumber[number] = vendor
        }

        try context.save()
        return result
    }

    /// Imports the Produkte CSV. Upserts on `articleNumber`. Each product's
    /// `vendor` relationship is set from the `hersteller` column (the
    /// number) using the supplied lookup map. The `manufacturer` String
    /// stays in sync as a denormalized cache of the linked vendor's name.
    @MainActor
    static func importProducts(_ csv: String,
                               vendors: [String: Vendor],
                               into context: NSManagedObjectContext) throws -> ProductResult {
        let rows = CSVParser.parse(csv)
        guard rows.count > 1 else { throw ImportError.missingHeader }

        let header = rows[0].map { canonicalize($0) }

        let idxArticle   = header.firstIndex(where: { $0 == "nr" || $0 == "artikelnummer" || $0 == "artikelnr" })
        let idxDesignation = header.firstIndex(where: { $0 == "bezeichnung" })
        let idxEAN       = header.firstIndex(where: { $0 == "ean" })
        let idxMfgArt    = header.firstIndex(where: { $0 == "herstellernr" || $0 == "herstellerartikelnummer" })
        let idxMeasure   = header.firstIndex(where: { $0 == "masszahl" })
        let idxUnit      = header.firstIndex(where: { $0 == "einheit" })
        let idxEK        = header.firstIndex(where: { $0 == "ek" })
        let idxListVK    = header.firstIndex(where: { $0 == "listenvk" })
        let idxVK        = header.firstIndex(where: { $0 == "vk" })
        let idxMwst      = header.firstIndex(where: { $0 == "mwst" })
        let idxPfand     = header.firstIndex(where: { $0 == "pfandkz" || $0 == "pfandkennzeichen" })
        let idxGroup     = header.firstIndex(where: { $0 == "warengruppe" })
        let idxVendor    = header.firstIndex(where: { $0 == "hersteller" })
        let idxLot       = header.firstIndex(where: { $0 == "losekz" || $0 == "losekennzeichen" })
        let idxCarton    = header.firstIndex(where: { $0 == "karton" })

        guard idxArticle != nil || idxDesignation != nil else {
            throw ImportError.noColumnsRecognized
        }

        let existing = try fetchByArticleNumber(in: context)

        var result = ProductResult()
        for row in rows.dropFirst() {
            let articleNumber = field(row, idxArticle).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !articleNumber.isEmpty else {
                result.skipped += 1
                continue
            }

            let now = Date()
            let product: Product
            if let match = existing[articleNumber] {
                product = match
                result.updated += 1
            } else {
                product = Product(context: context)
                product.id = UUID()
                product.createdAt = now
                product.articleNumber = articleNumber
                result.inserted += 1
            }

            product.designation = field(row, idxDesignation)
            product.ean = field(row, idxEAN)
            product.manufacturerArticleNumber = field(row, idxMfgArt)
            product.measure = field(row, idxMeasure)
            product.unit = field(row, idxUnit)
            product.purchasePrice = parseDecimal(field(row, idxEK))
            product.listPrice = parseDecimal(field(row, idxListVK))
            product.salesPrice = parseDecimal(field(row, idxVK))
            product.vatRate = parseDecimal(field(row, idxMwst))
            product.depositCode = field(row, idxPfand)
            product.productGroup = field(row, idxGroup)

            let vendorNumber = field(row, idxVendor).trimmingCharacters(in: .whitespacesAndNewlines)
            if vendorNumber.isEmpty {
                product.vendor = nil
                product.manufacturer = ""
            } else if let vendor = vendors[vendorNumber] {
                product.vendor = vendor
                product.manufacturer = vendor.displayLabel
            } else {
                product.vendor = nil
                product.manufacturer = ""
                result.unknownVendors.insert(vendorNumber)
            }

            product.lotCode = field(row, idxLot)
            product.carton = field(row, idxCarton)
            product.updatedAt = now
        }

        try context.save()
        return result
    }

    // MARK: - BNN price list (data-warehouse article export)

    struct PriceImportResult {
        var totalRows: Int = 0
        var updated: Int = 0
        /// Matched exactly on the stored warehouse article number (seeded by an
        /// earlier run) — the reliable path.
        var matchedByNumber: Int = 0
        /// Matched by name because the product had no warehouse number yet; its
        /// warehouse number is seeded on this run so later runs match by number.
        var matchedByName: Int = 0
        var unmatched: Int = 0
        /// A name that maps to more than one catalogue product — skipped.
        var ambiguous: Int = 0
        /// A name that appears on several file rows carrying *different* article
        /// numbers: those are genuinely different articles (different vendors)
        /// that happen to share a name. Skipped entirely — never guessed.
        var duplicateName: Int = 0
        var noName: Int = 0
        /// Catalogue products that carry no designation and can therefore never
        /// be matched by name — surfaced so the user can see why rows miss.
        var catalogWithoutName: Int = 0
    }

    enum PriceImportError: Error, LocalizedError {
        case unreadable
        case noColumns

        var errorDescription: String? {
            switch self {
            case .unreadable: return "The spreadsheet could not be read."
            case .noColumns:  return "Couldn't find the product-name and price columns (expected a BNN article export)."
            }
        }
    }

    /// Imports a BNN price-list export (the warehouse "Artikel" sheet, already
    /// flattened to rows by `XLSXReader`). Matching is two-tier: first by the
    /// stored `warehouseArticleNumber` (exact, reliable — seeded by an earlier
    /// run), then, for products not yet seeded, by **product name** (the BNN
    /// `Bezeichnung` against our `designation`), normalized case- and
    /// diacritic-insensitively with punctuation/spacing stripped. A name that
    /// maps to more than one catalogue product, or a name carrying more than one
    /// distinct warehouse number in the file, is left untouched (so a wrong
    /// price is never written). On a successful name match the product's
    /// `warehouseArticleNumber` is seeded from the file, so the next run matches
    /// it by number. Never creates products, never touches `articleNumber` or
    /// `manufacturerArticleNumber` (those stay the vendor's). Prices and VAT
    /// overwrite; the remaining text fields (EAN / origin country / product
    /// group / measure) are filled only when currently empty. With `dryRun`,
    /// nothing is mutated or saved — used to preview the match counts.
    @MainActor
    static func importBNNPriceList(rows: [[String]],
                                   dryRun: Bool,
                                   into context: NSManagedObjectContext) throws -> PriceImportResult {
        guard let header = rows.first else { throw PriceImportError.noColumns }
        let lower = header.map { $0.lowercased() }

        func find(_ test: (String) -> Bool) -> Int? { lower.firstIndex(where: test) }
        func tokens(_ s: String) -> [Substring] {
            s.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        }

        let idxArticle = find { $0.contains("artikelnummer") }               // warehouse number (for dedup only)
        let idxSales   = find { $0.contains("regul") }                       // VK regulär
        let idxEK      = find { tokens($0).contains("ek") }                  // 38 EK
        let idxVat     = find { $0.contains("mwst") && $0.contains("%") }    // MwSt %
        let idxDesig   = find { $0.contains("bezeichnung") && !$0.contains("2") }
        let idxGroup   = find { $0.contains("warengruppe") }
        let idxOrigin  = find { $0.contains("herkunftsland") }
        let idxMeasure = find { $0.contains("verkaufseinheit") }
        let idxEanLad  = find { $0.contains("ean") && $0.contains("laden") }
        let idxEanBest = find { $0.contains("ean") && $0.contains("bestell") }

        guard let idxDesig, let idxSales else { throw PriceImportError.noColumns }

        // Catalogue indexed by stored warehouse number (the exact key) and by
        // normalized name (the seeding fallback). A key mapping to more than one
        // product is a collision we must not resolve blindly.
        let all = try context.fetch(Product.fetchRequest())
        var byWarehouse: [String: [Product]] = [:]
        var byName: [String: [Product]] = [:]
        var result = PriceImportResult()
        for product in all {
            let warehouse = (product.warehouseArticleNumber ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !warehouse.isEmpty { byWarehouse[warehouse, default: []].append(product) }
            let name = (product.designation ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { result.catalogWithoutName += 1; continue }
            byName[normalizedName(name), default: []].append(product)
        }

        // Group the file rows by normalized name so a name that carries several
        // *different* warehouse article numbers can be recognized as several
        // distinct articles (sharing only a name) and skipped — never merged,
        // never "last row wins". Identical repeated rows (same name + same
        // number) collapse to one.
        struct FileGroup { var articleNumbers: Set<String> = []; var row: [String] }
        var groups: [String: FileGroup] = [:]
        var order: [String] = []
        for row in rows.dropFirst() {
            result.totalRows += 1
            let name = field(row, idxDesig).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { result.noName += 1; continue }
            let key = normalizedName(name)
            if groups[key] == nil {
                groups[key] = FileGroup(row: row)
                order.append(key)
            }
            let article = field(row, idxArticle).trimmingCharacters(in: .whitespacesAndNewlines)
            if !article.isEmpty { groups[key]?.articleNumbers.insert(article) }
        }

        let now = Date()

        func fillIfEmpty(_ current: String?, _ new: String) -> String? {
            let n = new.trimmingCharacters(in: .whitespacesAndNewlines)
            let isEmpty = (current ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            return (isEmpty && !n.isEmpty) ? n : current
        }

        for key in order {
            guard let group = groups[key] else { continue }

            // Same name, different article numbers → different articles. Skip.
            if group.articleNumbers.count > 1 { result.duplicateName += 1; continue }
            let warehouse = group.articleNumbers.first ?? ""

            // Tier 1: exact match on the stored warehouse number.
            let product: Product
            let byNumber: Bool
            if !warehouse.isEmpty, let hits = byWarehouse[warehouse], !hits.isEmpty {
                guard hits.count == 1, let hit = hits.first else { result.ambiguous += 1; continue }
                product = hit
                byNumber = true
            } else {
                // Tier 2: fall back to the (unique) name match.
                let candidates = byName[key] ?? []
                guard !candidates.isEmpty else { result.unmatched += 1; continue }
                guard candidates.count == 1, let hit = candidates.first else {
                    result.ambiguous += 1
                    continue
                }
                product = hit
                byNumber = false
            }

            result.updated += 1
            if byNumber { result.matchedByNumber += 1 } else { result.matchedByName += 1 }
            if dryRun { continue }

            let row = group.row
            // Seed the warehouse number so the next run matches this product by
            // number instead of by name; mirror it into the PLU when empty (the
            // warehouse number is the shop-floor / till code).
            if !warehouse.isEmpty,
               (product.warehouseArticleNumber ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                product.warehouseArticleNumber = warehouse
            }
            if !warehouse.isEmpty,
               (product.plu ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                product.plu = warehouse
            }
            product.salesPrice = parseDecimal(field(row, idxSales))
            let ek = parseDecimal(field(row, idxEK))
            if ek > 0 { product.purchasePrice = ek }
            let vat = parseDecimal(field(row, idxVat))
            if vat > 0 { product.vatRate = vat }

            product.productGroup  = fillIfEmpty(product.productGroup, field(row, idxGroup))
            product.originCountry = fillIfEmpty(product.originCountry, field(row, idxOrigin))
            product.measure       = fillIfEmpty(product.measure, field(row, idxMeasure))
            let ean = field(row, idxEanLad).isEmpty ? field(row, idxEanBest) : field(row, idxEanLad)
            product.ean           = fillIfEmpty(product.ean, ean)

            product.updatedAt = now
        }

        if !dryRun { try context.save() }
        return result
    }

    /// Case- and diacritic-insensitive name key with all non-alphanumerics
    /// stripped, so "Tofu Natur 200g", "tofu natur 200 g" and "Tofu-Natur, 200G"
    /// collapse to one key. Forgiving by design: an over-merge surfaces as an
    /// `ambiguous` collision (skipped), never as a wrong write.
    static func normalizedName(_ raw: String) -> String {
        raw.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .joined()
    }

    // MARK: - Helpers

    private static func canonicalize(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "_", with: "")
            .replacingOccurrences(of: "-", with: "")
            .replacingOccurrences(of: " ", with: "")
    }

    private static func field(_ row: [String], _ index: Int?) -> String {
        guard let i = index, i < row.count else { return "" }
        return row[i]
    }

    /// Accepts `1.99`, `1,99`, `1.234,56`, `1,234.56`. Returns 0 on garbage.
    static func parseDecimal(_ raw: String) -> Double {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return 0 }

        let comma = trimmed.contains(",")
        let dot   = trimmed.contains(".")

        let normalized: String
        if comma && dot {
            let lastComma = trimmed.lastIndex(of: ",")
            let lastDot   = trimmed.lastIndex(of: ".")
            if let lastComma, let lastDot, lastComma > lastDot {
                normalized = trimmed
                    .replacingOccurrences(of: ".", with: "")
                    .replacingOccurrences(of: ",", with: ".")
            } else {
                normalized = trimmed.replacingOccurrences(of: ",", with: "")
            }
        } else if comma {
            normalized = trimmed.replacingOccurrences(of: ",", with: ".")
        } else {
            normalized = trimmed
        }
        return Double(normalized) ?? 0
    }

    @MainActor
    private static func fetchByArticleNumber(in context: NSManagedObjectContext) throws -> [String: Product] {
        let request = Product.fetchRequest()
        let all = try context.fetch(request)
        var map: [String: Product] = [:]
        for product in all {
            let key = (product.articleNumber ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !key.isEmpty { map[key] = product }
        }
        return map
    }

    @MainActor
    private static func fetchVendorsByExternalNumber(in context: NSManagedObjectContext) throws -> [String: Vendor] {
        let request = Vendor.fetchRequest()
        let all = try context.fetch(request)
        var map: [String: Vendor] = [:]
        for vendor in all {
            guard let key = vendor.externalNumber?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !key.isEmpty else { continue }
            map[key] = vendor
        }
        return map
    }
}
