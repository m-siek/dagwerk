//
//  ProductPicker.swift
//  Checklists
//

import SwiftUI
import CoreData

/// Drilldown picker over `Product`. Optionally filtered by vendor.
/// Used by the ad-hoc item flow and by the PDF order import flow to bind
/// an unmatched line to a Product. On selection the binding is set and
/// the view dismisses.
struct ProductPicker: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var lang: LanguageManager

    let vendor: Vendor?
    @Binding var selection: Product?

    @FetchRequest private var products: FetchedResults<Product>
    @State private var search: String = ""

    init(vendor: Vendor?, selection: Binding<Product?>) {
        self.vendor = vendor
        self._selection = selection
        let predicate = vendor.map { NSPredicate(format: "vendor == %@", $0) }
        _products = FetchRequest(
            sortDescriptors: [
                NSSortDescriptor(keyPath: \Product.designation, ascending: true),
                NSSortDescriptor(keyPath: \Product.articleNumber, ascending: true)
            ],
            predicate: predicate,
            animation: .default
        )
    }

    var body: some View {
        Group {
            if products.isEmpty {
                ContentUnavailableView(
                    vendor != nil
                        ? L("checklists.addItem.product.empty.vendor", lang)
                        : L("products.empty", lang),
                    systemImage: "shippingbox"
                )
            } else {
                List {
                    ForEach(filtered) { product in
                        Button {
                            selection = product
                            dismiss()
                        } label: {
                            ProductSummaryRow(product: product)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .searchable(text: $search,
                            prompt: Text(L("products.search", lang)))
            }
        }
        .navigationTitle(L("checklists.addItem.product", lang))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    private var filtered: [Product] {
        let trimmed = search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return Array(products) }
        return products.filter { p in
            (p.designation ?? "").lowercased().contains(trimmed)
                || (p.ean ?? "").lowercased().contains(trimmed)
                || (p.articleNumber ?? "").lowercased().contains(trimmed)
                || (p.manufacturerArticleNumber ?? "").lowercased().contains(trimmed)
        }
    }
}
