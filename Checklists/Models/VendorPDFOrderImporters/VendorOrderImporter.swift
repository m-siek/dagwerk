//
//  VendorOrderImporter.swift
//  Checklists
//

import Foundation
import CoreData

/// The kind of document an order importer consumes. Shown (localized) in the
/// vendor's order-import profile picker, since the same vendor may send a
/// usable order confirmation, delivery bill, or invoice.
enum OrderDocumentKind {
    case orderConfirmation
    case deliveryBill
    case invoice

    var localizationKey: String {
        switch self {
        case .orderConfirmation: return "orderDoc.orderConfirmation"
        case .deliveryBill: return "orderDoc.deliveryBill"
        case .invoice: return "orderDoc.invoice"
        }
    }
}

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

    /// Vendor label shown in the order-profile Picker (the document kind is
    /// appended, localized, by the picker).
    static var displayName: String { get }

    /// The document type this importer parses (order confirmation / delivery
    /// bill / invoice), shown after the vendor label in the picker.
    static var documentKind: OrderDocumentKind { get }

    /// Cheap signature test: does this text look like the document this importer
    /// parses? Lets the extractor auto-pick the right document-kind parser among
    /// a vendor's importers (e.g. invoice vs. delivery note) regardless of which
    /// one the vendor's profile is set to, so the user needn't switch profiles
    /// per file. Default: false — single-format vendors keep using their profile.
    static func matches(text: String) -> Bool

    /// True when this document is image-based (or its embedded text layer is
    /// unreliable), so the extractor should OCR the rendered pages rather than
    /// trust `PDFDocument.string`. Default: false. The Flensburger delivery note
    /// sets it — the note is a scanned graphic, and a bolt-on OCR layer added by
    /// a third-party tool only scrambles the table into columns.
    static var prefersRenderedText: Bool { get }

    static func extract(text: String,
                        vendor: Vendor,
                        in context: NSManagedObjectContext) -> PDFOrderExtractor.ExtractedOrder
}

extension VendorOrderImporter {
    static func matches(text: String) -> Bool { false }
    static var prefersRenderedText: Bool { false }
}

@MainActor
enum VendorOrderImporterRegistry {
    /// Registered importers. Adding a new vendor parser is one line here.
    static let all: [any VendorOrderImporter.Type] = [
        ZielerOrderPDFImporter.self,
        BodeOrderImporter.self,
        BodeInvoiceOrderImporter.self,
        RieckensOrderPDFImporter.self,
        RieckensOrderConfirmationImporter.self,
        KornkraftOrderImporter.self,
        KornkraftInvoiceImporter.self,
        GutRosenkrantzOrderImporter.self,
        FlensburgerDrageeOrderImporter.self,
        FlensburgerDrageeDeliveryNoteImporter.self,
        SevenTeaInvoiceOrderImporter.self,
        HeyhoInvoiceOrderImporter.self,
        SomaTofuOrderImporter.self,
        AllerLiebeInvoiceOrderImporter.self
    ]

    static func importer(forProfile id: String?) -> (any VendorOrderImporter.Type)? {
        guard let trimmed = id?.trimmingCharacters(in: .whitespaces),
              !trimmed.isEmpty else { return nil }
        return all.first { $0.profileID == trimmed }
    }

    static func importer(for vendor: Vendor) -> (any VendorOrderImporter.Type)? {
        importer(forProfile: vendor.orderImportProfile)
    }

    /// The importer for `vendor` best suited to `text`: among the vendor's own
    /// importers (those sharing the assigned one's `displayName`), the first
    /// whose `matches(text:)` signature fits, else the assigned one. Lets a
    /// vendor that sends both invoices and delivery notes parse either, and lets
    /// the auto-detect flow name the detected document kind. Nil when the vendor
    /// has no order profile.
    static func importer(for vendor: Vendor,
                         matching text: String) -> (any VendorOrderImporter.Type)? {
        if let assigned = importer(for: vendor) {
            let family = all.filter { $0.displayName == assigned.displayName }
            return family.first { $0.matches(text: text) } ?? assigned
        }
        // No order-import profile assigned on the vendor: resolve purely by the
        // document's signature, but only to an importer whose own vendor name
        // matches this vendor's — so a signature can't pull in an unrelated
        // vendor's parser. Lets the auto-detect flow parse a correctly-identified
        // vendor even when nobody set its profile.
        let vendorWords = nameWords("\(vendor.displayName ?? "") \(vendor.companyName ?? "")")
        return all.first { imp in
            imp.matches(text: text) && belongs(imp, to: vendorWords)
        }
    }

    private static func nameWords(_ s: String) -> Set<String> {
        Set(s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { $0.count >= 4 })
    }

    /// True when an importer's display name clearly refers to this vendor: at
    /// least two shared significant words, or one distinctive long one (so
    /// "Flensburger" alone suffices while a short common word never does).
    private static func belongs(_ importer: any VendorOrderImporter.Type,
                                to vendorWords: Set<String>) -> Bool {
        let shared = nameWords(importer.displayName).intersection(vendorWords)
        return shared.count >= 2 || shared.contains { $0.count >= 7 }
    }
}
