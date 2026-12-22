//
//  ScanProductDetailsSheet.swift
//  Checklists
//

import SwiftUI
import CoreData
import UniformTypeIdentifiers

/// Batch-enriches the catalog from package photos.
///
/// A package label is usually the fullest description of a product that exists
/// — fuller than any vendor document — so this reads a pile of photos at once,
/// matches each to a product, and offers the fields it found. Every field is a
/// separate choice shown beside the value the product holds today: filling a
/// blank is pre-selected, replacing an existing value is not.
struct ScanProductDetailsSheet: View {
    @Environment(\.managedObjectContext) private var viewContext
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var lang: LanguageManager

    @State private var pickerPresented = false
    @State private var isProcessing = false
    @State private var didProcess = false
    @State private var isDropTargeted = false
    @State private var rows: [Row] = []
    @State private var importError: String?
    @State private var pickingForRow: Row.ID?

    struct Row: Identifiable {
        let id = UUID()
        let fileName: String
        let imageData: Data
        /// Everything the label yielded, kept whole: `proposals` holds only the
        /// fields that differ from the currently matched product, so re-matching
        /// to a different one has to re-diff from this, not from them.
        let fields: LabelFields
        var matchedProductID: NSManagedObjectID?
        var proposals: [ProductFieldProposal]
    }

    var body: some View {
        NavigationStack {
            content
                .navigationTitle(L("products.scanDetails", lang))
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(L("common.cancel", lang)) { dismiss() }
                    }
                    if didProcess && !rows.isEmpty {
                        ToolbarItem(placement: .confirmationAction) {
                            Button(L("scanDetails.apply", lang)) { apply() }
                                .disabled(selectedCount == 0)
                        }
                    }
                }
                .fileImporter(isPresented: $pickerPresented,
                              allowedContentTypes: [.image],
                              allowsMultipleSelection: true) { result in
                    switch result {
                    case .success(let urls): process(urls)
                    case .failure(let error): importError = error.localizedDescription
                    }
                }
                .alert(L("import.error", lang),
                       isPresented: Binding(get: { importError != nil },
                                            set: { if !$0 { importError = nil } })) {
                    Button(L("common.done", lang), role: .cancel) { importError = nil }
                } message: {
                    Text(importError ?? "")
                }
                .overlay {
                    if isProcessing {
                        VStack(spacing: 12) {
                            ProgressView().controlSize(.large)
                            Text(L("scanDetails.processing", lang))
                                .font(.callout).foregroundStyle(.secondary)
                        }
                        .padding(24)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
                    }
                }
                .sheet(isPresented: Binding(get: { pickingForRow != nil },
                                            set: { if !$0 { pickingForRow = nil } })) {
                    productPicker
                }
        }
        .frame(minWidth: 620, minHeight: 560)
    }

    // MARK: - Phases

    @ViewBuilder
    private var content: some View {
        if !didProcess {
            pickPhase
        } else if rows.isEmpty {
            ContentUnavailableView {
                Label(L("scanDetails.nothingFound", lang), systemImage: "photo.badge.exclamationmark")
            }
        } else {
            reviewPhase
        }
    }

    private var pickPhase: some View {
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: "text.viewfinder")
                .font(.system(size: 56))
                .foregroundStyle(Color.accentColor)
                .scaleEffect(isDropTargeted ? 1.1 : 1)
                .animation(.easeInOut(duration: 0.15), value: isDropTargeted)
            Text(L("products.scanDetails", lang)).font(.headline)
            Text(L("scanDetails.dropHint", lang))
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button {
                pickerPresented = true
            } label: {
                Label(L("scanDetails.pickFiles", lang), systemImage: "photo.badge.plus")
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
        .background {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(isDropTargeted ? Color.accentColor : Color.secondary.opacity(0.25),
                              style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
                .padding(12)
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard !urls.isEmpty else { return false }
            process(urls)
            return true
        } isTargeted: { isDropTargeted = $0 }
    }

    private var reviewPhase: some View {
        Form {
            Section {
                Text(String(format: L("scanDetails.summary", lang), matchedCount, rows.count))
                    .font(.caption).foregroundStyle(.secondary)
                Button(L("scanDetails.pickFiles", lang)) { pickerPresented = true }
            }
            ForEach($rows) { $row in
                Section {
                    matchedProductHeader(row)
                    rowBody($row)
                } header: {
                    Text(row.fileName)
                }
            }
        }
        .formStyle(.grouped)
    }

    @ViewBuilder
    private func rowBody(_ row: Binding<Row>) -> some View {
        if row.wrappedValue.matchedProductID == nil {
            Button {
                pickingForRow = row.wrappedValue.id
            } label: {
                Label(L("scan.selectProduct", lang), systemImage: "shippingbox")
            }
        } else if row.wrappedValue.proposals.isEmpty {
            Text(L("scanDetails.noNewData", lang))
                .font(.caption).foregroundStyle(.secondary)
        } else {
            ForEach(row.proposals) { $proposal in
                ProductFieldProposalRow(proposal: $proposal)
            }
            Button(L("scan.changeProduct", lang)) { pickingForRow = row.wrappedValue.id }
                .font(.caption)
        }
    }

    private var productPicker: some View {
        NavigationStack {
            ProductPicker(vendor: nil, selection: Binding(
                get: { nil },
                set: { picked in
                    if let picked { assign(picked) }
                    pickingForRow = nil
                }))
            .navigationTitle(L("scan.selectProduct", lang))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("common.cancel", lang)) { pickingForRow = nil }
                }
            }
        }
        .frame(minWidth: 460, minHeight: 420)
    }

    // MARK: - Helpers

    private var matchedCount: Int { rows.filter { $0.matchedProductID != nil }.count }

    private var selectedCount: Int {
        rows.reduce(0) { $0 + $1.proposals.filter(\.isSelected).count }
    }

    /// The catalog product this photo was matched to. Shown in full - name and
    /// both article numbers - because the numbers printed on a label are the
    /// *manufacturer's*, so it is otherwise impossible to tell whether the row
    /// is showing a real catalog hit or something read off the packaging.
    @ViewBuilder
    private func matchedProductHeader(_ row: Row) -> some View {
        if let id = row.matchedProductID,
           let product = try? viewContext.existingObject(with: id) as? Product {
            VStack(alignment: .leading, spacing: 2) {
                Text(product.designation ?? "—")
                    .font(.callout.weight(.semibold))
                LabeledContent(L("product.articleNumber", lang)) {
                    Text(displayed(product.articleNumber))
                }
                LabeledContent(L("product.warehouseArticleNumber", lang)) {
                    Text(displayed(product.warehouseArticleNumber))
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        } else {
            Text(L("scan.noMatch", lang))
                .font(.caption)
                .foregroundStyle(.orange)
        }
    }

    private func displayed(_ value: String?) -> String {
        let trimmed = (value ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "—" : trimmed
    }

    private func assign(_ product: Product) {
        guard let rowID = pickingForRow,
              let index = rows.firstIndex(where: { $0.id == rowID }) else { return }
        rows[index].matchedProductID = product.objectID
        rows[index].proposals = ProductDetailProposals.make(from: rows[index].fields,
                                                            for: product)
    }

    private func process(_ urls: [URL]) {
        isProcessing = true
        Task {
            var parsed: [(name: String, data: Data,
                          texts: [ImageTextRecognizer.RecognizedText])] = []
            for url in urls {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                guard let data = try? Data(contentsOf: url) else { continue }
                let texts = await Task.detached { () -> [ImageTextRecognizer.RecognizedText] in
                    guard let cg = ImageTextRecognizer.cgImage(from: data) else { return [] }
                    return await ImageTextRecognizer.recognize(in: cg)
                }.value
                guard !texts.isEmpty else { continue }
                parsed.append((url.lastPathComponent, data, texts))
            }
            await MainActor.run {
                buildRows(parsed)
                isProcessing = false
                didProcess = true
            }
        }
    }

    private func buildRows(_ parsed: [(name: String, data: Data,
                                       texts: [ImageTextRecognizer.RecognizedText])]) {
        rows = parsed.map { item in
            let text = ImageTextRecognizer.linesInReadingOrder(item.texts).joined(separator: "\n")
            let fields = LabelFieldParser.parse(text, texts: item.texts)
            // A PLU read off the shop's own label identifies the article
            // outright; without one the match falls back to the prose.
            let product = ProductScanMatcher.bestMatch(for: text,
                                                       plu: fields.plu,
                                                       in: viewContext)?.product
            return Row(fileName: item.name,
                       imageData: item.data,
                       fields: fields,
                       matchedProductID: product?.objectID,
                       proposals: ProductDetailProposals.make(from: fields, for: product))
        }
    }

    private func apply() {
        for row in rows {
            guard let id = row.matchedProductID,
                  let product = try? viewContext.existingObject(with: id) as? Product else { continue }
            ProductDetailProposals.apply(row.proposals, to: product)
        }
        try? viewContext.save()
        dismiss()
    }
}
