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
                product.manufacturer = vendor.companyName ?? ""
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
