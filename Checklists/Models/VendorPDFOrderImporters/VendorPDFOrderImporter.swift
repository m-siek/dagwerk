//
//  VendorPDFOrderImporter.swift
//  Checklists
//

import Foundation
import CoreData

/// Per-vendor PDF order importer. Each conformer parses one vendor's
/// proforma / order-confirmation PDF layout into `CandidateLine`s. The
/// registry below maps `Vendor.importProfile` → concrete importer; adding
/// a vendor means adding one file + one line in `VendorPDFOrderImporterRegistry.all`.
///
/// Profile IDs are shared with `VendorCSVImporterRegistry` — a vendor's
/// single `importProfile` string can light up CSV product import, PDF
/// order import, both, or neither depending on which registries hold a
/// matching importer.
@MainActor
protocol VendorPDFOrderImporter {
    /// Stable identifier matched against `Vendor.importProfile`.
    static var profileID: String { get }

    /// Human-readable label shown in the Vendor editor's profile Picker
    /// (only used as a tie-break; if a CSV importer with the same profile
    /// ID also exists, the CSV importer's displayName wins).
    static var displayName: String { get }

    static func extract(text: String,
                        vendor: Vendor,
                        in context: NSManagedObjectContext) -> [PDFOrderExtractor.CandidateLine]
}

@MainActor
enum VendorPDFOrderImporterRegistry {
    /// Registered importers. Adding a new vendor parser is one line here.
    static let all: [any VendorPDFOrderImporter.Type] = [
        ZielerOrderPDFImporter.self
    ]

    static func importer(forProfile id: String?) -> (any VendorPDFOrderImporter.Type)? {
        guard let trimmed = id?.trimmingCharacters(in: .whitespaces),
              !trimmed.isEmpty else { return nil }
        return all.first { $0.profileID == trimmed }
    }

    static func importer(for vendor: Vendor) -> (any VendorPDFOrderImporter.Type)? {
        importer(forProfile: vendor.importProfile)
    }
}
