//
//  ImportProductsFromPDFSheet.swift
//  Checklists
//

import SwiftUI
import CoreData
import UniformTypeIdentifiers

/// Two-phase sheet that imports products from a vendor's price-list PDF.
/// Mirrors the order PDF import flow but persists `Product` records under
/// the calling vendor (upsert by article number).
struct ImportProductsFromPDFSheet: View {
    @Environment(\.managedObjectContext) private var viewContext
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var lang: LanguageManager

    let vendor: Vendor

    @State private var pickerPresented: Bool = false
    @State private var pickedFileName: String?
    @State private var rows: [PDFProductExtractor.CandidateRow] = []
    @State private var didExtract: Bool = false
    @State private var includes: [UUID: Bool] = [:]
    @State private var importError: String?
    @State private var isProcessing: Bool = false
    @State private var isDropTargeted: Bool = false

    var body: some View {
        NavigationStack {
            content
                .navigationTitle(String(format: L("vendors.products.import.pdf.title", lang),
                                        vendor.displayLabel))
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(L("common.cancel", lang)) { dismiss() }
                    }
                    if didExtract && !rows.isEmpty {
                        ToolbarItem(placement: .confirmationAction) {
                            Button(L("products.import.pdf.confirm", lang)) { performImport() }
                                .disabled(!canImport)
                                .help(L("products.import.pdf.confirm", lang))
                        }
                    }
                }
                .fileImporter(isPresented: $pickerPresented,
                              allowedContentTypes: [.pdf]) { result in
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
                            Text(L("orders.import.pdf.processing", lang))
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                        .padding(24)
                        .background(.ultraThinMaterial,
                                    in: RoundedRectangle(cornerRadius: 14))
                    }
                }
        }
        .frame(minWidth: 720, minHeight: 540)
    }

    @ViewBuilder
    private var content: some View {
        if !didExtract {
            pickPhase
        } else if rows.isEmpty {
            ContentUnavailableView {
                Label(L("products.import.pdf.unreadable", lang),
                      systemImage: "doc.questionmark")
            } actions: {
                Button(L("orders.import.pdf.replaceFile", lang)) {
                    didExtract = false
                    pickedFileName = nil
                    pickerPresented = true
                }
                .help(L("orders.import.pdf.replaceFile", lang))
            }
        } else {
            reviewPhase
        }
    }

    // MARK: - Pick phase (drop zone + file picker)

    @ViewBuilder
    private var pickPhase: some View {
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: "doc.badge.arrow.up.fill")
                .font(.system(size: 56))
                .foregroundStyle(Color.accentColor)
                .scaleEffect(isDropTargeted ? 1.1 : 1)
                .animation(.easeInOut(duration: 0.15), value: isDropTargeted)
            Text(L("vendors.products.import.pdf", lang))
                .font(.headline)
            Text(L("orders.import.pdf.dropHint", lang))
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button {
                pickerPresented = true
            } label: {
                Label(L("orders.import.pdf.pickFile", lang),
                      systemImage: "doc.badge.plus")
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .help(L("orders.import.pdf.pickFile", lang))
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
        .padding(.horizontal, 24)
        .padding(.vertical, 24)
        .background {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(
                    isDropTargeted ? Color.accentColor : Color.secondary.opacity(0.25),
                    style: StrokeStyle(lineWidth: 2, dash: [8, 6])
                )
                .background(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(isDropTargeted ? Color.accentColor.opacity(0.08) : Color.clear)
                )
                .padding(12)
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first(where: {
                $0.pathExtension.lowercased() == "pdf"
            }) else { return false }
            processURL(url)
            return true
        } isTargeted: { hovering in
            isDropTargeted = hovering
        }
    }

    // MARK: - Review phase

    @ViewBuilder
    private var reviewPhase: some View {
        Form {
            Section {
                if let pickedFileName {
                    LabeledContent("PDF") {
                        Text(pickedFileName)
                            .foregroundStyle(.secondary)
                    }
                }
                Text(String(format: L("vendors.products.import.pdf.summary", lang),
                            rows.count))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button(L("orders.import.pdf.replaceFile", lang)) {
                    didExtract = false
                    pickedFileName = nil
                    rows = []
                    includes = [:]
                    pickerPresented = true
                }
                .help(L("orders.import.pdf.replaceFile", lang))
            }

            ForEach(Array(rows.enumerated()), id: \.element.id) { index, _ in
                Section {
                    ImportProductRow(
                        row: bindingForRow(at: index),
                        included: bindingForIncluded(at: index),
                        isUpdate: rows[index].existingProductID != nil
                    )
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - Bindings

    private var canImport: Bool {
        rows.contains { row in
            (includes[row.id] ?? true)
                && !row.articleNumber.trimmingCharacters(in: .whitespaces).isEmpty
        }
    }

    private func bindingForIncluded(at index: Int) -> Binding<Bool> {
        Binding(
            get: { includes[rows[index].id] ?? true },
            set: { newValue in includes[rows[index].id] = newValue }
        )
    }

    private func bindingForRow(at index: Int) -> Binding<PDFProductExtractor.CandidateRow> {
        Binding(
            get: { rows[index] },
            set: { newValue in rows[index] = newValue }
        )
    }

    // MARK: - File handling

    private func handlePicked(_ result: Result<URL, Error>) {
        do {
            processURL(try result.get())
        } catch {
            importError = error.localizedDescription
            isProcessing = false
        }
    }

    private func processURL(_ url: URL) {
        pickedFileName = url.lastPathComponent
        isProcessing = true
        Task {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let extracted = await PDFProductExtractor.extract(
                url,
                vendor: vendor,
                in: viewContext
            )
            await MainActor.run {
                self.rows = extracted ?? []
                self.includes = [:]
                self.didExtract = true
                self.isProcessing = false
            }
        }
    }

    // MARK: - Persist

    private func performImport() {
        let now = Date()
        var inserted = 0
        var updated = 0
        for row in rows {
            let isOn = includes[row.id] ?? true
            guard isOn else { continue }
            let articleKey = row.articleNumber.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !articleKey.isEmpty else { continue }

            let product: Product
            if let existingID = row.existingProductID,
               let live = try? viewContext.existingObject(with: existingID) as? Product {
                product = live
                updated += 1
            } else {
                product = Product(context: viewContext)
                product.id = UUID()
                product.createdAt = now
                inserted += 1
            }
            product.articleNumber = articleKey
            product.designation = row.designation.trimmingCharacters(in: .whitespacesAndNewlines)
            if !row.ean.trimmingCharacters(in: .whitespaces).isEmpty {
                product.ean = row.ean.trimmingCharacters(in: .whitespaces)
            }
            if !row.measure.isEmpty {
                product.measure = row.measure
            }
            if !row.unit.isEmpty {
                product.unit = row.unit
            }
            if row.purchasePrice > 0 {
                product.purchasePrice = row.purchasePrice
            }
            if !row.carton.isEmpty {
                product.carton = row.carton
            }
            if !row.productGroup.isEmpty {
                product.productGroup = row.productGroup
            }
            product.vendor = vendor
            product.manufacturer = vendor.displayLabel
            product.updatedAt = now
        }
        do {
            try viewContext.save()
            _ = inserted
            _ = updated
            dismiss()
        } catch {
            viewContext.rollback()
            importError = error.localizedDescription
        }
    }
}

// MARK: - Row

private struct ImportProductRow: View {
    @EnvironmentObject private var lang: LanguageManager
    @Binding var row: PDFProductExtractor.CandidateRow
    @Binding var included: Bool
    let isUpdate: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top) {
                Toggle("", isOn: $included)
                    .labelsHidden()
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(row.articleNumber.isEmpty ? "—" : row.articleNumber)
                            .font(.body.bold())
                            .monospacedDigit()
                        Spacer(minLength: 8)
                        Text(isUpdate
                             ? L("products.import.pdf.willUpdate", lang)
                             : L("products.import.pdf.willInsert", lang))
                            .font(.caption2.bold())
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(
                                (isUpdate ? Color.orange : Color.green)
                                    .opacity(0.15),
                                in: Capsule())
                            .foregroundStyle(isUpdate ? .orange : .green)
                    }
                    if !row.productGroup.isEmpty {
                        Text(row.productGroup)
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                }
            }

            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
                GridRow {
                    fieldLabel(L("product.articleNumber", lang))
                    TextField(L("product.articleNumber", lang), text: $row.articleNumber)
                }
                GridRow {
                    fieldLabel(L("product.designation", lang))
                    TextField(L("product.designation", lang),
                              text: $row.designation, axis: .vertical)
                        .lineLimit(1...4)
                }
                GridRow {
                    fieldLabel(L("product.ean", lang))
                    TextField(L("product.ean", lang), text: $row.ean)
                }
                GridRow {
                    fieldLabel(L("product.measure", lang))
                    HStack {
                        TextField(L("product.measure", lang), text: $row.measure)
                            .frame(maxWidth: 120)
                        TextField(L("product.unit", lang), text: $row.unit)
                            .frame(maxWidth: 80)
                    }
                }
                GridRow {
                    fieldLabel(L("product.purchasePrice", lang))
                    TextField(L("product.purchasePrice", lang),
                              value: $row.purchasePrice,
                              format: .number.precision(.fractionLength(0...4)))
                        .frame(maxWidth: 120)
                        #if os(iOS)
                        .keyboardType(.decimalPad)
                        #endif
                }
                GridRow {
                    fieldLabel(L("product.carton", lang))
                    TextField(L("product.carton", lang), text: $row.carton)
                        .frame(maxWidth: 160)
                }
                GridRow {
                    fieldLabel(L("product.productGroup", lang))
                    TextField(L("product.productGroup", lang),
                              text: $row.productGroup)
                }
            }
            .padding(.leading, 32)
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private func fieldLabel(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .gridColumnAlignment(.trailing)
            .frame(width: 130, alignment: .trailing)
    }
}
