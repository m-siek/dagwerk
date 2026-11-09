//
//  ImportIngredientsSheet.swift
//  Checklists
//

import SwiftUI
import CoreData
import PDFKit
import UniformTypeIdentifiers

/// Batch import of a vendor's product specification sheets (one PDF per product).
/// The user picks many files at once; each is parsed by the vendor's
/// `VendorIngredientImporter` and matched to a catalog product by vendor article
/// number. A review list shows what will be written (ingredients / allergens /
/// origin); matched rows are ticked by default, unmatched ones are flagged. On
/// confirm the parsed fields are written onto the matched products.
struct ImportIngredientsSheet: View {
    @Environment(\.managedObjectContext) private var viewContext
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var lang: LanguageManager

    let vendor: Vendor

    @State private var pickerPresented = false
    @State private var isProcessing = false
    @State private var didProcess = false
    @State private var isDropTargeted = false
    @State private var rows: [Row] = []
    @State private var includes: [UUID: Bool] = [:]
    @State private var importError: String?

    private struct Row: Identifiable {
        let id = UUID()
        let fileName: String
        let spec: ParsedIngredientSpec?
        var matchedProductID: NSManagedObjectID?
        var matchedArticle: String?
    }

    var body: some View {
        NavigationStack {
            content
                .navigationTitle(String(format: L("ingredients.import.title", lang),
                                        vendor.displayLabel))
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(L("common.cancel", lang)) { dismiss() }
                    }
                    if didProcess && !rows.isEmpty {
                        ToolbarItem(placement: .confirmationAction) {
                            Button(L("ingredients.import.apply", lang)) { apply() }
                                .disabled(!canApply)
                        }
                    }
                }
                .fileImporter(isPresented: $pickerPresented,
                              allowedContentTypes: [.pdf],
                              allowsMultipleSelection: true) { result in
                    handlePicked(result)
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
                            Text(L("ingredients.import.processing", lang))
                                .font(.callout).foregroundStyle(.secondary)
                        }
                        .padding(24)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
                    }
                }
        }
        .frame(minWidth: 560, minHeight: 540)
    }

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        if !didProcess {
            pickPhase
        } else if rows.isEmpty {
            ContentUnavailableView {
                Label(L("ingredients.import.noText", lang), systemImage: "doc.questionmark")
            }
        } else {
            reviewPhase
        }
    }

    @ViewBuilder
    private var pickPhase: some View {
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: "doc.badge.arrow.up.fill")
                .font(.system(size: 56))
                .foregroundStyle(Color.accentColor)
                .scaleEffect(isDropTargeted ? 1.1 : 1)
                .animation(.easeInOut(duration: 0.15), value: isDropTargeted)
            Text(L("ingredients.import.title.short", lang))
                .font(.headline)
            Text(L("ingredients.import.dropHint", lang))
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button {
                pickerPresented = true
            } label: {
                Label(L("ingredients.import.pickFiles", lang), systemImage: "doc.badge.plus")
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
            let pdfs = urls.filter { $0.pathExtension.lowercased() == "pdf" }
            guard !pdfs.isEmpty else { return false }
            processURLs(pdfs)
            return true
        } isTargeted: { hovering in
            isDropTargeted = hovering
        }
    }

    @ViewBuilder
    private var reviewPhase: some View {
        Form {
            Section {
                Text(String(format: L("ingredients.import.summary", lang),
                            matchedCount, rows.count))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button(L("ingredients.import.pickFiles", lang)) {
                    pickerPresented = true
                }
            }
            Section {
                ForEach(rows) { row in
                    IngredientRowView(
                        row: rowDisplay(row),
                        included: bindingForIncluded(row.id))
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - Row display

    private func rowDisplay(_ row: Row) -> IngredientImportRowDisplay {
        let product = row.matchedProductID.flatMap {
            try? viewContext.existingObject(with: $0) as? Product
        }
        let hadData = !((product?.ingredients ?? "").isEmpty)
            || !((product?.allergens ?? "").isEmpty)
        let hasContent = !(row.spec?.ingredients.isEmpty ?? true)
            || !(row.spec?.allergens.isEmpty ?? true)
        return IngredientImportRowDisplay(
            title: product?.designation ?? row.fileName,
            subtitle: product.map { ($0.articleNumber ?? "") }
                ?? String(format: L("ingredients.import.unmatched", lang),
                          row.matchedArticle ?? row.spec?.articleCandidates.first ?? "–"),
            matched: row.matchedProductID != nil,
            ingredients: row.spec?.ingredients ?? "",
            allergens: row.spec?.allergens ?? "",
            origin: row.spec?.originCountry ?? "",
            willOverwrite: row.matchedProductID != nil && hadData,
            hasContent: hasContent)
    }

    // MARK: - Helpers

    private var matchedCount: Int { rows.filter { $0.matchedProductID != nil }.count }

    private var canApply: Bool {
        rows.contains { includes[$0.id] ?? defaultIncluded($0) }
    }

    private func defaultIncluded(_ row: Row) -> Bool {
        guard row.matchedProductID != nil, let spec = row.spec else { return false }
        return !spec.ingredients.isEmpty || !spec.allergens.isEmpty
    }

    private func bindingForIncluded(_ id: UUID) -> Binding<Bool> {
        Binding(
            get: {
                guard let row = rows.first(where: { $0.id == id }) else { return false }
                return includes[id] ?? defaultIncluded(row)
            },
            set: { includes[id] = $0 })
    }

    // MARK: - File handling

    private func handlePicked(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls): processURLs(urls)
        case .failure(let error): importError = error.localizedDescription
        }
    }

    private func processURLs(_ urls: [URL]) {
        isProcessing = true
        Task {
            var parsed: [(fileName: String, text: String)] = []
            for url in urls where url.pathExtension.lowercased() == "pdf" {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                let text = PDFDocument(url: url)?.string ?? ""
                parsed.append((url.lastPathComponent, text))
            }
            await MainActor.run {
                buildRows(parsed)
                isProcessing = false
                didProcess = true
            }
        }
    }

    private func buildRows(_ parsed: [(fileName: String, text: String)]) {
        let importer = VendorIngredientImporterRegistry.importer(for: vendor)
        let catalog = PDFOrderExtractor.catalogIndex(for: vendor)
        includes = [:]
        rows = parsed.map { item in
            let spec = importer?.parse(text: item.text, fileName: item.fileName)
            var matchedID: NSManagedObjectID?
            var matchedArticle: String?
            for candidate in spec?.articleCandidates ?? [] {
                let hit = PDFOrderExtractor.match(articleNumber: candidate, in: catalog)
                if let id = hit.id { matchedID = id; matchedArticle = candidate; break }
            }
            return Row(fileName: item.fileName, spec: spec,
                       matchedProductID: matchedID, matchedArticle: matchedArticle)
        }
    }

    // MARK: - Persist

    private func apply() {
        var count = 0
        for row in rows {
            guard includes[row.id] ?? defaultIncluded(row),
                  let id = row.matchedProductID,
                  let product = try? viewContext.existingObject(with: id) as? Product,
                  let spec = row.spec else { continue }
            if !spec.ingredients.isEmpty { product.ingredients = spec.ingredients }
            if !spec.allergens.isEmpty { product.allergens = spec.allergens }
            if !spec.originCountry.isEmpty { product.originCountry = spec.originCountry }
            product.updatedAt = Date()
            count += 1
        }
        guard count > 0 else {
            importError = L("ingredients.import.nothingSelected", lang)
            return
        }
        do {
            try viewContext.save()
            dismiss()
        } catch {
            viewContext.rollback()
            importError = error.localizedDescription
        }
    }
}

// MARK: - Row

private struct IngredientImportRowDisplay {
    var title: String
    var subtitle: String
    var matched: Bool
    var ingredients: String
    var allergens: String
    var origin: String
    var willOverwrite: Bool
    var hasContent: Bool
}

private struct IngredientRowView: View {
    @EnvironmentObject private var lang: LanguageManager
    let row: IngredientImportRowDisplay
    @Binding var included: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 12) {
                Toggle("", isOn: $included)
                    .labelsHidden()
                    .disabled(!row.matched || !row.hasContent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.title)
                        .font(.callout.bold())
                        .foregroundStyle(row.matched ? .primary : .secondary)
                    HStack(spacing: 6) {
                        if !row.matched {
                            Image(systemName: "questionmark.circle")
                                .font(.caption)
                                .foregroundStyle(.orange)
                        }
                        Text(row.subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
            }

            if row.hasContent {
                if !row.ingredients.isEmpty {
                    field(L("product.ingredients", lang), row.ingredients)
                }
                if !row.allergens.isEmpty {
                    field(L("product.allergens", lang), row.allergens)
                }
                if !row.origin.isEmpty {
                    field(L("product.originCountry", lang), row.origin)
                }
            }
            if row.willOverwrite {
                Label(L("ingredients.import.willOverwrite", lang),
                      systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .padding(.leading, 32)
            }
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private func field(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label)
                .font(.caption2.bold())
                .foregroundStyle(.secondary)
            Text(value)
                .font(.caption)
                .foregroundStyle(.primary)
                .textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, 32)
    }
}
