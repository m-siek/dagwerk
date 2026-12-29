//
//  InventoryReportView.swift
//  Checklists
//

import SwiftUI
import CoreData

/// The stock list turned into a counting sheet: one row per article that has
/// an amount recorded anywhere, a column per place, and the date each place
/// was last counted or confirmed.
///
/// Every place is editable straight from the row, because an inventory is a
/// walk through the shop rather than a trip through the product editor. The
/// tick commits whatever stands in the field — unchanged, that is an approval,
/// which is the only way "we looked and it was already right" acquires a date.
struct InventoryReportView: View {
    @Environment(\.managedObjectContext) private var viewContext
    @EnvironmentObject private var lang: LanguageManager
    @EnvironmentObject private var session: Session

    @FetchRequest private var products: FetchedResults<Product>
    @FetchRequest private var counts: FetchedResults<StockCount>

    @State private var entered: [EntryKey: String] = [:]

    struct EntryKey: Hashable {
        let product: NSManagedObjectID
        let place: StorageLocation
    }

    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    private var isCompact: Bool { horizontalSizeClass == .compact }
    #else
    private var isCompact: Bool { false }
    #endif

    init() {
        _products = FetchRequest(
            sortDescriptors: [
                NSSortDescriptor(keyPath: \Product.designation, ascending: true),
                NSSortDescriptor(keyPath: \Product.articleNumber, ascending: true)
            ],
            predicate: Self.countedSomewhere,
            animation: .default)
        _counts = FetchRequest(
            sortDescriptors: [NSSortDescriptor(keyPath: \StockCount.countedAt, ascending: false)],
            animation: .default)
    }

    /// Which articles the sheet lists: those with an amount recorded in at
    /// least one place. An amount is written as "place:value", so a colon is
    /// what "something was counted here" looks like to SQLite — a place that
    /// is merely ticked carries none and is not an inventory row. Fetched
    /// rather than filtered afterwards, because the catalogue is ~1500
    /// articles and only a handful of them are counted.
    static let countedSomewhere = NSPredicate(
        format: "isArchived == NO AND storageLocation CONTAINS %@", ":")

    var body: some View {
        let dates = StockCountRecorder.lastCounted(from: counts)
        Group {
            if products.isEmpty {
                ContentUnavailableView(L("inventory.empty", lang),
                                       systemImage: "list.clipboard")
            } else if isCompact {
                compactList(dates)
            } else {
                sheetGrid(dates)
            }
        }
    }

    // MARK: - Regular width

    private let pluWidth: CGFloat = 64
    private let numberWidth: CGFloat = 104
    private let designationWidth: CGFloat = 240
    private let placeWidth: CGFloat = 176
    private let totalWidth: CGFloat = 96
    private let columnGap: CGFloat = 12

    private func sheetGrid(
        _ dates: [NSManagedObjectID: [StorageLocation: Date]]
    ) -> some View {
        ScrollView([.horizontal, .vertical]) {
            LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                Section {
                    ForEach(products) { product in
                        row(product, dates: dates[product.objectID] ?? [:])
                        Divider()
                    }
                } header: {
                    headerRow
                }
            }
            .padding(.horizontal)
        }
    }

    private var headerRow: some View {
        HStack(alignment: .bottom, spacing: columnGap) {
            Text(L("product.plu", lang))
                .frame(width: pluWidth, alignment: .leading)
            Text(L("product.warehouseArticleNumber", lang))
                .frame(width: numberWidth, alignment: .leading)
            Text(L("product.designation", lang))
                .frame(width: designationWidth, alignment: .leading)
            ForEach(StorageLocation.allCases) { place in
                Text(L(place.localizationKey, lang))
                    .frame(width: placeWidth, alignment: .leading)
            }
            Text(L("inventory.total", lang))
                .frame(width: totalWidth, alignment: .trailing)
        }
        .font(.caption.bold())
        .padding(.vertical, 8)
        .background(.bar)
    }

    private func row(
        _ product: Product,
        dates: [StorageLocation: Date]
    ) -> some View {
        let amounts = product.storedAmounts
        let unit = trimmed(product.unit)
        return HStack(alignment: .top, spacing: columnGap) {
            Text(dashed(trimmed(product.plu)))
                .monospacedDigit()
                .frame(width: pluWidth, alignment: .leading)
            Text(dashed(trimmed(product.warehouseArticleNumber)))
                .monospacedDigit()
                .frame(width: numberWidth, alignment: .leading)
            Text(trimmed(product.designation))
                .frame(width: designationWidth, alignment: .leading)
            ForEach(StorageLocation.allCases) { place in
                placeCell(product, place, amounts: amounts, date: dates[place], unit: unit)
                    .frame(width: placeWidth, alignment: .leading)
            }
            Text(totalText(amounts, unit: unit))
                .monospacedDigit()
                .frame(width: totalWidth, alignment: .trailing)
        }
        .padding(.vertical, 6)
    }

    // MARK: - Compact width

    private func compactList(
        _ dates: [NSManagedObjectID: [StorageLocation: Date]]
    ) -> some View {
        List {
            ForEach(products) { product in
                let amounts = product.storedAmounts
                let unit = trimmed(product.unit)
                VStack(alignment: .leading, spacing: 8) {
                    Text(trimmed(product.designation)).font(.headline)
                    HStack(spacing: 12) {
                        labelled(L("product.plu", lang), dashed(trimmed(product.plu)))
                        labelled(L("product.warehouseArticleNumber", lang),
                                 dashed(trimmed(product.warehouseArticleNumber)))
                    }
                    ForEach(StorageLocation.allCases) { place in
                        HStack(alignment: .top) {
                            Text(L(place.localizationKey, lang))
                                .font(.caption)
                                .frame(width: 92, alignment: .leading)
                            placeCell(product, place,
                                      amounts: amounts,
                                      date: (dates[product.objectID] ?? [:])[place],
                                      unit: unit)
                        }
                    }
                    labelled(L("inventory.total", lang), totalText(amounts, unit: unit))
                }
                .padding(.vertical, 4)
            }
        }
    }

    // MARK: - One place

    @ViewBuilder
    private func placeCell(_ product: Product,
                           _ place: StorageLocation,
                           amounts: [StorageLocation: Double],
                           date: Date?,
                           unit: String) -> some View {
        let key = EntryKey(product: product.objectID, place: place)
        let committed = amounts[place]
        // What the tick would write: whatever has been typed, or the amount
        // already on record when nothing has.
        let pending = entered[key].map { StorageLocation.amount(from: $0) } ?? committed
        // The tick silently writes nothing when the text cannot be read, so
        // say so in the cell rather than leaving a count quietly unrecorded.
        let unreadable = !(entered[key] ?? "").isEmpty && pending == nil

        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                TextField("", text: Binding(
                    get: {
                        entered[key]
                            ?? committed.map { StorageLocation.text($0, locale: lang.locale) }
                            ?? ""
                    },
                    set: { entered[key] = $0 }))
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
                    .foregroundStyle(unreadable ? Color.red : Color.primary)
                    .frame(width: 68)
                    #if os(iOS)
                    .keyboardType(.decimalPad)
                    #endif
                    .onSubmit { commit(key, product: product, place: place) }
                if !unit.isEmpty {
                    Text(unit).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Button {
                    commit(key, product: product, place: place)
                } label: {
                    Image(systemName: "checkmark.circle")
                }
                .buttonStyle(.borderless)
                .disabled(pending == nil)
                .help(L("inventory.approve.help", lang))
            }
            Text(date.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "–")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private func commit(_ key: EntryKey, product: Product, place: StorageLocation) {
        let value = entered[key].map { StorageLocation.amount(from: $0) }
            ?? product.storedAmounts[place]
        StockCountRecorder.record(value,
                                  for: place,
                                  of: product,
                                  by: session.currentUser(in: viewContext),
                                  in: viewContext)
        entered[key] = nil
        do {
            try viewContext.save()
        } catch {
            viewContext.rollback()
        }
    }

    // MARK: - Helpers

    /// Only meaningful because every place of one article is counted in that
    /// article's own unit, so the places add up without conversion.
    private func totalText(_ amounts: [StorageLocation: Double], unit: String) -> String {
        guard !amounts.isEmpty else { return "–" }
        let sum = StorageLocation.text(amounts.values.reduce(0, +), locale: lang.locale)
        return unit.isEmpty ? sum : "\(sum) \(unit)"
    }

    @ViewBuilder
    private func labelled(_ title: String, _ value: String) -> some View {
        Text("\(title): \(value)")
            .font(.caption)
            .foregroundStyle(.secondary)
    }

    private func trimmed(_ value: String?) -> String {
        (value ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func dashed(_ value: String) -> String {
        value.isEmpty ? "–" : value
    }
}
