//
//  ProductListView.swift
//  Checklists
//

import SwiftUI
import CoreData

struct ProductListView: View {
    @Environment(\.managedObjectContext) private var viewContext
    @EnvironmentObject private var lang: LanguageManager
    @EnvironmentObject private var session: Session
    @EnvironmentObject private var router: AppRouter

    let vendor: Vendor?
    let inStockOnly: Bool
    @FetchRequest private var products: FetchedResults<Product>

    @State private var editingProduct: Product?
    @State private var showingNew = false
    @State private var showingImport = false
    @State private var showingCreateOrder = false
    @State private var showingImportPDF = false
    @State private var showingPrintLabels = false
    @State private var showingScanDetails = false
    @State private var search: String = ""
    @State private var showInStockOnly = false
    @State private var showingInventory = false

    init(vendor: Vendor? = nil, inStockOnly: Bool = false) {
        self.vendor = vendor
        self.inStockOnly = inStockOnly
        // The stock node opens filtered, as its name promises; the products
        // node opens on the whole catalogue. Either can be switched, so the
        // table's columns are reachable for an article not currently in stock.
        _showInStockOnly = State(initialValue: inStockOnly)

        _products = FetchRequest(
            sortDescriptors: [
                NSSortDescriptor(keyPath: \Product.designation, ascending: true),
                NSSortDescriptor(keyPath: \Product.articleNumber, ascending: true)
            ],
            predicate: Self.predicate(vendor: vendor, inStockOnly: inStockOnly),
            animation: .default
        )
    }

    /// Stock filtering belongs in the fetch, not in a `filter` over the
    /// results: `orderLines.count` faults the relationship once per product,
    /// which is ~1500 extra round trips on the products list. A single-level
    /// `@count` is one of the aggregates SQLite does support.
    static func predicate(vendor: Vendor?, inStockOnly: Bool) -> NSPredicate {
        var preds: [NSPredicate] = [NSPredicate(format: "isArchived == NO")]
        if let vendor { preds.append(NSPredicate(format: "vendor == %@", vendor)) }
        if inStockOnly { preds.append(NSPredicate(format: "orderLines.@count > 0")) }
        return preds.count == 1
            ? preds[0]
            : NSCompoundPredicate(andPredicateWithSubpredicates: preds)
    }

    var body: some View {
        VStack(spacing: 0) {
            stockFilterBar
            Divider()
            content
        }
        .onChange(of: showInStockOnly) { _, isOn in
            products.nsPredicate = Self.predicate(vendor: vendor, inStockOnly: isOn)
        }
        .navigationTitle(navigationTitle)
        .toolbar {
            if inStockOnly {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        showingInventory.toggle()
                    } label: {
                        Label(showingInventory ? L("inventory.done", lang)
                                               : L("inventory.title", lang),
                              systemImage: showingInventory ? "xmark" : "list.clipboard")
                    }
                    .help(showingInventory ? L("inventory.done", lang)
                                           : L("inventory.run.help", lang))
                }
            }
            if !inStockOnly {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        showingNew = true
                    } label: {
                        Label(L("products.new", lang), systemImage: "plus")
                    }
                    .help(L("products.new", lang))
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        showingPrintLabels = true
                    } label: {
                        Label(L("labelsPrint.title", lang), systemImage: "printer")
                    }
                    .help(L("labelsPrint.title", lang))
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        showingScanDetails = true
                    } label: {
                        Label(L("products.scanDetails", lang), systemImage: "text.viewfinder")
                    }
                    .help(L("products.scanDetails", lang))
                }
                if vendor == nil {
                    ToolbarItem(placement: .primaryAction) {
                        Button {
                            showingImport = true
                        } label: {
                            Label(L("products.import", lang), systemImage: "square.and.arrow.down")
                        }
                        .help(L("products.import", lang))
                    }
                } else if let vendor {
                    ToolbarItem(placement: .primaryAction) {
                        Button {
                            showingCreateOrder = true
                        } label: {
                            Label(L("orders.create", lang), systemImage: "cart.badge.plus")
                        }
                        .disabled(!vendor.isActive)
                        .help(L("orders.create", lang))
                    }
                    ToolbarItem(placement: .primaryAction) {
                        Button {
                            showingImportPDF = true
                        } label: {
                            Label(L("orders.import", lang),
                                  systemImage: "doc.badge.arrow.up.fill")
                        }
                        .disabled(!vendor.isActive)
                        .help(L("orders.import.help", lang))
                    }
                }
            }
        }
        .sheet(isPresented: $showingScanDetails) {
            ScanProductDetailsSheet()
                .environment(\.managedObjectContext, viewContext)
                .environmentObject(lang)
        }
        .sheet(isPresented: $showingNew) {
            NavigationStack {
                ProductEditorView(mode: .create, initialVendor: vendor)
            }
            .environmentObject(lang)
            .environmentObject(session)
        }
        .sheet(item: $editingProduct) { product in
            NavigationStack { ProductEditorView(mode: .edit(product)) }
                .environmentObject(lang)
                .environmentObject(session)
                .environment(\.managedObjectContext, viewContext)
        }
        .sheet(isPresented: $showingImport) {
            ProductImportSheet()
        }
        .sheet(isPresented: $showingPrintLabels) {
            TemplateLabelsPrintSheet(initialTemplate: nil)
                .environmentObject(lang)
                .environment(\.managedObjectContext, viewContext)
        }
        .sheet(isPresented: $showingCreateOrder) {
            if let vendor {
                CreateOrderSheet(vendor: vendor) { _ in
                    showingCreateOrder = false
                }
                .environmentObject(lang)
            }
        }
        .sheet(isPresented: $showingImportPDF) {
            if let vendor {
                ImportOrderFromPDFSheet(vendor: vendor) { _ in
                    showingImportPDF = false
                    router.selection = .section(.orders)
                }
                .environmentObject(lang)
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        if products.isEmpty {
            ContentUnavailableView(L("products.empty", lang),
                                   systemImage: "shippingbox")
        } else if inStockOnly, showingInventory {
            InventoryReportView()
                .environmentObject(lang)
                .environmentObject(session)
                .environment(\.managedObjectContext, viewContext)
        } else if inStockOnly {
            StockTable(products: filtered,
                       isAdmin: isAdmin,
                       onEdit: { editingProduct = $0 },
                       onArchive: archive)
                .searchable(text: $search, prompt: Text(L("products.search", lang)))
        } else {
            List {
                ForEach(filtered) { product in
                    HStack {
                        Button {
                            editingProduct = product
                        } label: {
                            row(for: product)
                        }
                        .buttonStyle(.plain)
                        if isAdmin {
                            DeleteRowButton(
                                confirmTitle: L("products.archive.confirm", lang),
                                message: L("products.archive.hint", lang),
                                actionLabel: L("products.archive.action", lang),
                                systemImage: "archivebox"
                            ) { archive(product) }
                        }
                    }
                }
            }
            .searchable(text: $search, prompt: Text(L("products.search", lang)))
        }
    }

    private var stockFilterBar: some View {
        HStack {
            Toggle(L("products.inStockOnly", lang), isOn: $showInStockOnly)
            Spacer()
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
    }

    private func archive(_ product: Product) {
        product.isArchived = true
        product.updatedAt = Date()
        try? viewContext.save()
    }

    private var isAdmin: Bool {
        session.currentUser(in: viewContext)?.isAdmin ?? false
    }

    /// The node decides which list this is — the stock table or the catalogue —
    /// and the checkbox only widens or narrows it, so the title keeps naming the
    /// node. It says so when the filter has been moved off that node's default,
    /// because "Lager" over all 1500 articles claims something untrue.
    private var navigationTitle: String {
        if let label = vendor?.displayLabel, !label.isEmpty {
            return label
        }
        if inStockOnly {
            if showingInventory { return L("inventory.title", lang) }
            return L(showInStockOnly ? "stock.title" : "stock.title.allArticles", lang)
        }
        return L(showInStockOnly ? "products.title.inStock" : "products.title", lang)
    }

    private var filtered: [Product] {
        ProductSearch.filter(Array(products), query: search)
    }

    @ViewBuilder
    private func row(for product: Product) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(product.designation?.isEmpty == false ? (product.designation ?? "") : (product.articleNumber ?? ""))
                    .font(.headline)
                HStack(spacing: 8) {
                    Text("\(L("product.articleNumber", lang)): \(dashed(product.articleNumber))")
                    Text("\(L("product.manufacturerArticleNumber", lang)): \(dashed(product.manufacturerArticleNumber))")
                    if let mfg = product.manufacturer, !mfg.isEmpty {
                        Text("· \(mfg)")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer()
            if product.salesPrice > 0 {
                Text(formatPrice(product.salesPrice))
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .contentShape(Rectangle())
    }

    /// Trimmed field value, or an en dash when empty.
    private func dashed(_ value: String?) -> String {
        let trimmed = (value ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "–" : trimmed
    }

    private func formatPrice(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.locale = lang.locale
        return formatter.string(from: NSNumber(value: value)) ?? String(format: "%.2f", value)
    }
}

#Preview {
    NavigationStack { ProductListView() }
        .environment(\.managedObjectContext, PersistenceController.preview.container.viewContext)
        .environmentObject(LanguageManager())
        .environmentObject(AppRouter())
}
