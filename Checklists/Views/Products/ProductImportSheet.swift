//
//  ProductImportSheet.swift
//  Checklists
//

import SwiftUI
import CoreData
import UniformTypeIdentifiers

struct ProductImportSheet: View {
    @Environment(\.managedObjectContext) private var viewContext
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var lang: LanguageManager

    @State private var vendorsCSV: String?
    @State private var vendorsRowCount: Int = 0
    @State private var productsCSV: String?
    @State private var productsRowCount: Int = 0

    @State private var pickerTarget: Target?
    @State private var pickerPresented: Bool = false

    @State private var importing = false
    @State private var vendorResult: ProductImporter.VendorResult?
    @State private var productResult: ProductImporter.ProductResult?
    @State private var importError: String?

    private enum Target { case vendors, products }

    var body: some View {
        NavigationStack {
            Form {
                Section(L("import.step.vendors", lang)) {
                    Button {
                        pickerTarget = .vendors
                        pickerPresented = true
                    } label: {
                        Label(vendorsCSV == nil
                              ? L("import.pickVendorsCSV", lang)
                              : L("import.replace", lang),
                              systemImage: "doc.badge.plus")
                    }
                    .help(vendorsCSV == nil
                          ? L("import.pickVendorsCSV", lang)
                          : L("import.replace", lang))
                    if vendorsCSV != nil {
                        Text(String(format: L("import.parsedRows", lang), vendorsRowCount))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Section(L("import.step.products", lang)) {
                    Button {
                        pickerTarget = .products
                        pickerPresented = true
                    } label: {
                        Label(productsCSV == nil
                              ? L("import.pickProductsCSV", lang)
                              : L("import.replace", lang),
                              systemImage: "doc.badge.plus")
                    }
                    .disabled(vendorsCSV == nil)
                    .help(productsCSV == nil
                          ? L("import.pickProductsCSV", lang)
                          : L("import.replace", lang))
                    if productsCSV != nil {
                        Text(String(format: L("import.parsedRows", lang), productsRowCount))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                if let productResult {
                    Section(L("import.step.confirm", lang)) {
                        if let vendorResult {
                            Text(String(format: L("import.summary.vendorsInserted", lang), vendorResult.inserted))
                                .font(.caption)
                            Text(String(format: L("import.summary.vendorsUpdated", lang), vendorResult.updated))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Text(String(format: L("import.summary.inserted", lang), productResult.inserted))
                            .font(.caption)
                        Text(String(format: L("import.summary.updated", lang), productResult.updated))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        if productResult.skipped > 0 {
                            Text(String(format: L("import.summary.skipped", lang), productResult.skipped))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        if !productResult.unknownVendors.isEmpty {
                            let joined = productResult.unknownVendors.sorted().joined(separator: ", ")
                            Text(String(format: L("import.summary.unknownVendors", lang), joined))
                                .font(.caption)
                                .foregroundStyle(.orange)
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(L("import.title", lang))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("common.cancel", lang)) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if productResult != nil {
                        Button(L("common.done", lang)) { dismiss() }
                    } else {
                        Button(L("import.run", lang)) { runImport() }
                            .disabled(importing || vendorsCSV == nil || productsCSV == nil)
                    }
                }
            }
            .fileImporter(isPresented: $pickerPresented,
                          allowedContentTypes: csvContentTypes()) { res in
                if let target = pickerTarget {
                    handlePicked(res, target: target)
                }
                pickerTarget = nil
            }
            .alert(L("import.error", lang),
                   isPresented: Binding(get: { importError != nil },
                                        set: { if !$0 { importError = nil } })) {
                Button(L("common.done", lang), role: .cancel) { importError = nil }
            } message: {
                Text(importError ?? "")
            }
            .overlay {
                if importing {
                    ProgressView()
                        .controlSize(.large)
                        .padding()
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
                }
            }
        }
    }

    private func csvContentTypes() -> [UTType] {
        var types: [UTType] = [.commaSeparatedText, .plainText, .text]
        if let utf8 = UTType("public.utf8-plain-text") { types.append(utf8) }
        return types
    }

    private func handlePicked(_ result: Result<URL, Error>, target: Target) {
        do {
            let url = try result.get()
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let data = try Data(contentsOf: url)
            let text = decode(data)
            let rows = CSVParser.parse(text)
            switch target {
            case .vendors:
                vendorsCSV = text
                vendorsRowCount = max(0, rows.count - 1)  // minus header
            case .products:
                productsCSV = text
                productsRowCount = max(0, rows.count - 1)
            }
        } catch {
            importError = error.localizedDescription
        }
    }

    private func decode(_ data: Data) -> String {
        if let utf8 = String(data: data, encoding: .utf8) { return utf8 }
        if let latin1 = String(data: data, encoding: .isoLatin1) { return latin1 }
        return String(data: data, encoding: .utf16) ?? ""
    }

    private func runImport() {
        guard let vendorsCSV, let productsCSV else { return }
        importing = true
        defer { importing = false }
        do {
            let vRes = try ProductImporter.importVendors(vendorsCSV,
                                                          into: viewContext)
            vendorResult = vRes
            let pRes = try ProductImporter.importProducts(productsCSV,
                                                          vendors: vRes.byNumber,
                                                          into: viewContext)
            productResult = pRes
        } catch {
            importError = error.localizedDescription
        }
    }
}

#Preview {
    ProductImportSheet()
        .environment(\.managedObjectContext, PersistenceController.preview.container.viewContext)
        .environmentObject(LanguageManager())
}
