//
//  ProductScanReviewSheet.swift
//  Checklists
//

import SwiftUI
import CoreData

/// A captured, OCR'd product label awaiting review before its values are
/// written onto a catalogue product. Drives a `.sheet(item:)`.
struct PendingProductScan: Identifiable {
    let id = UUID()
    let imageData: Data
    let fullText: String
    let fields: LabelFields
    let matchedProductID: NSManagedObjectID?
    let matchedVendorID: NSManagedObjectID?
    let suggestedName: String?
    /// The vendor was inferred from a brand name on the label rather than from a
    /// matched product or the vendor's own number — surfaced as a warning.
    var vendorIsBrandGuess: Bool = false
}

/// Review-then-apply screen for a standalone product-label scan. Either fills an
/// existing (matched or chosen) product's empty fields and sets the current
/// batch's lot / best-before, or creates a new product for the detected vendor
/// from the scanned values.
struct ProductScanReviewSheet: View {
    @Environment(\.managedObjectContext) private var viewContext
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var lang: LanguageManager

    let scan: PendingProductScan

    @FetchRequest(
        sortDescriptors: [NSSortDescriptor(keyPath: \Vendor.companyName, ascending: true)],
        animation: .default)
    private var vendors: FetchedResults<Vendor>

    @State private var productID: NSManagedObjectID?
    @State private var vendorID: NSManagedObjectID?
    @State private var creatingNew = false
    @State private var pickedProduct: Product?
    @State private var showingPicker = false
    @State private var reconciled = false

    @State private var designation: String = ""
    @State private var articleNumber: String
    @State private var lot: String
    @State private var hasBestBefore: Bool
    @State private var bestBefore: Date
    @State private var ean: String
    @State private var country: String
    @State private var ingredients: String
    @State private var allergens: String
    @State private var showFullText = false

    init(scan: PendingProductScan) {
        self.scan = scan
        _productID = State(initialValue: scan.matchedProductID)
        _vendorID = State(initialValue: scan.matchedVendorID)
        _creatingNew = State(initialValue: scan.matchedProductID == nil)
        _designation = State(initialValue: scan.suggestedName ?? "")
        _articleNumber = State(initialValue: scan.fields.articleNumber ?? "")
        _lot = State(initialValue: scan.fields.lotCode ?? "")
        _ean = State(initialValue: scan.fields.ean ?? "")
        _hasBestBefore = State(initialValue: scan.fields.bestBefore != nil)
        _bestBefore = State(initialValue: scan.fields.bestBefore ?? Date())
        _country = State(initialValue: scan.fields.originCountry ?? "")
        _ingredients = State(initialValue: scan.fields.ingredients ?? "")
        _allergens = State(initialValue: scan.fields.allergens ?? "")
    }

    private var product: Product? {
        productID.flatMap { try? viewContext.existingObject(with: $0) as? Product }
    }

    private var selectedVendor: Vendor? {
        vendorID.flatMap { try? viewContext.existingObject(with: $0) as? Vendor }
    }

    private var canApply: Bool {
        if creatingNew {
            return vendorID != nil && !designation.trimmingCharacters(in: .whitespaces).isEmpty
        }
        return product != nil
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ScanImageView(data: scan.imageData)
                        .frame(maxHeight: 200)
                        .frame(maxWidth: .infinity)
                }

                targetSection
                vendorSection

                Section {
                    LabeledContent(L("product.articleNumber", lang)) {
                        TextField(L("product.articleNumber", lang), text: $articleNumber)
                            .multilineTextAlignment(.trailing)
                    }
                    LabeledContent(L("product.ean", lang)) {
                        TextField(L("product.ean", lang), text: $ean)
                            .multilineTextAlignment(.trailing)
                    }
                    LabeledContent(L("orders.labels.column.lot", lang)) {
                        TextField(L("orders.labels.column.lot", lang), text: $lot)
                            .multilineTextAlignment(.trailing)
                    }
                    Toggle(L("orders.labels.column.mhd", lang), isOn: $hasBestBefore)
                    if hasBestBefore {
                        TypableDateField(title: L("orders.labels.column.mhd", lang), date: $bestBefore)
                    }
                    LabeledContent(L("scan.country", lang)) {
                        TextField(L("scan.country", lang), text: $country)
                            .multilineTextAlignment(.trailing)
                    }
                    additionalLabelNotice
                } header: {
                    Text(L("scan.extracted", lang))
                }

                Section(L("product.ingredients", lang)) {
                    TextField(L("product.ingredients", lang), text: $ingredients, axis: .vertical)
                        .lineLimit(2...6)
                }
                Section(L("product.allergens", lang)) {
                    TextField(L("product.allergens", lang), text: $allergens, axis: .vertical)
                        .lineLimit(1...4)
                }

                Section {
                    DisclosureGroup(L("scan.fullText", lang), isExpanded: $showFullText) {
                        Text(scan.fullText.isEmpty ? L("scan.noText", lang) : scan.fullText)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                } footer: {
                    Text(creatingNew ? L("scan.create.hint", lang) : L("scan.product.applyHint", lang))
                }
            }
            .formStyle(.grouped)
            .navigationTitle(L("scan.product.title", lang))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("common.cancel", lang)) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(creatingNew ? L("scan.create", lang) : L("scan.apply", lang)) { apply() }
                        .disabled(!canApply)
                }
            }
            .sheet(isPresented: $showingPicker) {
                NavigationStack {
                    ProductPicker(vendor: nil, selection: $pickedProduct)
                        .navigationTitle(L("scan.selectProduct", lang))
                        #if os(iOS)
                        .navigationBarTitleDisplayMode(.inline)
                        #endif
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button(L("common.cancel", lang)) { showingPicker = false }
                            }
                        }
                }
                .environmentObject(lang)
                .environment(\.managedObjectContext, viewContext)
            }
            .onChange(of: pickedProduct) { _, newValue in
                if let newValue {
                    productID = newValue.objectID
                    creatingNew = false
                    if let v = newValue.vendor { vendorID = v.objectID }
                    pickedProduct = nil
                }
            }
            .onAppear {
                // Prefer the matched product's own vendor for display.
                if !reconciled {
                    reconciled = true
                    if let v = product?.vendor { vendorID = v.objectID }
                }
            }
        }
        .frame(minWidth: 460, minHeight: 580)
    }

    // MARK: - Target (existing product vs. new)

    @ViewBuilder
    private var targetSection: some View {
        if creatingNew {
            Section(L("scan.newProduct", lang)) {
                TextField(L("product.designation", lang), text: $designation)
                if scan.matchedProductID != nil || product != nil {
                    Button(L("scan.useExisting", lang)) {
                        creatingNew = false
                        productID = scan.matchedProductID
                    }
                }
            }
        } else {
            Section(L("scan.matchedProduct", lang)) {
                if let product {
                    LabeledContent(productTitle(product)) {
                        Button(L("scan.changeProduct", lang)) { showingPicker = true }
                    }
                } else {
                    Button {
                        showingPicker = true
                    } label: {
                        Label(L("scan.selectProduct", lang), systemImage: "shippingbox")
                    }
                }
                Button {
                    creatingNew = true
                    productID = nil
                } label: {
                    Label(L("scan.createProduct", lang), systemImage: "plus")
                }
            }
        }
    }

    // MARK: - Vendor

    @ViewBuilder
    private var additionalLabelNotice: some View {
        if scan.fields.refersToAdditionalLabel {
            Label(L("scan.additionalLabel", lang), systemImage: "doc.on.doc")
                .font(.caption)
                .foregroundStyle(.orange)
        }
    }

    @ViewBuilder
    private var vendorSection: some View {
        // Editable when creating, or when filling the vendor on a product that
        // has none; read-only info when the product already has a vendor.
        if !creatingNew, let existing = product?.vendor {
            Section(L("scan.vendor", lang)) {
                LabeledContent(L("scan.vendor", lang), value: existing.displayLabel)
            }
        } else if creatingNew || product != nil {
            Section(L("scan.vendor", lang)) {
                Picker(L("scan.vendor", lang), selection: $vendorID) {
                    Text(L("scan.noVendor", lang)).tag(NSManagedObjectID?.none)
                    ForEach(vendors, id: \.objectID) { vendor in
                        Text(vendor.displayLabel).tag(Optional(vendor.objectID))
                    }
                }
                #if os(macOS)
                .pickerStyle(.menu)
                #endif
                if scan.vendorIsBrandGuess, vendorID == scan.matchedVendorID {
                    Label(L("scan.vendor.brandGuess", lang),
                          systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
        }
    }

    private func productTitle(_ product: Product) -> String {
        if let d = product.designation, !d.trimmingCharacters(in: .whitespaces).isEmpty { return d }
        if let a = product.articleNumber, !a.trimmingCharacters(in: .whitespaces).isEmpty { return a }
        return L("products.untitled", lang)
    }

    // MARK: - Apply

    private func apply() {
        if creatingNew {
            createProduct()
        } else {
            fillExisting()
        }
    }

    private func createProduct() {
        let name = designation.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let vendor = selectedVendor else { return }
        let product = Product(context: viewContext)
        product.id = UUID()
        product.createdAt = Date()
        product.designation = name
        product.vendor = vendor
        product.manufacturer = vendor.displayLabel
        product.articleNumber = articleNumber.trimmingCharacters(in: .whitespacesAndNewlines)
        product.ean = ean.trimmingCharacters(in: .whitespacesAndNewlines)
        product.ingredients = ingredients.trimmingCharacters(in: .whitespacesAndNewlines)
        product.allergens = allergens.trimmingCharacters(in: .whitespacesAndNewlines)
        product.originCountry = country.trimmingCharacters(in: .whitespacesAndNewlines)
        let lotTrimmed = lot.trimmingCharacters(in: .whitespacesAndNewlines)
        product.lotCode = lotTrimmed
        if hasBestBefore { product.bestBefore = bestBefore }
        product.updatedAt = Date()

        ProductLotRecorder.record(lotCode: lotTrimmed.isEmpty ? nil : lotTrimmed,
                                  bestBefore: hasBestBefore ? bestBefore : nil,
                                  for: product,
                                  in: viewContext)
        try? viewContext.save()
        dismiss()
    }

    private func fillExisting() {
        guard let product else { return }
        fillIfEmpty(\.articleNumber, articleNumber)
        fillIfEmpty(\.ean, ean)
        fillIfEmpty(\.ingredients, ingredients)
        fillIfEmpty(\.allergens, allergens)
        fillIfEmpty(\.originCountry, country)

        // Fill the vendor only when the product has none.
        if product.vendor == nil, let vendor = selectedVendor {
            product.vendor = vendor
            product.manufacturer = vendor.displayLabel
        }

        let lotTrimmed = lot.trimmingCharacters(in: .whitespacesAndNewlines)
        if !lotTrimmed.isEmpty { product.lotCode = lotTrimmed }
        if hasBestBefore { product.bestBefore = bestBefore }

        ProductLotRecorder.record(lotCode: lotTrimmed.isEmpty ? nil : lotTrimmed,
                                  bestBefore: hasBestBefore ? bestBefore : nil,
                                  for: product,
                                  in: viewContext)

        product.updatedAt = Date()
        try? viewContext.save()
        dismiss()
    }

    private func fillIfEmpty(_ keyPath: ReferenceWritableKeyPath<Product, String?>, _ value: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let current = (product?[keyPath: keyPath] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard current.isEmpty else { return }
        product?[keyPath: keyPath] = trimmed
    }
}
