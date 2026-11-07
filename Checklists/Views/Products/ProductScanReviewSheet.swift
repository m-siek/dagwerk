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
}

/// Review-then-apply screen for a standalone product-label scan. Shows the
/// photo, the matched product (changeable), and the extracted values (editable),
/// then fills the product's *empty* text fields and sets the current batch's
/// best-before / lot (also recording the lot into the article history).
struct ProductScanReviewSheet: View {
    @Environment(\.managedObjectContext) private var viewContext
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var lang: LanguageManager

    let scan: PendingProductScan

    @State private var productID: NSManagedObjectID?
    @State private var pickedProduct: Product?
    @State private var showingPicker = false

    @State private var articleNumber: String
    @State private var lot: String
    @State private var hasBestBefore: Bool
    @State private var bestBefore: Date
    @State private var country: String
    @State private var ingredients: String
    @State private var allergens: String
    @State private var showFullText = false

    init(scan: PendingProductScan) {
        self.scan = scan
        _productID = State(initialValue: scan.matchedProductID)
        _articleNumber = State(initialValue: scan.fields.articleNumber ?? "")
        _lot = State(initialValue: scan.fields.lotCode ?? "")
        _hasBestBefore = State(initialValue: scan.fields.bestBefore != nil)
        _bestBefore = State(initialValue: scan.fields.bestBefore ?? Date())
        _country = State(initialValue: scan.fields.originCountry ?? "")
        _ingredients = State(initialValue: scan.fields.ingredients ?? "")
        _allergens = State(initialValue: scan.fields.allergens ?? "")
    }

    private var product: Product? {
        productID.flatMap { try? viewContext.existingObject(with: $0) as? Product }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ScanImageView(data: scan.imageData)
                        .frame(maxHeight: 220)
                        .frame(maxWidth: .infinity)
                }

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
                }

                Section {
                    LabeledContent(L("product.articleNumber", lang)) {
                        TextField(L("product.articleNumber", lang), text: $articleNumber)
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
                    Text(L("scan.product.applyHint", lang))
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
                    Button(L("scan.apply", lang)) { apply() }
                        .disabled(product == nil)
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
                if let newValue { productID = newValue.objectID; pickedProduct = nil }
            }
        }
        .frame(minWidth: 460, minHeight: 560)
    }

    private func productTitle(_ product: Product) -> String {
        if let d = product.designation, !d.trimmingCharacters(in: .whitespaces).isEmpty { return d }
        if let a = product.articleNumber, !a.trimmingCharacters(in: .whitespaces).isEmpty { return a }
        return L("products.untitled", lang)
    }

    private func apply() {
        guard let product else { return }
        fillIfEmpty(\.articleNumber, articleNumber)
        fillIfEmpty(\.ingredients, ingredients)
        fillIfEmpty(\.allergens, allergens)
        fillIfEmpty(\.originCountry, country)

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
