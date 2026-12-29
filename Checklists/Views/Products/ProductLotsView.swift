//
//  ProductLotsView.swift
//  Checklists
//

import SwiftUI
import CoreData

/// Per-article LOT history: every LOT seen on a checklist for this article, plus
/// any entered by hand. Selecting a row opens it for editing in place; the
/// buttons above the list add and remove entries.
struct ProductLotsView: View {
    @Environment(\.managedObjectContext) private var viewContext
    @EnvironmentObject private var lang: LanguageManager
    @ObservedObject var product: Product

    @State private var selection: NSManagedObjectID?
    @State private var confirmingDelete = false

    private var lots: [ProductLot] {
        ProductLotRecorder.sortedByUsage(Array((product.lots as? Set<ProductLot>) ?? []))
    }

    private var duplicates: Set<String> {
        ProductLotRecorder.duplicateCodes(among: lots)
    }

    private var selectedLot: ProductLot? {
        guard let selection else { return nil }
        return lots.first { $0.objectID == selection }
    }

    var body: some View {
        VStack(spacing: 0) {
            actionBar
            Divider()
            content
        }
        .navigationTitle(L("lots.title", lang))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #else
        // A macOS sheet sizes itself to the view it shows, and this one is
        // pushed into the product editor's sheet. Arriving on the empty state
        // fixed that height at the placeholder's own 123pt, so the `List` that
        // replaced it inherited 123pt and never laid out a row: adding a LOT
        // enabled the delete button and showed nothing. iOS sheets are already
        // full height, hence macOS only.
        .frame(minWidth: 460, minHeight: 420)
        #endif
    }

    private var actionBar: some View {
        HStack(spacing: 12) {
            Button(action: addLot) {
                Label(L("lots.new", lang), systemImage: "plus")
            }
            .help(L("lots.new", lang))

            Button(role: .destructive) {
                confirmingDelete = true
            } label: {
                Label(L("common.delete", lang), systemImage: "trash")
            }
            .help(L("common.delete", lang))
            .disabled(selectedLot == nil)

            Spacer()
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .confirmationDialog(L("lots.delete.confirm", lang),
                            isPresented: $confirmingDelete,
                            titleVisibility: .visible) {
            Button(L("common.delete", lang), role: .destructive, action: deleteSelected)
            Button(L("common.cancel", lang), role: .cancel) { }
        }
    }

    @ViewBuilder
    private var content: some View {
        if lots.isEmpty {
            ContentUnavailableView(L("lots.empty", lang), systemImage: "number")
        } else {
            List {
                ForEach(lots, id: \.objectID) { lot in
                    ProductLotRow(
                        lot: lot,
                        isSelected: selection == lot.objectID,
                        isDuplicate: duplicates.contains(ProductLotRecorder.folded(lot.lotCode))
                    )
                    .contentShape(Rectangle())
                    // A `List` selection binding ignores taps on iOS outside
                    // edit mode, so the row carries the selection itself.
                    .onTapGesture { toggle(lot) }
                    .listRowBackground(selection == lot.objectID
                                       ? Color.accentColor.opacity(0.12)
                                       : nil)
                }
            }
        }
    }

    private func toggle(_ lot: ProductLot) {
        selection = selection == lot.objectID ? nil : lot.objectID
    }

    private func addLot() {
        let lot = ProductLotRecorder.createBlank(for: product, in: viewContext)
        do {
            try viewContext.save()
        } catch {
            viewContext.rollback()
            return
        }
        // Permanent only after the save, so the selection is read here.
        selection = lot.objectID
    }

    private func deleteSelected() {
        guard let lot = selectedLot else { return }
        selection = nil
        viewContext.deleteAndSave(lot)
    }
}

private struct ProductLotRow: View {
    @Environment(\.managedObjectContext) private var viewContext
    @EnvironmentObject private var lang: LanguageManager
    @ObservedObject var lot: ProductLot
    var isSelected: Bool
    var isDuplicate: Bool

    @State private var code = ""
    @State private var hasBestBefore = false
    @State private var bestBefore = Date()
    @State private var inUse = false
    @State private var usageDate = Date()
    @FocusState private var codeFocused: Bool

    var body: some View {
        Group {
            if isSelected { editor } else { summary }
        }
        .padding(.vertical, 2)
        .onAppear(perform: hydrate)
        .onChange(of: isSelected) { _, selected in
            if selected { hydrate() } else { commitCode() }
        }
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(lot.lotCode?.isEmpty == false ? (lot.lotCode ?? "") : "—")
                    .font(.headline)
                    .textSelection(.enabled)
                if isDuplicate { duplicateBadge }
                Spacer()
            }
            HStack(spacing: 12) {
                labelled(L("orders.labels.column.mhd", lang), lot.bestBefore)
                if lot.usageStartDate != nil {
                    labelled(L("lots.inUseSince", lang), lot.usageStartDate)
                }
            }
        }
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                TextField(L("product.lotCode", lang), text: $code)
                    .textFieldStyle(.roundedBorder)
                    .focused($codeFocused)
                    .onSubmit(commitCode)
                    .onChange(of: codeFocused) { _, focused in
                        if !focused { commitCode() }
                    }
                if isDuplicate { duplicateBadge }
            }
            Toggle(L("orders.labels.column.mhd", lang), isOn: $hasBestBefore)
                .onChange(of: hasBestBefore) { _, on in
                    lot.bestBefore = on ? bestBefore : nil
                    save()
                }
            if hasBestBefore {
                TypableDateField(title: L("orders.labels.column.mhd", lang),
                                 date: $bestBefore) {
                    lot.bestBefore = bestBefore
                    save()
                }
            }
            Toggle(L("lots.inUseSince", lang), isOn: $inUse)
                .onChange(of: inUse) { _, on in
                    lot.usageStartDate = on ? usageDate : nil
                    save()
                }
            if inUse {
                TypableDateField(title: L("lots.inUseSince", lang),
                                 date: $usageDate) {
                    lot.usageStartDate = usageDate
                    save()
                }
            }
        }
    }

    private var duplicateBadge: some View {
        Text(L("lots.duplicate", lang))
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(.red.opacity(0.15), in: Capsule())
            .foregroundStyle(.red)
    }

    private func labelled(_ title: String, _ date: Date?) -> some View {
        HStack(spacing: 4) {
            Text(title)
            Text(date.map { $0.formatted(date: .abbreviated, time: .omitted) } ?? "—")
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    private func hydrate() {
        code = lot.lotCode ?? ""
        if let date = lot.bestBefore {
            hasBestBefore = true
            bestBefore = date
        } else {
            hasBestBefore = false
        }
        if let date = lot.usageStartDate {
            inUse = true
            usageDate = date
        } else {
            inUse = false
        }
    }

    private func commitCode() {
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed != (lot.lotCode ?? "") else { return }
        lot.lotCode = trimmed
        code = trimmed
        save()
    }

    private func save() {
        try? viewContext.save()
    }
}
