//
//  TemplateLabelsPrintSheet.swift
//  Checklists
//

import SwiftUI
import CoreData

/// Batch label printing: choose a template (unless one is pre-selected), pick
/// the products, then render the template across them tiled on A4 and preview
/// with Print / Share / Save. Reached from the Labels list (template fixed) and
/// the Products list (template chosen here).
struct TemplateLabelsPrintSheet: View {
    @Environment(\.managedObjectContext) private var viewContext
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var lang: LanguageManager

    private let templateFixed: Bool

    @FetchRequest private var templates: FetchedResults<LabelTemplate>
    @FetchRequest private var products: FetchedResults<Product>

    @State private var selectedTemplateID: NSManagedObjectID?
    @State private var selectedProductIDs: Set<NSManagedObjectID> = []
    @State private var search = ""
    @State private var generated: Generated?

    private struct Generated: Identifiable {
        let id = UUID()
        let data: Data
        let name: String
    }

    init(initialTemplate: LabelTemplate?) {
        self.templateFixed = initialTemplate != nil
        _selectedTemplateID = State(initialValue: initialTemplate?.objectID)
        _templates = FetchRequest(
            sortDescriptors: [
                NSSortDescriptor(keyPath: \LabelTemplate.isArchived, ascending: true),
                NSSortDescriptor(keyPath: \LabelTemplate.createdAt, ascending: false)
            ],
            predicate: NSPredicate(format: "isArchived == NO"))
        _products = FetchRequest(
            sortDescriptors: [
                NSSortDescriptor(keyPath: \Product.designation, ascending: true),
                NSSortDescriptor(keyPath: \Product.articleNumber, ascending: true)
            ],
            predicate: NSPredicate(format: "isArchived == NO"))
    }

    private var selectedTemplate: LabelTemplate? {
        guard let id = selectedTemplateID else { return nil }
        return templates.first { $0.objectID == id }
    }

    var body: some View {
        NavigationStack {
            content
                .navigationTitle(L("labelsPrint.title", lang))
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(L("common.cancel", lang)) { dismiss() }
                    }
                    if selectedTemplate != nil {
                        ToolbarItem(placement: .confirmationAction) {
                            Button(String(format: L("labelsPrint.preview", lang), selectedProductIDs.count)) {
                                generate()
                            }
                            .disabled(selectedProductIDs.isEmpty)
                        }
                    }
                }
        }
        .frame(minWidth: 480, minHeight: 560)
        .sheet(item: $generated) { g in
            LabelPDFPreviewSheet(title: L("labelsPrint.title", lang),
                                 pdfData: g.data,
                                 jobName: g.name)
                .environmentObject(lang)
        }
    }

    @ViewBuilder
    private var content: some View {
        if selectedTemplate == nil {
            templatePicker
        } else {
            productSelect
        }
    }

    // MARK: - Template pick

    @ViewBuilder
    private var templatePicker: some View {
        if templates.isEmpty {
            ContentUnavailableView(L("labelsPrint.noTemplates", lang), systemImage: "tag")
        } else {
            List {
                Section(L("labelsPrint.pickTemplate", lang)) {
                    ForEach(templates) { template in
                        Button { selectedTemplateID = template.objectID } label: {
                            templateRow(template)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func templateRow(_ template: LabelTemplate) -> some View {
        let count = (template.elements as? Set<LabelElement>)?.count ?? 0
        return HStack {
            Image(systemName: "tag").foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(template.name?.isEmpty == false ? (template.name ?? "") : L("labels.new", lang))
                    .font(.headline)
                Text(String(format: L("labels.summary", lang), template.widthMM, template.heightMM, count))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
        }
        .contentShape(Rectangle())
    }

    // MARK: - Product multi-select

    private var productSelect: some View {
        productList
            .safeAreaInset(edge: .top, spacing: 0) { topBar }
    }

    @ViewBuilder
    private var productList: some View {
        if products.isEmpty {
            ContentUnavailableView(L("products.empty", lang), systemImage: "shippingbox")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List {
                ForEach(filteredProducts) { product in
                    Button { toggle(product) } label: {
                        HStack(spacing: 10) {
                            let on = selectedProductIDs.contains(product.objectID)
                            Image(systemName: on ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(on ? Color.accentColor : .secondary)
                            ProductSummaryRow(product: product)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var topBar: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Label(selectedTemplate?.name?.isEmpty == false ? (selectedTemplate?.name ?? "") : L("labels.new", lang),
                      systemImage: "tag")
                    .font(.callout).lineLimit(1)
                Spacer()
                if !templateFixed {
                    Button(L("labelsPrint.changeTemplate", lang)) {
                        selectedTemplateID = nil
                        search = ""
                    }
                    .font(.callout)
                }
                Button(allFilteredSelected ? L("labelsPrint.selectNone", lang) : L("labelsPrint.selectAll", lang)) {
                    toggleSelectAllFiltered()
                }
                .font(.callout)
            }
            searchField
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.bar)
    }

    private var searchField: some View {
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
    }

    private var filteredProducts: [Product] {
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

    private var allFilteredSelected: Bool {
        let ids = filteredProducts.map(\.objectID)
        return !ids.isEmpty && ids.allSatisfy { selectedProductIDs.contains($0) }
    }

    private func toggle(_ product: Product) {
        if selectedProductIDs.contains(product.objectID) {
            selectedProductIDs.remove(product.objectID)
        } else {
            selectedProductIDs.insert(product.objectID)
        }
    }

    private func toggleSelectAllFiltered() {
        let ids = filteredProducts.map(\.objectID)
        if allFilteredSelected {
            ids.forEach { selectedProductIDs.remove($0) }
        } else {
            selectedProductIDs.formUnion(ids)
        }
    }

    // MARK: - Render

    private func generate() {
        guard let template = selectedTemplate else { return }
        let elements = ((template.elements as? Set<LabelElement>) ?? [])
            .sorted { $0.order < $1.order }
            .map { DraftLabelElement(source: $0) }
        // Keep the catalogue (designation) order, not selection order.
        let chosen = products.filter { selectedProductIDs.contains($0.objectID) }
        guard let data = LabelSheetPDFRenderer.render(elements: elements,
                                                      widthMM: template.widthMM,
                                                      heightMM: template.heightMM,
                                                      products: Array(chosen)) else { return }
        let name = template.name?.isEmpty == false ? (template.name ?? "") : L("labels.new", lang)
        generated = Generated(data: data, name: name)
    }
}
