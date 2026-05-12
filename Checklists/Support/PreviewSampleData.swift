//
//  PreviewSampleData.swift
//  Checklists
//

import CoreData
import Foundation

enum PreviewSampleData {

    @MainActor
    static func populate(_ context: NSManagedObjectContext) {
        let alice = AppUser(context: context)
        alice.id = UUID()
        alice.displayName = "Alice"
        alice.fullName = "Alice Müller"
        alice.createdAt = Date()

        let bob = AppUser(context: context)
        bob.id = UUID()
        bob.displayName = "Bob"
        bob.fullName = "Bob Schneider"
        bob.createdAt = Date()

        let acme = Vendor(context: context)
        acme.id = UUID()
        acme.companyName = "ACME GmbH"
        acme.streetAddress = "Hauptstraße 1"
        acme.zipCode = "10115"
        acme.city = "Berlin"
        acme.vendorSince = Calendar.current.date(byAdding: .year, value: -3, to: Date())
        acme.createdAt = Date()

        let info = VendorContactEmail(context: context)
        info.id = UUID()
        info.email = "info@acme.example"
        info.order = 0
        info.vendor = acme

        let support = VendorContactEmail(context: context)
        support.id = UUID()
        support.email = "support@acme.example"
        support.order = 1
        support.vendor = acme

        let cert = VendorCertificate(context: context)
        cert.id = UUID()
        cert.name = "ISO 9001"
        cert.addedAt = Date()
        let pdfBytes = Self.miniPDF
        cert.pdfData = pdfBytes
        cert.byteSize = Int64(pdfBytes.count)
        cert.vendor = acme

        let goodsTemplate = ItemTemplate(context: context)
        goodsTemplate.id = UUID()
        goodsTemplate.name = "Wareneingang"
        goodsTemplate.createdAt = Date()
        goodsTemplate.isArchived = false

        let goodsFields: [(String, CheckKind)] = [
            ("SKU", .text),
            ("Best Before", .date),
            ("Production Date", .date),
            ("Wie erwartet?", .toggle),
            ("Menge", .text),
            ("Gewicht", .text)
        ]
        for (idx, (label, kind)) in goodsFields.enumerated() {
            let f = ItemTemplateField(context: context)
            f.id = UUID()
            f.label = label
            f.kind = kind.rawValue
            f.order = Int16(idx)
            f.template = goodsTemplate
        }

        let preflight = Template(context: context)
        preflight.id = UUID()
        preflight.name = "Pre-flight"
        preflight.createdAt = Date()
        preflight.isArchived = false

        let item1 = TemplateItem(context: context)
        item1.id = UUID()
        item1.order = 0
        item1.itemDescription = "Türen geschlossen"
        item1.kind = CheckKind.toggle.rawValue
        item1.template = preflight

        let item2 = TemplateItem(context: context)
        item2.id = UUID()
        item2.order = 1
        item2.itemDescription = "Kennzeichen"
        item2.kind = CheckKind.text.rawValue
        item2.template = preflight

        let item3 = TemplateItem(context: context)
        item3.id = UUID()
        item3.order = 2
        item3.itemDescription = "Letzte Inspektion"
        item3.kind = CheckKind.date.rawValue
        item3.template = preflight

        let active = ChecklistFactory.makeChecklist(
            from: preflight,
            responsible: alice,
            vendor: acme,
            title: "Flug 4711",
            notes: "Voraus-Check vor Abflug",
            in: context
        )
        _ = active

        let done = ChecklistFactory.makeChecklist(
            from: preflight,
            responsible: bob,
            vendor: acme,
            title: "Flug 4710",
            notes: "Letzter Flug",
            in: context
        )
        if let items = done.items as? Set<ChecklistItem> {
            for item in items {
                switch CheckKind(raw: item.kind) {
                case .toggle: item.boolValue = true
                case .text:   item.textValue = "D-EXAM"
                case .date:   item.dateValue = Date()
                case .composite, .unknown: break
                }
                item.resolvedAt = Date()
            }
        }
        done.isDone = true
        done.completedAt = Date()
        done.updatedAt = Date()

        do {
            try context.save()
        } catch {
            let nsError = error as NSError
            fatalError("Preview seed failed: \(nsError), \(nsError.userInfo)")
        }
    }

    /// Minimal valid PDF (single empty page). Used for preview/test fixtures.
    static let miniPDF: Data = {
        let raw = """
        %PDF-1.4
        1 0 obj<</Type/Catalog/Pages 2 0 R>>endobj
        2 0 obj<</Type/Pages/Count 1/Kids[3 0 R]>>endobj
        3 0 obj<</Type/Page/Parent 2 0 R/MediaBox[0 0 200 200]/Resources<<>>>>endobj
        xref
        0 4
        0000000000 65535 f
        0000000009 00000 n
        0000000051 00000 n
        0000000094 00000 n
        trailer<</Size 4/Root 1 0 R>>
        startxref
        158
        %%EOF
        """
        return Data(raw.utf8)
    }()
}
