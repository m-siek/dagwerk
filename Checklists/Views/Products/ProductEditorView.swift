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
    @EnvironmentObject private var session: Session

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
    @State private var storageLocations: Set<StorageLocation> = []
    @State private var storedAmounts: [StorageLocation: String] = [:]
    @State private var approvals: Set<StorageLocation> = []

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
                TextField(L("product.manufacturerArticleNumber", lang),
                          text: $manufacturerArticleNumber)
                TextField(L("product.warehouseArticleNumber", lang),
                          text: $warehouseArticleNumber)
                TextField(L("product.designation", lang), text: $designation)
                TextField(L("product.ean", lang), text: $ean)
                TextField(L("product.plu", lang), text: $plu)
            }

            Section(L("products.section.pricing", lang)) {
                priceField(L("product.purchasePrice", lang), $purchasePrice)
                priceField(L("product.listPrice", lang),     $listPrice)
                priceField(L("product.salesPrice", lang),    $salesPrice)
                priceField(L("product.vatRate", lang),       $vatRate)
            }

            Section(L("products.section.categorization", lang)) {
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

            Section(L("product.storageLocation", lang)) {
                ForEach(StorageLocation.allCases) { location in
                    Toggle(L(location.localizationKey, lang),
                           isOn: storedIn(location))
                    if storageLocations.contains(location) {
                        amountField(location)
                    }
                }
            }

            Section(L("products.section.labelData", lang)) {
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

    /// A new product usually carries one number that is both the vendor's and the
    /// manufacturer's, so an empty manufacturer field is filled from the vendor
    /// number: it saves typing and lets an order import match on either. On an
    /// *edit* the field is taken literally — clearing it has to clear it, or a
    /// manufacturer number entered by mistake could never be removed. A value the
    /// user did type is never overwritten, in either mode.
    static func manufacturerNumber(entered: String,
                                   vendorNumber: String,
                                   isNewProduct: Bool) -> String {
        guard entered.isEmpty, isNewProduct else { return entered }
        return vendorNumber
    }

    /// One toggle per place, since a product can be stored in several at once.
    private func storedIn(_ location: StorageLocation) -> Binding<Bool> {
        Binding(
            get: { storageLocations.contains(location) },
            set: { isStored in
                if isStored {
                    storageLocations.insert(location)
                } else {
                    storageLocations.remove(location)
                }
            })
    }

    /// Held as text rather than a number so an empty field stays empty: a
    /// place can be ticked without anyone having counted it yet, and 0 would
    /// claim the shelf is empty instead.
    private func enteredAmount(_ location: StorageLocation) -> Binding<String> {
        Binding(
            get: { storedAmounts[location] ?? "" },
            set: { storedAmounts[location] = $0 })
    }

    /// The unit is the product's own, so the same field reads kg, g or Stück
    /// depending on how the article is sold. A sizeable part of the catalogue
    /// has no unit recorded at all, so those show the bare number.
    @ViewBuilder
    private func amountField(_ location: StorageLocation) -> some View {
        let unitLabel = unit.trimmingCharacters(in: .whitespacesAndNewlines)
        let typed = storedAmounts[location] ?? ""
        // Saving silently drops what it cannot read, so anything unreadable
        // has to be visible before the sheet is dismissed.
        let unreadable = !typed.isEmpty && StorageLocation.amount(from: typed) == nil
        HStack {
            TextField(L("storageLocation.amount", lang),
                      text: enteredAmount(location))
                #if os(iOS)
                .keyboardType(.decimalPad)
                #endif
                .foregroundStyle(unreadable ? Color.red : Color.primary)
                .help(L("storageLocation.amount.help", lang))
            if !unitLabel.isEmpty {
                Text(unitLabel).foregroundStyle(.secondary)
            }
            approveButton(location)
        }
    }

    /// Confirms an amount nobody changed. An inventory has to be able to say
    /// "someone looked at this shelf today and it was right" — without it that
    /// shelf is indistinguishable from one nobody has visited for months.
    /// Armed here and written on save, so leaving the sheet changes nothing.
    @ViewBuilder
    private func approveButton(_ location: StorageLocation) -> some View {
        let armed = approvals.contains(location)
        Button {
            if armed { approvals.remove(location) } else { approvals.insert(location) }
        } label: {
            Image(systemName: armed ? "checkmark.circle.fill" : "checkmark.circle")
        }
        .buttonStyle(.borderless)
        .foregroundStyle(armed ? Color.accentColor : .secondary)
        .disabled(StorageLocation.amount(from: storedAmounts[location] ?? "") == nil)
        .help(L("inventory.approve.help", lang))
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
        storageLocations = product.storageLocations
        storedAmounts = product.storedAmounts.reduce(into: [:]) { entered, entry in
            entered[entry.key] = StorageLocation.text(entry.value, locale: lang.locale)
        }
    }

    /// Storage amounts do not go straight onto the product: every change and
    /// every approval is appended to the count history first, so an inventory
    /// can say when each shelf was last seen. The places themselves are
    /// written last, because assigning them drops the amounts of any place
    /// that was unticked - and those amounts are what the history compares
    /// against.
    private func recordStorage(on product: Product) {
        let user = session.currentUser(in: viewContext)
        let countedAt = Date()
        let previous = product.storedAmounts

        for entry in StockCountRecorder.pending(previous: previous,
                                                ticked: storageLocations,
                                                entered: storedAmounts,
                                                approvals: approvals) {
            StockCountRecorder.record(entry.amount,
                                      for: entry.location,
                                      of: product,
                                      by: user,
                                      at: countedAt,
                                      in: viewContext)
        }
        product.storageLocations = storageLocations
    }

    private func save() {
        let product: Product
        let isNewProduct: Bool
        if let id = productID,
           let existing = try? viewContext.existingObject(with: id) as? Product {
            product = existing
            isNewProduct = false
        } else {
            product = Product(context: viewContext)
            product.id = UUID()
            product.createdAt = Date()
            isNewProduct = true
        }
        let vendorArticle = articleNumber.trimmingCharacters(in: .whitespacesAndNewlines)
        let manufArticle = manufacturerArticleNumber.trimmingCharacters(in: .whitespacesAndNewlines)
        product.articleNumber             = vendorArticle
        product.designation               = designation.trimmingCharacters(in: .whitespacesAndNewlines)
        product.ean                       = ean.trimmingCharacters(in: .whitespacesAndNewlines)
        product.manufacturerArticleNumber = Self.manufacturerNumber(
            entered: manufArticle,
            vendorNumber: vendorArticle,
            isNewProduct: isNewProduct)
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
        recordStorage(on: product)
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
        .environmentObject(Session())
}
