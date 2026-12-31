//
//  ChecklistsTests.swift
//  ChecklistsTests
//
//  Created by Michael Siek on 04.05.26.
//

import Testing
import CoreData
import CryptoKit
import CoreGraphics
import CloudKit
import ImageIO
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

    @Test func checkKindParsesCompositeRawValue() {
        #expect(CheckKind(raw: "composite") == .composite)
        #expect(!CheckKind.selectableCases.contains(.composite))
    }

    @Test func adHocFactorySnapshotsTemplateNameAndFields() {
        let context = makeContext()

        let template = ItemTemplate(context: context)
        template.id = UUID()
        template.name = "Wareneingang"
        template.createdAt = Date()
        template.isArchived = false
        let fieldDefs: [(String, CheckKind)] = [
            ("SKU", .text),
            ("Best Before", .date),
            ("Wie erwartet?", .toggle)
        ]
        for (idx, (label, kind)) in fieldDefs.enumerated() {
            let f = ItemTemplateField(context: context)
            f.id = UUID()
            f.label = label
            f.kind = kind.rawValue
            f.order = Int16(idx)
            f.template = template
        }

        let parentTemplate = makeTemplate(in: context, kinds: [.toggle])
        let checklist = ChecklistFactory.makeChecklist(
            from: parentTemplate, responsible: nil,
            title: "T", notes: "", in: context)

        let item = AdHocItemFactory.append(template, to: checklist, in: context)

        // Mutate the source template *after* the snapshot — fields & name
        // on the live ChecklistItem should remain stable.
        template.name = "RENAMED"
        for f in (template.fields as? Set<ItemTemplateField>) ?? [] {
            f.label = "MUTATED"
        }

        #expect(item.itemDescription == "Wareneingang")
        #expect(item.kind == CheckKind.composite.rawValue)
        #expect(item.isAdHoc)
        #expect(item.checklist === checklist)

        let copies = ((item.fields as? Set<ChecklistItemField>) ?? [])
            .sorted { $0.order < $1.order }
        #expect(copies.count == 3)
        #expect(copies.map { $0.label } == ["SKU", "Best Before", "Wie erwartet?"])
        #expect(copies.map { CheckKind(raw: $0.kind) } == [.text, .date, .toggle])
    }

    @Test func compositeItemResolvesWithPartialData() throws {
        let context = makeContext()

        let template = ItemTemplate(context: context)
        template.id = UUID()
        template.name = "Wareneingang"
        template.createdAt = Date()
        template.isArchived = false
        let fieldDefs: [(String, CheckKind)] = [
            ("SKU", .text),
            ("Best Before", .date),
            ("OK?", .toggle)
        ]
        for (idx, (label, kind)) in fieldDefs.enumerated() {
            let f = ItemTemplateField(context: context)
            f.id = UUID()
            f.label = label
            f.kind = kind.rawValue
            f.order = Int16(idx)
            f.template = template
        }

        let parentTemplate = makeTemplate(in: context, kinds: [.toggle])
        let checklist = ChecklistFactory.makeChecklist(
            from: parentTemplate, responsible: nil,
            title: "T", notes: "", in: context)
        let item = AdHocItemFactory.append(template, to: checklist, in: context)

        // Fill SKU only, leave date + toggle empty
        let fields = ((item.fields as? Set<ChecklistItemField>) ?? [])
            .sorted { $0.order < $1.order }
        var values: [UUID: CompositeFieldValue] = [:]
        let skuID = try #require(fields[0].id)
        values[skuID] = CompositeFieldValue(text: "SKU-1234",
                                            date: Date(),
                                            dateActive: false,
                                            toggle: nil)
        CompositeItemEditor.apply(values: values, to: item)
        item.resolvedAt = Date()
        try context.save()

        let resolved = try #require(fields.first)
        #expect(resolved.textValue == "SKU-1234")
        #expect(fields[1].dateValue == nil)
        #expect(fields[2].textValue == nil) // toggle marker absent
        #expect(item.resolvedAt != nil)
        #expect(CompositeItemEditor.filledFieldCount(item) == 1)
    }

    @Test func csvParserHandlesCommaDelimiter() {
        let rows = CSVParser.parse("a,b,c\n1,2,3")
        #expect(rows == [["a","b","c"], ["1","2","3"]])
    }

    @Test func csvParserAutoDetectsSemicolon() {
        let rows = CSVParser.parse("a;b;c\n1;2;3")
        #expect(rows == [["a","b","c"], ["1","2","3"]])
    }

    @Test func csvParserHandlesQuotedFieldsWithEmbeddedDelimiters() {
        let rows = CSVParser.parse("\"foo, bar\";baz\nx;y")
        #expect(rows == [["foo, bar","baz"], ["x","y"]])
    }

    @Test func csvParserHandlesEscapedQuotes() {
        let rows = CSVParser.parse("\"He said \"\"hi\"\"\";next")
        #expect(rows == [["He said \"hi\"", "next"]])
    }

    @Test func csvParserHandlesCRLFAndBOM() {
        let raw = "\u{FEFF}a;b;c\r\n1;2;3\r\n"
        let rows = CSVParser.parse(raw)
        #expect(rows == [["a","b","c"], ["1","2","3"]])
    }

    @Test func parseDecimalHandlesGermanAndUSStyles() {
        #expect(ProductImporter.parseDecimal("1,99") == 1.99)
        #expect(ProductImporter.parseDecimal("1.99") == 1.99)
        #expect(ProductImporter.parseDecimal("1.234,56") == 1234.56)
        #expect(ProductImporter.parseDecimal("1,234.56") == 1234.56)
        #expect(ProductImporter.parseDecimal("3,45  ") == 3.45)
        #expect(ProductImporter.parseDecimal("") == 0)
    }

    @Test func productImporterResolvesVendorNamesByNumber() throws {
        let context = makeContext()
        let vendorsCSV = """
        hersteller;name
        1;Aller Liebe
        2;Naturprodukte
        """
        let productsCSV = """
        nr;bezeichnung;hersteller;ek;mwst
        1001;Spaghetti;1;3,45;7
        1002;Currysauce;2;3,60;7
        """
        let vendorResult = try ProductImporter.importVendors(vendorsCSV, into: context)
        #expect(vendorResult.inserted == 2)
        #expect(vendorResult.updated == 0)
        #expect(vendorResult.byNumber["1"]?.companyName == "Aller Liebe")
        #expect(vendorResult.byNumber["2"]?.companyName == "Naturprodukte")

        let result = try ProductImporter.importProducts(productsCSV,
                                                         vendors: vendorResult.byNumber,
                                                         into: context)
        #expect(result.inserted == 2)
        #expect(result.updated == 0)
        #expect(result.skipped == 0)
        #expect(result.unknownVendors.isEmpty)

        let fetched = try context.fetch(Product.fetchRequest())
        #expect(fetched.count == 2)
        let bySKU = Dictionary(uniqueKeysWithValues: fetched.map { ($0.articleNumber ?? "", $0) })
        #expect(bySKU["1001"]?.vendor?.companyName == "Aller Liebe")
        #expect(bySKU["1001"]?.manufacturer == "Aller Liebe")
        #expect(bySKU["1001"]?.purchasePrice == 3.45)
        #expect(bySKU["1002"]?.vendor?.companyName == "Naturprodukte")
        #expect(bySKU["1002"]?.vatRate == 7)

        // Vendor inverse relationship populated
        #expect((vendorResult.byNumber["1"]?.products as? Set<Product>)?.count == 1)
    }

    @Test func productImporterReportsUnknownVendor() throws {
        let context = makeContext()
        let productsCSV = """
        nr;bezeichnung;hersteller
        9001;Mystery;999
        """
        let result = try ProductImporter.importProducts(productsCSV,
                                                         vendors: [:],
                                                         into: context)
        #expect(result.unknownVendors == ["999"])
        let fetched = try context.fetch(Product.fetchRequest())
        #expect(fetched.first?.vendor == nil)
        #expect(fetched.first?.manufacturer == "")
    }

    @Test func passwordHasherRoundTripsAndRejectsWrongPassword() {
        let salt = PasswordHasher.generateSalt()
        let hash = PasswordHasher.hash(password: "secret123", salt: salt)
        #expect(PasswordHasher.verify(password: "secret123",
                                      salt: salt,
                                      expectedHash: hash))
        #expect(!PasswordHasher.verify(password: "Secret123",
                                       salt: salt,
                                       expectedHash: hash))
        #expect(!PasswordHasher.verify(password: "",
                                       salt: salt,
                                       expectedHash: hash))
    }

    @Test func passwordHasherIsDeterministicForSameInputs() {
        let salt = Data([0xAA, 0xBB, 0xCC, 0xDD,
                         0x00, 0x11, 0x22, 0x33,
                         0x44, 0x55, 0x66, 0x77,
                         0x88, 0x99, 0xAA, 0xBB])
        let h1 = PasswordHasher.hash(password: "swordfish", salt: salt)
        let h2 = PasswordHasher.hash(password: "swordfish", salt: salt)
        #expect(h1 == h2)
    }

    @Test func passwordHasherDifferentSaltsYieldDifferentHashes() {
        let s1 = PasswordHasher.generateSalt()
        let s2 = PasswordHasher.generateSalt()
        let h1 = PasswordHasher.hash(password: "same", salt: s1)
        let h2 = PasswordHasher.hash(password: "same", salt: s2)
        #expect(h1 != h2)
    }

    @Test func sessionLoginAcceptsCorrectPasswordAndRejectsWrong() throws {
        let context = makeContext()
        let session = Session()

        let user = AppUser(context: context)
        user.id = UUID()
        user.displayName = "Alice"
        user.fullName = "Alice Mueller"
        user.createdAt = Date()
        try session.setPassword("hunter2", for: user, in: context)

        #expect(session.login(user: user, password: "hunter2"))
        #expect(session.isLoggedIn)
        #expect(session.currentUserID == user.objectID)

        session.logout()
        #expect(!session.isLoggedIn)

        #expect(!session.login(user: user, password: "wrong"))
        #expect(!session.isLoggedIn)
        #expect(session.unauthorizedReason == .wrongPassword)
    }

    @Test func sessionLoginRejectsUserWithoutPassword() {
        let context = makeContext()
        let session = Session()
        let user = AppUser(context: context)
        user.id = UUID()
        user.displayName = "Bob"
        user.createdAt = Date()
        // Note: no password set.

        #expect(!session.login(user: user, password: "any"))
        #expect(session.unauthorizedReason == .noPasswordSet)
    }

    // Passwordless mode: selecting a user logs them in without a PIN, even if
    // they have no password set.
    @Test func sessionSelectUserLogsInWithoutPassword() {
        let context = makeContext()
        let session = Session()
        let user = AppUser(context: context)
        user.id = UUID()
        user.displayName = "Bob"
        user.createdAt = Date()
        // No password set.

        #expect(!session.isLoggedIn)
        session.selectUser(user)
        #expect(session.isLoggedIn)
        #expect(session.currentUser(in: context)?.objectID == user.objectID)
        #expect(session.unauthorizedReason == nil)
    }

    // "What's new" prompt fires once per user per build (only after confirming,
    // i.e. markSeen), and again on a new build; another user is independent.
    @Test func whatsNewGateShowsOncePerUserPerBuild() {
        let user = UUID()
        let other = UUID()
        let key = "WhatsNewPrompt.lastSeenBuild.\(user.uuidString)"
        UserDefaults.standard.removeObject(forKey: key)

        #expect(WhatsNewGate.shouldShow(build: "5", for: user))
        WhatsNewGate.markSeen(build: "5", for: user)               // user confirmed
        #expect(!WhatsNewGate.shouldShow(build: "5", for: user))
        #expect(WhatsNewGate.shouldShow(build: "6", for: user))    // new build re-triggers
        #expect(WhatsNewGate.shouldShow(build: "5", for: other))   // per-user

        UserDefaults.standard.removeObject(forKey: key)
    }

    @Test func pdfOrderExtractorMatchesRosenkrantzSampleByArticleNumber() throws {
        let context = makeContext()
        let vendor = Vendor(context: context)
        vendor.id = UUID()
        vendor.companyName = "Rosenkrantz"
        vendor.createdAt = Date()
        vendor.isActive = true

        // Three of the products from the sample PDF.
        let p1 = Product(context: context)
        p1.id = UUID()
        p1.articleNumber = "10523"
        p1.designation = "Haferflocken fein Bioland 25 kg"
        p1.vendor = vendor

        let p14 = Product(context: context)
        p14.id = UUID()
        p14.articleNumber = "10321"
        p14.designation = "Couscous braun Bio 20 kg"
        p14.vendor = vendor

        let p44 = Product(context: context)
        p44.id = UUID()
        p44.articleNumber = "15080"
        p44.designation = "Sonnenblumenöl High Oleic gedämpft Bio 10 l"
        p44.vendor = vendor

        // Verbatim slice from the user's sample PDF text.
        let pdfText = """
        Beschreibung Menge ME Preis MwSt Gesamt EUR
        1 Haferflocken fein Bioland 25 kg 75,000 kg 1,57 7,00 117,75
        Artikelnr.: 10523
        14 Couscous braun Bio 20 kg 20,000 kg 2,30 7,00 46,00
        Artikelnr.: 10321
        44 Sonnenblumenöl High Oleic gedämpft Bio 10 l 10,000 Liter 2,79 7,00 27,90
        Artikelnr.: 15080
        """

        let candidates = PDFOrderExtractor.extractFromText(pdfText, vendor: vendor)
        // 3 product lines + 1 column-header line. Filter to the matched ones.
        let matched = candidates.filter { $0.matchedProductID != nil }
        #expect(matched.count == 3)

        let byArticle = Dictionary(uniqueKeysWithValues: matched.map { line -> (String, PDFOrderExtractor.CandidateLine) in
            let product = try? context.existingObject(with: line.matchedProductID!) as? Product
            return (product?.articleNumber ?? "", line)
        })

        #expect(byArticle["10523"]?.matchConfidence == .articleNumber)
        #expect(byArticle["10523"]?.amount == 75)

        #expect(byArticle["10321"]?.matchConfidence == .articleNumber)
        #expect(byArticle["10321"]?.amount == 20)

        #expect(byArticle["15080"]?.matchConfidence == .articleNumber)
        #expect(byArticle["15080"]?.amount == 10)
    }

    @Test func pdfOrderExtractorSkipsLeadingRowIndex() {
        let context = makeContext()
        let vendor = Vendor(context: context)
        vendor.id = UUID()
        vendor.companyName = "X"
        vendor.createdAt = Date()
        let product = Product(context: context)
        product.id = UUID()
        product.articleNumber = "10523"
        product.designation = "Haferflocken fein Bioland 25 kg"
        product.vendor = vendor

        // Row index 1 must NOT be picked up as quantity; "75,000 kg" should.
        let text = """
        1 Haferflocken fein Bioland 25 kg 75,000 kg 1,57 7,00 117,75
        Artikelnr.: 10523
        """
        let lines = PDFOrderExtractor.extractFromText(text, vendor: vendor)
        let line = lines.first { $0.matchedProductID != nil }
        #expect(line?.amount == 75)
    }

    @Test func pdfOrderExtractorWholeWordArticleNumberOnly() {
        // Article number "1052" should not match a line that contains "10523"
        // (avoid confusing two products whose numbers share a prefix).
        let context = makeContext()
        let vendor = Vendor(context: context)
        vendor.id = UUID()
        vendor.companyName = "X"
        vendor.createdAt = Date()
        let p1 = Product(context: context)
        p1.id = UUID()
        p1.articleNumber = "1052"
        p1.designation = "Some product"
        p1.vendor = vendor
        let p2 = Product(context: context)
        p2.id = UUID()
        p2.articleNumber = "10523"
        p2.designation = "Haferflocken"
        p2.vendor = vendor

        let text = "1 Haferflocken 75,000 kg\nArtikelnr.: 10523"
        let lines = PDFOrderExtractor.extractFromText(text, vendor: vendor)
        let matched = lines.first { $0.matchedProductID != nil }
        let resolved = try? context.existingObject(with: matched!.matchedProductID!) as? Product
        #expect(resolved?.articleNumber == "10523")
    }

    @Test func pdfProductExtractorParsesAgilusSample() {
        // Verbatim slice from the Agilus Dragees price list (page 1).
        let pdf = """
        Confiserie-Netto-Preisliste gültig ab 01. August 2023 ILN 40 00382 00000 7
        Die vorherigen Preislisten sind hiermit ungültig!
        Art.Nr. Artikel-Bezeichnung Einzel-Gewicht Einzel-Preis Karton-Inhalt Karton-Preis

        Flüssig gefüllte Alkohol-Dragees

        9600 Schnäpse Dragee-Cocktail 1 kg 26,90 2,5 67,25
        gemischt (4 Sorten)
        mit Vollmilch-, weißer und Zartbitterschokolade
        9602 Cognac Schoko-Dragees 1 kg 32,50 2,5 81,25
        mit Zartbitterschokolade
        9603 Eierlikör Schoko-Dragees 1 kg 26,90 2,5 67,25
        mit weißer Schokolade

        Der Verkauf erfolgt zu unseren bekannten Lieferungs- und Zahlungsbedingungen
        """

        let rows = PDFProductExtractor.extractFromText(pdf)
        #expect(rows.count == 3)

        let byArticle = Dictionary(uniqueKeysWithValues:
            rows.map { ($0.articleNumber, $0) })

        let r9600 = try? #require(byArticle["9600"])
        #expect(r9600?.designation.contains("Schnäpse Dragee-Cocktail") == true)
        #expect(r9600?.designation.contains("gemischt (4 Sorten)") == true)
        #expect(r9600?.designation.contains("Vollmilch") == true)
        #expect(r9600?.measure == "1")
        #expect(r9600?.unit.lowercased() == "kg")
        #expect(r9600?.purchasePrice == 26.9)
        #expect(r9600?.carton == "2,5")
        #expect(r9600?.productGroup == "Flüssig gefüllte Alkohol-Dragees")

        #expect(byArticle["9602"]?.purchasePrice == 32.5)
        #expect(byArticle["9603"]?.designation.contains("Eierlikör Schoko-Dragees") == true)
    }

    @Test func pdfProductExtractorHandlesLetterPrefixedArticles() {
        // From "Bio & vegan - lose Ware" page 3.
        let pdf = """
        Confiserie Netto-Preisliste gültig ab 01. Januar 2025 ILN 40 00382 00000 7

        Bio & vegan - lose Ware-

        B9104V Bio Mini Schokolinsen (vegan) 1 kg 21,07 2,5 52,68
        mit ökologischer Zartbitterschokolade
        B9105 Bio Mini Schokolinsen 1 kg 18,47 2,5 46,18
        mit ökologischer Vollmilchschokolade
        """

        let rows = PDFProductExtractor.extractFromText(pdf)
        #expect(rows.count == 2)
        #expect(rows[0].articleNumber == "B9104V")
        #expect(rows[0].purchasePrice == 21.07)
        #expect(rows[0].productGroup == "Bio & vegan - lose Ware-")
        #expect(rows[1].articleNumber == "B9105")
    }

    @Test func pdfProductExtractorParsesSimpleRowWithoutGroup() {
        // No header context in the slice — productGroup should stay empty
        // but the row still parses.
        let pdf = "9614 Kirschwasser Kugeln 1 kg 26,90 2,5 67,25"
        let rows = PDFProductExtractor.extractFromText(pdf)
        #expect(rows.count == 1)
        let r = rows.first
        #expect(r?.articleNumber == "9614")
        #expect(r?.purchasePrice == 26.9)
        #expect(r?.unit.lowercased() == "kg")
        #expect(r?.productGroup == "")
    }

    @Test func vendorImportUpsertsByExternalNumber() throws {
        let context = makeContext()
        let firstCSV = """
        hersteller;name
        7;Original Name
        """
        let firstResult = try ProductImporter.importVendors(firstCSV, into: context)
        #expect(firstResult.inserted == 1)
        #expect(firstResult.updated == 0)

        let renamedCSV = """
        hersteller;name
        7;Renamed Vendor
        """
        let secondResult = try ProductImporter.importVendors(renamedCSV, into: context)
        #expect(secondResult.inserted == 0)
        #expect(secondResult.updated == 1)

        let allVendors = try context.fetch(Vendor.fetchRequest())
        #expect(allVendors.count == 1)
        #expect(allVendors.first?.companyName == "Renamed Vendor")
        #expect(allVendors.first?.externalNumber == "7")
    }

    @Test func productImporterUpsertsByArticleNumber() throws {
        let context = makeContext()
        let csv = """
        nr;bezeichnung;ek
        1001;Original;1,00
        """
        _ = try ProductImporter.importProducts(csv, vendors: [String: Vendor](), into: context)
        let updated = """
        nr;bezeichnung;ek
        1001;Updated;2,50
        """
        let secondRun = try ProductImporter.importProducts(updated, vendors: [String: Vendor](), into: context)

        #expect(secondRun.inserted == 0)
        #expect(secondRun.updated == 1)
        let fetched = try context.fetch(Product.fetchRequest())
        #expect(fetched.count == 1)
        #expect(fetched.first?.designation == "Updated")
        #expect(fetched.first?.purchasePrice == 2.5)
    }

    @Test func productImporterSkipsRowsMissingArticleNumber() throws {
        let context = makeContext()
        let csv = """
        nr;bezeichnung
        ;Anonymous
        2002;Named
        """
        let result = try ProductImporter.importProducts(csv, vendors: [String: Vendor](), into: context)
        #expect(result.inserted == 1)
        #expect(result.skipped == 1)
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

    // MARK: - SevenTea CSV importer

    private func makeVendor(in context: NSManagedObjectContext,
                            profile: String = "7Tea") -> Vendor {
        let vendor = Vendor(context: context)
        vendor.id = UUID()
        vendor.companyName = "7Tea"
        vendor.displayName = "7Tea"
        vendor.importProfile = profile
        vendor.isActive = true
        vendor.createdAt = Date()
        return vendor
    }

    /// The 7Tea CSV uses semicolons + comma-decimals + `€` suffixes +
    /// two columns both literally named "Inhaltsstoffe". Header repeated
    /// here verbatim from a real sample so column ordering is locked in.
    private static let sevenTeaHeader = "Lfd. Nr.;Artikel-Nr.;GTIN;Name;Tee Art;Inhaltsstoffe;Bio;Allergene;Inhaltsstoffe;Saison;Inhalt in g;Brutto-gewicht in g;UVP brutto;UVP 100g;Abgabe-preis Vollgut;Marge Vollgut in €;Marge Vollgut in %;EK-Umsatz;Menge"

    @Test func sevenTeaImporterParsesHappyPath() throws {
        let context = makeContext()
        let vendor = makeVendor(in: context)
        let csv = """
        \(Self.sevenTeaHeader)
        16;24033;4262545510109;N°16 | Kiel - Bio;Kräutertee;Hibiskus, Zitrone;ja;keine;Hibiskusblüten*, Hagebuttenschalen*;-;50;266;7,90 €;15,80 €;5,32 €;2,07 €;28%;31,90 €;6
        """
        let rows = SevenTeaCSVImporter.parse(csv: csv, vendor: vendor, in: context)
        #expect(rows.count == 1)
        let row = try #require(rows.first)
        #expect(row.articleNumber == "24033")
        #expect(row.ean == "4262545510109")
        #expect(row.designation == "N°16 | Kiel - Bio")
        #expect(row.productGroup == "Kräutertee")
        #expect(row.ingredients == "Hibiskusblüten*, Hagebuttenschalen*")
        #expect(row.measure == "50")
        #expect(row.unit == "g")
        #expect(row.listPrice == 7.90)
        #expect(row.purchasePrice == 5.32)
    }

    @Test func sevenTeaImporterSkipsFooterSummaryRows() throws {
        let context = makeContext()
        let vendor = makeVendor(in: context)
        let csv = """
        \(Self.sevenTeaHeader)
        16;24033;4262545510109;N°16 | Kiel - Bio;Kräutertee;short;ja;keine;full ingredients;-;50;266;7,90 €;15,80 €;5,32 €;2,07 €;28%;31,90 €;6
        ;;;;;;;;;;;;;;;;Summe;665,20 €;
        ;;;;;;;;;;;;;;;;7% MwSt;46,56 €;
        ;;;;;;;;;;;;;;;;Gesamt;711,77 €;
        """
        let rows = SevenTeaCSVImporter.parse(csv: csv, vendor: vendor, in: context)
        #expect(rows.count == 1)
        #expect(rows.first?.articleNumber == "24033")
    }

    // Real PDFKit linearization fragments from the Gut Rosenkrantz price
    // list: a top-clumped article run with a wrapped 2-line description, an
    // oil line with three products concatenated together, and a per-piece
    // price. Locks in the per-section zip + multi-price split.
    @Test func gutRosenkrantzImporterHandlesClumpsWrapsAndConcatenation() throws {
        let context = makeContext()
        let vendor = makeVendor(in: context, profile: "GutRosenkrantz")
        let text = """
        Flocken, Müsli und Pops
        Art. Nr. Beschreibung Gebinde Preis
        in EUR/kg Herkunft Verpackung Kunststoff
        10523 Haferflocken fein BIOLAND 25 kg 1,50 EU 2- lagiger Papiersack keiner
        18249 11539 11541 10315 Cornflakes ungesüßt Bio 7 kg 5,89 EU Papiersack keiner
        Früchte Müsli Bio
        (4 x 2,5 kg) 10 kg 7,99 EU/nicht EU Beutel im Karton PE/PA
        Schoko Müsli Bio
        (4 x 2,5 kg) 10 kg 7,99 EU/nicht EU Beutel im Karton PE/PA
        Amaranth gepoppt Bio 15 kg 5,78 IN PE Beutel PE
        Öle, Fette und Essig
        Art. Nr. Beschreibung Gebinde Preis
        in EUR/kg Herkunft Verpackung Kunststoff
        15018 15028 15062
        Leinöl nativ Bio 5 l 4,98 EU Kanister Weißblech Olivenöl extra virgin Bio 5 l 6,99 EU Nicht EU Kanister Kunststoff Rapsöl mild gedämpft Bio 10 l 2,98 EU Nicht EU bag-in-box (Karton) LLDPE/EVOH/LLDPE
        Backmittel
        Art. Nr. Beschreibung Gebinde Preis
        in EUR/kg Herkunft Verpackung Kunststoff
        13997 BIOREAL Trockenhefe Bio 500 g 20,82/Stück EU Tüte PET/PE/Aluminium
        """
        let rows = GutRosenkrantzPDFImporter.extract(text: text, vendor: vendor, in: context)
        #expect(rows.count == 9)

        func row(_ article: String) throws -> PDFProductExtractor.CandidateRow {
            try #require(rows.first { $0.articleNumber == article })
        }

        // Top-clumped article, single-line row.
        #expect(try row("18249").designation == "Cornflakes ungesüßt Bio")

        // Wrapped description reassembled; article from the clump, in order.
        let fruechte = try row("11539")
        #expect(fruechte.designation == "Früchte Müsli Bio (4 x 2,5 kg)")
        #expect(fruechte.purchasePrice == 7.99)
        #expect(fruechte.unit == "kg")
        #expect(fruechte.productGroup == "Flocken, Müsli und Pops")

        // Three products concatenated on one physical line, split into three
        // clean rows with previous-row trailing columns stripped.
        #expect(try row("15028").designation == "Olivenöl extra virgin Bio")
        #expect(try row("15062").designation == "Rapsöl mild gedämpft Bio")
        #expect(try row("15028").purchasePrice == 6.99)

        // Per-piece price.
        let hefe = try row("13997")
        #expect(hefe.purchasePrice == 20.82)
        #expect(hefe.unit == "Stück")
    }

    // Bode Naturkost mail order-confirmation (RTFD → flattened text). The
    // ￼ (U+FFFC) marks the inline product image and must be stripped; the
    // Rabatt block and footer carry no article number and are excluded.
    @Test func bodeOrderImporterParsesConfirmation() throws {
        let context = makeContext()
        let vendor = makeVendor(in: context, profile: "Bode")
        let known = Product(context: context)   // 75066 is in the catalog…
        known.id = UUID()
        known.articleNumber = "75066"
        known.designation = "Aprikosen"
        known.vendor = vendor                   // …41648 is not.

        let text = """
        Kundennummer:150529
        Auftragsnummer:550551
        herzlichen Dank für Ihre Bestellung vom 16.07.2026, 11:39 Uhr, deren Erhalt wir bestätigen.
        Produkt-Nr.
        Produktbild
        Bezeichnung
        Menge
        Preis
        Summe
        75066
        \u{FFFC}
        Aprikosen bio 1kg
        Size: 1kg
        1
        19,04 €
        19,04 €
        41648
        \u{FFFC}
        Sesamsaat ungeschält bio 5kg
        Size: 5kg
        2
        32,05 €
        64,10 €
        Rabatt (10%)
        NEWSLETTER10
        1
        -9,51 €
        -9,51 €
        Versandkosten: 0,00 €
        Gesamtkosten Brutto: 73,58 €
        """
        let extracted = BodeOrderImporter.extract(text: text, vendor: vendor, in: context)

        // Header metadata.
        #expect(extracted.orderNumber == "550551")
        #expect(extracted.customerNumber == "150529")
        #expect(extracted.orderDate != nil)

        // Two product lines; Rabatt + footer excluded.
        #expect(extracted.lines.count == 2)

        let first = try #require(extracted.lines.first { $0.articleNumber == "75066" })
        #expect(first.designation == "Aprikosen bio 1kg")
        #expect(first.amount == 1)
        #expect(first.measure == "1")
        #expect(first.unit == "kg")
        #expect(first.unitPrice == 19.04)
        #expect(first.matchedProductID != nil)   // matched to the catalog

        let second = try #require(extracted.lines.first { $0.articleNumber == "41648" })
        #expect(second.amount == 2)
        #expect(second.measure == "5")
        #expect(second.unit == "kg")
        #expect(second.matchedProductID == nil)  // unmatched → quick-create candidate
    }

    // Flensburger Dragee "Lieferschein" (delivery note), as Vision OCR
    // linearizes it. The batch table (after the "Chargennr." header) carries
    // article / name / LOT / MHD / Menge per row; the top item table before it
    // must be ignored. Row 9589's best-before is OCR-garbled ("30.11.2łśł") —
    // the row must still import, just without a best-before.
    @Test func flensburgerDeliveryNoteParsesBatchTable() throws {
        let context = makeContext()
        let vendor = makeVendor(in: context, profile: "FlensburgerDragee")
        let known = Product(context: context)   // 591 is in the catalog…
        known.id = UUID()
        known.articleNumber = "591"
        known.designation = "Vegan Blonde Choc. Kritz"
        known.vendor = vendor                   // …9589 is not.

        let text = """
        FLENSBURGER DRAGEE-FABRIK
        vollgut. UG  Datum:  06.11.26
        Cordelia Otto  Lieferschein-Nr.:  LS202604025
        Holtenauer Str. 31  Auftrags-Nr.:  AG202603797
        24105 Kiel  Kunden-Nr.:  20034
        Auftragsdatum:  22.10.26
        LIEFERSCHEIN
        Menge  Art.Nr.  Artikelbezeichnung  Anzahl Einheit  EAN
        591  VEGAN BLONDE CHOC. KRITZ  1  KRT
        9531  SALZ KARAMELL CRISP 3 KG  1  KRT  4000382009291
        Nr.  Beschreibung  Chargennr.  Ablaufdatum  Menge
        591  VEGAN BLONDE CHOC. KRITZ  4012601  31.12.27  1,00
        9531  SALZ KARAMELL CRISP 3 KG  4012593  31.12.27  3,00
        9589  PUNSCH KRITZ 2,5 KG  4012168  30.11.2łśł  1,00
        Lieferung aufgrund unserer vereinbarten Allgemeinen Vertragsbedingungen
        """
        let extracted = FlensburgerDrageeDeliveryNoteImporter.extract(
            text: text, vendor: vendor, in: context)

        #expect(extracted.orderNumber == "AG202603797")
        #expect(extracted.customerNumber == "20034")
        #expect(extracted.orderDate != nil)

        // Only the three batch-table rows; the two top-table rows are ignored.
        #expect(extracted.lines.count == 3)

        let first = try #require(extracted.lines.first { $0.articleNumber == "591" })
        #expect(first.designation == "VEGAN BLONDE CHOC. KRITZ")
        #expect(first.lotCode == "4012601")
        #expect(first.amount == 1)
        #expect(first.bestBefore != nil)
        #expect(first.matchedProductID != nil)      // matched to the catalog

        let salt = try #require(extracted.lines.first { $0.articleNumber == "9531" })
        #expect(salt.amount == 3)
        #expect(salt.lotCode == "4012593")

        // Garbled date → row kept, best-before left for the user to fill in.
        let punsch = try #require(extracted.lines.first { $0.articleNumber == "9589" })
        #expect(punsch.lotCode == "4012168")
        #expect(punsch.amount == 1)
        #expect(punsch.bestBefore == nil)
        #expect(punsch.matchedProductID == nil)     // unmatched → quick-create

        // Signature routing: the delivery note matches, the invoice doesn't.
        #expect(FlensburgerDrageeDeliveryNoteImporter.matches(text: text))
        #expect(!FlensburgerDrageeOrderImporter.matches(text: text))
    }

    // Vision OCR doesn't keep a batch-table row on one line: a row's LOT/date
    // can land on the line above or below its article number. This fragment is
    // verbatim from the real OCR of the delivery note — row 9519's LOT (4012598)
    // and date arrive on their own line *before* "9519", and must be reattached.
    @Test func flensburgerDeliveryNoteReassemblesFragmentedOCR() throws {
        let context = makeContext()
        let vendor = makeVendor(in: context, profile: "FlensburgerDragee")

        let text = """
        LIEFERSCHEIN
        Nr. Beschreibung Chargennr. Ablaufdatum Menge
        591 VEGAN BLONDE CHOC. KRITZ 4012601 31.12.27 1,00
        1,00
        1204 ERDBEEREN-MIX VM/WE 2,5 KG 4010585 31.10.27 1,00
        4012598 31.12.27 1,00
        9519 SALMIAK MARZIPAN KU. 2,5 KG 1,00
        9573 SALMIAK KRITZ 2,5 KG 4012169 30.11.27 1,00
        Lieferung aufgrund unserer vereinbarten Allgemeinen Vertragsbedingungen
        """
        let extracted = FlensburgerDrageeDeliveryNoteImporter.extract(
            text: text, vendor: vendor, in: context)

        #expect(extracted.lines.count == 4)

        // The orphaned LOT line is reattached to 9519 (which has no LOT of its own).
        let fragmented = try #require(extracted.lines.first { $0.articleNumber == "9519" })
        #expect(fragmented.lotCode == "4012598")
        #expect(fragmented.bestBefore != nil)
        // Pack size stripped from the designation.
        #expect(fragmented.designation == "SALMIAK MARZIPAN KU.")

        // The stray "1,00" subtotal lines don't become their own rows.
        #expect(extracted.lines.map(\.articleNumber).sorted() == ["1204", "591", "9519", "9573"])
        #expect(extracted.lines.first { $0.articleNumber == "1204" }?.lotCode == "4010585")
    }

    // A vendor can be detected by name yet have no order-import profile assigned.
    // Routing must still pick the right importer from the document's signature —
    // but only for an importer whose own name matches this vendor.
    @Test func orderRoutesBySignatureWhenVendorHasNoProfile() throws {
        let context = makeContext()
        let flensburger = Vendor(context: context)
        flensburger.id = UUID()
        flensburger.companyName = "Flensburger Dragee-Fabrik GmbH + Co. KG"
        flensburger.displayName = "Flensburger Dragee-Fabrik"
        // Deliberately no orderImportProfile.

        let text = """
        LIEFERSCHEIN
        Nr. Beschreibung Chargennr. Ablaufdatum Menge
        591 VEGAN BLONDE CHOC. KRITZ 4012601 31.12.27 1,00
        Lieferung aufgrund unserer vereinbarten Allgemeinen Vertragsbedingungen
        """
        let chosen = VendorOrderImporterRegistry.importer(for: flensburger, matching: text)
        #expect(chosen?.profileID == FlensburgerDrageeDeliveryNoteImporter.profileID)

        let order = PDFOrderExtractor.order(fromText: text, vendor: flensburger, in: context)
        #expect(order.lines.count == 1)
        #expect(order.lines.first?.lotCode == "4012601")
        #expect(order.fullText == text)

        // A different vendor with the same document must NOT borrow Flensburger's
        // parser — its name doesn't match.
        let other = Vendor(context: context)
        other.id = UUID()
        other.companyName = "Acme Trading"
        other.displayName = "Acme Trading"
        #expect(VendorOrderImporterRegistry.importer(for: other, matching: text) == nil)
    }

    // The Flensburger best-before comes from the GS1 (15) barcode date (YYMMDD),
    // which is reliable even when OCR drops or garbles the printed "MHD:" line.
    @Test func flensburgerBestBeforeFromGS1Date() throws {
        let lines = ["9589", "PUNSCH KRITZ 2,5 KG",
                     "e 1x2,500 g 4012168 MHD: 30.11.27", "(10)4012168(15)271130"]
        let date = try #require(FlensburgerScanRule.bestBefore(fromLines: lines))
        let c = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date)
        #expect(c.year == 2027)
        #expect(c.month == 11)
        #expect(c.day == 30)
    }

    // Flensburger prints the pack size in the designation line; it's dropped so
    // the designation is just the product name (the quantity has its own line).
    @Test func flensburgerStripsPackSizeFromDesignation() {
        #expect(FlensburgerScanRule.strippedDesignation("PUNSCH KRITZ 2,5 KG") == "PUNSCH KRITZ")
        #expect(FlensburgerScanRule.strippedDesignation("SALZ KARAMELL CRISP 3 KG") == "SALZ KARAMELL CRISP")
        #expect(FlensburgerScanRule.strippedDesignation("(BIO) SCHOKO-ERDNÜSSE 2,5 KG") == "(BIO) SCHOKO-ERDNÜSSE")
        // No digit → unchanged.
        #expect(FlensburgerScanRule.strippedDesignation("VEGAN BLONDE CHOC. KRITZ") == "VEGAN BLONDE CHOC. KRITZ")
    }

    // "Deleting" a product archives it (isArchived). Order-import catalog
    // matching must exclude archived products, or a re-imported order keeps
    // matching a product the user removed.
    @Test func orderCatalogMatchExcludesArchivedProducts() throws {
        let context = makeContext()
        let vendor = makeVendor(in: context, profile: "FlensburgerDragee")
        let product = Product(context: context)
        product.id = UUID()
        product.articleNumber = "9589"
        product.designation = "Punsch Kritz"
        product.vendor = vendor

        // Active → matched.
        let active = PDFOrderExtractor.catalogIndex(for: vendor)
        #expect(PDFOrderExtractor.match(articleNumber: "9589", in: active).id != nil)

        // Archived ("deleted") → no longer matched.
        product.isArchived = true
        let archived = PDFOrderExtractor.catalogIndex(for: vendor)
        #expect(PDFOrderExtractor.match(articleNumber: "9589", in: archived).id == nil)
    }

    // OCR can split a best-before keyword from its date onto the next line; the
    // label parser looks ahead one line so the date still binds.
    @Test func labelBestBeforeBindsAcrossSplitLines() throws {
        let fields = LabelFieldParser.parse("MHD:\n30.11.27")
        let date = try #require(fields.bestBefore)
        let c = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date)
        #expect(c.year == 2027)
        #expect(c.month == 11)
        #expect(c.day == 30)
    }

    // Rieckens "Lieferschein" PDF (flattened). Rows anchored by
    // <Pos> <5-digit article>; the trailing integer is the Menge. Two rows
    // wrap (description spills, Menge lands on its own line); the footer is
    // excluded.
    @Test func rieckensOrderImporterParsesLieferschein() throws {
        let context = makeContext()
        let vendor = makeVendor(in: context, profile: "Rieckens")
        let known = Product(context: context)
        known.id = UUID()
        known.articleNumber = "10601"
        known.designation = "Pfandflasche"
        known.vendor = vendor

        let text = """
        Lieferschein Datum: 28.07.2026
        Bestellnr.: 018325 Kundennr.: 20472
        Pos. Artikelnr. Bezeichnung Chargennr. Menge
        1 10601 Pfandflasche 1 l Vollmilch 2
        6 30039 Pfandbecher 500 g Holunder-
        Zitronenjoghurt
        1
        11 99015 → Milchkiste groß 0
        Alle Artikel stammen aus kontrolliert biologischem Anbau.
        landmilch GmbH.
        """
        let extracted = RieckensOrderPDFImporter.extract(text: text, vendor: vendor, in: context)

        #expect(extracted.orderNumber == "018325")
        #expect(extracted.customerNumber == "20472")
        #expect(extracted.orderDate != nil)
        #expect(extracted.lines.count == 3)   // footer excluded

        let first = try #require(extracted.lines.first { $0.articleNumber == "10601" })
        #expect(first.designation == "Pfandflasche 1 l Vollmilch")
        #expect(first.amount == 2)
        #expect(first.matchedProductID != nil)

        // Wrapped description rejoined across the hyphenated line break.
        let wrapped = try #require(extracted.lines.first { $0.articleNumber == "30039" })
        #expect(wrapped.designation == "Pfandbecher 500 g Holunder-Zitronenjoghurt")
        #expect(wrapped.amount == 1)

        // Zero-quantity deposit line is kept (dropped only at commit).
        let zero = try #require(extracted.lines.first { $0.articleNumber == "99015" })
        #expect(zero.amount == 0)
    }

    // AllerLiebe invoice. Verbatim `PDFDocument.string` slice: only "Pos."-
    // numbered rows are products; the un-numbered "Pfand" rows are packaging
    // deposits and are dropped. The Mge/Einh/E-Preis tail lands inline (pos 3),
    // on its own line (pos 2), or — across the page break — on the line *above*
    // its position (pos 8, "10019"), carried forward. Designations wrap
    // hyphenated ("Kräuter-" + "Walnuss-Pesto" → one word) and with spaces.
    @Test func allerLiebeInvoiceParsesPositionsAndSkipsDeposits() throws {
        let context = makeContext()
        let vendor = makeVendor(in: context, profile: "AllerLiebe")
        for (art, name) in [("10002", "Kräuter-Walnuss-Pesto"), ("10019", "Pesto Pomodoro")] {
            let p = Product(context: context)
            p.id = UUID(); p.articleNumber = art; p.designation = name; p.vendor = vendor
        }

        let text = """
        Rechnung I Nr. AL12600314
        Datum:
        16.10.2026
        Pos. Art-Nr. Artikel Bezeichnung + Mge. Einh. St. E-Preis (€) Ges. Preis (€)
        2. AP00048 Tomaten gestückelt 420g für Unverpackt
        3 6er Kasten 7% 12,00 36,00
        e.V.
        P90007 Pfand Circujar Glas 440ml 18 Stk 7% 0,25 4,50
        P90006 Pfand Circujar Kasten 3 Stk 7% 2,00 6,00
        3. AP00049 Kokosmilch 210g für Unverpackt e.V. 6 Kasten 7% 14,40 86,40
        P90002 Pfand Circujar Glas 220ml 48 Stk 7% 0,25 12,00
        4. 10002 ALLERLIEBE BIOLAND Kräuter-
        2 Kasten 7% 26,40 52,80
        Walnuss-Pesto 175g
        P90006 Pfand Circujar Kasten 2 Stk 7% 2,00 4,00
        Übertrag € 321,30
        Pos. Art-Nr. Artikel Bezeichnung + Mge. Einh. St. E-Preis (€) Ges. Preis (€)
        Übertrag € 321,30
        1 Kasten 7% 26,40 26,40
        8. 10019 ALLERLIEBE BIOLAND Pesto
        Pomodoro 175g
        P90002 Pfand Circujar Glas 220ml 8 Stk 7% 0,25 2,00
        9. V00002 Europalette 1 Stk
        Gesamt: Netto (€) MwSt in % MwSt. Brutto (€)
        """
        let extracted = AllerLiebeInvoiceOrderImporter.extract(text: text, vendor: vendor, in: context)

        #expect(extracted.orderNumber == "AL12600314")
        #expect(extracted.orderDate != nil)
        // Five positions (2., 3., 4., 8., 9.) and none of the Pfand deposit
        // rows, which carry no position number.
        #expect(extracted.lines.count == 5)
        #expect(extracted.lines.allSatisfy { !$0.designation.contains("Pfand") })

        let tomaten = try #require(extracted.lines.first { $0.articleNumber == "AP00048" })
        #expect(tomaten.amount == 3)
        #expect(tomaten.unit == "6er Kasten")
        #expect(tomaten.unitPrice == 12.0)
        #expect(tomaten.designation == "Tomaten gestückelt 420g für Unverpackt e.V.")

        // Inline Mge/Einh/price on the position line.
        let kokos = try #require(extracted.lines.first { $0.articleNumber == "AP00049" })
        #expect(kokos.amount == 6)
        #expect(kokos.designation == "Kokosmilch 210g für Unverpackt e.V.")

        // Hyphenated wrap rejoined into one word + catalog match.
        let pesto = try #require(extracted.lines.first { $0.articleNumber == "10002" })
        #expect(pesto.designation == "ALLERLIEBE BIOLAND Kräuter-Walnuss-Pesto 175g")
        #expect(pesto.matchedProductID != nil)

        // Page-break orphan: the price line sits above the position; carried fwd.
        let pomodoro = try #require(extracted.lines.first { $0.articleNumber == "10019" })
        #expect(pomodoro.amount == 1)
        #expect(pomodoro.unitPrice == 26.4)
        #expect(pomodoro.designation == "ALLERLIEBE BIOLAND Pesto Pomodoro 175g")

        // Price-less position (pallet) still parses its quantity/unit.
        let palette = try #require(extracted.lines.first { $0.articleNumber == "V00002" })
        #expect(palette.amount == 1)
        #expect(palette.unit == "Stk")
        #expect(palette.designation == "Europalette")
    }

    // Rieckens standing-order confirmation mail ("Änderung Dauerbestellung"),
    // flattened from .rtf. Each item is `<Menge> × <Bezeichnung> (<Artikelnr>)`
    // joined with non-breaking spaces; the only date is the next-delivery date.
    @Test func rieckensOrderConfirmationParsesItems() throws {
        let context = makeContext()
        let vendor = makeVendor(in: context, profile: "RieckensOrderConfirmation")
        let known = Product(context: context)
        known.id = UUID()
        known.articleNumber = "10601"
        known.designation = "Pfandflasche Vollmilch"
        known.vendor = vendor

        let text = "Ihre Dauerbestellung ist bei uns eingegangen. "
            + "Folgende Waren haben Sie bestellt:\n"
            + "5\u{00A0}\u{00D7}\u{00A0}Pfandflasche 1 l Vollmilch (10601)\n"
            + "1\u{00A0}\u{00D7}\u{00A0}Pfandbecher 500 ml Vollmilch (10605)\n"
            + "3\u{00A0}\u{00D7}\u{00A0}Pfandbecher 500 g Pflaume-Zimtjoghurt (30031)\n"
            + "Die Bestellung wird entsprechend der folgenden Einstellungen wiederholt werden:\n"
            + "Nächste Bestellung\n"
            + "Di\n"
            + "10.11.2026\n"
            + "rieckens landmilch GmbH / Zum Eichhof 2 / 24245 Großbarkau\n"
            + "Handelsregister HR B 12906 KI"

        #expect(RieckensOrderConfirmationImporter.matches(text: text))
        #expect(!RieckensOrderPDFImporter.matches(text: text))

        let extracted = RieckensOrderConfirmationImporter.extract(text: text, vendor: vendor, in: context)

        #expect(extracted.lines.count == 3)   // footer / schedule lines excluded
        #expect(extracted.orderDate != nil)
        let cal = Calendar(identifier: .gregorian)
        let comps = cal.dateComponents([.day, .month, .year], from: try #require(extracted.orderDate))
        #expect(comps.day == 10 && comps.month == 11 && comps.year == 2026)

        let milk = try #require(extracted.lines.first { $0.articleNumber == "10601" })
        #expect(milk.amount == 5)
        #expect(milk.designation == "Pfandflasche 1 l Vollmilch")
        #expect(milk.matchedProductID != nil)

        let joghurt = try #require(extracted.lines.first { $0.articleNumber == "30031" })
        #expect(joghurt.amount == 3)
        #expect(joghurt.designation == "Pfandbecher 500 g Pflaume-Zimtjoghurt")
        #expect(joghurt.matchedProductID == nil)   // not in catalog
    }

    // A document number that matches no vendor/manufacturer number but equals a
    // product's warehouse (internal) number is flagged as a data error, not a
    // match — vendor documents never carry the warehouse number.
    @Test func warehouseNumberCollisionIsFlaggedNotMatched() throws {
        let context = makeContext()
        let vendor = makeVendor(in: context, profile: "RieckensOrderConfirmation")
        // Routing reads `orderImportProfile`, not the product-list
        // `importProfile` that makeVendor sets.
        vendor.orderImportProfile = "RieckensOrderConfirmation"
        let product = Product(context: context)
        product.id = UUID()
        product.articleNumber = ""                 // no vendor number
        product.warehouseArticleNumber = "90099"   // internal number only
        product.designation = "Testmilch"
        product.vendor = vendor

        let text = "Ihre Dauerbestellung ist bei uns eingegangen.\n"
            + "2\u{00A0}\u{00D7}\u{00A0}Testmilch 1 l (90099)\n"

        let extracted = PDFOrderExtractor.order(fromText: text, vendor: vendor, in: context)
        let line = try #require(extracted.lines.first { $0.articleNumber == "90099" })
        #expect(line.matchedProductID == nil)      // not treated as a match
        #expect(line.warehouseCollision)

        // The same number as the vendor article number is a normal match.
        product.articleNumber = "90099"
        let matched = PDFOrderExtractor.order(fromText: text, vendor: vendor, in: context)
        let mline = try #require(matched.lines.first { $0.articleNumber == "90099" })
        #expect(mline.matchedProductID != nil)
        #expect(!mline.warehouseCollision)
    }

    // MARK: - Label scanning: GS1, lot and EAN

    // Verbatim Vision OCR from a Lebensbaum carton photographed in a Kornkraft
    // delivery. The GS1 element string carries GTIN, best-before and lot, so it
    // must win over the prose above it.
    @Test func gs1ElementStringWinsOverProseOnLabel() throws {
        let text = """
        LEBENSBAUM
        Bourbon-Vanille-Schoten Bio
        Artikel-Nr.: 1680
        MHD: 31.05.2028
        Chargen-Nr.
        104230
        (01)04012346168098(15)280531(10)104230
        """
        let fields = LabelFieldParser.parse(text)
        #expect(fields.lotCode == "104230")
        #expect(fields.ean == "04012346168098")
        #expect(fields.bestBefore == Calendar(identifier: .gregorian)
            .date(from: DateComponents(year: 2028, month: 5, day: 31)))
    }

    // A GS1 day of 00 means "end of that month".
    @Test func gs1DayZeroMeansEndOfMonth() throws {
        let date = try #require(GS1Parser.date(fromYYMMDD: "290600"))
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date)
        #expect(parts.year == 2029)
        #expect(parts.month == 6)
        #expect(parts.day == 30)
    }

    // Real lot lines from the sample labels. The previous pattern captured the
    // filler word instead of the value ("Nr", "n-Nr.", "arge") or found nothing.
    @Test func lotCodeSurvivesFillerWordsAndBareEUMarking() {
        #expect(LabelFieldParser.lotCode(in: "LOT Nr: 0000679-2525") == "0000679-2525")
        #expect(LabelFieldParser.lotCode(in: "Chargen-Nr. 104230") == "104230")
        #expect(LabelFieldParser.lotCode(in: "Charge / Lot / Parti: L618032") == "L618032")
        #expect(LabelFieldParser.lotCode(in: "Chargenummer: 91045001") == "91045001")
        #expect(LabelFieldParser.lotCode(in: "Charge: B44187.0") == "B44187.0")
        // Bare EU lot marking, with no keyword anywhere on the line.
        #expect(LabelFieldParser.lotCode(in: "Mindestens haltbar bis Ende: 07/2029 L105673") == "L105673")
        // Not a lot: a keyword with no value must not invent one.
        #expect(LabelFieldParser.lotCode(in: "Chargen-Nr.") == nil)
        #expect(LabelFieldParser.lotCode(in: "Trocken lagern") == nil)
    }

    // EANs are printed with barcode spacing; OCR drops and invents digits, so
    // the GS1 check digit decides what is trustworthy.
    @Test func eanAcceptsSpacedDigitsAndRejectsBadCheckDigit() {
        #expect(LabelFieldParser.ean(in: "4 012346 163703") == "4012346163703")
        #expect(LabelFieldParser.ean(in: "4005394203064") == "4005394203064")
        // OCR lost the leading digit - a valid-looking 12-digit run that fails.
        #expect(LabelFieldParser.ean(in: "005394203064") == nil)
        // Mangled GTIN from the Bode label.
        #expect(LabelFieldParser.ean(in: "Artikel-GTIN: 405384551974:") == nil)
        // Ordinary numbers on a label must never read as an EAN.
        #expect(LabelFieldParser.ean(in: "KJ/kcal 1515/357") == nil)
        #expect(LabelFieldParser.ean(in: "Tel.: 02634-94340") == nil)
    }

    // MARK: - Product scan matching

    // OCR routinely mangles umlauts, and the label carries the *manufacturer's*
    // article number, never Kornkraft's - so the name is all there is to go on.
    @Test func productScanMatcherFoldsDiacriticsWhenMatchingNames() throws {
        let context = makeContext()
        let product = Product(context: context)
        product.id = UUID()
        product.designation = "Kreuzkümmel, ganz lose"
        product.articleNumber = "44365"           // Kornkraft's, absent from the label

        let text = """
        Kreuzkummel (Kumin), Bio ganz
        Art.-Nr.: 1637
        L105673
        """
        let match = try #require(ProductScanMatcher.bestMatch(for: text, in: context))
        #expect(match.product.objectID == product.objectID)
    }

    // `compact` has all spacing and punctuation stripped, so a short number
    // matches inside any EAN or date on the label and outranks a real hit.
    @Test func productScanMatcherIgnoresShortNumbersBuriedInOtherFigures() {
        let context = makeContext()
        let decoy = Product(context: context)
        decoy.id = UUID()
        decoy.designation = "Unrelated"
        decoy.warehouseArticleNumber = "163"      // sits inside the EAN below

        #expect(ProductScanMatcher.bestMatch(for: "4 012346 163703", in: context) == nil)
    }

    // MARK: - Product detail proposals from a label

    @Test func productDetailProposalsPreselectBlanksAndNotOverwrites() throws {
        let context = makeContext()
        let product = Product(context: context)
        product.id = UUID()
        product.designation = "Kreuzkümmel, ganz lose"
        product.originCountry = "Deutschland"        // already set, and wrong
        // ean / ingredients are empty

        let fields = LabelFields(ean: "4012346163703",
                                 originCountry: "Indien",
                                 ingredients: "Kreuzkümmel* aus ökologischem Landbau")
        let proposals = ProductDetailProposals.make(from: fields, for: product)

        let byField = Dictionary(uniqueKeysWithValues: proposals.map { ($0.field, $0) })
        // Filling a blank is pre-selected.
        #expect(byField[.ean]?.isSelected == true)
        #expect(byField[.ingredients]?.isSelected == true)
        // Replacing an existing value is offered but NOT pre-selected.
        let country = try #require(byField[.originCountry])
        #expect(country.overwrites)
        #expect(country.isSelected == false)
        #expect(country.current == "Deutschland")
        #expect(country.scanned == "Indien")
    }

    // Nothing to decide when the label adds nothing.
    @Test func productDetailProposalsSkipEmptyAndUnchangedFields() {
        let context = makeContext()
        let product = Product(context: context)
        product.id = UUID()
        product.ean = "4012346163703"
        let fields = LabelFields(ean: "4012346163703")
        #expect(ProductDetailProposals.make(from: fields, for: product).isEmpty)
    }

    @Test func productDetailProposalsApplyOnlySelectedFields() throws {
        let context = makeContext()
        let product = Product(context: context)
        product.id = UUID()
        product.originCountry = "Deutschland"

        let fields = LabelFields(ean: "4012346163703", originCountry: "Indien")
        var proposals = ProductDetailProposals.make(from: fields, for: product)
        #expect(proposals.count == 2)
        // Opt in to the overwrite, leave the rest as defaulted.
        for i in proposals.indices where proposals[i].field == .originCountry {
            proposals[i].isSelected = true
        }
        let changed = ProductDetailProposals.apply(proposals, to: product)
        #expect(changed == 2)
        #expect(product.originCountry == "Indien")
        #expect(product.ean == "4012346163703")

        // Deselecting everything writes nothing.
        let untouched = ProductDetailProposals.make(from: fields, for: product)
        #expect(untouched.isEmpty)
    }

    // MARK: - Kornkraft overlay sticker

    // Verbatim Vision OCR of the boxed sticker Kornkraft applies over a Davert
    // sack. The values sit in ruled boxes, so OCR emits every caption first and
    // then every value - no line holds both, which is why the generic
    // line-by-line parser cannot read it.
    @Test func kornkraftOverlayPairsCaptionColumnWithValueColumn() throws {
        let lines = [
            "Nettoeinwage:",        // OCR drops a letter
            "Chargenummer:",
            "MHD:",
            "LOT Nr:",
            "Papiersäcke: Ska",
            "91045001",
            "05.2030šŚ",            // OCR noise after the date
            "0000679-2525",
            "Bio Hagelzucker"
        ]
        let overlay = try #require(KornkraftScanRule.overlay(fromLines: lines))
        #expect(overlay.chargeNumber == "91045001")
        #expect(overlay.lotNumber == "0000679-2525")
        // Chargennummer wins: it traces to the producer, LOT Nr is Kornkraft's
        // own repack reference.
        #expect(overlay.preferredLot == "91045001")
        let parts = Calendar(identifier: .gregorian)
            .dateComponents([.year, .month], from: try #require(overlay.bestBefore))
        #expect(parts.year == 2030)
        #expect(parts.month == 5)
    }

    // A label without the sticker must fall through untouched.
    @Test func kornkraftOverlayIgnoresOrdinaryLabels() {
        let lines = ["LEBENSBAUM", "Art.-Nr.: 1637", "Mindestens haltbar bis Ende: 07/2029", "L105673"]
        #expect(KornkraftScanRule.overlay(fromLines: lines) == nil)
    }

    // "siehe Zusatzetikett" means the value is on a second sticker. The old
    // fallback would have read the *next* line's date as the MHD.
    @Test func additionalLabelDeferralIsFlaggedAndBlocksTheDateFallback() {
        let text = """
        Bio Pasta Superiore Lasagne
        Mindestens haltbar bis: siehe Zusatzetikett
        Byodo Naturkost GmbH, Leisederstraße 2, DE-84453 Mühldorf
        Hergestellt am 14.02.2026
        """
        let fields = LabelFieldParser.parse(text)
        #expect(fields.refersToAdditionalLabel)
        #expect(fields.bestBefore == nil)   // must NOT adopt 14.02.2026
    }

    // Small print on a real label comes back from OCR as a long run of short
    // lines. The list used to stop after eight of them, so everything from
    // "Haselnüsse" on was silently dropped.
    @Test func longIngredientListIsNotCutOffAfterEightLines() {
        let text = """
        Bio Studentenfutter
        Zutaten: Rosinen*,
        Cashewkerne*,
        Mandeln*,
        Walnusskerne*,
        Sonnenblumenkerne*,
        Kürbiskerne*,
        Haselnüsse*,
        Paranüsse*,
        Sultaninen*,
        Sesam*,
        Reismehl*.
        *aus kontrolliert biologischem Anbau
        Nährwerte je 100 g
        """
        let fields = LabelFieldParser.parse(text)
        let ingredients = fields.ingredients ?? ""
        #expect(ingredients.hasPrefix("Rosinen*"))
        #expect(ingredients.contains("Haselnüsse*"))
        #expect(ingredients.contains("Reismehl*"))
        #expect(ingredients.contains("biologischem Anbau"))
        // The nutrition table is the next block and stays out of it.
        #expect(!ingredients.contains("Nährwerte"))
    }

    // The allergen note wraps too; only its first line used to survive.
    @Test func allergenNoteIsReadAcrossItsWrappedLines() {
        let text = """
        Bio Mehrkornbrot
        Zutaten: Weizenmehl*, Wasser, Roggenmehl*, Salz.
        Enthält: Weizen, Roggen, Gerste,
        Hafer, Sesam.
        Kann Spuren von Milch,
        Soja und Schalenfrüchten enthalten.
        Mindestens haltbar bis: 14.02.2027
        """
        let fields = LabelFieldParser.parse(text)
        let allergens = fields.allergens ?? ""
        #expect(allergens.contains("Weizen"))
        #expect(allergens.contains("Hafer"))
        #expect(allergens.contains("Sesam"))
        #expect(allergens.contains("Schalenfrüchten"))
        // The best-before line below is a block of its own.
        #expect(!allergens.contains("14.02.2027"))
        // The allergen note is no longer swallowed by the ingredients list.
        #expect(!(fields.ingredients ?? "").contains("Roggen, Gerste"))
    }

    // Without the eight-line cap, a list with no closing section must still not
    // run on into the producer's address.
    @Test func ingredientsStopAtTheProducerAddressWithoutASectionCue() {
        let text = """
        Bio Dinkelnudeln
        Zutaten: Dinkelvollkornmehl*,
        Wasser.
        Byodo Naturkost GmbH
        Leisederstraße 2, DE-84453 Mühldorf
        """
        let fields = LabelFieldParser.parse(text)
        let ingredients = fields.ingredients ?? ""
        #expect(ingredients == "Dinkelvollkornmehl*, Wasser")
    }

    @Test func additionalLabelDeferralToleratesOCRMangling() {
        #expect(LabelFieldParser.defersToAdditionalLabel("siehe Zusatzetikett"))
        #expect(LabelFieldParser.defersToAdditionalLabel("slehe Zusatzetikett"))
        #expect(LabelFieldParser.defersToAdditionalLabel("s. Etikett"))
        #expect(!LabelFieldParser.defersToAdditionalLabel("Bio Hagelzucker"))
        #expect(!LabelFieldParser.defersToAdditionalLabel("MHD: 31.05.2028"))
    }

    // MARK: - Flensburger ingredient-spec importer

    // A Flensburger product "Spezifikation" sheet: ingredients (Zutaten) rejoined
    // across a hyphenated wrap, a concise allergen summary built from the EU-1169
    // table (contains = Soja; traces = the "o" rows + the free sentence), and the
    // origin country from the next line after "Ursprungsland:".
    @Test func flensburgerIngredientSpecParses591() throws {
        let text = """
        FDF-Art.-Nr. Grundartikel: 591 FDF Art.-Nr. Fertigware:
        D Art. Nr. 591 Vegane Blonde Kritz (weiß)
        Zutaten: Pflanzenbasierte Schokolade: (Zucker, Kakaobutter, Reissiruppulver,
        Kichererbsenproteinkonzentrat, Emulgator: Lecithine (SOJA), natürliches Vanillearoma),
        Zucker, Glukosesirup, modifizierte Stärke (Tapioka, Kartoffel), Ammoniak-
        Zuckerkulör (E150c), natürliche Aromen (Lakritz, Anisöl).
        Kakao: 36 % mindestens in der Schokoladenkuvertüre
        Kann Spuren von Erdnüssen, Schalenfrüchten und Milch enthalten.
        Ursprungsland:
        Deutschland
        Lebensmittelallergene gemäß VO (EU) 1169/2011
        Nr.: Bezeichnung X X Zutat / Inhaltsstoff
        1 Glutenhaltige Getreide + -
        erzeugnisse x nein ja
        5 Erdnüsse + -erzeugnisse nein o ja Spuren
        6 Soja + -erzeugnisse nein x ja Sojalecithine
        7 Milch + -erzeugnisse, einschl.
        Lactose nein o ja Spuren
        8 Schalenfrüchte + -erzeugnisse x nein o ja Spuren
        „o“: nicht deklarationspflichtig
        """
        let spec = try #require(FlensburgerDrageeIngredientImporter.parse(
            text: text, fileName: "591 Vegane Blonde Kritz_WEISS.pdf"))

        #expect(spec.articleCandidates.contains("591"))
        #expect(spec.ingredients.hasPrefix("Pflanzenbasierte Schokolade:"))
        // Hyphenated wrap rejoined into one word.
        #expect(spec.ingredients.contains("Ammoniak-Zuckerkulör"))
        // "Kakao: …" is a stop line, not an ingredient.
        #expect(!spec.ingredients.contains("Kakao: 36"))
        #expect(spec.allergens == "Enthält: Soja. Kann Spuren enthalten: Erdnüsse, Milch, Schalenfrüchte.")
        #expect(spec.originCountry == "Deutschland")
    }

    // Milk product: the Milch row's substance wraps onto an extra line
    // ("Süßmolkenpulver, Milchzucker"); that text must not bleed into the next
    // row (Schalenfrüchte) and mis-mark it as Milch. Contains = Soja, Milch,
    // Schalenfrüchte; the sentence's "anderen Schalenfrüchten" trace is dropped
    // because Schalenfrüchte is already contained.
    @Test func flensburgerIngredientSpecMilkRowDoesNotBleed() throws {
        let text = """
        FDF-Art.-Nr. Grundartikel: 220 FDF Art.-Nr. Fertigware:
        Zutaten: Zucker, geröstete HASELNÜSSE (25 %), Kakaobutter, VOLLMILCHPULVER, Emulgator: Lecithine (SOJA).
        Kann Spuren von Erdnüssen und anderen Schalenfrüchten enthalten.
        Ursprungsland:
        Deutschland
        Lebensmittelallergene gemäß VO (EU) 1169/2011
        5 Erdnüsse + -erzeugnisse nein o ja Spuren
        6 Soja + -erzeugnisse nein x ja Sojalecithine
        7 Milch + -erzeugnisse, einschl.
        Lactose nein x ja Sahnepulver, Vollmilchpulver,
        Süßmolkenpulver, Milchzucker
        8 Schalenfrüchte + -erzeugnisse nein x ja Haselnüsse und Spuren anderer
        Schalenfrüchte
        9 Sellerie + -erzeugnisse x nein ja
        „o“: nicht deklarationspflichtig
        """
        let spec = try #require(FlensburgerDrageeIngredientImporter.parse(
            text: text, fileName: "220  Sahne Kakao Haselnüsse.pdf"))
        #expect(spec.allergens == "Enthält: Soja, Milch, Schalenfrüchte. Kann Spuren enthalten: Erdnüsse.")
    }

    // Alternate table template ("ja (Spuren)") and an "Ursprungsland" label with
    // no colon (value on the next line). Vegan product: contains Erdnüsse only.
    @Test func flensburgerIngredientSpecAltTemplate() throws {
        let text = """
        FDF-Art.-Nr. Grundartikel: B330V FDF Art.-Nr. Fertigware:
        Zutaten: Rohrzucker*, Kakaomasse*, ERDNÜSSE(22%)*, Kakaobutter*, Reisstärke*.
        Kann Spuren von Schalenfrüchten und Milchbestandteilen enthalten.
        Ursprungsland
        Deutschland
        Lebensmittelallergene gemäß VO (EU) 1169/2011
        5 Erdnüsse und daraus gewonnene Erzeugnisse nein x ja Erdnüsse
        7 Milch und daraus gewonnene Erzeugnisse
        einschließlich Laktose nein o ja (Spuren)
        8 Schalenfrüchte und daraus gewonnene
        Erzeugnisse nein o ja (Spuren)
        „o“: nicht deklarationspflichtig
        """
        let spec = try #require(FlensburgerDrageeIngredientImporter.parse(
            text: text, fileName: "B330V Bio Schoko-Erdnüsse R.7(vegan).pdf"))
        #expect(spec.allergens == "Enthält: Erdnüsse. Kann Spuren enthalten: Milch, Schalenfrüchte.")
        #expect(spec.originCountry == "Deutschland")
    }

    // "Mandeln" is written lowercase in the Zutaten (not emphasised), yet the
    // allergen table marks Schalenfrüchte as contained — so the summary is built
    // from the table, not from capitalised ingredient tokens.
    @Test func flensburgerIngredientSpecUsesTableNotCaps() throws {
        let text = """
        FDF-Art.-Nr. Grundartikel: 811 FDF Art.-Nr. Fertigware:
        Zutaten: Zucker, Kakaomasse, Mandeln (10%), Kakaobutter, Glukosesirup, WEIZENMEHL.
        Kann Spuren von Erdnüssen, anderen Schalenfrüchten und Milch enthalten.
        Ursprungsland:
        Deutschland
        Lebensmittelallergene gemäß VO (EU) 1169/2011
        1 glutenhaltiges Getreide und daraus
        hergestellte Erzeugnisse nein x ja Weizenmehl
        6 Soja und daraus gewonnene Erzeugnisse nein x ja Sojalecithine
        8 Schalenfrüchte und daraus gewonnene
        Erzeugnisse nein x ja Mandeln
        Bestätigung
        """
        let spec = try #require(FlensburgerDrageeIngredientImporter.parse(
            text: text, fileName: "811  Salmiak Marzipan Kugeln.pdf"))
        #expect(spec.allergens.contains("Schalenfrüchte"))
        #expect(spec.allergens.hasPrefix("Enthält: Gluten, Soja, Schalenfrüchte."))
    }

    // Article matching: the filename token wins over the in-document Grundartikel
    // when they diverge (article 550's Grundartikel is CA552, but the catalog key
    // is 550). The candidate loop that the import sheet runs picks 550.
    @Test func flensburgerIngredientArticlePrefersFilename() throws {
        let context = makeContext()
        let vendor = makeVendor(in: context, profile: "FlensburgerDragee")
        let product = Product(context: context)
        product.id = UUID()
        product.articleNumber = "550"
        product.designation = "Zimt Nougat Mandeln"
        product.vendor = vendor

        let text = """
        FDF-Art.-Nr. Grundartikel: CA552 FDF Art.-Nr. Fertigware: 550
        D Art. Nr. CA552 Zimt Nougat Mandeln
        Zutaten: Zucker, geröstete MANDELN(20 %), Kakaobutter, VOLLMILCHPULVER.
        Kann Spuren von Erdnüssen und anderen Schalenfrüchten enthalten.
        Ursprungsland:
        Deutschland
        Lebensmittelallergene gemäß VO (EU) 1169/2011
        6 Soja + -erzeugnisse x nein ja
        „o“: nicht deklarationspflichtig
        """
        let spec = try #require(FlensburgerDrageeIngredientImporter.parse(
            text: text, fileName: "550  Gewürz Mandeln Gianduja.pdf"))
        #expect(spec.articleCandidates.first == "550")
        #expect(spec.articleCandidates.contains("CA552"))

        // The sheet's match loop: first candidate that hits the catalog wins.
        let index = PDFOrderExtractor.catalogIndex(for: vendor)
        let matched = spec.articleCandidates.lazy
            .map { PDFOrderExtractor.match(articleNumber: $0, in: index) }
            .first { $0.id != nil }
        #expect(matched?.id == product.objectID)
    }

    // Order matching: article number is strong; when it misses, fall back to
    // the manufacturer article number (a weaker, confirm-me match).
    @Test func orderMatchFallsBackToManufacturerArticleNumber() {
        let context = makeContext()
        let vendor = makeVendor(in: context, profile: "Bode")
        let product = Product(context: context)
        product.id = UUID()
        product.articleNumber = "CATALOG-1"
        product.manufacturerArticleNumber = "75066"
        product.vendor = vendor

        let index = PDFOrderExtractor.catalogIndex(for: vendor)

        let strong = PDFOrderExtractor.match(articleNumber: "CATALOG-1", in: index)
        #expect(strong.id == product.objectID)
        #expect(strong.confidence == .articleNumber)

        let fallback = PDFOrderExtractor.match(articleNumber: "75066", in: index)
        #expect(fallback.id == product.objectID)
        #expect(fallback.confidence == .mfgArticleNumber)

        let miss = PDFOrderExtractor.match(articleNumber: "does-not-exist", in: index)
        #expect(miss.id == nil)
        #expect(miss.confidence == .none)
    }

    // Kornkraft mail order-confirmation (RTF table → NSAttributedString puts
    // each cell on its own line). Columns: ArtNr / Beschreibung / Einzelpreis
    // / Gebinde / Anzahl / Preis. Anzahl is the ordered quantity (not Preis).
    @Test func kornkraftOrderImporterParsesFlattenedTable() throws {
        let context = makeContext()
        let vendor = makeVendor(in: context, profile: "Kornkraft")
        let text = """
        Bestellung vom 17.08.2026 15:12:43
        Kundennummer
        011259
        ArtNr
        Beschreibung
        Einzelpreis
        Gebinde
        Anzahl
        Preis
        20165
        Quinoa, Kornkraft Hausmarke
        Bolivien / EG-Bio-Verordnung
        5,59 €
        5 kg
        1
        27,95 €
        61888
        Geschirrspülmittel Sensitiv, Sonett
        Deutschland / Wasch-, Putz- und Reinigungsmittel
        19,36 €
        1 x 10 l
        1
        19,36 €
        28961
        Dinkel-Spirelli hell lose, Naturata
        Deutschland / Demeter
        4,39 €
        5 kg
        2
        43,90 €
        Nettowarenwert
        19
        519,33 €
        Lieferung
        """
        let extracted = KornkraftOrderImporter.extract(text: text, vendor: vendor, in: context)

        #expect(extracted.customerNumber == "011259")
        #expect(extracted.orderDate != nil)
        #expect(extracted.lines.count == 3)   // footer excluded

        let quinoa = try #require(extracted.lines.first { $0.articleNumber == "20165" })
        #expect(quinoa.designation == "Quinoa, Kornkraft Hausmarke")
        #expect(quinoa.amount == 1)            // Anzahl, not the 27,95 total
        #expect(quinoa.measure == "5")
        #expect(quinoa.unit == "kg")
        #expect(quinoa.unitPrice == 5.59)

        // Multi-pack Gebinde and Anzahl > 1.
        let spirelli = try #require(extracted.lines.first { $0.articleNumber == "28961" })
        #expect(spirelli.amount == 2)
        let soap = try #require(extracted.lines.first { $0.articleNumber == "61888" })
        #expect(soap.measure == "1 x 10")
        #expect(soap.unit == "l")
    }

    // Kornkraft invoice PDF (clean embedded text layer, one item per line).
    // Verbatim slice of a real invoice: the eVK column is present on some rows
    // and absent on others, one description wraps so its prices land on the
    // next line (and its country "MG" is split M … G), and three blocks must
    // never be imported - the Kraftstoff-Pauschale service row, the "Nicht
    // lieferbare Artikel" block, and the Pfandlieferungen block.
    @Test func kornkraftInvoiceImporterParsesItemsAndSkipsNonGoods() throws {
        let context = makeContext()
        let vendor = makeVendor(in: context, profile: "KornkraftInvoice")
        let text = """
        Vollgut UG
        Krusenrotter Weg 121
        24113 Kiel
        Rechnung Nr. 1153589
        Datum
        Rechnung 26.11.2026
        Kunden Nr. 11259
        Artikel Menge VPE Bezeichnung BvH HK Kl IK Ld eVK(€) Einzel(€)
        Gesamt(€)
        97051 1 1 x Kraftstoff-Pauschale KK 5,80 5,80 N*
        Auftrag 1082116 geliefert am 27.11.2026
        36150 3 6 x 420 g Tomaten Passata im Pfandglas UNV C% DE 2,89 1,88 33,84
        29910 1 20 kg Schoko Cornflakes, lose *LN* C% DE 9,69 193,80
        44457 1 8 x 1 Stück Bourbon-Vanille Schote LEB EG M
        3,79 2,23 17,84 N
        G
        61888 2 1 x 10 l Geschirrspülmittel Sensitiv SNT WP DE 30,99 19,36 38,72 *
        Nicht lieferbare Artikel zu Auftrag 1082116
        20145 5 kg Nackthafer Bioland Bvh KK DB DE 2,30 0,00
        Pfandlieferungen
        99346 1 IFCO - LiftLock (schw./grün) 3,50 3,50
        99563 3 Circujar (6x0,44l) 3,50 10,50
        Summe Netto-Umsatz im aktuellen Jahr (2026): 2391,85 €
        """
        let extracted = KornkraftInvoiceImporter.extract(text: text, vendor: vendor, in: context)

        #expect(extracted.orderNumber == "1153589")
        #expect(extracted.customerNumber == "11259")
        #expect(extracted.orderDate != nil)

        // Only the four delivered goods rows.
        #expect(extracted.lines.count == 4)
        let numbers = Set(extracted.lines.map(\.articleNumber))
        #expect(numbers == ["36150", "29910", "44457", "61888"])
        // The postal code above the table header is not an article.
        #expect(!numbers.contains("24113"))

        // Three prices: eVK / Einzel / Gesamt - the unit price is Einzel.
        let passata = try #require(extracted.lines.first { $0.articleNumber == "36150" })
        #expect(passata.amount == 3)
        #expect(passata.measure == "6 x 420")
        #expect(passata.unit == "g")
        #expect(passata.designation == "Tomaten Passata im Pfandglas")
        #expect(passata.unitPrice == 1.88)
        #expect(passata.originCountry == "DE")

        // Two prices only: Einzel / Gesamt, read from the right.
        let cornflakes = try #require(extracted.lines.first { $0.articleNumber == "29910" })
        #expect(cornflakes.designation == "Schoko Cornflakes, lose")
        #expect(cornflakes.unitPrice == 9.69)
        #expect(cornflakes.measure == "20")
        #expect(cornflakes.unit == "kg")

        // Wrapped row: prices pulled from the following line, split country dropped.
        let vanilla = try #require(extracted.lines.first { $0.articleNumber == "44457" })
        #expect(vanilla.amount == 1)
        #expect(vanilla.designation == "Bourbon-Vanille Schote")
        #expect(vanilla.measure == "8 x 1")
        #expect(vanilla.unit == "Stück")
        #expect(vanilla.unitPrice == 2.23)
        #expect(vanilla.originCountry == "")
    }

    // The two Kornkraft importers share a displayName so the registry can route
    // by signature; the signatures must never both claim the same document.
    @Test func kornkraftImporterSignaturesAreMutuallyExclusive() {
        let invoice = """
        Rechnung Nr. 1153589
        Kunden Nr. 11259
        Artikel Menge VPE Bezeichnung BvH HK Kl IK Ld eVK(€) Einzel(€)
        """
        let confirmation = """
        Bestellung vom 17.08.2026 15:12:43
        Kundennummer
        ArtNr
        Beschreibung
        Gebinde
        """
        #expect(KornkraftInvoiceImporter.matches(text: invoice))
        #expect(!KornkraftOrderImporter.matches(text: invoice))
        #expect(KornkraftOrderImporter.matches(text: confirmation))
        #expect(!KornkraftInvoiceImporter.matches(text: confirmation))
    }

    // Gut Rosenkrantz invoice (Ausgangsrechnung). Verbatim `PDFDocument.string`
    // slice — the real reflow scatters each item's tokens across lines: Charge
    // on its own line, Artikelnr. sometimes inline / sometimes standalone,
    // amounts floating, a page break with repeated header/footer, a doubled
    // position number ("12 11"), and a number-less item with a wrapped "1 kg".
    // Verifies lot = the Charge value and origin → country + derived EU-organic
    // classification, robust to all of the above.
    @Test func gutRosenkrantzOrderImporterParsesInvoice() throws {
        let context = makeContext()
        let vendor = makeVendor(in: context, profile: "GutRosenkrantz")
        for (art, name) in [("10535", "4-Kornflocken"), ("11539", "Früchte Müsli Bio"),
                            ("18647", "Pasta Gramigna"), ("12526", "Walnussbruch hell Bio"),
                            ("10003", "Gerste Bioland")] {
            let p = Product(context: context)
            p.id = UUID(); p.articleNumber = art; p.designation = name; p.vendor = vendor
        }

        let text = """
        Ausgangsrechnung
        Belegnummer Datum Seite
        3199665
        06.08.2026
        1 / 3
        Kundennummer
        103571
        Preis
        Beschreibung Menge ME MwSt
        Gesamt EUR
        Grünkern und Haferkleine sind leider nicht verfügbar.
        Basierend auf Lieferschein 2168692 vom 04.08.2026. Lieferdatum 06.08.2026.
        1 4-Kornflocken (Hafer/Gersten/Roggen/Weizenfl.)
        Bioland 20 kg
        Artikelnr.: 10535 Lieferdatum 06.08.2026
        Chargennr. GR 9022249.2
        20,000 kg 1,88 7,00 37,60
        20,000 Charge: 13.02.2027; EU
        2 Früchte Müsli Bio 10 kg (4 x 2,5 kg) Artikelnr.: 11539 Lieferdatum 06.08.2026
        10,000 kg 7,99 7,00 79,90
        Chargennr. GR 137256
        10,000 Charge: 926862; EU/nicht EU
        4 Pasta Gramigna (Gabelspaghetti) Semola Bio 4 x 3 kg 12,000 kg 1,70 7,00 20,40
        Artikelnr.: 18647 Lieferdatum 06.08.2026
        Chargennr. GR 135116
        12,000 Charge: L26M444917; IT
        6 Walnussbruch hell Bio 10 kg 10,000 kg 8,38 7,00 83,80
        Artikelnr.: 12526 Lieferdatum 06.08.2026
        Chargennr. GR 135670
        10,000 Charge: UA2112250122; UA
        Übertrag
        366,25
        Handelsgesellschaft für Naturprodukte mbH
        Förde Sparkasse
        BIC: NOLADE21KIE
        IBAN: DE74 2105 0170 0000 5544 44
        DE-ÖKO-001, EG.-Nr.: DE-SH-001-6035-BCDE
        CKSPRINT*d8d89133-5fe0-4eec-a3c0-12835e0632bf*
        Ausgangsrechnung
        Belegnummer Datum Seite
        3199665
        06.08.2026
        2 / 3
        Preis
        Beschreibung Menge ME MwSt
        Gesamt EUR
        Übertrag
        366,25
        8 Gerste Bioland 25 kg Artikelnr.: 10003 Lieferdatum 06.08.2026
        25,000 kg 1,26 7,00 31,50
        Chargennr. GR 136787
        25,000 Charge: 30032143262; DE
        12 11 Brotgewürz, Gewürzmischung gemahlen Bio 1 kg 1,000 kg 15,35 7,00 15,35
        Artikelnr.: 16003 Lieferdatum 06.08.2026
        Chargennr. GR 135641
        1,000 Charge: 25188017; EU/nicht EU
        Kräuter der Provence klassisch, Gewürzmischung Bio
        1 kg
        Artikelnr.: 16155 Lieferdatum 06.08.2026
        1,000 kg 19,80 7,00 19,80
        Chargennr. GR 137048
        1,000 Charge: 260527; EU/nicht EU
        15 Lorbeerblätter ganz Bio 1 kg Artikelnr.: 16100 Lieferdatum 06.08.2026
        1,000 kg 27,97 7,00 27,97
        Chargennr. GR 135981
        1,000 Charge: 26007426; TR
        19 Dieselzuschlag / Diesel surcharge 1,000 Stk 15,00 7,00 15,00
        Artikelnr.: 81007 Lieferdatum 06.08.2026
        Nettobetrag
        744,79
        """

        let extracted = GutRosenkrantzOrderImporter.extract(text: text, vendor: vendor, in: context)

        #expect(extracted.orderNumber == "3199665")
        #expect(extracted.customerNumber == "103571")
        #expect(extracted.orderDate != nil)
        #expect(extracted.lines.count == 9)

        func line(_ art: String) throws -> PDFOrderExtractor.CandidateLine {
            try #require(extracted.lines.first { $0.articleNumber == art })
        }

        // Description wraps onto a second line; Artikelnr. standalone; amounts
        // and Charge each on their own line. Classification token "EU".
        let korn = try line("10535")
        #expect(korn.amount == 20)
        #expect(korn.unit == "kg")
        #expect(korn.unitPrice == 1.88)
        #expect(korn.designation == "4-Kornflocken (Hafer/Gersten/Roggen/Weizenfl.) Bioland 20 kg")
        #expect(korn.lotCode == "13.02.2027")
        #expect(korn.originCountry == "")
        #expect(korn.originClassification == "EU-Landwirtschaft")
        #expect(korn.matchConfidence == .articleNumber)

        // Description + Artikelnr. on one line; mixed classification token.
        let fruechte = try line("11539")
        #expect(fruechte.amount == 10)
        #expect(fruechte.designation == "Früchte Müsli Bio 10 kg (4 x 2,5 kg)")
        #expect(fruechte.lotCode == "926862")
        #expect(fruechte.originCountry == "")
        #expect(fruechte.originClassification == "EU-/Nicht EU-Landwirtschaft")

        // Country code IT → EU member → derived classification.
        let pasta = try line("18647")
        #expect(pasta.amount == 12)
        #expect(pasta.lotCode == "L26M444917")
        #expect(pasta.originCountry == "IT")
        #expect(pasta.originClassification == "EU-Landwirtschaft")

        // Country code UA → non-EU → derived classification.
        let walnuss = try line("12526")
        #expect(walnuss.amount == 10)
        #expect(walnuss.lotCode == "UA2112250122")
        #expect(walnuss.originCountry == "UA")
        #expect(walnuss.originClassification == "Nicht EU-Landwirtschaft")

        // First item after a page break — header/footer noise filtered out.
        let gerste = try line("10003")
        #expect(gerste.amount == 25)
        #expect(gerste.designation == "Gerste Bioland 25 kg")
        #expect(gerste.lotCode == "30032143262")
        #expect(gerste.originCountry == "DE")
        #expect(gerste.originClassification == "EU-Landwirtschaft")

        // Doubled leading position number ("12 11") stripped.
        let brot = try line("16003")
        #expect(brot.amount == 1)
        #expect(brot.designation == "Brotgewürz, Gewürzmischung gemahlen Bio 1 kg")
        #expect(brot.lotCode == "25188017")

        // Number-less item with a wrapped "1 kg" pack line.
        let kraeuter = try line("16155")
        #expect(kraeuter.amount == 1)
        #expect(kraeuter.designation == "Kräuter der Provence klassisch, Gewürzmischung Bio 1 kg")
        #expect(kraeuter.originClassification == "EU-/Nicht EU-Landwirtschaft")

        // Country code TR → non-EU.
        let lorbeer = try line("16100")
        #expect(lorbeer.originCountry == "TR")
        #expect(lorbeer.originClassification == "Nicht EU-Landwirtschaft")

        // Surcharge row: no Charge line → empty lot/origin, still imported.
        let diesel = try line("81007")
        #expect(diesel.amount == 1)
        #expect(diesel.unit == "Stk")
        #expect(diesel.lotCode == "")
        #expect(diesel.originClassification == "")
        #expect(diesel.matchedProductID == nil)
    }

    // Flensburger Dragee-Fabrik (agilus) prepayment invoice. Verbatim
    // PDFDocument.string slice: amount = Menge, alphanumeric article numbers,
    // the pack ("2,5 KG") embedded in the name and split into
    // measure/unit/carton, and BIO rows whose name is mangled (2,5 -> 2) or
    // dropped entirely (B9330V).
    @Test func flensburgerDrageeOrderImporterParsesInvoice() throws {
        let context = makeContext()
        let vendor = makeVendor(in: context, profile: "FlensburgerDragee")
        for (art, name) in [("1206", "Himbeeren Double"), ("9573", "Salmiak Kritz"),
                            ("B9104V", "Mini Schokolinsen")] {
            let p = Product(context: context)
            p.id = UUID(); p.articleNumber = art; p.designation = name; p.vendor = vendor
        }

        let text = """
        Seite: 1 / 2
        VORAUSZAHLUNGSRECHNUNG
        Datum: 25.08.26
        Auftragsnr.: AG202602832
        Kunden-Nr.: 20034
        Lieferdatum: 04.09.26
        Auftragsdatum: 24.08.26
        Menge Artikel-Nr. Artikelbezeichnung Anzahl Einheit Einzelpreis EUR Betrag EUR
        1 1206 HIMBEEREN DOUBLE 2,5 KG 1 KRT 72,10 72,10
        1 1207 SAUERKIRSCHEN (VEG.) 2,5 1 KRT 85,20 85,20
        1 9573 SALMIAK KRITZ 2,5 KG 1 KRT 42,50 42,50
        1 9841 LIMETTEN-MANDELN 2,5 KG 1 KRT 48,03 48,03
        1 B9104V (BIO) MINI SCHOKOLINSEN 2 1 KRT 52,68 52,68
        1 B9330V 1 KRT 51,75 51,75
        7% MwSt. 352,26 EUR 24,66 EUR
        Endbetrag 376,92 EUR
        """

        let extracted = FlensburgerDrageeOrderImporter.extract(text: text, vendor: vendor, in: context)

        #expect(extracted.orderNumber == "AG202602832")
        #expect(extracted.customerNumber == "20034")
        #expect(extracted.orderDate != nil)
        #expect(extracted.lines.count == 6)

        func line(_ art: String) throws -> PDFOrderExtractor.CandidateLine {
            try #require(extracted.lines.first { $0.articleNumber == art })
        }

        // Pack "2,5 KG" split off the name; amount = Menge; matched by article.
        let himbeeren = try line("1206")
        #expect(himbeeren.amount == 1)
        #expect(himbeeren.designation == "HIMBEEREN DOUBLE")
        #expect(himbeeren.measure == "2,5")
        #expect(himbeeren.unit == "KG")
        #expect(himbeeren.carton == "2,5")
        #expect(himbeeren.unitPrice == 72.10)
        #expect(himbeeren.matchConfidence == .articleNumber)

        // Trailing number without a unit → measure set, unit empty.
        let sauer = try line("1207")
        #expect(sauer.designation == "SAUERKIRSCHEN (VEG.)")
        #expect(sauer.measure == "2,5")
        #expect(sauer.unit == "")
        #expect(sauer.carton == "2,5")

        // Alphanumeric article number; BIO pack mangled 2,5 -> 2.
        let linsen = try line("B9104V")
        #expect(linsen.designation == "(BIO) MINI SCHOKOLINSEN")
        #expect(linsen.measure == "2")
        #expect(linsen.unitPrice == 52.68)

        // BIO row whose name dropped out entirely — still imported, labeled by
        // its article number so it's identifiable in review.
        let erdnuss = try line("B9330V")
        #expect(erdnuss.amount == 1)
        #expect(erdnuss.designation == "B9330V")
        #expect(erdnuss.measure == "")
        #expect(erdnuss.unitPrice == 51.75)
        #expect(erdnuss.matchedProductID == nil)
    }

    @Test func sevenTeaImporterUsesFullIngredientsColumn() throws {
        let context = makeContext()
        let vendor = makeVendor(in: context)
        // The short ingredient column (5) and the full column (8) carry
        // distinct strings; the importer must pick column 8.
        let csv = """
        \(Self.sevenTeaHeader)
        16;24033;4262545510109;N°16;Kräutertee;SHORT;ja;keine;LONG_FULL_INGREDIENTS;-;50;266;7,90 €;15,80 €;5,32 €;2,07 €;28%;31,90 €;6
        """
        let rows = SevenTeaCSVImporter.parse(csv: csv, vendor: vendor, in: context)
        let row = try #require(rows.first)
        #expect(row.ingredients == "LONG_FULL_INGREDIENTS")
        #expect(!row.ingredients.contains("SHORT"))
    }

    @Test func sevenTeaImporterStripsCurrencySymbolsAndThousands() throws {
        let context = makeContext()
        let vendor = makeVendor(in: context)
        let csv = """
        \(Self.sevenTeaHeader)
        16;24033-9;;N°16 1kg;Kräutertee;short;ja;keine;full;-;1.000;1.030;69,90 €;6,99 €;47,04 €;18,29 €;28%;47,04 €;1
        """
        let rows = SevenTeaCSVImporter.parse(csv: csv, vendor: vendor, in: context)
        let row = try #require(rows.first)
        #expect(row.measure == "1000")  // "1.000" → "1000"
        #expect(row.unit == "g")
        #expect(row.listPrice == 69.90)
        #expect(row.purchasePrice == 47.04)
    }

    @Test func sevenTeaImporterAnnotatesExistingProducts() throws {
        let context = makeContext()
        let vendor = makeVendor(in: context)
        let pre = Product(context: context)
        pre.id = UUID()
        pre.articleNumber = "24033"
        pre.designation = "stale"
        pre.vendor = vendor
        pre.createdAt = Date()
        try context.save()

        let csv = """
        \(Self.sevenTeaHeader)
        16;24033;4262545510109;N°16 | Kiel - Bio;Kräutertee;short;ja;keine;full;-;50;266;7,90 €;15,80 €;5,32 €;2,07 €;28%;31,90 €;6
        16;99999;;Brand New;Kräutertee;short;ja;keine;full;-;50;266;7,90 €;15,80 €;5,32 €;2,07 €;28%;31,90 €;6
        """
        let rows = SevenTeaCSVImporter.parse(csv: csv, vendor: vendor, in: context)
        #expect(rows.count == 2)
        let updateRow = try #require(rows.first { $0.articleNumber == "24033" })
        let insertRow = try #require(rows.first { $0.articleNumber == "99999" })
        #expect(updateRow.existingProductID == pre.objectID)
        #expect(insertRow.existingProductID == nil)
    }

    // MARK: - RepeatingTaskScheduler

    private func makeRepeatingList(in context: NSManagedObjectContext,
                                    name: String = "Daily cleaning",
                                    kind: RepeatingTaskScheduler.Frequency,
                                    weekdayMask: Int16 = 127,
                                    monthDay: Int16 = 1,
                                    timeOfDay: String,
                                    lastFiredAt: Date? = nil) -> RepeatingTaskList {
        let template = makeTemplate(in: context, kinds: [.toggle])
        let list = RepeatingTaskList(context: context)
        list.id = UUID()
        list.name = name
        list.isActive = true
        list.frequencyKind = kind.rawValue
        list.weekdayMask = weekdayMask
        list.monthDay = monthDay
        list.timeOfDay = timeOfDay
        list.lastFiredAt = lastFiredAt
        list.template = template
        list.createdAt = Date()
        return list
    }

    /// Builds a Date for "2026-05-23 at hour:minute" — a Saturday — using
    /// the Gregorian calendar so tests don't depend on the host's locale.
    private func date(_ year: Int, _ month: Int, _ day: Int,
                       _ hour: Int = 0, _ minute: Int = 0) -> Date {
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.hour = hour
        components.minute = minute
        return Calendar(identifier: .gregorian).date(from: components)!
    }

    @Test func repeatingSchedulerDailyFiresWhenTimeHasPassed() {
        let context = makeContext()
        let list = makeRepeatingList(in: context, kind: .daily, timeOfDay: "09:00")
        let now = date(2026, 5, 25, 10, 0)
        let fire = RepeatingTaskScheduler.mostRecentMissedFire(now: now, since: nil, list: list)
        #expect(fire == date(2026, 5, 25, 9, 0))
    }

    @Test func repeatingSchedulerDailySkipsWhenAlreadyFiredToday() {
        let context = makeContext()
        let list = makeRepeatingList(in: context, kind: .daily, timeOfDay: "09:00")
        let now = date(2026, 5, 25, 10, 0)
        let since = date(2026, 5, 25, 9, 30)
        let fire = RepeatingTaskScheduler.mostRecentMissedFire(now: now, since: since, list: list)
        #expect(fire == nil)
    }

    @Test func repeatingSchedulerWeeklyHonoursWeekdayMask() {
        let context = makeContext()
        let workdays: Int16 = 1 | 2 | 4 | 8 | 16  // Mon-Fri
        let list = makeRepeatingList(in: context, kind: .weekly,
                                      weekdayMask: workdays, timeOfDay: "09:30")
        // 2026-05-23 is a Saturday; Friday was 2026-05-22 09:30.
        let now = date(2026, 5, 23, 10, 0)
        let fire = RepeatingTaskScheduler.mostRecentMissedFire(now: now, since: nil, list: list)
        #expect(fire == date(2026, 5, 22, 9, 30))
    }

    @Test func repeatingSchedulerDoesNotBackfillMultiplePeriods() {
        let context = makeContext()
        let workdays: Int16 = 1 | 2 | 4 | 8 | 16
        let list = makeRepeatingList(in: context, kind: .weekly,
                                      weekdayMask: workdays, timeOfDay: "09:30")
        // since = Monday 2026-05-18 09:30, now = Monday 2026-05-25 10:00.
        // Expected: only the latest matching fire (Mon 05-25 09:30).
        let since = date(2026, 5, 18, 9, 30)
        let now = date(2026, 5, 25, 10, 0)
        let fire = RepeatingTaskScheduler.mostRecentMissedFire(now: now, since: since, list: list)
        #expect(fire == date(2026, 5, 25, 9, 30))
    }

    @Test func repeatingSchedulerCreatesChecklistAndStampsLastFiredAt() throws {
        let context = makeContext()
        let list = makeRepeatingList(in: context, kind: .daily, timeOfDay: "09:00")
        try context.save()

        let now = date(2026, 5, 25, 10, 0)
        let created = RepeatingTaskScheduler.catchUp(now: now, in: context)
        #expect(created == 1)
        #expect(list.lastFiredAt == date(2026, 5, 25, 9, 0))

        let request = Checklist.fetchRequest()
        let checklists = try context.fetch(request)
        #expect(checklists.count == 1)
        let checklist = try #require(checklists.first)
        #expect(checklist.repeatingTaskList?.objectID == list.objectID)
        #expect(checklist.isDone == false)
        // Generated runs are unassigned so any user can claim and process them.
        #expect(checklist.responsible == nil)
    }

    // Two devices share one `RepeatingTaskList`, so they share `lastFiredAt`.
    // A device that has not yet imported the other's update still sees the
    // fire as missed — it must adopt the existing run, not make a twin.
    @Test func repeatingSchedulerDoesNotSpawnATwinOfAnImportedRun() throws {
        let context = makeContext()
        let list = makeRepeatingList(in: context, kind: .daily, timeOfDay: "09:00")
        try context.save()

        let now = date(2026, 5, 25, 10, 0)
        #expect(RepeatingTaskScheduler.catchUp(now: now, in: context) == 1)

        // What an import from the other device looks like here: the run is in
        // the store, but this device's `lastFiredAt` was never updated.
        list.lastFiredAt = nil

        #expect(RepeatingTaskScheduler.catchUp(now: now, in: context) == 0)
        #expect(try context.count(for: Checklist.fetchRequest()) == 1)
        // The fire date is adopted, so the next launch does not re-check.
        #expect(list.lastFiredAt == date(2026, 5, 25, 9, 0))
    }

    // The guard is per list and per fire-date: a *different* day must still
    // fire, or a daily task would only ever run once.
    @Test func repeatingSchedulerStillFiresTheNextDay() throws {
        let context = makeContext()
        let list = makeRepeatingList(in: context, kind: .daily, timeOfDay: "09:00")
        try context.save()

        #expect(RepeatingTaskScheduler.catchUp(now: date(2026, 5, 25, 10, 0), in: context) == 1)
        #expect(RepeatingTaskScheduler.catchUp(now: date(2026, 5, 26, 10, 0), in: context) == 1)
        #expect(try context.count(for: Checklist.fetchRequest()) == 2)
        #expect(list.lastFiredAt == date(2026, 5, 26, 9, 0))
    }

    // Two lists can carry the same name; the guard must not let one swallow
    // the other's run.
    @Test func repeatingSchedulerKeepsTwoListsApart() throws {
        let context = makeContext()
        _ = makeRepeatingList(in: context, name: "Reinigung", kind: .daily, timeOfDay: "09:00")
        _ = makeRepeatingList(in: context, name: "Reinigung", kind: .daily, timeOfDay: "09:00")
        try context.save()

        #expect(RepeatingTaskScheduler.catchUp(now: date(2026, 5, 25, 10, 0), in: context) == 2)
        #expect(try context.count(for: Checklist.fetchRequest()) == 2)
    }

    // `pendingFires` decides whether a launch waits for the first CloudKit
    // import, so it has to agree with `catchUp` and write nothing itself.
    @Test func pendingFiresAgreesWithCatchUpAndWritesNothing() throws {
        let context = makeContext()
        let list = makeRepeatingList(in: context, kind: .daily, timeOfDay: "09:00")
        try context.save()

        let now = date(2026, 5, 25, 10, 0)
        #expect(RepeatingTaskScheduler.pendingFires(now: now, in: context).count == 1)
        #expect(try context.count(for: Checklist.fetchRequest()) == 0)
        #expect(list.lastFiredAt == nil)

        #expect(RepeatingTaskScheduler.catchUp(now: now, in: context) == 1)
        #expect(RepeatingTaskScheduler.pendingFires(now: now, in: context).isEmpty)
    }

    // MARK: - RepeatingRunDuplicateCleanup

    /// Two runs of one list claiming the same slot, exactly as the duplicate
    /// bug left them: same list, same title.
    private func makeTwinRuns(in context: NSManagedObjectContext,
                              count: Int = 2) -> [Checklist] {
        let list = makeRepeatingList(in: context, kind: .daily, timeOfDay: "09:00")
        return (0..<count).map { index in
            let run = ChecklistFactory.makeChecklist(
                from: list.template!, responsible: nil,
                title: "Reinigung – 23. Dez. 2026", notes: "", in: context)
            run.repeatingTaskList = list
            run.id = UUID()
            // Distinct creation instants, so the deterministic keeper is the
            // earliest rather than whatever the set happened to yield.
            run.createdAt = date(2026, 12, 23, 9, index)
            return run
        }
    }

    private func touch(_ run: Checklist) {
        let items = (run.items as? Set<ChecklistItem>) ?? []
        let first = items.sorted { $0.order < $1.order }.first!
        first.boolValue = true
        first.resolvedAt = Date()
    }

    @Test func duplicateCleanupKeepsTheCopyThatCarriesTheWork() throws {
        let context = makeContext()
        let runs = makeTwinRuns(in: context)
        touch(runs[1])
        try context.save()

        let surplus = RepeatingRunDuplicateCleanup.surplus(among: runs)
        #expect(surplus.count == 1)
        #expect(surplus.first?.objectID == runs[0].objectID)
    }

    // The dangerous case: the work is spread over both copies, so merging is
    // a judgement call. Nothing may be removed.
    @Test func duplicateCleanupLeavesSplitWorkAlone() throws {
        let context = makeContext()
        let runs = makeTwinRuns(in: context)
        runs.forEach(touch)
        try context.save()

        #expect(RepeatingRunDuplicateCleanup.surplus(among: runs).isEmpty)
    }

    @Test func duplicateCleanupKeepsOneWhenEveryCopyIsBlank() throws {
        let context = makeContext()
        let runs = makeTwinRuns(in: context, count: 3)
        try context.save()

        let surplus = RepeatingRunDuplicateCleanup.surplus(among: runs)
        #expect(surplus.count == 2)
        // The earliest survives, and it is chosen from synced attributes only
        // so two devices cannot each delete the other's keeper.
        #expect(!surplus.contains { $0.objectID == runs[0].objectID })
    }

    @Test func duplicateCleanupSparesAnAssignedOrAnnotatedCopy() throws {
        let context = makeContext()
        let assigned = makeTwinRuns(in: context)
        assigned[0].responsible = makeUser(in: context, name: "Anna", isAdmin: false)
        touch(assigned[1])
        #expect(RepeatingRunDuplicateCleanup.surplus(among: assigned).isEmpty)

        let annotated = makeTwinRuns(in: context)
        annotated[0].notes = "Nachbestellen"
        touch(annotated[1])
        #expect(RepeatingRunDuplicateCleanup.surplus(among: annotated).isEmpty)
    }

    @Test func duplicateCleanupIgnoresRunsOfDifferentListsAndSlots() throws {
        let context = makeContext()
        let sameSlot = makeTwinRuns(in: context)
        let otherList = makeTwinRuns(in: context)
        otherList.forEach { $0.title = "Reinigung – 24. Dez. 2026" }
        try context.save()

        let all = sameSlot + otherList
        let groups = RepeatingRunDuplicateCleanup.groups(of: all)
        #expect(groups.count == 2)
        #expect(groups.values.allSatisfy { $0.count == 2 })

        // A lone run is never a duplicate of anything.
        let single = Array(makeTwinRuns(in: context).prefix(1))
        #expect(RepeatingRunDuplicateCleanup.surplus(among: single).isEmpty)
    }

    // One-shot cleanup frees only OPEN generated runs; done runs (historical)
    // and non-repeating (ad-hoc) checklists keep their assignee.
    @Test func repeatingResponsibleCleanupFreesOpenRunsOnly() throws {
        let context = makeContext()
        UserDefaults.standard.removeObject(forKey: "RepeatingTaskResponsibleCleanup.didRun.v1")

        let user = AppUser(context: context)
        user.id = UUID(); user.displayName = "Cora"; user.createdAt = Date()
        let list = makeRepeatingList(in: context, kind: .daily, timeOfDay: "09:00")

        func run(done: Bool, repeating: Bool) -> Checklist {
            let c = Checklist(context: context)
            c.id = UUID(); c.createdAt = Date(); c.isDone = done
            c.responsible = user
            if repeating { c.repeatingTaskList = list }
            return c
        }
        let openRun = run(done: false, repeating: true)
        let doneRun = run(done: true, repeating: true)
        let adHoc = run(done: false, repeating: false)
        try context.save()

        RepeatingTaskResponsibleCleanup.runIfNeeded(in: context)

        #expect(openRun.responsible == nil)                       // freed
        #expect(doneRun.responsible?.objectID == user.objectID)   // historical, kept
        #expect(adHoc.responsible?.objectID == user.objectID)     // ad-hoc, kept
    }

    // Backup round-trip: export a graph from one in-memory store, restore it
    // into a second, and confirm counts, a relationship, and a large binary
    // blob (certificate PDF) all survive.
    @Test func backupRoundTripPreservesGraphAndBlobs() throws {
        let source = PersistenceController(inMemory: true).container.viewContext
        let now = Date()

        let user = AppUser(context: source)
        user.id = UUID(); user.displayName = "Cora"; user.createdAt = now

        let vendor = Vendor(context: source)
        vendor.id = UUID(); vendor.companyName = "Kornkraft"; vendor.createdAt = now

        let cert = VendorCertificate(context: source)
        cert.id = UUID(); cert.name = "Bio"; cert.addedAt = now
        let pdfBytes = Data(repeating: 0xAB, count: 5000)   // > blob threshold
        cert.pdfData = pdfBytes
        cert.vendor = vendor

        let product = Product(context: source)
        product.id = UUID(); product.articleNumber = "20165"
        product.designation = "Quinoa"; product.createdAt = now; product.vendor = vendor

        let order = Order(context: source)
        order.id = UUID(); order.createdAt = now; order.vendor = vendor

        let line = OrderLine(context: source)
        line.id = UUID(); line.amount = 1; line.product = product; line.parentOrder = order

        let checklist = Checklist(context: source)
        checklist.id = UUID(); checklist.title = "Wareneingang"; checklist.responsible = user
        let item = ChecklistItem(context: source)
        item.id = UUID(); item.itemDescription = "Temperatur"; item.checklist = checklist

        try source.save()

        // Export → restore into a fresh store.
        let archive = try BackupService.makeArchive(in: source)
        let wrapper = BackupService.fileWrapper(for: archive)
        let target = PersistenceController(inMemory: true).container.viewContext
        let counts = try BackupService.restore(from: wrapper, into: target)

        #expect(counts["Vendor"] == 1)
        #expect(counts["Product"] == 1)
        #expect(counts["OrderLine"] == 1)
        #expect(counts["VendorCertificate"] == 1)
        #expect(counts["Checklist"] == 1)

        // Relationship survived.
        let lineReq = OrderLine.fetchRequest()
        let restoredLine = try #require((try target.fetch(lineReq)).first)
        #expect(restoredLine.product?.designation == "Quinoa")
        #expect(restoredLine.product?.vendor?.companyName == "Kornkraft")

        let clReq = Checklist.fetchRequest()
        let restoredChecklist = try #require((try target.fetch(clReq)).first)
        #expect(restoredChecklist.responsible?.displayName == "Cora")

        // Large binary blob round-tripped byte-for-byte.
        let certReq = VendorCertificate.fetchRequest()
        let restoredCert = try #require((try target.fetch(certReq)).first)
        #expect(restoredCert.pdfData == pdfBytes)
    }

    @Test func deleteAndSaveRemovesObject() throws {
        let context = makeContext()
        let vendor = Vendor(context: context)
        vendor.id = UUID()
        vendor.companyName = "ToDelete"
        try context.save()
        #expect(try context.count(for: Vendor.fetchRequest()) == 1)

        context.deleteAndSave(vendor)

        #expect(try context.count(for: Vendor.fetchRequest()) == 0)
        #expect(!context.hasChanges)
    }

    // MARK: - Product LOT history

    @Test func productLotRecorderUpsertsAndDedups() throws {
        let context = makeContext()
        let product = Product(context: context)
        product.id = UUID()
        product.designation = "Walnusskerne"

        let bb = Calendar(identifier: .gregorian)
            .date(from: DateComponents(year: 2027, month: 4, day: 30))
        ProductLotRecorder.record(lotCode: "L1", bestBefore: nil, for: product, in: context)
        // Same LOT, different case, now with a best-before -> dedup + fill.
        ProductLotRecorder.record(lotCode: " l1 ", bestBefore: bb, for: product, in: context)
        ProductLotRecorder.record(lotCode: "L2", bestBefore: nil, for: product, in: context)
        // Blank / nil are ignored.
        ProductLotRecorder.record(lotCode: "   ", bestBefore: bb, for: product, in: context)
        ProductLotRecorder.record(lotCode: nil, bestBefore: bb, for: product, in: context)

        let lots = (product.lots as? Set<ProductLot>) ?? []
        #expect(lots.count == 2)
        let l1 = try #require(lots.first { ($0.lotCode ?? "").caseInsensitiveCompare("L1") == .orderedSame })
        #expect(l1.bestBefore == bb)   // filled on the second sighting
    }

    // MARK: - The shop's own shelf label

    private func ocr(_ text: String, _ x: Double, _ y: Double,
                     _ w: Double, _ h: Double) -> ImageTextRecognizer.RecognizedText {
        ImageTextRecognizer.RecognizedText(text: text,
                                          rect: CGRect(x: x, y: y, width: w, height: h))
    }

    /// Verbatim Vision output — text and box — for a photographed shelf label:
    /// PLU 656, "Würziger Reistaler", 6.56 € per 100 g, Anbauart "konventionell
    /// nicht EU-Landwirtschaft". Kept whole because the fields that matter can
    /// only be told apart by their geometry.
    private func reistalerLabel() -> [ImageTextRecognizer.RecognizedText] {
        [ocr("Würziger Reistaler", 0.342, 0.556, 0.317, 0.025),
         ocr("656", 0.125, 0.534, 0.117, 0.047),
         ocr("Zutaten: Reis 83.39 %, Sonnenblumenöl 6,00 %, Zucker 2,46", 0.121, 0.509, 0.550, 0.019),
         ocr("%, Schwarzer Sesam 1,43 %, Maltodextrin 1,40 %, Salz 1,13", 0.121, 0.494, 0.529, 0.019),
         ocr("%, Knoblauchpulver 0,94 %, Schwarzer Pfeffer 0,94 %,", 0.125, 0.478, 0.492, 0.019),
         ocr("Vollmilchpulver 0,76 %, Meersalz 0,76 %, Zwiebelpulver 0.38", 0.121, 0.459, 0.555, 0.022),
         ocr("% Antioxidationsmittel: E306 0,18 %, Hefeextrakt 0,11 %,", 0.121, 0.440, 0.517, 0.027),
         ocr("Geschmacksverstärker: E627 0,06 %: E631 0,06%.", 0.121, 0.424, 0.455, 0.023),
         ocr("Allergene: SESAM, Evtl. Spuren v. MILCH, Laktose, Senf,", 0.117, 0.391, 0.604, 0.024),
         ocr("Glutamat, Sulfit", 0.117, 0.378, 0.179, 0.016),
         ocr("Charge", 0.217, 0.359, 0.067, 0.016),
         ocr("MHD", 0.117, 0.359, 0.050, 0.016),
         ocr("6.56 €/ 100 g", 0.558, 0.339, 0.222, 0.028),
         ocr("konventionell nicht EU-", 0.317, 0.344, 0.179, 0.016)]
    }

    /// Verbatim Vision output for IMG_8348 — a shelf label whose MHD, Charge
    /// and Anbauart captions all have values printed beneath them.
    private func erbsenBohnenLabel() -> [ImageTextRecognizer.RecognizedText] {
        [ocr("Erbsen+ Bohnen, o.", 0.317, 0.728, 0.513, 0.075),
         ocr("Geschmacksverst.", 0.322, 0.697, 0.472, 0.048),
         ocr("723", 0.030, 0.671, 0.249, 0.089),
         ocr("Zutaten: 20 % schwarze SOJABOHNEN, 20 % EDAMAME-", 0.040, 0.628, 0.671, 0.033),
         ocr("BOHNEN, 19 % SOJABOHNEN, 13 % Erbsen, 8 % Saubohnen,", 0.042, 0.605, 0.702, 0.032),
         ocr("Sonnenblumenöl, WEIZENMEHL, Maisstärke, Zucker, Salz,", 0.042, 0.584, 0.668, 0.033),
         ocr("Maltodextrin, Sojasauce (Wasser, SOJABOHNE, WEIZEN,", 0.044, 0.563, 0.654, 0.030),
         ocr("Salz), Backtriebmittel: Natriumhydrogencarbobat,", 0.046, 0.544, 0.559, 0.027),
         ocr("Ammoniumhydrogencarbonat", 0.046, 0.526, 0.343, 0.023),
         ocr("Allergene: SOJABOHNEN, EDAMAME-BOHNEN,", 0.050, 0.482, 0.733, 0.029),
         ocr("WEIZENMEHL, WEIZEN", 0.052, 0.458, 0.380, 0.028),
         ocr("Anbauart", 0.275, 0.424, 0.087, 0.015),
         ocr("MHD", 0.047, 0.424, 0.054, 0.013),
         ocr("Charge", 0.162, 0.422, 0.069, 0.015),
         ocr("26.80 €/ 1 kg", 0.492, 0.399, 0.327, 0.040),
         ocr("Konventionell aus Nicht", 0.277, 0.405, 0.221, 0.017),
         ocr("27.02.2027", 0.048, 0.398, 0.105, 0.013),
         ocr("327640/51", 0.163, 0.396, 0.101, 0.015),
         ocr("EU-Landwirtschaft", 0.277, 0.389, 0.169, 0.017),
         ocr("P(10)NL", 0.165, 0.380, 0.082, 0.016)]
    }

    /// Verbatim Vision output for IMG_8349 — the same layout, but read less
    /// cleanly: "MHD" came back as "MHID", the Charge value is mangled beyond
    /// repair, and the Anbauart arrived glued to the price in one observation.
    private func fruchtNussMixLabel() -> [ImageTextRecognizer.RecognizedText] {
        [ocr("Frucht-Nuss-Mix", 0.361, 0.713, 0.428, 0.037),
         ocr("151", 0.099, 0.641, 0.202, 0.084),
         ocr("Zutaten: 39% Weinbeeren, 37% Nusskerne, 15% andere", 0.106, 0.605, 0.580, 0.024),
         ocr("Trockenfrüchten, 4% Kokoswürfeln, 3% Saaten Weinbeeren,", 0.106, 0.584, 0.626, 0.026),
         ocr("MANDELN, CASHEWS, PARANUSSE, MANDELN blanchiert,", 0.109, 0.567, 0.651, 0.020),
         ocr("WALNÜSSE, HASELNÜSSE, Cranberrys (Cranberrys, Zucker,", 0.110, 0.546, 0.644, 0.027),
         ocr("Sonnenblumenöl), Ananas (Ananas, Rohrzucker), Mango", 0.110, 0.524, 0.592, 0.026),
         ocr("(Mango, Zucker), Papaya (Papaya, Zucker), Kokoswürfel (Koko", 0.110, 0.506, 0.650, 0.024),
         ocr("Allergene: Spuren von GLUTEN, ERDNUSSEN, SOJA,", 0.116, 0.469, 0.742, 0.023),
         ocr("MILCH (LAKTOSE), anderen Schalenfrüchten,", 0.116, 0.449, 0.645, 0.020),
         ocr("SESAM, und Schwefeldioxid (SULFITE) möglich.", 0.114, 0.426, 0.678, 0.023),
         ocr("Anbauart", 0.320, 0.413, 0.083, 0.014),
         ocr("MHID", 0.107, 0.413, 0.050, 0.013),
         ocr("Charge", 0.217, 0.412, 0.063, 0.014),
         ocr("Konventionell EU-/Nicht 17.00 €/ 1 kg", 0.316, 0.389, 0.510, 0.036),
         ocr("13.06.2027", 0.109, 0.388, 0.095, 0.015),
         ocr("15.09.202ćł", 0.215, 0.387, 0.099, 0.014),
         ocr("-EU-Landwirtschaft", 0.320, 0.379, 0.169, 0.015),
         ocr("-01", 0.217, 0.374, 0.029, 0.010)]
    }

    @Test func shelfLabelCaptionsAreReadAsColumnsNotAsReadingOrder() throws {
        let reading = ShopLabelRule.read(erbsenBohnenLabel())
        #expect(reading.plu == "723")
        #expect(reading.price == ShopLabelRule.Price(amount: Decimal(string: "26.80")!, basis: .kilogram))
        #expect(reading.lotCode == "327640/51 P(10)NL")
        #expect(reading.originClassification == "Konventionell aus Nicht EU-Landwirtschaft")

        let mhd = try #require(reading.bestBefore)
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: mhd)
        #expect(parts.year == 2027 && parts.month == 2 && parts.day == 27)
    }

    @Test func shelfLabelSurvivesAMisreadCaptionAndAPriceGluedToTheAnbauart() throws {
        let reading = ShopLabelRule.read(fruchtNussMixLabel())
        // "MHD" came back as "MHID": the caption is matched loosely, or the
        // date below it is lost.
        let mhd = try #require(reading.bestBefore)
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: mhd)
        #expect(parts.year == 2027 && parts.month == 6 && parts.day == 13)

        // Vision returned "Konventionell EU-/Nicht 17.00 €/ 1 kg" as ONE
        // observation, so the column alone cannot separate the two.
        #expect(reading.originClassification == "Konventionell EU-/Nicht-EU-Landwirtschaft")
        #expect(reading.price == ShopLabelRule.Price(amount: Decimal(string: "17.00")!, basis: .kilogram))
        #expect(reading.plu == "151")
    }

    @Test func aCaptionWithNothingBeneathItYieldsNothing() throws {
        // The Reistaler label prints MHD and Charge but leaves both empty; the
        // nearest text below belongs to another column entirely.
        let reading = ShopLabelRule.read(reistalerLabel())
        #expect(reading.bestBefore == nil)
        #expect(reading.lotCode == nil)
        #expect(reading.originClassification == "konventionell nicht EU-")
    }

    @Test func twoColumnsPrintedAsOneObservationAreSplitBetweenThem() throws {
        // Where the columns sit close together Vision returns the MHD and the
        // Charge in a single box. Assigning the whole box to the column it
        // starts in files the Charge as part of the best-before and leaves the
        // Charge empty.
        let fused = ImageTextRecognizer.RecognizedText(
            text: "18.10.2026 0193911",
            rect: CGRect(x: 0.209, y: 0.455, width: 0.109, height: 0.010))
        let label = [
            ocr("MHD", 0.209, 0.468, 0.031, 0.008),
            ocr("Charge", 0.273, 0.468, 0.038, 0.008),
            ocr("Anbauart", 0.333, 0.468, 0.049, 0.008),
            fused,
            ocr("Bio aus nicht EU", 0.335, 0.459, 0.082, 0.008),
            ocr("Landwirtschaft", 0.333, 0.450, 0.076, 0.008),
        ]
        let columns = ShopLabelRule.captionValues(in: label)
        #expect(columns[.bestBefore] == "18.10.2026")
        #expect(columns[.lot] == "0193911")
        #expect(columns[.origin] == "Bio aus nicht EU Landwirtschaft")
    }

    @Test func aColumnWithNothingStartingUnderItStaysEmpty() throws {
        // A column runs to the next caption, so the last one reaches the right
        // edge of the label. On the Reistaler label the Anbauart caption is
        // never recognised, and without this its value would be filed as the
        // Charge — which has nothing printed under it at all.
        let columns = ShopLabelRule.captionValues(in: reistalerLabel())
        #expect(columns[.lot] == nil)
        #expect(columns[.bestBefore] == nil)
    }

    @Test func aChargeContainingBracketTenIsNotAGS1LotCode() throws {
        // The shop's own Charge reads "327640/51 P(10)NL". Matching (10)
        // anywhere took the "NL" out of it and called that the lot code — and
        // GS1 outranks every other source, so the real code was replaced.
        #expect(GS1Parser.parse(["327640/51 P(10)NL"]).lot == nil)
        #expect(GS1Parser.parse(["(10)4012168(15)271130"]).lot == "4012168")
        #expect(GS1Parser.parse(["LOT (10)104230"]).lot == "104230")

        let reading = ShopLabelRule.read(erbsenBohnenLabel())
        let fields = LabelFieldParser.parse("327640/51 P(10)NL", texts: erbsenBohnenLabel())
        #expect(reading.lotCode == "327640/51 P(10)NL")
        #expect(fields.lotCode == "327640/51 P(10)NL")
    }

    @Test func thePhotosEXIFOrientationSurvivesDecoding() throws {
        // Every shop photo carries EXIF tag 6, a quarter turn. Vision still
        // reads sideways text, so dropping the tag breaks nothing visibly \u2014
        // the boxes simply come back in the rotated frame and every rule that
        // reads position or size measures the wrong axis. Decoding has to hand
        // the tag on; the recogniser gives it to Vision rather than re-render.
        let pixels = try #require(makeImage(width: 40, height: 10))

        let sideways = try #require(encodeJPEG(pixels, exifOrientation: 6))
        let turned = try #require(ImageTextRecognizer.decode(sideways))
        #expect(turned.orientation == .right)
        #expect(turned.image.width == 40)

        let plain = try #require(encodeJPEG(pixels, exifOrientation: 1))
        let asStored = try #require(ImageTextRecognizer.decode(plain))
        #expect(asStored.orientation == .up)

        #expect(ImageTextRecognizer.decode(Data("not an image".utf8)) == nil)
    }

    private func makeImage(width: Int, height: Int) -> CGImage? {
        let context = CGContext(data: nil, width: width, height: height,
                                bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        context?.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context?.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return context?.makeImage()
    }

    private func encodeJPEG(_ image: CGImage, exifOrientation tag: Int) -> Data? {
        let out = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(out, "public.jpeg" as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(destination, image,
                                   [kCGImagePropertyOrientation: tag] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return out as Data
    }

    @Test func theLabelThePhotoWasAimedAtWinsOverALargerNeighbour() throws {
        // A shelf shot of three dispensers. The right-hand label's PLU is
        // printed LARGER in the frame than the subject's, because that jar
        // stands nearer the camera — picking the biggest digits alone reads
        // 487 off a neighbour and pairs it with this label's 4.49.
        let shelf = basmatiShelf()
        let reading = ShopLabelRule.read(shelf)
        #expect(reading.plu == "219")
        #expect(reading.price?.amount == Decimal(string: "4.49"))
        #expect(reading.bestBefore == LabelDateParser.firstDate(in: "30.07.2027"))

        let neighbour = try #require(shelf.first { $0.text == "487" })
        let subject = try #require(shelf.first { $0.text == "219" })
        #expect(neighbour.height > subject.height)
    }

    @Test func aSignElsewhereInTheFrameDoesNotWeldTwoLabelsTogether() throws {
        // Two scraps of a sign on the shelf below ("Bei H", "Allorcen") sit at
        // the foot of this frame, horizontally between the two labels. Judged
        // on horizontal gaps alone they bridge the gutter and both labels
        // become one, which drags the neighbour's MHD onto this product.
        let shelf = thaiRiceShelfWithASignBelow()
        let subject = ShopLabelRule.subject(in: shelf)

        #expect(ShopLabelRule.plu(in: subject) == "613")
        #expect(!subject.contains { $0.text.contains("Allorcen") })
        #expect(!subject.contains { $0.text == "219" })
        #expect(ShopLabelRule.read(shelf).price?.amount == Decimal(string: "6.39"))
    }

    @Test func aRaisedDecimalPointIsStillAPrice() throws {
        // The shop's price font sets the point raised and Vision returns a
        // bullet: "3•30 €/ 100 g". Insisting on . or , loses the price.
        let reading = ShopLabelRule.read(brazilNutLabel())
        #expect(reading.plu == "775")
        #expect(reading.price?.amount == Decimal(string: "3.30"))
        #expect(reading.price?.basis == .hundredGrams)
    }

    @Test func aSingleLabelFillingTheFrameIsReadWhole() throws {
        // Clustering must not narrow a close-up that has no neighbours: one
        // group means there is nothing to choose between.
        let label = erbsenBohnenLabel()
        #expect(ShopLabelRule.clusters(in: label).count == 1)
        #expect(ShopLabelRule.subject(in: label).count == label.count)
    }

    private func basmatiShelf() -> [ImageTextRecognizer.RecognizedText] {
        [
            .init(text: "Thai-", rect: CGRect(x: -0.000, y: 0.877, width: 0.076, height: 0.0204)),
            .init(text: "Basmati Reis weiß", rect: CGRect(x: 0.399, y: 0.867, width: 0.245, height: 0.0237)),
            .init(text: "Bas", rect: CGRect(x: 0.950, y: 0.862, width: 0.048, height: 0.0160)),
            .init(text: "natur", rect: CGRect(x: -0.000, y: 0.856, width: 0.066, height: 0.0149)),
            .init(text: "Bio", rect: CGRect(x: 0.399, y: 0.850, width: 0.048, height: 0.0189)),
            .init(text: "219", rect: CGRect(x: 0.250, y: 0.831, width: 0.126, height: 0.0534)),
            .init(text: "487", rect: CGRect(x: 0.817, y: 0.817, width: 0.129, height: 0.0634)),
            .init(text: "Zutaten: Reis*", rect: CGRect(x: 0.255, y: 0.817, width: 0.086, height: 0.0112)),
            .init(text: "Zutaten: Basmati Reis, natur*", rect: CGRect(x: 0.822, y: 0.804, width: 0.165, height: 0.0126)),
            .init(text: "*aus kontrolliert biologischer Landwirtschaft", rect: CGRect(x: 0.254, y: 0.751, width: 0.194, height: 0.0141)),
            .init(text: "*aus kontrolliert biologischer Landwirtsch", rect: CGRect(x: 0.820, y: 0.743, width: 0.176, height: 0.0073)),
            .init(text: "Allergene: -", rect: CGRect(x: 0.253, y: 0.739, width: 0.092, height: 0.0155)),
            .init(text: "Allergene: Kann in Spu", rect: CGRect(x: 0.822, y: 0.728, width: 0.176, height: 0.0117)),
            .init(text: "Macadamianüsse, Dink", rect: CGRect(x: 0.820, y: 0.717, width: 0.178, height: 0.0102)),
            .init(text: "MHD", rect: CGRect(x: 0.250, y: 0.708, width: 0.027, height: 0.0073)),
            .init(text: "Charge", rect: CGRect(x: 0.307, y: 0.704, width: 0.037, height: 0.0109)),
            .init(text: "Gerste, Roggen, Soja, H", rect: CGRect(x: 0.820, y: 0.701, width: 0.179, height: 0.0144)),
            .init(text: "Anbauart", rect: CGRect(x: 0.364, y: 0.704, width: 0.047, height: 0.0081)),
            .init(text: "€/ 1 kg", rect: CGRect(x: 0.000, y: 0.696, width: 0.089, height: 0.0204)),
            .init(text: "Charge", rect: CGRect(x: 0.874, y: 0.695, width: 0.037, height: 0.0073)),
            .init(text: "MHD", rect: CGRect(x: 0.816, y: 0.695, width: 0.029, height: 0.0073)),
            .init(text: "Bio aus Nicht-EU", rect: CGRect(x: 0.362, y: 0.692, width: 0.086, height: 0.0109)),
            .init(text: "30.07.2027 B25112700", rect: CGRect(x: 0.250, y: 0.692, width: 0.114, height: 0.0088)),
            .init(text: "4.49 €/ 1 kg", rect: CGRect(x: 0.480, y: 0.683, width: 0.158, height: 0.0241)),
            .init(text: "Bio aus Nicht-", rect: CGRect(x: 0.932, y: 0.686, width: 0.066, height: 0.0073)),
            .init(text: "Landwirtschaft", rect: CGRect(x: 0.362, y: 0.683, width: 0.074, height: 0.0102)),
            .init(text: "01-DRU1;", rect: CGRect(x: 0.304, y: 0.683, width: 0.050, height: 0.0073)),
            .init(text: "805.2027 00.95.2027", rect: CGRect(x: 0.822, y: 0.680, width: 0.111, height: 0.0087)),
            .init(text: "Landwirtscha", rect: CGRect(x: 0.932, y: 0.677, width: 0.066, height: 0.0073)),
            .init(text: "18.07", rect: CGRect(x: 0.831, y: 0.673, width: 0.029, height: 0.0073)),
            .init(text: "n zu", rect: CGRect(x: 0.570, y: 0.029, width: 0.079, height: 0.0189)),
        ]
    }

    private func thaiRiceShelfWithASignBelow() -> [ImageTextRecognizer.RecognizedText] {
        [
            .init(text: "italienische Thai-", rect: CGRect(x: 0.453, y: 0.850, width: 0.221, height: 0.0173)),
            .init(text: "Reis-Sorte natur", rect: CGRect(x: 0.455, y: 0.830, width: 0.209, height: 0.0204)),
            .init(text: "219", rect: CGRect(x: 0.852, y: 0.813, width: 0.121, height: 0.0475)),
            .init(text: "inoa", rect: CGRect(x: 0.000, y: 0.828, width: 0.054, height: 0.0160)),
            .init(text: "613", rect: CGRect(x: 0.315, y: 0.804, width: 0.120, height: 0.0533)),
            .init(text: "Zutaten: Reis*", rect: CGRect(x: 0.855, y: 0.799, width: 0.085, height: 0.0088)),
            .init(text: "Zutaten: Reis*", rect: CGRect(x: 0.322, y: 0.792, width: 0.079, height: 0.0102)),
            .init(text: "*aus kontrolliert biologischer Lan", rect: CGRect(x: 0.853, y: 0.737, width: 0.145, height: 0.0088)),
            .init(text: "*aus kontrolliert biologischer Landwirtschaft", rect: CGRect(x: 0.320, y: 0.731, width: 0.184, height: 0.0087)),
            .init(text: "Allergene: -", rect: CGRect(x: 0.852, y: 0.723, width: 0.092, height: 0.0121)),
            .init(text: "Allergene: -", rect: CGRect(x: 0.321, y: 0.717, width: 0.090, height: 0.0124)),
            .init(text: "haft", rect: CGRect(x: -0.000, y: 0.717, width: 0.016, height: 0.0058)),
            .init(text: "n enthalten von:", rect: CGRect(x: 0.000, y: 0.703, width: 0.114, height: 0.0103)),
            .init(text: "kel, Paranüsse, Weizen,", rect: CGRect(x: -0.000, y: 0.692, width: 0.161, height: 0.0103)),
            .init(text: "Anbaua", rect: CGRect(x: 0.965, y: 0.690, width: 0.033, height: 0.0073)),
            .init(text: "MHD", rect: CGRect(x: 0.847, y: 0.690, width: 0.029, height: 0.0073)),
            .init(text: "Charge", rect: CGRect(x: 0.906, y: 0.688, width: 0.037, height: 0.0109)),
            .init(text: "Charge", rect: CGRect(x: 0.372, y: 0.686, width: 0.035, height: 0.0073)),
            .init(text: "MHD", rect: CGRect(x: 0.318, y: 0.686, width: 0.027, height: 0.0073)),
            .init(text: "Anbauart", rect: CGRect(x: 0.426, y: 0.686, width: 0.043, height: 0.0073)),
            .init(text: "lafer, Sesam, Senf, Cashewnüs", rect: CGRect(x: -0.000, y: 0.678, width: 0.210, height: 0.0139)),
            .init(text: "Bio aus", rect: CGRect(x: 0.963, y: 0.680, width: 0.035, height: 0.0073)),
            .init(text: "6.39 €/ 1 kg", rect: CGRect(x: 0.536, y: 0.671, width: 0.152, height: 0.0247)),
            .init(text: "30.07.2027 B25112700", rect: CGRect(x: 0.845, y: 0.675, width: 0.119, height: 0.0110)),
            .init(text: "Bio aus EU-", rect: CGRect(x: 0.426, y: 0.676, width: 0.054, height: 0.0073)),
            .init(text: "Landwi", rect: CGRect(x: 0.961, y: 0.672, width: 0.037, height: 0.0073)),
            .init(text: "01-DRU1;", rect: CGRect(x: 0.905, y: 0.669, width: 0.048, height: 0.0073)),
            .init(text: "Landwirtschaft", rect: CGRect(x: 0.426, y: 0.666, width: 0.068, height: 0.0099)),
            .init(text: "7.99 €/ 1 kg", rect: CGRect(x: 0.048, y: 0.659, width: 0.136, height: 0.0197)),
            .init(text: "-EU", rect: CGRect(x: -0.000, y: 0.663, width: 0.019, height: 0.0073)),
            .init(text: "ıft", rect: CGRect(x: 0.000, y: 0.654, width: 0.010, height: 0.0073)),
            .init(text: "Bei H", rect: CGRect(x: 0.755, y: 0.023, width: 0.099, height: 0.0342)),
            .init(text: "Allorcen", rect: CGRect(x: 0.682, y: 0.001, width: 0.167, height: 0.0209)),
        ]
    }

    private func brazilNutLabel() -> [ImageTextRecognizer.RecognizedText] {
        [
            .init(text: "Paranusse", rect: CGRect(x: 0.285, y: 0.683, width: 0.250, height: 0.0291)),
            .init(text: "775", rect: CGRect(x: 0.029, y: 0.606, width: 0.223, height: 0.0799)),
            .init(text: "Zutaten: Paranüsse*", rect: CGRect(x: 0.040, y: 0.577, width: 0.208, height: 0.0186)),
            .init(text: "DE-ÖKO-009", rect: CGRect(x: 0.680, y: 0.504, width: 0.048, height: 0.0073)),
            .init(text: "EU-/Nicht EU-", rect: CGRect(x: 0.680, y: 0.496, width: 0.052, height: 0.0074)),
            .init(text: "Landwirtschaft", rect: CGRect(x: 0.680, y: 0.488, width: 0.056, height: 0.0073)),
            .init(text: "*aus kontrolliert biologischer Landwirtschaft", rect: CGRect(x: 0.048, y: 0.468, width: 0.335, height: 0.0161)),
            .init(text: "Allergene: angefragt", rect: CGRect(x: 0.052, y: 0.446, width: 0.275, height: 0.0204)),
            .init(text: "MHD", rect: CGRect(x: 0.048, y: 0.390, width: 0.047, height: 0.0131)),
            .init(text: "Anbauart", rect: CGRect(x: 0.250, y: 0.389, width: 0.078, height: 0.0135)),
            .init(text: "Charge", rect: CGRect(x: 0.149, y: 0.388, width: 0.061, height: 0.0125)),
            .init(text: "nich u-Landwirtschaft 3•30 €/ 100 g", rect: CGRect(x: 0.248, y: 0.368, width: 0.510, height: 0.0382)),
            .init(text: "26.03.202", rect: CGRect(x: 0.050, y: 0.366, width: 0.084, height: 0.0130)),
        ]
    }

    @Test func printedPriceIsRestatedInTheCataloguesEinheit() throws {
        let perHundred = ShopLabelRule.Price(amount: Decimal(string: "6.56")!, basis: .hundredGrams)
        #expect(ShopLabelRule.amount(perHundred, inCatalogueUnit: "kg") == Decimal(string: "65.60"))
        #expect(ShopLabelRule.amount(perHundred, inCatalogueUnit: "g") == Decimal(string: "0.0656"))

        let perKilo = ShopLabelRule.Price(amount: Decimal(string: "2.49")!, basis: .kilogram)
        #expect(ShopLabelRule.amount(perKilo, inCatalogueUnit: "kg") == Decimal(string: "2.49"))
        #expect(ShopLabelRule.amount(perKilo, inCatalogueUnit: "Stck.") == nil)   // mass onto a count

        // No basis printed means the article's own unit, whatever that is.
        let bare = ShopLabelRule.Price(amount: Decimal(string: "3.90")!, basis: .unknown)
        #expect(ShopLabelRule.amount(bare, inCatalogueUnit: "Stk") == Decimal(string: "3.90"))
        // An Einheit nobody filled in cannot be converted into.
        #expect(ShopLabelRule.amount(perHundred, inCatalogueUnit: "") == nil)
    }

    @Test func shelfLabelProposesThePLUAndTheConvertedPrice() throws {
        let context = makeContext()
        let product = Product(context: context)
        product.id = UUID()
        product.designation = "Würziger Reistaler"
        product.unit = "kg"
        product.isArchived = false

        let text = ImageTextRecognizer.linesInReadingOrder(reistalerLabel()).joined(separator: "\n")
        let fields = LabelFieldParser.parse(text, texts: reistalerLabel())
        let proposals = ProductDetailProposals.make(from: fields, for: product)

        let plu = try #require(proposals.first { $0.field == .plu })
        #expect(plu.scanned == "656")
        #expect(plu.isSelected)   // the article has none yet

        let price = try #require(proposals.first { $0.field == .salesPrice })
        #expect(price.scannedPrice == 65.60)          // 6,56 per 100 g, sold by the kilo
        #expect(price.scanned.contains("6,56 / 100g"))  // what the label printed, for checking
        #expect(price.isSelected)

        ProductDetailProposals.apply(proposals, to: product)
        #expect(product.plu == "656")
        #expect(product.salesPrice == 65.60)
    }

    // A price already in the catalogue is never overwritten behind the user's
    // back, and an Einheit that cannot take the label's basis proposes nothing.
    @Test func anExistingPriceIsOfferedButNotPreselectedAndMismatchedUnitsAreSkipped() throws {
        let context = makeContext()
        let priced = Product(context: context)
        priced.id = UUID()
        priced.unit = "kg"
        priced.salesPrice = 59.00
        let fields = LabelFieldParser.parse(
            ImageTextRecognizer.linesInReadingOrder(reistalerLabel()).joined(separator: "\n"),
            texts: reistalerLabel())

        let offered = try #require(ProductDetailProposals.make(from: fields, for: priced)
            .first { $0.field == .salesPrice })
        #expect(offered.current == "59,00")
        #expect(!offered.isSelected)

        let byPiece = Product(context: context)
        byPiece.id = UUID()
        byPiece.unit = "Stk"
        #expect(!ProductDetailProposals.make(from: fields, for: byPiece)
            .contains { $0.field == .salesPrice })
    }

    @Test func aScannedPLUIdentifiesTheArticle() throws {
        let context = makeContext()
        for (plu, name) in [("656", "Würziger Reistaler"), ("65", "Etwas anderes")] {
            let product = Product(context: context)
            product.id = UUID()
            product.plu = plu
            product.designation = name
            product.isArchived = false
        }

        let label = "656 Würziger Reistaler"
        let match = try #require(ProductScanMatcher.bestMatch(for: label, plu: "656", in: context))
        #expect(match.product.plu == "656")
        #expect(match.score >= 100)

        // Exact, never contained: "65" must not be found inside "656".
        let other = ProductScanMatcher.bestMatch(for: "Nichts erkennbar", plu: "656", in: context)
        #expect(other?.product.plu == "656")
        // And a scan without a PLU falls back to the words, as before.
        let byName = ProductScanMatcher.bestMatch(for: "Würziger Reistaler", in: context)
        #expect(byName?.product.designation == "Würziger Reistaler")
    }

    @Test func shelfLabelYieldsPLUPriceAndAnbauart() throws {
        let reading = ShopLabelRule.read(reistalerLabel())

        #expect(reading.plu == "656")
        let price = try #require(reading.price)
        #expect(price.amount == Decimal(string: "6.56"))
        #expect(price.basis == .hundredGrams)
        #expect(reading.originClassification == "konventionell nicht EU-")
    }

    // The label is full of numbers that read like a PLU — percentages, E-numbers,
    // the price. Only the printed size tells them apart.
    @Test func thePLUIsFoundByItsSizeNotItsDigits() {
        let label = reistalerLabel()
        #expect(ShopLabelRule.plu(in: label) == "656")
        // Same label, PLU printed no larger than the body text: better no answer
        // than the wrong one.
        let flattened = label.map {
            ImageTextRecognizer.RecognizedText(
                text: $0.text,
                rect: CGRect(x: $0.rect.minX, y: $0.rect.minY,
                             width: $0.rect.width, height: 0.02))
        }
        #expect(ShopLabelRule.plu(in: flattened) == nil)
    }

    // "83,39 %" and "E306 0,18 %" are shaped exactly like money.
    @Test func onlyAmountsCarryingAEuroSignCountAsAPrice() {
        #expect(ShopLabelRule.price(in: "6.56 €/ 100 g")?.amount == Decimal(string: "6.56"))
        #expect(ShopLabelRule.price(in: "Zutaten: Reis 83.39 %, Zucker 2,46") == nil)
        #expect(ShopLabelRule.price(in: "Hefeextrakt 0,11 %,") == nil)
        #expect(ShopLabelRule.price(in: "2,49 €/kg")?.basis == .kilogram)
        #expect(ShopLabelRule.price(in: "€ 1,29 / Stk.")?.basis == .piece)
        #expect(ShopLabelRule.price(in: "3,90 €")?.basis == .unknown)
    }

    // Reading order is what the app had until now, and it is not enough: the
    // PLU arrives glued to the product name, the Anbauart to the price.
    @Test func readingOrderAloneCannotSeparateTheShelfLabelsFields() {
        let lines = ImageTextRecognizer.linesInReadingOrder(reistalerLabel())
        #expect(lines.first == "656 Würziger Reistaler")
        #expect(lines.contains("konventionell nicht EU- 6.56 €/ 100 g"))
    }

    // What the existing parser gets from the same label, so a regression in the
    // free-text blocks shows up here too.
    @Test func shelfLabelIngredientsAndAllergensSurviveTheSameScan() throws {
        let text = ImageTextRecognizer.linesInReadingOrder(reistalerLabel()).joined(separator: "\n")
        let fields = LabelFieldParser.parse(text)

        let ingredients = try #require(fields.ingredients)
        #expect(ingredients.hasPrefix("Reis 83.39 %"))
        #expect(ingredients.contains("Geschmacksverstärker"))
        #expect(!ingredients.contains("Allergene"))

        let allergens = try #require(fields.allergens)
        #expect(allergens.hasPrefix("SESAM"))
        #expect(allergens.contains("Glutamat, Sulfit"))

        // MHD and Charge are printed as empty captions — nothing may be invented
        // for them, least of all the Anbauart text sitting underneath.
        #expect(fields.bestBefore == nil)
        #expect(fields.lotCode == nil)
    }

    // MARK: - Resetting a PIN

    @Test func onlyAnAdminMayResetSomeoneElsesPIN() {
        #expect(AuthSettings.canResetPassword(isAdmin: true, isEditingSelf: false,
                                              passwordRequired: true))
        #expect(!AuthSettings.canResetPassword(isAdmin: false, isEditingSelf: false,
                                               passwordRequired: true))
        #expect(!AuthSettings.canResetPassword(isAdmin: false, isEditingSelf: false,
                                               passwordRequired: false))
    }

    // In password mode the own PIN is changed, never reset: the old one has to
    // be proven, because it was proven at login too.
    @Test func ownPINCannotBeResetWhileThePasswordIsRequired() {
        #expect(!AuthSettings.canResetPassword(isAdmin: true, isEditingSelf: true,
                                               passwordRequired: true))
    }

    // Passwordless mode let whoever is at the device in without a PIN, so
    // demanding the forgotten one guards nothing — and it is the only way back
    // for a shop's single admin.
    @Test func anAdminMayResetTheirOwnPINOnAPasswordlessDevice() {
        #expect(AuthSettings.canResetPassword(isAdmin: true, isEditingSelf: true,
                                              passwordRequired: false))
        // Still an admin's privilege, not everyone's.
        #expect(!AuthSettings.canResetPassword(isAdmin: false, isEditingSelf: true,
                                               passwordRequired: false))
    }

    @Test func manualLotStartsBlankAndJoinsTheProduct() throws {
        let context = makeContext()
        let product = Product(context: context)
        product.id = UUID()
        product.designation = "Haferflocken"
        ProductLotRecorder.record(lotCode: "SCAN-1", bestBefore: nil, for: product, in: context)

        let lot = ProductLotRecorder.createBlank(for: product, in: context)

        #expect(lot.lotCode == "")
        #expect(lot.createdAt != nil)
        #expect(lot.product == product)
        // The scanned entry is untouched; the blank one is simply added.
        #expect(((product.lots as? Set<ProductLot>) ?? []).count == 2)
    }

    @Test func lotsSortByTheDayTheyWentIntoTheSalesRoom() throws {
        let context = makeContext()
        let product = Product(context: context)
        product.id = UUID()
        product.designation = "Linsen"
        let cal = Calendar(identifier: .gregorian)
        func day(_ y: Int, _ m: Int, _ d: Int) -> Date {
            cal.date(from: DateComponents(year: y, month: m, day: d))!
        }

        // Entered in an order that says nothing about when the batch was sold:
        // the oldest batch is backfilled last.
        let recent = ProductLotRecorder.createBlank(for: product, in: context)
        recent.lotCode = "NEU"
        recent.createdAt = day(2026, 1, 1)
        recent.usageStartDate = day(2026, 11, 2)

        let undated = ProductLotRecorder.createBlank(for: product, in: context)
        undated.lotCode = "OHNE"
        undated.createdAt = day(2026, 2, 1)

        let old = ProductLotRecorder.createBlank(for: product, in: context)
        old.lotCode = "ALT"
        old.createdAt = day(2026, 3, 1)
        old.usageStartDate = day(2025, 6, 14)

        let sorted = ProductLotRecorder.sortedByUsage([recent, undated, old])

        #expect(sorted.map { $0.lotCode } == ["OHNE", "NEU", "ALT"])
    }

    @Test func undatedLotsKeepNewestFirstAmongThemselves() throws {
        let context = makeContext()
        let product = Product(context: context)
        product.id = UUID()
        product.designation = "Hirse"
        let cal = Calendar(identifier: .gregorian)

        let first = ProductLotRecorder.createBlank(for: product, in: context)
        first.lotCode = "A"
        first.createdAt = cal.date(from: DateComponents(year: 2026, month: 5, day: 1))!
        let second = ProductLotRecorder.createBlank(for: product, in: context)
        second.lotCode = "B"
        second.createdAt = cal.date(from: DateComponents(year: 2026, month: 5, day: 2))!

        // A new blank entry has to surface at the top, where it was just created.
        #expect(ProductLotRecorder.sortedByUsage([first, second]).map { $0.lotCode } == ["B", "A"])
    }

    @Test func duplicateLotCodesAreFoundRegardlessOfCaseAndSpacing() throws {
        let context = makeContext()
        let product = Product(context: context)
        product.id = UUID()
        product.designation = "Dinkelmehl"

        ProductLotRecorder.record(lotCode: "CH-7", bestBefore: nil, for: product, in: context)
        ProductLotRecorder.record(lotCode: "CH-9", bestBefore: nil, for: product, in: context)
        // Typing by hand is the only way to get a second entry with one code.
        let typed = ProductLotRecorder.createBlank(for: product, in: context)
        typed.lotCode = " ch-7 "
        let blank = ProductLotRecorder.createBlank(for: product, in: context)

        let lots = Array((product.lots as? Set<ProductLot>) ?? [])
        let duplicates = ProductLotRecorder.duplicateCodes(among: lots)

        #expect(duplicates == ["ch-7"])
        // A blank entry is never a duplicate, however many there are.
        #expect(!duplicates.contains(ProductLotRecorder.folded(blank.lotCode)))
    }

    @Test func distinctLotCodesProduceNoDuplicates() throws {
        let context = makeContext()
        let product = Product(context: context)
        product.id = UUID()
        product.designation = "Sonnenblumenkerne"

        ProductLotRecorder.record(lotCode: "A1", bestBefore: nil, for: product, in: context)
        ProductLotRecorder.record(lotCode: "A2", bestBefore: nil, for: product, in: context)

        let lots = Array((product.lots as? Set<ProductLot>) ?? [])
        #expect(ProductLotRecorder.duplicateCodes(among: lots).isEmpty)
    }

    @Test func productLotRecorderReadsItemFields() throws {
        let context = makeContext()
        let product = Product(context: context)
        product.id = UUID()
        product.designation = "Backpulver"

        let template = ItemTemplate(context: context)
        template.id = UUID(); template.name = "WE"; template.createdAt = Date(); template.isArchived = false
        for (i, (label, kind)) in [("Charge", CheckKind.text), ("MHD", .date)].enumerated() {
            let f = ItemTemplateField(context: context)
            f.id = UUID(); f.label = label; f.kind = kind.rawValue; f.order = Int16(i); f.template = template
        }
        let parent = makeTemplate(in: context, kinds: [.toggle])
        let checklist = ChecklistFactory.makeChecklist(
            from: parent, responsible: nil, title: "T", notes: "", in: context)
        let item = AdHocItemFactory.append(template, product: product, to: checklist, in: context)

        let mhd = Calendar(identifier: .gregorian)
            .date(from: DateComponents(year: 2028, month: 2, day: 4))!
        for f in (item.fields as? Set<ChecklistItemField>) ?? [] {
            if f.label == "Charge" { f.textValue = "CH-42" }
            if f.label == "MHD" { f.dateValue = mhd }
        }
        ProductLotRecorder.recordFromFields(of: item, in: context)

        let lot = try #require(((product.lots as? Set<ProductLot>) ?? []).first)
        #expect(lot.lotCode == "CH-42")
        #expect(lot.bestBefore == mhd)
    }

    // MARK: - Package scanning

    @Test func labelDateParserHandlesCommonForms() {
        let cal = Calendar(identifier: .gregorian)
        #expect(LabelDateParser.firstDate(in: "MHD: 30.04.2027")
                == cal.date(from: DateComponents(year: 2027, month: 4, day: 30)))
        #expect(LabelDateParser.firstDate(in: "haltbar bis 30.Apr.2027")
                == cal.date(from: DateComponents(year: 2027, month: 4, day: 30)))
        #expect(LabelDateParser.firstDate(in: "best before 12.05.26")
                == cal.date(from: DateComponents(year: 2026, month: 5, day: 12)))
        #expect(LabelDateParser.firstDate(in: "kein Datum hier") == nil)
    }

    @Test func labelFieldParserExtractsBatchData() throws {
        let text = """
        Walnusskerne Bio
        Art.-Nr. 12526
        EAN 4001234567890
        LOT: UA2112251103
        MHD: 30.04.2027
        Ursprung: Ukraine
        """
        let fields = LabelFieldParser.parse(text)
        #expect(fields.lotCode == "UA2112251103")
        #expect(fields.bestBefore == Calendar(identifier: .gregorian)
            .date(from: DateComponents(year: 2027, month: 4, day: 30)))
        #expect(fields.originCountry == "Ukraine")
    }

    @Test func labelFieldParserDerivesClassificationFromCountryCode() {
        let fields = LabelFieldParser.parse("Herkunft: IT\nCharge 123")
        #expect(fields.originCountry == "IT")
        #expect(fields.originClassification == "EU-Landwirtschaft")
    }

    @Test func labelDateParserHandlesMonthYear() {
        #expect(LabelDateParser.firstDate(in: "Mhd: 01/2027")
                == Calendar(identifier: .gregorian)
                    .date(from: DateComponents(year: 2027, month: 1, day: 31)))
    }

    // From real OCR of IMG_8096 (Schoko Müsli): Charge + "Mindestens haltbar
    // bis" + "Hergestellt in Deutschland".
    @Test func labelFieldParserRealMuesliLabel() {
        let text = """
        Charge: 927795
        Mindestens haltbar bis: 27.09.27
        Hergestellt in Deutschland
        """
        let f = LabelFieldParser.parse(text)
        #expect(f.lotCode == "927795")
        #expect(f.bestBefore == Calendar(identifier: .gregorian)
            .date(from: DateComponents(year: 2027, month: 9, day: 27)))
        #expect(f.originCountry == "Deutschland")
        #expect(f.originClassification == "EU-Landwirtschaft")
    }

    // From real OCR of IMG_8103 (Erbse): month/year MHD + "Charge 1025".
    @Test func labelFieldParserRealErbseLabel() {
        let text = "Landwitschaft Mhd: 01/2027\nCharge 1025"
        let f = LabelFieldParser.parse(text)
        #expect(f.lotCode == "1025")
        #expect(f.bestBefore == Calendar(identifier: .gregorian)
            .date(from: DateComponents(year: 2027, month: 1, day: 31)))
    }

    @Test func scanMatcherMatchesByEAN() throws {
        let context = makeContext()
        let parent = makeTemplate(in: context, kinds: [.toggle])
        let checklist = ChecklistFactory.makeChecklist(
            from: parent, responsible: nil, title: "T", notes: "", in: context)

        let product = Product(context: context)
        product.id = UUID()
        product.designation = "Walnusskerne"
        product.articleNumber = "12526"
        product.ean = "4001234567890"
        let item = ChecklistItem(context: context)
        item.id = UUID()
        item.product = product
        item.checklist = checklist

        // A decoy item that shouldn't win.
        let other = ChecklistItem(context: context)
        other.id = UUID()
        other.itemDescription = "Etwas anderes"
        other.checklist = checklist

        let text = "Walnusskerne Bio\nEAN 4001 2345 67890\nLOT X"
        let match = try #require(ChecklistScanMatcher.bestMatch(for: text, in: checklist))
        #expect(match.item.objectID == item.objectID)
    }

    @Test func packageScanApplierFillsItemAndStoresScan() throws {
        let context = makeContext()
        let template = ItemTemplate(context: context)
        template.id = UUID()
        template.name = "Wareneingang"
        template.createdAt = Date()
        template.isArchived = false
        let defs: [(String, CheckKind)] = [
            ("MHD", .date), ("Charge", .text), ("Herkunftsland", .text)
        ]
        for (i, (label, kind)) in defs.enumerated() {
            let f = ItemTemplateField(context: context)
            f.id = UUID(); f.label = label; f.kind = kind.rawValue
            f.order = Int16(i); f.template = template
        }
        let parent = makeTemplate(in: context, kinds: [.toggle])
        let checklist = ChecklistFactory.makeChecklist(
            from: parent, responsible: nil, title: "T", notes: "", in: context)
        let item = AdHocItemFactory.append(template, to: checklist, in: context)

        let mhd = Calendar(identifier: .gregorian)
            .date(from: DateComponents(year: 2027, month: 4, day: 30))!
        let fields = LabelFields(lotCode: "L-1", bestBefore: mhd,
                                 originCountry: "Ukraine", originClassification: nil)
        let scan = PackageScanApplier.apply(
            fields: fields, fullText: "raw label text", imageData: nil,
            articleNumber: "12526", productName: "Walnusskerne",
            to: item, in: checklist, context: context)

        let byLabel = Dictionary(uniqueKeysWithValues:
            ((item.fields as? Set<ChecklistItemField>) ?? []).map { ($0.label ?? "", $0) })
        #expect(byLabel["MHD"]?.dateValue == mhd)
        #expect(byLabel["Charge"]?.textValue == "L-1")
        #expect(byLabel["Herkunftsland"]?.textValue == "Ukraine")

        #expect(scan.matched)
        #expect(scan.fullText == "raw label text")
        #expect(scan.item?.objectID == item.objectID)
        #expect(((checklist.packageScans as? Set<PackageScan>) ?? []).contains(scan))
    }

    @Test func adHocItemSnapshotsOrderedAmount() throws {
        let context = makeContext()
        let template = ItemTemplate(context: context)
        template.id = UUID()
        template.name = "Wareneingang"
        template.createdAt = Date()
        template.isArchived = false

        let line = OrderLine(context: context)
        line.id = UUID()
        line.amount = 20

        let parent = makeTemplate(in: context, kinds: [.toggle])
        let checklist = ChecklistFactory.makeChecklist(
            from: parent, responsible: nil, title: "T", notes: "", in: context)

        let fromOrder = AdHocItemFactory.append(template, orderLine: line, to: checklist, in: context)
        #expect(fromOrder.orderedAmount == 20)

        // Manual ad-hoc item (no order line) carries no amount.
        let manual = AdHocItemFactory.append(template, to: checklist, in: context)
        #expect(manual.orderedAmount == 0)
    }

    @Test func originClassificationDerivedFromCountryWhenMissing() throws {
        #expect(OriginClassifier.classification(forCountry: "IT") == "EU-Landwirtschaft")
        #expect(OriginClassifier.classification(forCountry: "ua") == "Nicht EU-Landwirtschaft")
        #expect(OriginClassifier.classification(forCountry: "  DE ") == "EU-Landwirtschaft")
        #expect(OriginClassifier.classification(forCountry: "Deutschland") == "EU-Landwirtschaft")
        #expect(OriginClassifier.classification(forCountry: "Ukraine") == "Nicht EU-Landwirtschaft")
        #expect(OriginClassifier.classification(forCountry: "irgendwo") == nil)

        let context = makeContext()
        let template = ItemTemplate(context: context)
        template.id = UUID()
        template.name = "Wareneingang"
        template.createdAt = Date()
        template.isArchived = false
        let f = ItemTemplateField(context: context)
        f.id = UUID()
        f.label = "EU-/Nicht-EU-Landwirtschaft"
        f.kind = CheckKind.text.rawValue
        f.order = 0
        f.template = template

        // Line has a country but no explicit classification.
        let line = OrderLine(context: context)
        line.id = UUID()
        line.originCountry = "AR"

        let parent = makeTemplate(in: context, kinds: [.toggle])
        let checklist = ChecklistFactory.makeChecklist(
            from: parent, responsible: nil, title: "T", notes: "", in: context)
        let item = AdHocItemFactory.append(template, orderLine: line, to: checklist, in: context)

        let field = try #require(((item.fields as? Set<ChecklistItemField>) ?? []).first)
        #expect(field.textValue == "Nicht EU-Landwirtschaft")
    }

    @Test func somaTofuParsesOrderedQuantitiesFromSheet() throws {
        let context = makeContext()
        let vendor = Vendor(context: context)
        vendor.id = UUID()
        vendor.companyName = "Soma Tofu"
        let natur = Product(context: context)
        natur.id = UUID()
        natur.designation = "Natur"
        natur.vendor = vendor

        // Tab-separated, as XLSXReader flattens the first sheet.
        let text = [
            "Datum\t46319\t\t\t\t\t\t",
            "Produkt\tGewicht pro Stk.\tVOLLGUT Eigenverbrauch\tStück Bestellungen Hier eintragen ↓\tBestellungmenge in Kg\t\tEK pro Kg\t EK Summe",
            "Natur\t0.25\t2\t4\t1\t\t8.4\t8.4",
            "Bratschnitten Klassisch\t0.1\t0\t0\t0\t\t15.9\t0",
            "Marino\t0.12\t5\t12\t0.72\t\t16\t11.52",
            "Zwischensumme\t\t\t\t\t\t\t150.65",
            "Mehrwegpauschale\t\t\t1\t\t\t16\t16"
        ].joined(separator: "\n")

        let result = SomaTofuOrderImporter.extract(text: text, vendor: vendor, in: context)

        // orderDate from the Excel serial (UTC-midnight of 2026-10-24).
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let d = try #require(result.orderDate)
        let comp = utc.dateComponents([.year, .month, .day], from: d)
        #expect(comp.year == 2026 && comp.month == 10 && comp.day == 24)

        // qty-0 row skipped; iteration stops at Zwischensumme (so the
        // Mehrwegpauschale line never counts).
        #expect(result.lines.count == 2)

        let first = try #require(result.lines.first { $0.designation == "Natur" })
        #expect(first.amount == 4)
        #expect(abs(first.unitPrice - 2.10) < 0.01)      // 8,4 / 4
        #expect(first.matchedProductID == natur.objectID) // matched by name

        let marino = try #require(result.lines.first { $0.designation == "Marino" })
        #expect(marino.amount == 12)
        #expect(abs(marino.unitPrice - 0.96) < 0.01)      // 11,52 / 12
    }

    @Test func heyhoInvoiceParsesWrappedNamesAndSkipsShipping() throws {
        let context = makeContext()
        let vendor = Vendor(context: context)
        vendor.id = UUID()
        vendor.companyName = "HEYHO GmbH"

        let text = """
        Rechnungsnummer: 45504
        Pos. Menge ArtNr Bezeichnung 29.10.2026
        MwSt. Einzelpreis Gesamtpreis
        1 1 1505 PEANUT POWER to the PEOPLE - 10 kg
        7% 112,80 112,80
        Pfandeimer
        2 1 1301-6 GOLDEN CHAICHAI - 6er Karton 7% 29,76 29,76
        5 2 9202 Pfand - 10 kg Eimer inkl. Deckel 7% 3,00 6,00
        6 1 klimaneutraler Händlerversand mit UPS 7% 0,00 0,00
        Gesamt Netto (7,00%) 291,12 €
        """

        let result = HeyhoInvoiceOrderImporter.extract(text: text, vendor: vendor, in: context)
        #expect(result.orderNumber == "45504")
        #expect(result.orderDate == Calendar(identifier: .gregorian)
            .date(from: DateComponents(year: 2026, month: 10, day: 29)))
        // Shipping row (no ArtNr) is skipped.
        #expect(result.lines.count == 3)

        let first = result.lines[0]
        #expect(first.articleNumber == "1505")
        #expect(first.amount == 1)
        #expect(first.designation == "PEANUT POWER to the PEOPLE - 10 kg Pfandeimer") // wrapped
        #expect(abs(first.unitPrice - 112.80) < 0.01)

        #expect(result.lines[1].articleNumber == "1301-6")
        #expect(abs(result.lines[1].unitPrice - 29.76) < 0.01)

        let pfand = result.lines[2]
        #expect(pfand.articleNumber == "9202")
        #expect(pfand.amount == 2)
        #expect(abs(pfand.unitPrice - 3.00) < 0.01)
    }

    @Test func sevenTeaInvoiceParsesByNameAndVariant() throws {
        let context = makeContext()
        let vendor = Vendor(context: context)
        vendor.id = UUID()
        vendor.companyName = "7Tea - Kieler Handelskontor"

        // Two catalog products distinguished by pack word (no article numbers).
        let glas = Product(context: context)
        glas.id = UUID()
        glas.designation = "Weihnachtsgold konventionell Glas"
        glas.vendor = vendor
        let refill = Product(context: context)
        refill.id = UUID()
        refill.designation = "Weihnachtsgold konventionell Nachfüllbeutel"
        refill.vendor = vendor

        let text = """
        RECHNUNG #D111
        Date: 30. October 2026 at 11:10:53 CET
        N°401 | Weihnachtsgold - konventionell × 12
        Glas 130 g
          BENUTZERDEFINIERTER RABATT (-€35,28)
        €126,00
        €90,72
        €80,77/kg
        N°401 | Weihnachtsgold - konventionell × 2
        Nachfüllbeutel 250 g
          BENUTZERDEFINIERTER RABATT (-€10,64)
        €38,00
        €27,36
        €76,00/kg
        N°38 | Kräuterexplosion (ehem.Erkältung) - Bio × 1
        Tüte 50 g
          BENUTZERDEFINIERTER RABATT (-€4,50)
        €4,50
        Kostenlos
        Zwischensumme
        €322,28
        """

        let result = SevenTeaInvoiceOrderImporter.extract(text: text, vendor: vendor, in: context)
        #expect(result.orderNumber == "D111")
        #expect(result.orderDate == Calendar(identifier: .gregorian)
            .date(from: DateComponents(year: 2026, month: 10, day: 30)))
        #expect(result.lines.count == 3)

        let first = result.lines[0]
        #expect(first.amount == 12)
        #expect(first.designation == "Weihnachtsgold - konventionell Glas 130 g")
        #expect(first.matchedProductID == glas.objectID)   // matched by name+variant
        #expect(abs(first.unitPrice - 7.56) < 0.01)        // 90,72 / 12

        let second = result.lines[1]
        #expect(second.amount == 2)
        #expect(second.matchedProductID == refill.objectID) // the OTHER variant
        #expect(abs(second.unitPrice - 13.68) < 0.01)       // 27,36 / 2

        let third = result.lines[2]
        #expect(third.amount == 1)
        #expect(third.unitPrice == 0)                        // Kostenlos
        #expect(third.matchedProductID == nil)               // no catalog product
    }

    @Test func bodeInvoiceParsesBatchDataAndSkipsFee() throws {
        let context = makeContext()
        let vendor = Vendor(context: context)
        vendor.id = UUID()
        vendor.companyName = "Bode Naturkost"

        // As PDFDocument.string reflows the invoice.
        let text = """
        Auftrag-Nr.:
        571060
        Kunden-Nr.:
        155874
        Rechnungsdatum: 22.10.26
        Charge.Split-Nr. Chargen-Menge
        75051 2,000Beutel 19,79000 39,58 (H)
        Paranuss-Stücke bio 1kg
        Gesamt: 2,000 BT
        BN60981.0 26.03.28 2,000 Beutel Ursprung: Bolivien
        Zolltarifnummer: 08012200
        40338 7,09000 35,45 (H)
        Kokosraspel medium bio 5kg
        1Kolli
        Gesamt: 5,000 KG
        BN60382.0 02.02.28 5,000 kg
        Ursprung: Sri Lanka
        Zolltarifnummer: 08011100
        Diese Hanfsamen dürfen nicht zur Aussaat verwendet werden.
        Kakaopulver naturell 10-12 % Fett
        1Kolli
        40317 23,94000 119,70 (H)
        bio 5kg I nicht alkalisiert
        Gesamt: 5,000 KG
        BN60448.0 04.02.28 5,000 kg
        Ursprung: Dom. Republik
        Zolltarifnummer: 18050000
        50800 1,000Verkaufse
        Versandpauschale
        0,00001 0,00 (V)
        inheit
        Gesamt: 1,000 DU
        """

        let result = BodeInvoiceOrderImporter.extract(text: text, vendor: vendor, in: context)
        #expect(result.orderNumber == "571060")
        #expect(result.customerNumber == "155874")
        #expect(result.orderDate == Calendar(identifier: .gregorian)
            .date(from: DateComponents(year: 2026, month: 10, day: 22)))

        // Versandpauschale (no charge line) is skipped; the other three parse.
        #expect(result.lines.count == 3)

        // Wrapped designation reconstructed across the article line; the
        // preceding product note must not leak into it.
        let wrapped = try #require(result.lines.first { $0.articleNumber == "40317" })
        #expect(wrapped.designation == "Kakaopulver naturell 10-12 % Fett bio 5kg I nicht alkalisiert")

        let first = try #require(result.lines.first)
        #expect(first.articleNumber == "75051")
        #expect(first.amount == 2)
        #expect(first.unit == "Beutel")
        #expect(first.lotCode == "BN60981.0")
        #expect(first.bestBefore == Calendar(identifier: .gregorian)
            .date(from: DateComponents(year: 2028, month: 3, day: 26)))
        #expect(first.originCountry == "Bolivien")
        #expect(first.originClassification == "Nicht EU-Landwirtschaft")
        #expect(abs(first.unitPrice - 19.79) < 0.001)
        #expect(first.designation == "Paranuss-Stücke bio 1kg")

        let second = result.lines[1]
        #expect(second.articleNumber == "40338")
        #expect(second.amount == 5)
        #expect(second.originCountry == "Sri Lanka")   // origin on the next line
    }

    @Test func gutRosenkrantzDeliveryNoteParsesMHDAndPricelessAmount() throws {
        let context = makeContext()
        let vendor = Vendor(context: context)
        vendor.id = UUID()
        vendor.companyName = "Gut Rosenkrantz"

        // Text as Vision OCR yields it from the scanned delivery note (no price
        // columns; MHD on the Chargennr. line).
        let text = """
        Beschreibung Menge •ME
        Basierend auf Auftragsbestätigung 6173834 vom 18.09.2026.
        Walnussbruch hell Bio 10 kg 20,000 kg
        Artikelnr.: 12526 Lieferdatum 22.09.2026
        Chargennr. GR 136465 | MHD: 30.Apr.2027 20,000 Charge: UA2112251103; UA
        Ceylon Zimt gemahlen Bio 1 kg 1,000 kg
        Artikelnr.: 16085 Lieferdatum 22.09.2026
        Chargennr. GR 138444 | MHD: 04.Feb.2029 1,000 Charge: 26027416; nicht EU
        """

        let result = GutRosenkrantzOrderImporter.extract(text: text, vendor: vendor, in: context)
        #expect(result.lines.count == 2)

        let first = try #require(result.lines.first)
        #expect(first.articleNumber == "12526")
        #expect(first.amount == 20)
        #expect(first.unit == "kg")
        #expect(first.lotCode == "UA2112251103")
        #expect(first.originCountry == "UA")
        let expected = Calendar(identifier: .gregorian)
            .date(from: DateComponents(year: 2027, month: 4, day: 30))
        #expect(first.bestBefore == expected)

        #expect(result.lines[1].articleNumber == "16085")
        #expect(result.lines[1].bestBefore == Calendar(identifier: .gregorian)
            .date(from: DateComponents(year: 2029, month: 2, day: 4)))
    }

    @Test func gutRosenkrantzInvoiceHasNoMHD() throws {
        let context = makeContext()
        let vendor = Vendor(context: context)
        vendor.id = UUID()
        vendor.companyName = "Gut Rosenkrantz"

        // Mailed invoice: price columns present, no MHD.
        let text = """
        Gesamt EUR
        1 Walnussbruch hell Bio 10 kg Artikelnr.: 12526 Lieferdatum 22.09.2026
        20,000 kg 8,38 7,00 167,60
        Chargennr. GR 136465
        20,000 Charge: UA2112251103; UA
        """

        let result = GutRosenkrantzOrderImporter.extract(text: text, vendor: vendor, in: context)
        let line = try #require(result.lines.first)
        #expect(line.articleNumber == "12526")
        #expect(line.amount == 20)
        #expect(line.unitPrice == 8.38)
        #expect(line.lotCode == "UA2112251103")
        #expect(line.bestBefore == nil)
    }

    @Test func adHocItemPrefillsBatchOriginFromOrderLine() throws {
        let context = makeContext()

        let template = ItemTemplate(context: context)
        template.id = UUID()
        template.name = "Wareneingang"
        template.createdAt = Date()
        template.isArchived = false
        let fieldDefs: [(String, CheckKind)] = [
            ("Artikel", .text),
            ("MHD", .date),
            ("Charge / LOT", .text),
            ("Herkunftsland", .text),
            ("EU-/Nicht-EU-Landwirtschaft", .text),
            ("Wie erwartet?", .toggle)
        ]
        for (idx, (label, kind)) in fieldDefs.enumerated() {
            let f = ItemTemplateField(context: context)
            f.id = UUID()
            f.label = label
            f.kind = kind.rawValue
            f.order = Int16(idx)
            f.template = template
        }

        let bestBefore = Calendar(identifier: .gregorian)
            .date(from: DateComponents(year: 2027, month: 3, day: 15))!
        let line = OrderLine(context: context)
        line.id = UUID()
        line.bestBefore = bestBefore
        line.lotCode = "L-4711"
        line.originCountry = "Peru"
        line.originClassification = "EU-Landwirtschaft"

        let parentTemplate = makeTemplate(in: context, kinds: [.toggle])
        let checklist = ChecklistFactory.makeChecklist(
            from: parentTemplate, responsible: nil,
            title: "T", notes: "", in: context)

        let item = AdHocItemFactory.append(
            template, orderLine: line, to: checklist, in: context)

        let byLabel = Dictionary(
            uniqueKeysWithValues: ((item.fields as? Set<ChecklistItemField>) ?? [])
                .map { ($0.label ?? "", $0) })

        #expect(byLabel["MHD"]?.dateValue == bestBefore)
        #expect(byLabel["Charge / LOT"]?.textValue == "L-4711")
        #expect(byLabel["Herkunftsland"]?.textValue == "Peru")
        #expect(byLabel["EU-/Nicht-EU-Landwirtschaft"]?.textValue == "EU-Landwirtschaft")
        // Unrecognized fields stay blank.
        #expect(byLabel["Artikel"]?.textValue == nil)
        #expect(byLabel["Wie erwartet?"]?.boolValue == false)
    }

    // MARK: - Storage location

    @Test func storageLocationsRoundTripThroughProduct() {
        let context = makeContext()
        let product = Product(context: context)
        product.id = UUID()

        #expect(product.storageLocations.isEmpty)

        product.storageLocations = [.cellar, .shop]
        #expect(product.storageLocations == [.shop, .cellar])

        product.storageLocations = []
        #expect(product.storageLocation == "")
        #expect(product.storageLocations.isEmpty)
    }

    /// Persisted in declaration order whatever order the places were ticked,
    /// so the stored string - and the column sorted on it - stays stable.
    @Test func storageLocationsPersistInDeclarationOrder() {
        let context = makeContext()
        let product = Product(context: context)
        product.id = UUID()

        product.storageLocations = [.cellar, .shopStorage, .shop]
        #expect(product.storageLocation == "shop,shopStorage,cellar")

        product.storageLocations = [.cellar, .shop]
        #expect(product.storageLocation == "shop,cellar")
    }

    /// Every value the single-location build wrote is a valid one-item list,
    /// which is why the set lives in the same attribute and needs no migration.
    @Test func storageLocationReadsALegacySingleValue() {
        let context = makeContext()
        let product = Product(context: context)
        product.id = UUID()
        product.storageLocation = "cellar"

        #expect(product.storageLocations == [.cellar])
    }

    /// A place added by a newer build degrades to "not stored there" rather
    /// than corrupting the record or discarding the places we do understand.
    @Test func unknownStorageLocationsAreDropped() {
        let context = makeContext()
        let product = Product(context: context)
        product.id = UUID()

        product.storageLocation = "rooftop"
        #expect(product.storageLocations.isEmpty)

        product.storageLocation = "rooftop,cellar"
        #expect(product.storageLocations == [.cellar])
    }

    @Test func amountsAreStoredBesideTheirPlace() {
        let context = makeContext()
        let product = Product(context: context)
        product.id = UUID()

        product.storageLocations = [.shop, .cellar]
        product.storedAmounts = [.shop: 3.5, .cellar: 12]

        #expect(product.storageLocation == "shop:3.5,cellar:12")
        #expect(product.storedAmounts == [.shop: 3.5, .cellar: 12])
        #expect(product.storageLocations == [.shop, .cellar])
    }

    /// A ticked place nobody has counted is not a place holding nothing. Every
    /// place recorded before amounts existed is in that state, so writing a 0
    /// for them would claim 35 shelves in the real catalogue are empty.
    @Test func aPlaceWithNoAmountIsUncountedRatherThanZero() {
        let context = makeContext()
        let product = Product(context: context)
        product.id = UUID()
        product.storageLocation = "cellar"

        #expect(product.storageLocations == [.cellar])
        #expect(product.storedAmounts.isEmpty)
        #expect(product.storedAmounts[.cellar] == nil)

        product.storedAmounts = [.cellar: 0]
        #expect(product.storageLocation == "cellar:0")
        #expect(product.storedAmounts[.cellar] == 0)
    }

    /// Mixed is the normal state while a count is half done.
    @Test func countedAndUncountedPlacesCoexist() {
        let context = makeContext()
        let product = Product(context: context)
        product.id = UUID()

        product.storageLocations = [.shop, .shopStorage, .cellar]
        product.storedAmounts = [.cellar: 12]

        #expect(product.storageLocation == "shop,shopStorage,cellar:12")
        #expect(product.storedAmounts == [.cellar: 12])
        #expect(product.storageLocations == [.shop, .shopStorage, .cellar])
    }

    /// An amount must never outlive the place it was counted at, or a product
    /// moved out of the cellar keeps reporting cellar stock.
    @Test func anAmountGoesWhenItsPlaceIsUnticked() {
        let context = makeContext()
        let product = Product(context: context)
        product.id = UUID()

        product.storageLocations = [.shop, .cellar]
        product.storedAmounts = [.shop: 3.5, .cellar: 12]

        product.storageLocations = [.shop]
        #expect(product.storageLocation == "shop:3.5")
        #expect(product.storedAmounts == [.shop: 3.5])

        product.storedAmounts = [.shop: 3.5, .cellar: 99]
        #expect(product.storedAmounts == [.shop: 3.5])
    }

    /// The record keeps a plain decimal point whatever the device uses. A
    /// German "3,5" written straight through would split one place into two,
    /// since the list separator is also a comma.
    @Test func amountsAreRecordedWithADecimalPointNotTheLocaleSeparator() {
        #expect(StorageLocation.encoded(3.5) == "3.5")
        #expect(StorageLocation.encoded(12) == "12")
        #expect(StorageLocation.encoded(0) == "0")
        #expect(StorageLocation.encoded(0.125) == "0.125")
        #expect(StorageLocation.encoded(1200) == "1200")
        #expect(StorageLocation.encoded(.nan) == nil)
        #expect(StorageLocation.encoded(.infinity) == nil)

        let german = Locale(identifier: "de_DE")
        #expect(StorageLocation.text(3.5, locale: german) == "3,5")
        #expect(StorageLocation.text(1234.5, locale: german) == "1234,5")
        #expect(StorageLocation.text(3.5, locale: Locale(identifier: "en_US")) == "3.5")
    }

    /// The field prints the article's unit beside it, so people restate it.
    /// "25 kg" parsed as nothing and the save dropped the count without a
    /// word - a real inventory entry was lost this way on 2026-12-29.
    @Test func anAmountIsReadWithTheUnitTypedBesideIt() {
        #expect(StorageLocation.amount(from: "25 kg") == 25)
        #expect(StorageLocation.amount(from: "25kg") == 25)
        #expect(StorageLocation.amount(from: "3,5 kg") == 3.5)
        #expect(StorageLocation.amount(from: "1.234,5 kg") == 1234.5)
        #expect(StorageLocation.amount(from: "12 Stk") == 12)
        #expect(StorageLocation.amount(from: "0 kg") == 0)
        #expect(StorageLocation.amount(from: "25.") == 25)

        // The unit typed is never interpreted: the amount is in the article's
        // own unit, so this must not quietly become 0.025 on a kg article.
        #expect(StorageLocation.amount(from: "25 g") == 25)

        // Nothing numeric is still nothing, and now it is shown in red.
        #expect(StorageLocation.amount(from: "kg") == nil)
        #expect(StorageLocation.amount(from: "viel") == nil)
        #expect(StorageLocation.amount(from: ",") == nil)
    }

    @Test func anAmountIsReadFromEitherDecimalSeparator() {
        #expect(StorageLocation.amount(from: "3,5") == 3.5)
        #expect(StorageLocation.amount(from: "3.5") == 3.5)
        #expect(StorageLocation.amount(from: " 12 ") == 12)
        #expect(StorageLocation.amount(from: "1.234,5") == 1234.5)
        #expect(StorageLocation.amount(from: "") == nil)
        #expect(StorageLocation.amount(from: "   ") == nil)
        #expect(StorageLocation.amount(from: "viele") == nil)
    }

    /// Damage from a hand-edited or half-synced value must cost the amount,
    /// never the place itself.
    @Test func anUnreadableAmountLeavesThePlaceStanding() {
        let context = makeContext()
        let product = Product(context: context)
        product.id = UUID()

        product.storageLocation = "shop:abc,cellar:12"
        #expect(product.storageLocations == [.shop, .cellar])
        #expect(product.storedAmounts == [.cellar: 12])

        product.storageLocation = "rooftop:4,cellar:12"
        #expect(product.storageLocations == [.cellar])
        #expect(product.storedAmounts == [.cellar: 12])
    }

    // MARK: - Stock counts

    @Test func aChangedAmountIsRecordedWithWhatItWasBefore() {
        let context = makeContext()
        let product = Product(context: context)
        product.id = UUID()

        let first = StockCountRecorder.record(12, for: .cellar, of: product,
                                              by: nil, in: context)
        #expect(first.previousAmount == nil)
        #expect(first.amount?.doubleValue == 12)
        #expect(first.countKind == .changed)
        #expect(first.place == .cellar)
        #expect(product.storedAmounts[.cellar] == 12)

        let second = StockCountRecorder.record(15, for: .cellar, of: product,
                                               by: nil, in: context)
        #expect(second.previousAmount?.doubleValue == 12)
        #expect(second.amount?.doubleValue == 15)
        #expect(second.countKind == .changed)
        #expect(product.storedAmounts[.cellar] == 15)
        #expect(product.stockCounts?.count == 2)
    }

    /// The point of the whole history: a shelf someone checked and left alone
    /// has to be distinguishable from one nobody has visited since.
    @Test func anUnchangedAmountIsRecordedAsAnApproval() {
        let context = makeContext()
        let product = Product(context: context)
        product.id = UUID()

        StockCountRecorder.record(12, for: .cellar, of: product, by: nil, in: context)
        let approval = StockCountRecorder.record(12, for: .cellar, of: product,
                                                 by: nil, in: context)

        #expect(approval.countKind == .approved)
        #expect(approval.previousAmount?.doubleValue == 12)
        #expect(approval.amount?.doubleValue == 12)
        #expect(product.storedAmounts[.cellar] == 12)
        #expect(product.stockCounts?.count == 2)
    }

    /// A counted zero is a result, not an absence, so confirming it again is
    /// still an approval rather than a change.
    @Test func aCountedZeroApprovesLikeAnyOtherAmount() {
        let context = makeContext()
        let product = Product(context: context)
        product.id = UUID()

        let counted = StockCountRecorder.record(0, for: .shop, of: product,
                                                by: nil, in: context)
        #expect(counted.countKind == .changed)
        #expect(product.storageLocations == [.shop])
        #expect(product.storedAmounts[.shop] == 0)

        let again = StockCountRecorder.record(0, for: .shop, of: product,
                                              by: nil, in: context)
        #expect(again.countKind == .approved)
    }

    @Test func countingSomewhereSaysTheArticleIsKeptThere() {
        let context = makeContext()
        let product = Product(context: context)
        product.id = UUID()
        #expect(product.storageLocations.isEmpty)

        StockCountRecorder.record(4, for: .shopStorage, of: product, by: nil, in: context)
        #expect(product.storageLocations == [.shopStorage])
        #expect(product.storedAmounts[.shopStorage] == 4)
    }

    /// Writing no amount asserts nothing about where the article lives, so
    /// emptying a place must not drag it back onto the product.
    @Test func clearingAnAmountDoesNotTickThePlace() {
        let context = makeContext()
        let product = Product(context: context)
        product.id = UUID()

        let entry = StockCountRecorder.record(nil, for: .cellar, of: product,
                                              by: nil, in: context)
        #expect(product.storageLocations.isEmpty)
        #expect(entry.amount == nil)

        StockCountRecorder.record(9, for: .cellar, of: product, by: nil, in: context)
        let cleared = StockCountRecorder.record(nil, for: .cellar, of: product,
                                                by: nil, in: context)
        #expect(cleared.previousAmount?.doubleValue == 9)
        #expect(cleared.amount == nil)
        #expect(cleared.countKind == .changed)
        #expect(product.storedAmounts[.cellar] == nil)
        #expect(product.storageLocations == [.cellar])
    }

    /// Two devices counting the same shelf both keep their entry, and a late
    /// arrival must not pass itself off as the newest just by fetch order.
    @Test func theLastCountIsTheNewestWhateverOrderItArrivesIn() {
        let context = makeContext()
        let product = Product(context: context)
        product.id = UUID()

        let old = Date(timeIntervalSince1970: 1_000_000)
        let recent = Date(timeIntervalSince1970: 2_000_000)
        StockCountRecorder.record(5, for: .cellar, of: product, by: nil, at: recent, in: context)
        StockCountRecorder.record(7, for: .cellar, of: product, by: nil, at: old, in: context)
        StockCountRecorder.record(1, for: .shop, of: product, by: nil, at: old, in: context)

        let counts = (product.stockCounts as? Set<StockCount>) ?? []
        let latest = StockCountRecorder.lastCounted(from: counts)
        #expect(latest[product.objectID]?[.cellar] == recent)
        #expect(latest[product.objectID]?[.shop] == old)
        #expect(latest[product.objectID]?[.shopStorage] == nil)
    }

    /// The inventory sheet is fetched, not filtered in memory, so the rule
    /// "has an amount somewhere" has to survive as a predicate. Every amount
    /// is written as "place:value", which is what the colon stands in for.
    @Test func theInventoryFetchFindsOnlyArticlesWithARecordedAmount() throws {
        let context = makeContext()

        let counted = Product(context: context)
        counted.id = UUID()
        counted.designation = "Gezählt"
        StockCountRecorder.record(3, for: .cellar, of: counted, by: nil, in: context)

        let emptyShelf = Product(context: context)
        emptyShelf.id = UUID()
        emptyShelf.designation = "Leer gezählt"
        StockCountRecorder.record(0, for: .shop, of: emptyShelf, by: nil, in: context)

        let tickedOnly = Product(context: context)
        tickedOnly.id = UUID()
        tickedOnly.designation = "Nur angehakt"
        tickedOnly.storageLocations = [.cellar]

        let nowhere = Product(context: context)
        nowhere.id = UUID()
        nowhere.designation = "Nirgends"

        let archived = Product(context: context)
        archived.id = UUID()
        archived.designation = "Archiviert"
        StockCountRecorder.record(8, for: .cellar, of: archived, by: nil, in: context)
        archived.isArchived = true

        try context.save()

        let request = Product.fetchRequest()
        request.predicate = InventoryReportView.countedSomewhere
        let found = Set(try context.fetch(request).compactMap(\.designation))

        #expect(found == ["Gezählt", "Leer gezählt"])
    }

    /// Saving an unrelated field must not forge a count on every shelf.
    @Test func anUntouchedPlaceOwesTheHistoryNothing() {
        let pending = StockCountRecorder.pending(
            previous: [.cellar: 12, .shop: 3],
            ticked: [.cellar, .shop],
            entered: [.cellar: "12", .shop: "3"],
            approvals: [])
        #expect(pending.isEmpty)
    }

    @Test func anEditedAmountIsPendingAndAnApprovedOneToo() {
        let changed = StockCountRecorder.pending(
            previous: [.cellar: 12],
            ticked: [.cellar],
            entered: [.cellar: "15"],
            approvals: [])
        #expect(changed == [.init(location: .cellar, amount: 15)])

        let approved = StockCountRecorder.pending(
            previous: [.cellar: 12],
            ticked: [.cellar],
            entered: [.cellar: "12"],
            approvals: [.cellar])
        #expect(approved == [.init(location: .cellar, amount: 12)])
    }

    /// An armed tick on a place that was also edited is still one entry, and
    /// it is the change - the amount, not the approval, is what happened.
    @Test func anEditBeatsAnArmedApproval() {
        let pending = StockCountRecorder.pending(
            previous: [.cellar: 12],
            ticked: [.cellar],
            entered: [.cellar: "15"],
            approvals: [.cellar])
        #expect(pending == [.init(location: .cellar, amount: 15)])
    }

    /// Approving a place nobody ever counted would record "confirmed nothing".
    @Test func anUncountedPlaceCannotBeApproved() {
        let pending = StockCountRecorder.pending(
            previous: [:],
            ticked: [.cellar],
            entered: [:],
            approvals: [.cellar])
        #expect(pending.isEmpty)
    }

    /// Unticking a place drops its amount, and that is a change with a trail:
    /// stock must never disappear without a record of who dropped it.
    @Test func untickingAPlaceIsItselfACountedChange() {
        let pending = StockCountRecorder.pending(
            previous: [.cellar: 12, .shop: 3],
            ticked: [.shop],
            entered: [.cellar: "12", .shop: "3"],
            approvals: [])
        #expect(pending == [.init(location: .cellar, amount: nil)])
    }

    @Test func stockSortMapsEveryColumnBackFromItsKeyPath() {
        for sort in StockSort.allCases {
            #expect(StockSort(keyPath: sort.keyPath) == sort)
        }
        #expect(StockSort(keyPath: nil) == nil)
        #expect(StockSort(keyPath: \StockRow.manufacturer) == nil)
    }

    @Test func stockRowsSortByTheClickedColumn() {
        let context = makeContext()
        func row(plu: String, location: String, designation: String) -> StockRow {
            let product = Product(context: context)
            product.id = UUID()
            return StockRow(id: product.objectID,
                            plu: plu,
                            warehouseNumber: "",
                            locationLabel: location,
                            designation: designation,
                            articleNumber: "",
                            manufacturerArticleNumber: "",
                            manufacturer: "",
                            salesPrice: 0)
        }
        let rows = [row(plu: "0300", location: "Laden", designation: "Quinoa"),
                    row(plu: "0100", location: "Keller", designation: "Anis"),
                    row(plu: "0200", location: "Ladenlager", designation: "Mandeln")]

        let byPLU = rows.sorted(using: StockSort.plu.comparator(ascending: true))
        #expect(byPLU.map(\.plu) == ["0100", "0200", "0300"])

        let byLocation = rows.sorted(using: StockSort.location.comparator(ascending: true))
        #expect(byLocation.map(\.locationLabel) == ["Keller", "Laden", "Ladenlager"])

        let byNameDescending = rows.sorted(using: StockSort.designation.comparator(ascending: false))
        #expect(byNameDescending.map(\.designation) == ["Quinoa", "Mandeln", "Anis"])
    }

    // MARK: - Product search

    private func makeProduct(in context: NSManagedObjectContext,
                             designation: String = "",
                             articleNumber: String = "",
                             plu: String = "",
                             ean: String = "") -> Product {
        let product = Product(context: context)
        product.id = UUID()
        product.designation = designation
        product.articleNumber = articleNumber
        product.plu = plu
        product.ean = ean
        return product
    }

    /// Folding lets a keyboard-lazy "musli" find "Müsli" and "weissbier" find
    /// "Weissbier"/"Weißbier". It does NOT transliterate ue↔ü, so "muesli"
    /// misses — true of `range(of:options:)` too, which this replaced.
    @Test func productSearchFoldsCaseAndDiacritics() {
        let context = makeContext()
        let muesli = makeProduct(in: context, designation: "Müsli Knusper")
        let beer = makeProduct(in: context, designation: "Weißbier hell")

        for query in ["musli", "MÜSLI", "müsli", "Knusper"] {
            #expect(ProductSearch.filter([muesli], query: query).count == 1,
                    "query \(query) should match")
        }
        #expect(ProductSearch.filter([beer], query: "weissbier").count == 1)
        #expect(ProductSearch.filter([muesli], query: "muesli").isEmpty)
        #expect(ProductSearch.filter([muesli], query: "Hafer").isEmpty)
    }

    /// A query below the minimum matches nearly everything while costing a full
    /// scan, so it is not searched at all — the list stays unfiltered.
    @Test func productSearchLeavesShortQueriesUnfiltered() {
        let context = makeContext()
        let products = [makeProduct(in: context, designation: "Quinoa"),
                        makeProduct(in: context, designation: "Mandeln")]

        #expect(ProductSearch.minimumQueryLength == 3)
        #expect(TextSearch.minimumQueryLength == 3)
        for query in ["", "Q", "Qu", "  Qu  "] {
            #expect(ProductSearch.filter(products, query: query).count == 2,
                    "query \(query) should not filter")
        }
        #expect(ProductSearch.filter(products, query: "Qui").count == 1)

        // Every PLU in the catalogue is exactly three characters, so three is
        // the shortest minimum that still lets one be typed in full.
        let byPLU = makeProduct(in: context, designation: "Birnen", plu: "412")
        #expect(ProductSearch.filter(products + [byPLU], query: "412").count == 1)
    }

    @Test func newProductMirrorsVendorNumberIntoEmptyManufacturerField() {
        #expect(ProductEditorView.manufacturerNumber(entered: "",
                                                     vendorNumber: "75066",
                                                     isNewProduct: true) == "75066")
        // A number the user typed is never replaced by the vendor's.
        #expect(ProductEditorView.manufacturerNumber(entered: "A-991",
                                                     vendorNumber: "75066",
                                                     isNewProduct: true) == "A-991")
    }

    @Test func editingAProductCanClearTheManufacturerNumber() {
        // The field used to refill itself from the article number on every save,
        // so a manufacturer number entered by mistake could never be removed.
        #expect(ProductEditorView.manufacturerNumber(entered: "",
                                                     vendorNumber: "75066",
                                                     isNewProduct: false) == "")
        #expect(ProductEditorView.manufacturerNumber(entered: "A-991",
                                                     vendorNumber: "75066",
                                                     isNewProduct: false) == "A-991")
    }

    @Test func productSearchCoversEveryIndexedField() {
        let context = makeContext()
        let product = makeProduct(in: context,
                                  designation: "Kreuzkümmel",
                                  articleNumber: "44365",
                                  plu: "1234",
                                  ean: "4005514001234")
        product.warehouseArticleNumber = "LAGER-7788"
        product.manufacturer = "Lebensbaum"

        for query in ["Kreuzkummel", "44365", "1234", "4005514001234",
                      "LAGER-7788", "lebensbaum"] {
            #expect(ProductSearch.filter([product], query: query).count == 1,
                    "query \(query) should match")
        }
    }

    // MARK: - Sync status

    /// The coalescing notice is swallowed; everything else still reaches the UI.
    /// 134406 in particular is how a mirroring delegate that never initialized
    /// announces itself, which is exactly the failure that must stay visible.
    @Test func syncMonitorHidesOnlyTheCoalescedRequestNotice() {
        let coalesced = NSError(domain: NSCocoaErrorDomain, code: 134417)
        #expect(CloudSyncMonitor.isCoalescedRequest(coalesced))

        for code in [134406, 134060, 4864, 134419] {
            #expect(!CloudSyncMonitor.isCoalescedRequest(
                NSError(domain: NSCocoaErrorDomain, code: code)),
                "code \(code) must still surface")
        }
        #expect(!CloudSyncMonitor.isCoalescedRequest(
            NSError(domain: "CKErrorDomain", code: 134417)))
    }
    // MARK: - Product list filtering

    /// `orderLines.@count > 0` is a single-level aggregate, which SQLite-backed
    /// Core Data does support - unlike one chained across two to-many hops.
    /// Running it against a real store is the only way to know.
    @Test func inStockFilterKeepsOnlyProductsCarryingOrderLines() throws {
        let context = makeContext()
        let stocked = Product(context: context)
        stocked.id = UUID()
        stocked.designation = "Quinoa"
        let line = OrderLine(context: context)
        line.id = UUID()
        line.product = stocked

        let neverOrdered = Product(context: context)
        neverOrdered.id = UUID()
        neverOrdered.designation = "Mandeln"
        try context.save()

        let request = NSFetchRequest<Product>(entityName: "Product")
        request.predicate = ProductListView.predicate(vendor: nil, inStockOnly: true)
        #expect(try context.fetch(request).map(\.designation) == ["Quinoa"])

        request.predicate = ProductListView.predicate(vendor: nil, inStockOnly: false)
        #expect(try context.fetch(request).count == 2)
    }

    /// Archived products stay out whichever way the filter is set.
    @Test func inStockFilterStillExcludesArchivedProducts() throws {
        let context = makeContext()
        let archived = Product(context: context)
        archived.id = UUID()
        archived.isArchived = true
        let line = OrderLine(context: context)
        line.id = UUID()
        line.product = archived
        try context.save()

        let request = NSFetchRequest<Product>(entityName: "Product")
        for inStockOnly in [true, false] {
            request.predicate = ProductListView.predicate(vendor: nil,
                                                          inStockOnly: inStockOnly)
            #expect(try context.fetch(request).isEmpty)
        }
    }
    /// Every searchable list goes through the one rule, so a short query is
    /// left unfiltered and a long one is folded, wherever it is typed.
    @Test func textSearchAppliesOneRuleToEveryList() {
        #expect(TextSearch.needle(from: "") == nil)
        #expect(TextSearch.needle(from: "Qu") == nil)
        #expect(TextSearch.needle(from: "  Qu  ") == nil)
        #expect(TextSearch.needle(from: "Müs") == "mus")
        #expect(TextSearch.needle(from: "  WEISS  ") == "weiss")

        let needle = try! #require(TextSearch.needle(from: "Müsli"))
        #expect(TextSearch.matches(needle, anyOf: [nil, "", "Knusper-Müsli"]))
        #expect(!TextSearch.matches(needle, anyOf: [nil, "", "Haferflocken"]))
    }
    // MARK: - Checklist responsibility

    private func makeUser(in context: NSManagedObjectContext,
                          name: String,
                          isAdmin: Bool = false) -> AppUser {
        let user = AppUser(context: context)
        user.id = UUID()
        user.displayName = name
        user.isAdmin = isAdmin
        return user
    }

    private func makeOpenChecklist(in context: NSManagedObjectContext) -> Checklist {
        let template = makeTemplate(in: context, kinds: [.toggle])
        return ChecklistFactory.makeChecklist(from: template, responsible: nil,
                                              title: "T", notes: "", in: context)
    }

    /// The gate admins must not be able to walk through: once a colleague is
    /// responsible, nobody else processes the checklist - admin included.
    @Test func adminStillCannotProcessAColleaguesChecklist() {
        let context = makeContext()
        let anna = makeUser(in: context, name: "Anna")
        let boss = makeUser(in: context, name: "Boss", isAdmin: true)
        let checklist = makeOpenChecklist(in: context)

        #expect(ChecklistResponsibility.canProcess(checklist, as: boss))

        checklist.responsible = anna
        #expect(ChecklistResponsibility.canProcess(checklist, as: anna))
        #expect(!ChecklistResponsibility.canProcess(checklist, as: boss))
        #expect(!ChecklistResponsibility.canProcess(checklist, as: nil))
    }

    /// Bookkeeping for others is admin-only, precisely because assigning
    /// carries the processing rights with it.
    @Test func onlyAdminsAssignAChecklistToSomeoneElse() {
        let context = makeContext()
        let anna = makeUser(in: context, name: "Anna")
        let boss = makeUser(in: context, name: "Boss", isAdmin: true)
        let checklist = makeOpenChecklist(in: context)

        #expect(ChecklistResponsibility.canAssignToOthers(checklist, as: boss))
        #expect(!ChecklistResponsibility.canAssignToOthers(checklist, as: anna))
        #expect(!ChecklistResponsibility.canAssignToOthers(checklist, as: nil))

        // Already assigned to the wrong person is exactly the case to correct.
        checklist.responsible = anna
        #expect(ChecklistResponsibility.canAssignToOthers(checklist, as: boss))
    }

    /// Processed checklists are immutable everywhere else, and that holds here.
    @Test func aProcessedChecklistCannotBeReassignedOrClaimed() {
        let context = makeContext()
        let anna = makeUser(in: context, name: "Anna")
        let boss = makeUser(in: context, name: "Boss", isAdmin: true)
        let checklist = makeOpenChecklist(in: context)
        checklist.isDone = true

        #expect(!ChecklistResponsibility.canAssignToOthers(checklist, as: boss))
        #expect(!ChecklistResponsibility.canClaim(checklist, as: anna))
    }

    /// Claiming stays open to everyone, and only while nobody holds it.
    @Test func anyoneClaimsAnUnassignedChecklistButNotAHeldOne() {
        let context = makeContext()
        let anna = makeUser(in: context, name: "Anna")
        let bert = makeUser(in: context, name: "Bert")
        let checklist = makeOpenChecklist(in: context)

        #expect(ChecklistResponsibility.canClaim(checklist, as: anna))
        #expect(!ChecklistResponsibility.canClaim(checklist, as: nil))

        checklist.responsible = anna
        #expect(!ChecklistResponsibility.canClaim(checklist, as: bert))
    }

    // MARK: - Wishlist

    /// Writing the wish down is itself the first time a customer asked for it.
    @Test func aNewWishlistRequestStartsOpenWithOneVote() {
        let context = makeContext()
        let day = Date(timeIntervalSince1970: 1_765_000_000)
        let request = WishlistRequest.make(topic: "Hafermilch", in: context, at: day)

        #expect(request.status == .open)
        #expect(request.voteCount == 1)
        #expect(request.firstRequestedAt == day)
        #expect(request.lastRequestedAt == day)
        #expect(request.closedAt == nil)
    }

    /// Each vote is another customer asking, so it moves "last requested"
    /// forward while "first requested" stays put.
    @Test func votingRaisesTheCountAndTheLastRequestDate() {
        let context = makeContext()
        let first = Date(timeIntervalSince1970: 1_765_000_000)
        let request = WishlistRequest.make(topic: "Dinkelbrot", in: context, at: first)

        let later = first.addingTimeInterval(86_400 * 9)
        request.addVote(at: first.addingTimeInterval(86_400 * 2))
        request.addVote(at: later)
        // Out of order on purpose: the newest vote wins, not the last written.
        request.addVote(at: first.addingTimeInterval(86_400 * 5))

        #expect(request.voteCount == 4)
        #expect(request.firstRequestedAt == first)
        #expect(request.lastRequestedAt == later)
    }

    @Test func closingAWishRecordsTheOutcomeAndTheDay() {
        let context = makeContext()
        let stocked = WishlistRequest.make(topic: "Tofu geräuchert", in: context)
        let refused = WishlistRequest.make(topic: "Zigaretten", in: context)
        let day = Date(timeIntervalSince1970: 1_766_000_000)

        stocked.close(as: .fulfilled, at: day)
        refused.close(as: .declined, at: day)

        #expect(stocked.status == .fulfilled)
        #expect(stocked.closedAt == day)
        #expect(refused.status == .declined)
        #expect(refused.statusCode == "declined")
    }

    /// Every attribute is optional for CloudKit, so a request that arrives
    /// without a status must still read as open rather than crash a sort.
    @Test func anUnknownOrMissingStatusReadsAsOpen() {
        let context = makeContext()
        let request = WishlistRequest(context: context)

        #expect(request.statusCode == "open")
        request.statusCode = nil
        #expect(request.status == .open)
        request.statusCode = "wirklich-egal"
        #expect(request.status == .open)
    }

    /// Wishes are heard at the counter, so staff need the node; deciding a
    /// wish is settled is still a management call, gated inside the view.
    @Test func staffSeeTheWishlistButNotTheAdminSurfaces() {
        let staff = SidebarSection.visible(forAdmin: false)

        #expect(staff.contains(.wishlist))
        #expect(staff.first == .repeatingTasks)
        for adminOnly: SidebarSection in [.products, .orders, .stock, .checklists,
                                          .users, .vendors, .templates] {
            #expect(!staff.contains(adminOnly), "\(adminOnly) is admin-only")
        }
    }

    @Test func adminsSeeEverySection() {
        let admin = SidebarSection.visible(forAdmin: true)

        #expect(admin == SidebarSection.allCases)
        #expect(admin.contains(.wishlist))
    }

    /// Deleting a request takes its votes with it — they have no meaning alone.
    @Test func deletingARequestCascadesToItsVotes() throws {
        let context = makeContext()
        let request = WishlistRequest.make(topic: "Mandelmus", in: context)
        request.addVote()
        try context.save()
        #expect(try context.count(for: WishlistVote.fetchRequest()) == 2)

        context.delete(request)
        try context.save()
        #expect(try context.count(for: WishlistVote.fetchRequest()) == 0)
    }

    private func partialFailure(_ reasons: [NSError]) -> CKError {
        var byItem: [CKRecord.ID: Error] = [:]
        for (index, reason) in reasons.enumerated() {
            byItem[CKRecord.ID(recordName: "rec-\(index)")] = reason
        }
        return CKError(_nsError: NSError(
            domain: CKErrorDomain,
            code: CKError.Code.partialFailure.rawValue,
            userInfo: [NSLocalizedDescriptionKey: "Fehler 2",
                       CKPartialErrorsByItemIDKey: byItem]))
    }

    private func schemaRejection(_ field: String) -> NSError {
        NSError(domain: CKErrorDomain, code: 12, userInfo: [
            NSLocalizedDescriptionKey:
                "Cannot create or modify field '\(field)' in record 'CD_StockCount' in production schema"])
    }

    @Test func aPartialFailureNamesTheRecordThatFailed() {
        let text = CloudSyncMonitor.describe(
            partialFailure([schemaRejection("CD_amount"), schemaRejection("CD_countedAt")]))
        #expect(text.contains("CD_StockCount"))
        #expect(text.contains("CD_amount"))
        #expect(text.contains("[CKErrorDomain 12]"))
        #expect(text.contains("(2)"))
    }

    @Test func identicalPartialReasonsAreListedOnce() {
        let same = schemaRejection("CD_amount")
        let text = CloudSyncMonitor.describe(partialFailure([same, same, same]))
        let lines = text.split(separator: "\n")
        #expect(lines.count == 2)
        #expect(lines[0].contains("(3)"))
    }

    @Test func anErrorCarryingNoPartialsIsDescribedAsItself() {
        let plain = NSError(domain: CKErrorDomain, code: 2,
                            userInfo: [NSLocalizedDescriptionKey: "Fehler 2"])
        #expect(CloudSyncMonitor.describe(plain) == "Fehler 2")
    }
}
