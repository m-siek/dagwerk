//
//  VendorOrderImporter.swift
//  Checklists
//

import Foundation
import CoreData

/// Per-vendor order-confirmation importer. Each conformer parses one
/// vendor's confirmation layout — regardless of source format (PDF text or
/// rich-text/HTML-table mail exports, both already flattened to plain text
/// by `PDFOrderExtractor`) — into an `ExtractedOrder`. Adding a vendor means
/// one new file + one line in `VendorOrderImporterRegistry.all`.
///
/// Keyed by `Vendor.orderImportProfile` — a field distinct from the
/// product-list `importProfile`, because a vendor's order-confirmation
/// format is unrelated to its price-list format.
@MainActor
protocol VendorOrderImporter {
    /// Stable identifier matched against `Vendor.orderImportProfile`.
    static var profileID: String { get }

    /// Human-readable label shown in the Vendor editor's order-profile Picker.
    static var displayName: String { get }

    static func extract(text: String,
                        vendor: Vendor,
                        in context: NSManagedObjectContext) -> PDFOrderExtractor.ExtractedOrder
}

@MainActor
enum VendorOrderImporterRegistry {
    /// Registered importers. Adding a new vendor parser is one line here.
    static let all: [any VendorOrderImporter.Type] = [
        ZielerOrderPDFImporter.self,
        BodeOrderImporter.self,
        RieckensOrderPDFImporter.self
    ]

    static func importer(forProfile id: String?) -> (any VendorOrderImporter.Type)? {
        guard let trimmed = id?.trimmingCharacters(in: .whitespaces),
              !trimmed.isEmpty else { return nil }
        return all.first { $0.profileID == trimmed }
    }

    static func importer(for vendor: Vendor) -> (any VendorOrderImporter.Type)? {
        importer(forProfile: vendor.orderImportProfile)
    }
}
