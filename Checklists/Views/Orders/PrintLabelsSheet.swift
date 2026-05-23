//
//  PrintLabelsSheet.swift
//  Checklists
//

import SwiftUI
import CoreData

/// Selection sheet shown before generating label PDFs. Each order line
/// has a toggle (include in print) and editable per-batch fields
/// (`bestBefore`, `lotCode`). On Generate, edits are persisted back to
/// the OrderLine and the preview sheet is presented.
struct PrintLabelsSheet: View {
    @Environment(\.managedObjectContext) private var viewContext
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var lang: LanguageManager

    @ObservedObject var order: Order

    @State private var entries: [Entry] = []
    @State private var didHydrate = false
    @State private var previewData: Data?
    @State private var showingPreview = false

    var body: some View {
        NavigationStack {
            content
                .navigationTitle(L("orders.labels.title", lang))
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(L("common.cancel", lang)) { dismiss() }
                    }
                    if !entries.isEmpty {
                        ToolbarItem(placement: .confirmationAction) {
                            Button(L("orders.labels.generate", lang)) {
                                generate()
                            }
                            .disabled(!canGenerate)
                            .help(L("orders.labels.generate", lang))
                        }
                    }
                }
        }
        .frame(minWidth: 640, minHeight: 600)
        .onAppear { hydrate() }
        .sheet(isPresented: $showingPreview) {
            if let data = previewData {
                LabelsPDFPreviewSheet(order: order, pdfData: data)
                    .environmentObject(lang)
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        if entries.isEmpty {
            ContentUnavailableView {
                Label(L("orders.labels.empty", lang),
                      systemImage: "tag.slash")
            }
        } else {
            Form {
                Section {
                    Toggle(L("orders.labels.includeAll", lang),
                           isOn: includeAllBinding)
                }
                ForEach($entries) { $entry in
                    Section {
                        Toggle(L("orders.include", lang), isOn: $entry.included)
                        LabeledContent(L("product.designation", lang)) {
                            Text(entry.designation).foregroundStyle(.secondary)
                        }
                        TextField(L("product.plu", lang), text: $entry.plu)
                        Toggle(L("product.bestBefore.set", lang),
                               isOn: $entry.hasBestBefore)
                        if entry.hasBestBefore {
                            DatePicker(L("product.bestBefore", lang),
                                       selection: $entry.bestBefore,
                                       displayedComponents: [.date])
                        }
                        TextField(L("product.lotCode", lang),
                                  text: $entry.lotCode)
                    }
                }
            }
            .formStyle(.grouped)
        }
    }

    // MARK: - Bindings

    private var canGenerate: Bool {
        entries.contains { $0.included }
    }

    private var includeAllBinding: Binding<Bool> {
        Binding(
            get: { entries.allSatisfy { $0.included } },
            set: { newValue in
                for i in entries.indices { entries[i].included = newValue }
            }
        )
    }

    // MARK: - Hydrate

    private func hydrate() {
        guard !didHydrate else { return }
        didHydrate = true
        let sorted = ((order.lines as? Set<OrderLine>) ?? [])
            .sorted { $0.sortOrder < $1.sortOrder }
        entries = sorted.map(Entry.init(line:))
    }

    // MARK: - Generate

    private func generate() {
        var changed = false
        for entry in entries {
            guard let line = try? viewContext.existingObject(with: entry.lineID) as? OrderLine else {
                continue
            }
            let mhd: Date? = entry.hasBestBefore ? entry.bestBefore : nil
            let plu = entry.plu.trimmingCharacters(in: .whitespacesAndNewlines)
            let lot = entry.lotCode.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.bestBefore != mhd {
                line.bestBefore = mhd
                changed = true
            }
            if (line.lotCode ?? "") != lot {
                line.lotCode = lot
                changed = true
            }
            if (line.plu ?? "") != plu {
                line.plu = plu
                changed = true
                if let product = line.product, (product.plu ?? "") != plu {
                    product.plu = plu
                    product.updatedAt = Date()
                }
            }
        }
        if changed {
            try? viewContext.save()
        }

        let toPrint: [OrderLine] = entries.compactMap { entry in
            guard entry.included else { return nil }
            return try? viewContext.existingObject(with: entry.lineID) as? OrderLine
        }
        guard !toPrint.isEmpty,
              let pdf = LabelPDFRenderer.render(order: order, lines: toPrint, lang: lang) else {
            return
        }
        previewData = pdf
        showingPreview = true
    }
}

// MARK: - Entry

private struct Entry: Identifiable {
    let id = UUID()
    let lineID: NSManagedObjectID
    let designation: String
    var included: Bool
    var plu: String
    var hasBestBefore: Bool
    var bestBefore: Date
    var lotCode: String

    init(line: OrderLine) {
        self.lineID = line.objectID
        self.designation = line.productDesignation ?? ""
        self.included = true
        self.plu = line.plu ?? ""
        if let mhd = line.bestBefore {
            self.hasBestBefore = true
            self.bestBefore = mhd
        } else {
            self.hasBestBefore = false
            self.bestBefore = Date()
        }
        self.lotCode = line.lotCode ?? ""
    }
}
