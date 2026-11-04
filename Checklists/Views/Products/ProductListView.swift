//
//  ProductListView.swift
//  Checklists
//

import SwiftUI
import CoreData
import UniformTypeIdentifiers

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
    #if os(iOS)
    @State private var showingScanCamera = false
    #endif
    @State private var showingScanImporter = false
    @State private var pendingScan: PendingProductScan?
    @State private var scanProcessing = false
    @State private var search: String = ""

    init(vendor: Vendor? = nil, inStockOnly: Bool = false) {
        self.vendor = vendor
        self.inStockOnly = inStockOnly

        var preds: [NSPredicate] = [NSPredicate(format: "isArchived == NO")]
        if let vendor { preds.append(NSPredicate(format: "vendor == %@", vendor)) }
        if inStockOnly { preds.append(NSPredicate(format: "orderLines.@count > 0")) }
        let predicate: NSPredicate? = preds.count == 1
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
        Group {
            if products.isEmpty {
                ContentUnavailableView(L("products.empty", lang),
                                       systemImage: "shippingbox")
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
        .navigationTitle(navigationTitle)
        .toolbar {
            if !inStockOnly {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        showingNew = true
                    } label: {
                        Label(L("products.new", lang), systemImage: "plus")
                    }
                    .help(L("products.new", lang))
                }
                ToolbarItem(placement: .secondaryAction) {
                    Button {
                        showingPrintLabels = true
                    } label: {
                        Label(L("labelsPrint.title", lang), systemImage: "printer")
                    }
                    .help(L("labelsPrint.title", lang))
                }
                ToolbarItem(placement: .secondaryAction) {
                    Button {
                        startScan()
                    } label: {
                        Label(L("scan.product.title", lang), systemImage: "camera.viewfinder")
                    }
                    .help(L("scan.product.help", lang))
                }
                if vendor == nil {
                    ToolbarItem(placement: .secondaryAction) {
                        Button {
                            showingImport = true
                        } label: {
                            Label(L("products.import", lang), systemImage: "square.and.arrow.down")
                        }
                        .help(L("products.import", lang))
                    }
                } else if let vendor {
                    ToolbarItem(placement: .secondaryAction) {
                        Button {
                            showingCreateOrder = true
                        } label: {
                            Label(L("orders.create", lang), systemImage: "cart.badge.plus")
                        }
                        .disabled(!vendor.isActive)
                        .help(L("orders.create", lang))
                    }
                    ToolbarItem(placement: .secondaryAction) {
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
        .sheet(isPresented: $showingNew) {
            NavigationStack {
                ProductEditorView(mode: .create, initialVendor: vendor)
            }
        }
        .sheet(item: $editingProduct) { product in
            NavigationStack { ProductEditorView(mode: .edit(product)) }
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
        #if os(iOS)
        .fullScreenCover(isPresented: $showingScanCamera) {
            PackageCameraPicker(
                onImage: { data in showingScanCamera = false; process(data) },
                onCancel: { showingScanCamera = false })
                .ignoresSafeArea()
        }
        #endif
        .fileImporter(isPresented: $showingScanImporter,
                      allowedContentTypes: [.image]) { result in
            if case .success(let url) = result { importScanImage(url) }
        }
        .sheet(item: $pendingScan) { pending in
            ProductScanReviewSheet(scan: pending)
                .environmentObject(lang)
                .environment(\.managedObjectContext, viewContext)
        }
        .overlay {
            if scanProcessing {
                ZStack {
                    Color.black.opacity(0.2).ignoresSafeArea()
                    ProgressView(L("scan.processing", lang))
                        .padding(20)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                }
            }
        }
    }

    // MARK: - Label scanning

    private func startScan() {
        #if os(iOS)
        showingScanCamera = true
        #else
        showingScanImporter = true
        #endif
    }

    private func importScanImage(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else { return }
        process(data)
    }

    /// OCR off the main thread, then parse + match on the main context and hand a
    /// `PendingProductScan` to the review sheet.
    private func process(_ data: Data) {
        scanProcessing = true
        Task {
            let text = await Task.detached { () -> String in
                guard let cgImage = ImageTextRecognizer.cgImage(from: data) else { return "" }
                return await ImageTextRecognizer.recognizeText(in: cgImage)
            }.value
            let fields = LabelFieldParser.parse(text)
            let match = ProductScanMatcher.bestMatch(for: text, in: viewContext)
            scanProcessing = false
            pendingScan = PendingProductScan(imageData: data,
                                             fullText: text,
                                             fields: fields,
                                             matchedProductID: match?.product.objectID)
        }
    }

    private func archive(_ product: Product) {
        product.isArchived = true
        product.updatedAt = Date()
        try? viewContext.save()
    }

    private var isAdmin: Bool {
        session.currentUser(in: viewContext)?.isAdmin ?? false
    }

    private var navigationTitle: String {
        if let label = vendor?.displayLabel, !label.isEmpty {
            return label
        }
        return inStockOnly ? L("stock.title", lang) : L("products.title", lang)
    }

    private var filtered: [Product] {
        let trimmed = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return Array(products) }
        let opts: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        return products.filter { p in
            (p.articleNumber ?? "").range(of: trimmed, options: opts) != nil
                || (p.designation ?? "").range(of: trimmed, options: opts) != nil
                || (p.ean ?? "").range(of: trimmed, options: opts) != nil
                || (p.manufacturer ?? "").range(of: trimmed, options: opts) != nil
        }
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
