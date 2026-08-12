//
//  VendorPDFProductImporter.swift
//  Checklists
//

import Foundation
import CoreData

/// Per-vendor PDF *product-list* importer. Each conformer parses one
/// vendor's price-/product-list PDF layout into `PDFProductExtractor.CandidateRow`s.
/// The registry maps `Vendor.importProfile` → concrete importer; adding a
/// vendor means one new file + one line in `VendorPDFProductImporterRegistry.all`.
///
/// Mirrors `VendorPDFOrderImporter` (order PDFs) and `VendorCSVProductImporter`
/// (product CSVs). Profile IDs are shared across all three registries — a
/// vendor's single `importProfile` string can light up any combination of
/// them depending on which registries hold a matching importer.
///
/// When no importer matches, `PDFProductExtractor` falls back to its generic
/// heuristic engine.
@MainActor
protocol VendorPDFProductImporter {
    /// Stable identifier matched against `Vendor.importProfile`.
    static var profileID: String { get }

    /// Human-readable label shown in the Vendor editor's profile Picker.
    static var displayName: String { get }

    /// Parses the PDF's extracted text into draft rows. Existing-product
    /// annotation (insert-vs-update) is applied by the caller afterward.
    static func extract(text: String,
                        vendor: Vendor,
                        in context: NSManagedObjectContext) -> [PDFProductExtractor.CandidateRow]
}

@MainActor
enum VendorPDFProductImporterRegistry {
    /// Registered importers. Adding a new vendor parser is one line here.
    static let all: [any VendorPDFProductImporter.Type] = [
        GutRosenkrantzPDFImporter.self
    ]

    static func importer(forProfile id: String?) -> (any VendorPDFProductImporter.Type)? {
        guard let trimmed = id?.trimmingCharacters(in: .whitespaces),
              !trimmed.isEmpty else { return nil }
        return all.first { $0.profileID == trimmed }
    }

    static func importer(for vendor: Vendor) -> (any VendorPDFProductImporter.Type)? {
        importer(forProfile: vendor.importProfile)
    }
}
