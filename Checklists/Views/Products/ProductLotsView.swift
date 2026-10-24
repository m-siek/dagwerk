//
//  ProductLotsView.swift
//  Checklists
//

import SwiftUI
import CoreData

/// Per-article LOT history: every LOT seen on a checklist for this article, with
/// its best-before (from the checklist, read-only) and an editable "in use
/// since" date — when the batch was put into the sales room.
struct ProductLotsView: View {
    @Environment(\.managedObjectContext) private var viewContext
    @EnvironmentObject private var lang: LanguageManager
    @ObservedObject var product: Product

    private var lots: [ProductLot] {
        ((product.lots as? Set<ProductLot>) ?? []).sorted {
            ($0.createdAt ?? .distantPast) > ($1.createdAt ?? .distantPast)
        }
    }

    var body: some View {
        Group {
            if lots.isEmpty {
                ContentUnavailableView(L("lots.empty", lang), systemImage: "number")
            } else {
                Form {
                    ForEach(lots, id: \.objectID) { lot in
                        Section {
                            ProductLotRow(lot: lot) {
                                viewContext.deleteAndSave(lot)
                            }
                        }
                    }
                }
                .formStyle(.grouped)
            }
        }
        .navigationTitle(L("lots.title", lang))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }
}

private struct ProductLotRow: View {
    @Environment(\.managedObjectContext) private var viewContext
    @EnvironmentObject private var lang: LanguageManager
    @ObservedObject var lot: ProductLot
    var onDelete: () -> Void

    @State private var inUse = false
    @State private var usageDate = Date()
    @State private var hydrated = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(lot.lotCode?.isEmpty == false ? (lot.lotCode ?? "") : "—")
                    .font(.headline)
                    .textSelection(.enabled)
                Spacer()
                DeleteRowButton(confirmTitle: L("lots.delete.confirm", lang),
                                action: onDelete)
            }
            LabeledContent(L("orders.labels.column.mhd", lang)) {
                Text(lot.bestBefore.map { $0.formatted(date: .abbreviated, time: .omitted) } ?? "—")
                    .foregroundStyle(.secondary)
            }
            Toggle(L("lots.inUseSince", lang), isOn: $inUse)
                .onChange(of: inUse) { _, on in
                    lot.usageStartDate = on ? usageDate : nil
                    save()
                }
            if inUse {
                TypableDateField(title: L("lots.inUseSince", lang), date: $usageDate) {
                    lot.usageStartDate = usageDate
                    save()
                }
            }
        }
        .padding(.vertical, 2)
        .onAppear {
            guard !hydrated else { return }
            hydrated = true
            if let date = lot.usageStartDate {
                inUse = true
                usageDate = date
            }
        }
    }

    private func save() {
        try? viewContext.save()
    }
}
