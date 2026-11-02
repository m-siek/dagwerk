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
        var preds: [NSPredicate] = [NSPredicate(format: "isArchived == NO")]
        if let vendor { preds.append(NSPredicate(format: "vendor == %@", vendor)) }
        let predicate: NSPredicate = preds.count == 1
            ? preds[0]
            : NSCompoundPredicate(andPredicateWithSubpredicates: preds)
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
        // The list is the root content so it fills the container and its rows
        // render; the search field is pinned on top via a safe-area inset. (An
        // inline field rather than `.searchable`, which silently fails to engage
        // when this picker is presented inside a nested sheet.)
        listContent
            .safeAreaInset(edge: .top, spacing: 0) { searchBar }
            .navigationTitle(L("checklists.addItem.product", lang))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
    }

    @ViewBuilder
    private var listContent: some View {
        if products.isEmpty {
            ContentUnavailableView(
                vendor != nil
                    ? L("checklists.addItem.product.empty.vendor", lang)
                    : L("products.empty", lang),
                systemImage: "shippingbox"
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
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
        }
    }

    private var searchBar: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField(L("products.search", lang), text: $search)
                .textFieldStyle(.plain)
                #if os(iOS)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                #endif
            if !search.isEmpty {
                Button { search = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(8)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.bar)
    }

    private var filtered: [Product] {
        let trimmed = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return Array(products) }
        let opts: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        return products.filter { p in
            (p.designation ?? "").range(of: trimmed, options: opts) != nil
                || (p.ean ?? "").range(of: trimmed, options: opts) != nil
                || (p.articleNumber ?? "").range(of: trimmed, options: opts) != nil
                || (p.manufacturerArticleNumber ?? "").range(of: trimmed, options: opts) != nil
        }
    }
}
