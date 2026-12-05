//
//  ProductEditorView.swift
//  Checklists
//

import SwiftUI
import CoreData

struct ProductEditorView: View {
    enum Mode {
        case create
        case edit(Product)
    }

    @Environment(\.managedObjectContext) private var viewContext
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var lang: LanguageManager

    @FetchRequest(
        sortDescriptors: [NSSortDescriptor(keyPath: \Vendor.companyName, ascending: true)],
        predicate: NSPredicate(format: "isActive == YES"))
    private var vendors: FetchedResults<Vendor>

    let mode: Mode
    private let productID: NSManagedObjectID?
    private let initialVendor: Vendor?

    @State private var articleNumber = ""
    @State private var designation = ""
    @State private var ean = ""
    @State private var manufacturerArticleNumber = ""
    @State private var warehouseArticleNumber = ""
    @State private var measure = ""
    @State private var unit = ""
    @State private var purchasePrice: Double = 0
    @State private var listPrice: Double = 0
    @State private var salesPrice: Double = 0
    @State private var vatRate: Double = 0
    @State private var depositCode = ""
    @State private var productGroup = ""
    @State private var selectedVendor: Vendor?
    @State private var lotCode = ""
    @State private var carton = ""
    @State private var plu = ""
    @State private var ingredients = ""
    @State private var allergens = ""
    @State private var hasBestBefore = false
    @State private var bestBefore = Date()
    @State private var originCountry = ""
    @State private var storage: StorageLocation?
    @State private var showMoreNumbers = false

    @FocusState private var focusedField: Field?
    enum Field: Hashable { case articleNumber }

    init(mode: Mode, initialVendor: Vendor? = nil) {
        self.mode = mode
        self.initialVendor = initialVendor
        switch mode {
        case .edit(let product): self.productID = product.objectID
        case .create:            self.productID = nil
        }
    }

    var body: some View {
        Form {
            Section(L("products.section.identification", lang)) {
                TextField(L("product.articleNumber", lang), text: $articleNumber)
                    .focused($focusedField, equals: .articleNumber)
                TextField(L("product.designation", lang), text: $designation)
                TextField(L("product.ean", lang), text: $ean)
                // Manufacturer + warehouse numbers live behind a disclosure: in
                // the private context the manufacturer number just mirrors the
                // vendor number, so the common case shows one field. The group
                // auto-opens for rows that diverge (see `hydrate`) so legacy
                // data that needs fixing surfaces itself.
                DisclosureGroup(L("product.moreNumbers", lang),
                                isExpanded: $showMoreNumbers) {
                    TextField(L("product.manufacturerArticleNumber", lang),
                              text: $manufacturerArticleNumber)
                    TextField(L("product.warehouseArticleNumber", lang),
                              text: $warehouseArticleNumber)
                }
            }

            Section(L("products.section.pricing", lang)) {
                priceField(L("product.purchasePrice", lang), $purchasePrice)
                priceField(L("product.listPrice", lang),     $listPrice)
                priceField(L("product.salesPrice", lang),    $salesPrice)
                priceField(L("product.vatRate", lang),       $vatRate)
            }

            Section(L("products.section.categorization", lang)) {
                Picker(L("product.storageLocation", lang), selection: $storage) {
                    Text(L("storageLocation.none", lang)).tag(StorageLocation?.none)
                    ForEach(StorageLocation.allCases) { location in
                        Text(L(location.localizationKey, lang))
                            .tag(StorageLocation?.some(location))
                    }
                }
                TextField(L("product.measure", lang),       text: $measure)
                TextField(L("product.unit", lang),          text: $unit)
                TextField(L("product.depositCode", lang),   text: $depositCode)
                TextField(L("product.productGroup", lang),  text: $productGroup)
                Picker(L("product.manufacturer", lang),
                       selection: $selectedVendor) {
                    Text(L("vendor.none", lang)).tag(Vendor?.none)
                    ForEach(vendors) { vendor in
                        Text(vendor.displayLabel).tag(Vendor?.some(vendor))
                    }
                }
                TextField(L("product.lotCode", lang),       text: $lotCode)
                TextField(L("product.carton", lang),        text: $carton)
            }

            Section(L("products.section.labelData", lang)) {
                TextField(L("product.plu", lang), text: $plu)
                TextField(L("product.ingredients", lang),
                          text: $ingredients,
                          axis: .vertical)
                    .lineLimit(2...6)
                TextField(L("product.allergens", lang),
                          text: $allergens,
                          axis: .vertical)
                    .lineLimit(1...3)
                Toggle(L("product.bestBefore.set", lang), isOn: $hasBestBefore)
                if hasBestBefore {
                    DatePicker(L("product.bestBefore", lang),
                               selection: $bestBefore,
                               displayedComponents: [.date])
                }
                TextField(L("product.originCountry", lang), text: $originCountry)
            }

            if let product = editingProduct {
                Section {
                    NavigationLink {
                        ProductLotsView(product: product)
                    } label: {
                        let count = (product.lots as? Set<ProductLot>)?.count ?? 0
                        LabeledContent(L("lots.title", lang)) {
                            Text("\(count)").foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(navigationTitle)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(L("common.cancel", lang)) { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(L("common.save", lang)) { save() }
                    .disabled(!canSave)
            }
        }
        .onAppear {
            hydrate()
            if case .create = mode {
                if selectedVendor == nil, let initialVendor {
                    selectedVendor = initialVendor
                }
                DispatchQueue.main.async { focusedField = .articleNumber }
            }
        }
    }

    private var editingProduct: Product? {
        guard let productID else { return nil }
        return try? viewContext.existingObject(with: productID) as? Product
    }

    private var canSave: Bool {
        !articleNumber.trimmingCharacters(in: .whitespaces).isEmpty
            || !designation.trimmingCharacters(in: .whitespaces).isEmpty
    }

    private var navigationTitle: String {
        switch mode {
        case .create: L("products.new", lang)
        case .edit:   L("common.edit", lang)
        }
    }

    @ViewBuilder
    private func priceField(_ title: String, _ value: Binding<Double>) -> some View {
        TextField(title, value: value, format: .number.precision(.fractionLength(0...4)))
            #if os(iOS)
            .keyboardType(.decimalPad)
            #endif
    }

    private func hydrate() {
        guard let id = productID,
              let product = try? viewContext.existingObject(with: id) as? Product else { return }
        articleNumber = product.articleNumber ?? ""
        designation   = product.designation ?? ""
        ean           = product.ean ?? ""
        manufacturerArticleNumber = product.manufacturerArticleNumber ?? ""
        warehouseArticleNumber = product.warehouseArticleNumber ?? ""
        // Open the extra-numbers group when the manufacturer number diverges
        // from the vendor number — the data pattern that needs manual fixing.
        let vendorNo = articleNumber.trimmingCharacters(in: .whitespaces)
        let manufNo = manufacturerArticleNumber.trimmingCharacters(in: .whitespaces)
        showMoreNumbers = !manufNo.isEmpty && manufNo != vendorNo
        measure       = product.measure ?? ""
        unit          = product.unit ?? ""
        purchasePrice = product.purchasePrice
        listPrice     = product.listPrice
        salesPrice    = product.salesPrice
        vatRate       = product.vatRate
        depositCode   = product.depositCode ?? ""
        productGroup  = product.productGroup ?? ""
        selectedVendor = product.vendor
        lotCode       = product.lotCode ?? ""
        carton        = product.carton ?? ""
        plu           = product.plu ?? ""
        ingredients   = product.ingredients ?? ""
        allergens     = product.allergens ?? ""
        if let mhd = product.bestBefore {
            bestBefore = mhd
            hasBestBefore = true
        }
        originCountry = product.originCountry ?? ""
        storage       = product.storage
    }

    private func save() {
        let product: Product
        if let id = productID,
           let existing = try? viewContext.existingObject(with: id) as? Product {
            product = existing
        } else {
            product = Product(context: viewContext)
            product.id = UUID()
            product.createdAt = Date()
        }
        let vendorArticle = articleNumber.trimmingCharacters(in: .whitespacesAndNewlines)
        let manufArticle = manufacturerArticleNumber.trimmingCharacters(in: .whitespacesAndNewlines)
        product.articleNumber             = vendorArticle
        product.designation               = designation.trimmingCharacters(in: .whitespacesAndNewlines)
        product.ean                       = ean.trimmingCharacters(in: .whitespacesAndNewlines)
        // Vendor and manufacturer numbers are identical in the private context.
        // Mirror the vendor number into an *empty* manufacturer field only —
        // never overwrite an existing manufacturer value, so a row whose real
        // vendor number currently sits in the manufacturer field is preserved
        // for manual correction rather than clobbered.
        product.manufacturerArticleNumber = manufArticle.isEmpty ? vendorArticle : manufArticle
        product.warehouseArticleNumber    = warehouseArticleNumber.trimmingCharacters(in: .whitespacesAndNewlines)
        product.measure                   = measure.trimmingCharacters(in: .whitespacesAndNewlines)
        product.unit                      = unit.trimmingCharacters(in: .whitespacesAndNewlines)
        product.purchasePrice             = purchasePrice
        product.listPrice                 = listPrice
        product.salesPrice                = salesPrice
        product.vatRate                   = vatRate
        product.depositCode               = depositCode.trimmingCharacters(in: .whitespacesAndNewlines)
        product.productGroup              = productGroup.trimmingCharacters(in: .whitespacesAndNewlines)
        product.vendor                    = selectedVendor
        product.manufacturer              = selectedVendor?.displayLabel ?? ""
        product.lotCode                   = lotCode.trimmingCharacters(in: .whitespacesAndNewlines)
        product.carton                    = carton.trimmingCharacters(in: .whitespacesAndNewlines)
        product.plu                       = plu.trimmingCharacters(in: .whitespacesAndNewlines)
        product.ingredients               = ingredients.trimmingCharacters(in: .whitespacesAndNewlines)
        product.allergens                 = allergens.trimmingCharacters(in: .whitespacesAndNewlines)
        product.bestBefore                = hasBestBefore ? bestBefore : nil
        product.originCountry             = originCountry.trimmingCharacters(in: .whitespacesAndNewlines)
        product.storage                   = storage
        product.updatedAt                 = Date()

        do {
            try viewContext.save()
            dismiss()
        } catch {
            viewContext.rollback()
        }
    }
}

#Preview {
    NavigationStack { ProductEditorView(mode: .create) }
        .environment(\.managedObjectContext, PersistenceController.preview.container.viewContext)
        .environmentObject(LanguageManager())
}
