//
//  ChecklistsTests.swift
//  ChecklistsTests
//
//  Created by Michael Siek on 04.05.26.
//

import Testing
import CoreData
import CryptoKit
@testable import Checklists

@MainActor
struct ChecklistsTests {

    private func makeContext() -> NSManagedObjectContext {
        PersistenceController(inMemory: true).container.viewContext
    }

    private func makeTemplate(in context: NSManagedObjectContext,
                              kinds: [CheckKind]) -> Template {
        let template = Template(context: context)
        template.id = UUID()
        template.name = "Test"
        template.createdAt = Date()
        template.isArchived = false
        for (i, kind) in kinds.enumerated() {
            let item = TemplateItem(context: context)
            item.id = UUID()
            item.order = Int16(i)
            item.itemDescription = "Item \(i)"
            item.kind = kind.rawValue
            item.template = template
        }
        return template
    }

    @Test func emptyChecklistIsNotAllResolved() {
        let context = makeContext()
        let template = makeTemplate(in: context, kinds: [])
        let checklist = ChecklistFactory.makeChecklist(
            from: template, responsible: nil,
            title: "T", notes: "", in: context)
        #expect(ChecklistDoneEvaluator.allResolved(checklist) == false)
    }

    @Test func unresolvedItemBlocksAllResolved() {
        let context = makeContext()
        let template = makeTemplate(in: context, kinds: [.toggle, .text])
        let checklist = ChecklistFactory.makeChecklist(
            from: template, responsible: nil,
            title: "T", notes: "", in: context)
        let items = (checklist.items as? Set<ChecklistItem>) ?? []
        let first = items.sorted { $0.order < $1.order }.first!
        first.boolValue = true
        first.resolvedAt = Date()
        #expect(ChecklistDoneEvaluator.allResolved(checklist) == false)
    }

    @Test func allResolvedWhenEveryItemHasResolvedAt() {
        let context = makeContext()
        let template = makeTemplate(in: context, kinds: [.toggle, .text, .date])
        let checklist = ChecklistFactory.makeChecklist(
            from: template, responsible: nil,
            title: "T", notes: "", in: context)
        let items = (checklist.items as? Set<ChecklistItem>) ?? []
        for item in items { item.resolvedAt = Date() }
        #expect(ChecklistDoneEvaluator.allResolved(checklist))
    }

    @Test func factorySnapshotsTemplateName() {
        let context = makeContext()
        let template = makeTemplate(in: context, kinds: [.toggle])
        template.name = "Original"
        let checklist = ChecklistFactory.makeChecklist(
            from: template, responsible: nil,
            title: "T", notes: "", in: context)
        template.name = "Renamed"
        #expect(checklist.templateName == "Original")
    }

    @Test func factorySnapshotsItemDescriptionAndKind() {
        let context = makeContext()
        let template = makeTemplate(in: context,
                                    kinds: [.toggle, .text, .date])
        let checklist = ChecklistFactory.makeChecklist(
            from: template, responsible: nil,
            title: "T", notes: "", in: context)

        // Mutate template after snapshot — checklist must remain stable.
        for item in (template.items as? Set<TemplateItem>) ?? [] {
            item.itemDescription = "MUTATED"
            item.kind = CheckKind.unknown.rawValue
        }

        let copies = ((checklist.items as? Set<ChecklistItem>) ?? [])
            .sorted { $0.order < $1.order }
        #expect(copies.count == 3)
        #expect(copies.allSatisfy { ($0.itemDescription ?? "").hasPrefix("Item ") })
        #expect(copies.map { CheckKind(raw: $0.kind) } == [.toggle, .text, .date])
    }

    @Test func checkKindParsesRawValuesWithUnknownFallback() {
        #expect(CheckKind(raw: "toggle") == .toggle)
        #expect(CheckKind(raw: "text")   == .text)
        #expect(CheckKind(raw: "date")   == .date)
        #expect(CheckKind(raw: nil)      == .unknown)
        #expect(CheckKind(raw: "future") == .unknown)
    }

    @Test func emailValidatorAcceptsAndRejects() {
        #expect(EmailValidator.isValid("a@b.co"))
        #expect(EmailValidator.isValid("foo.bar+tag@example.org"))
        #expect(!EmailValidator.isValid(""))
        #expect(!EmailValidator.isValid("a@"))
        #expect(!EmailValidator.isValid("@b.co"))
        #expect(!EmailValidator.isValid("a b@c.de"))
        #expect(!EmailValidator.isValid("nodomain"))
        #expect(!EmailValidator.isValid("missing@dot"))
        #expect(!EmailValidator.isValid("trailing.dot@x."))
    }

    @Test func factoryAssignsVendorAndUpdatesInverse() {
        let context = makeContext()
        let template = makeTemplate(in: context, kinds: [.toggle])
        let vendor = Vendor(context: context)
        vendor.id = UUID()
        vendor.companyName = "ACME"
        vendor.createdAt = Date()

        let checklist = ChecklistFactory.makeChecklist(
            from: template,
            responsible: nil,
            vendor: vendor,
            title: "T",
            notes: "",
            in: context)

        #expect(checklist.vendor === vendor)
        let inverse = (vendor.checklists as? Set<Checklist>) ?? []
        #expect(inverse.contains(checklist))
    }

    @Test func factoryAcceptsNilVendor() {
        let context = makeContext()
        let template = makeTemplate(in: context, kinds: [.toggle])
        let checklist = ChecklistFactory.makeChecklist(
            from: template,
            responsible: nil,
            vendor: nil,
            title: "T",
            notes: "",
            in: context)
        #expect(checklist.vendor == nil)
    }

    @Test func vendorCertificatePDFRoundTripsThroughCoreData() throws {
        let context = makeContext()
        let vendor = Vendor(context: context)
        vendor.id = UUID()
        vendor.companyName = "ACME"
        vendor.createdAt = Date()

        let payload = PreviewSampleData.miniPDF
        let originalDigest = SHA256.hash(data: payload)

        let cert = VendorCertificate(context: context)
        cert.id = UUID()
        cert.name = "ISO 9001"
        cert.byteSize = Int64(payload.count)
        cert.addedAt = Date()
        cert.pdfData = payload
        cert.vendor = vendor

        try context.save()
        context.reset()

        let request = VendorCertificate.fetchRequest()
        let fetched = try context.fetch(request)
        #expect(fetched.count == 1)
        let reloaded = try #require(fetched.first)
        let reloadedData = try #require(reloaded.pdfData)
        let reloadedDigest = SHA256.hash(data: reloadedData)
        #expect(reloadedDigest == originalDigest)
        #expect(reloaded.byteSize == Int64(payload.count))
    }
}
