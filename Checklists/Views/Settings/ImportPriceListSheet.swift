//
//  ImportPriceListSheet.swift
//  Checklists
//

import SwiftUI
import CoreData
import UniformTypeIdentifiers

/// Imports a BNN price-list export (the warehouse "Artikel" .xlsx) from the
/// Settings area. Pick the file, review how many rows match the catalogue, then
/// apply: prices and VAT are overwritten on matched products, other fields are
/// filled only when empty. Unmatched article numbers are skipped (never created).
struct ImportPriceListSheet: View {
    @Environment(\.managedObjectContext) private var viewContext
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var lang: LanguageManager

    private enum Phase { case pick, review, done }

    @State private var phase: Phase = .pick
    @State private var pickedFileName: String?
    @State private var rows: [[String]] = []
    @State private var preview: ProductImporter.PriceImportResult?
    @State private var result: ProductImporter.PriceImportResult?
    @State private var importError: String?
    @State private var isProcessing = false
    @State private var isDropTargeted = false

    private var xlsxType: UTType { UTType(filenameExtension: "xlsx") ?? .spreadsheet }

    var body: some View {
        NavigationStack {
            content
                .navigationTitle(L("priceImport.title", lang))
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(phase == .done ? L("common.done", lang) : L("common.cancel", lang)) { dismiss() }
                    }
                    if phase == .review {
                        ToolbarItem(placement: .confirmationAction) {
                            Button(L("priceImport.run", lang)) { performImport() }
                                .disabled((preview?.updated ?? 0) == 0)
                        }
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
                            Text(L("orders.import.csv.processing", lang))
                                .font(.callout).foregroundStyle(.secondary)
                        }
                        .padding(24)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
                    }
                }
        }
        .frame(minWidth: 560, minHeight: 440)
    }

    @ViewBuilder
    private var content: some View {
        switch phase {
        case .pick:   pickPhase
        case .review: reviewPhase
        case .done:   donePhase
        }
    }

    // MARK: - Pick

    @State private var pickerPresented = false

    private var pickPhase: some View {
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: "tablecells.badge.ellipsis")
                .font(.system(size: 56))
                .foregroundStyle(Color.accentColor)
                .scaleEffect(isDropTargeted ? 1.1 : 1)
                .animation(.easeInOut(duration: 0.15), value: isDropTargeted)
            Text(L("priceImport.pickHint", lang))
                .font(.callout).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button {
                pickerPresented = true
            } label: {
                Label(L("orders.import.csv.pickFile", lang), systemImage: "doc.badge.plus")
                    .padding(.horizontal, 12).padding(.vertical, 6)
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
            guard let url = urls.first(where: { $0.pathExtension.lowercased() == "xlsx" }) else { return false }
            processURL(url)
            return true
        } isTargeted: { isDropTargeted = $0 }
        .fileImporter(isPresented: $pickerPresented,
                      allowedContentTypes: [xlsxType, .spreadsheet]) { result in
            switch result {
            case .success(let url): processURL(url)
            case .failure(let error): importError = error.localizedDescription
            }
        }
    }

    // MARK: - Review

    private var reviewPhase: some View {
        Form {
            Section {
                if let pickedFileName {
                    LabeledContent(L("priceImport.file", lang)) {
                        Text(pickedFileName).foregroundStyle(.secondary)
                    }
                }
                LabeledContent(L("priceImport.found", lang), value: "\(preview?.totalRows ?? 0)")
                LabeledContent(L("priceImport.willUpdate", lang), value: "\(preview?.updated ?? 0)")
                if (preview?.updated ?? 0) > 0 {
                    LabeledContent(L("priceImport.byNumber", lang), value: "\(preview?.matchedByNumber ?? 0)")
                        .font(.caption).foregroundStyle(.secondary)
                    LabeledContent(L("priceImport.byName", lang), value: "\(preview?.matchedByName ?? 0)")
                        .font(.caption).foregroundStyle(.secondary)
                }
                LabeledContent(L("priceImport.unmatched", lang), value: "\(preview?.unmatched ?? 0)")
                if (preview?.duplicateName ?? 0) > 0 {
                    LabeledContent(L("priceImport.duplicateName", lang), value: "\(preview?.duplicateName ?? 0)")
                }
                if (preview?.ambiguous ?? 0) > 0 {
                    LabeledContent(L("priceImport.ambiguous", lang), value: "\(preview?.ambiguous ?? 0)")
                }
            } footer: {
                Text(L("priceImport.hint", lang))
            }
            Section {
                Button(L("orders.import.pdf.replaceFile", lang)) { resetToPick() }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - Done

    private var donePhase: some View {
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 56)).foregroundStyle(.green)
            Text(L("priceImport.doneTitle", lang)).font(.headline)
            VStack(spacing: 4) {
                Text(String(format: L("priceImport.updated", lang), result?.updated ?? 0))
                Text(String(format: L("priceImport.unmatched", lang) + ": %d", result?.unmatched ?? 0))
                    .font(.callout).foregroundStyle(.secondary)
                if (result?.duplicateName ?? 0) > 0 {
                    Text(String(format: L("priceImport.duplicateName", lang) + ": %d", result?.duplicateName ?? 0))
                        .font(.callout).foregroundStyle(.secondary)
                }
                if (result?.ambiguous ?? 0) > 0 {
                    Text(String(format: L("priceImport.ambiguous", lang) + ": %d", result?.ambiguous ?? 0))
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
    }

    // MARK: - Actions

    private func resetToPick() {
        phase = .pick
        pickedFileName = nil
        rows = []
        preview = nil
    }

    private func processURL(_ url: URL) {
        pickedFileName = url.lastPathComponent
        isProcessing = true
        Task {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }

            guard let parsed = XLSXReader.firstSheetRows(at: url) else {
                await MainActor.run {
                    importError = ProductImporter.PriceImportError.unreadable.localizedDescription
                    isProcessing = false
                }
                return
            }
            do {
                let dry = try await MainActor.run {
                    try ProductImporter.importBNNPriceList(rows: parsed, dryRun: true, into: viewContext)
                }
                await MainActor.run {
                    rows = parsed
                    preview = dry
                    phase = .review
                    isProcessing = false
                }
            } catch {
                await MainActor.run {
                    importError = error.localizedDescription
                    isProcessing = false
                }
            }
        }
    }

    private func performImport() {
        isProcessing = true
        Task {
            do {
                let res = try await MainActor.run {
                    try ProductImporter.importBNNPriceList(rows: rows, dryRun: false, into: viewContext)
                }
                await MainActor.run {
                    result = res
                    phase = .done
                    isProcessing = false
                }
            } catch {
                await MainActor.run {
                    importError = error.localizedDescription
                    isProcessing = false
                }
            }
        }
    }
}
