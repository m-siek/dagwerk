//
//  StockTable.swift
//  Checklists
//

import SwiftUI
import CoreData

/// Multi-column stock listing: PLU, warehouse article number and storage
/// location in front of the product description, sorted by clicking a column
/// header. Double-click (macOS) / tap (iOS) a row to open the product editor.
///
/// `Table` renders only its first column in a compact horizontal size class,
/// so the iPhone gets a stacked list driven by the same sort order instead,
/// switchable through the toolbar's sort menu.
struct StockTable: View {
    @EnvironmentObject private var lang: LanguageManager

    let products: [Product]
    let isAdmin: Bool
    let onEdit: (Product) -> Void
    let onArchive: (Product) -> Void

    @State private var selection = Set<NSManagedObjectID>()
    @State private var sortOrder = [KeyPathComparator(\StockRow.designation)]

    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    private var isCompact: Bool { horizontalSizeClass == .compact }
    #else
    private var isCompact: Bool { false }
    #endif

    var body: some View {
        Group {
            if isCompact {
                compactList
            } else {
                table
            }
        }
        .toolbar {
            if isCompact {
                ToolbarItem(placement: .secondaryAction) { sortMenu }
            }
        }
    }

    // MARK: - Regular width

    private var table: some View {
        Table(rows, selection: $selection, sortOrder: $sortOrder) {
            TableColumn(L("product.plu", lang), value: \.plu) { row in
                Text(dashed(row.plu)).monospacedDigit()
            }
            .width(min: 56, ideal: 72)

            TableColumn(L("product.warehouseArticleNumber", lang),
                        value: \.warehouseNumber) { row in
                Text(dashed(row.warehouseNumber)).monospacedDigit()
            }
            .width(min: 90, ideal: 120)

            TableColumn(L("product.storageLocation", lang),
                        value: \.locationLabel) { row in
                if row.locationLabel.isEmpty {
                    Text(L("storageLocation.none", lang)).foregroundStyle(.tertiary)
                } else {
                    Text(row.locationLabel)
                }
            }
            .width(min: 100, ideal: 140)

            TableColumn(L("product.designation", lang), value: \.designation) { row in
                descriptionCell(row)
            }
            .width(min: 220, ideal: 420)

            TableColumn("") { row in
                if isAdmin, let product = product(for: row.id) {
                    archiveButton(product)
                }
            }
            .width(32)
        }
        .contextMenu(forSelectionType: NSManagedObjectID.self) { _ in
            EmptyView()
        } primaryAction: { ids in
            guard let id = ids.first, let product = product(for: id) else { return }
            onEdit(product)
        }
    }

    // MARK: - Compact width

    private var compactList: some View {
        List {
            ForEach(rows) { row in
                HStack {
                    Button {
                        if let product = product(for: row.id) { onEdit(product) }
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            descriptionCell(row)
                            HStack(spacing: 10) {
                                labelled(L("product.plu", lang), dashed(row.plu))
                                labelled(L("product.warehouseArticleNumber", lang),
                                         dashed(row.warehouseNumber))
                            }
                            labelled(L("product.storageLocation", lang),
                                     row.locationLabel.isEmpty
                                        ? L("storageLocation.none", lang)
                                        : row.locationLabel)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if isAdmin, let product = product(for: row.id) {
                        archiveButton(product)
                    }
                }
            }
        }
    }

    private var sortMenu: some View {
        Menu {
            Picker(L("stock.sortBy", lang), selection: sortSelection) {
                ForEach(StockSort.allCases) { sort in
                    Text(L(sort.titleKey, lang)).tag(sort)
                }
            }
            Divider()
            Toggle(L("stock.sortAscending", lang), isOn: ascending)
        } label: {
            Label(L("stock.sortBy", lang), systemImage: "arrow.up.arrow.down")
        }
        .help(L("stock.sortBy", lang))
    }

    private var sortSelection: Binding<StockSort> {
        Binding(
            get: { StockSort(keyPath: sortOrder.first?.keyPath) ?? .designation },
            set: { sortOrder = [$0.comparator(ascending: sortOrder.first?.order != .reverse)] }
        )
    }

    private var ascending: Binding<Bool> {
        Binding(
            get: { sortOrder.first?.order != .reverse },
            set: { isAscending in
                let sort = StockSort(keyPath: sortOrder.first?.keyPath) ?? .designation
                sortOrder = [sort.comparator(ascending: isAscending)]
            }
        )
    }

    // MARK: - Shared cells

    @ViewBuilder
    private func descriptionCell(_ row: StockRow) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(row.designation.isEmpty ? dashed(row.articleNumber) : row.designation)
                    .font(.headline)
                HStack(spacing: 8) {
                    Text("\(L("product.articleNumber", lang)): \(dashed(row.articleNumber))")
                    Text("\(L("product.manufacturerArticleNumber", lang)): \(dashed(row.manufacturerArticleNumber))")
                    if !row.manufacturer.isEmpty {
                        Text("· \(row.manufacturer)")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if row.salesPrice > 0 {
                Text(formatPrice(row.salesPrice))
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// `Table` builds its cells in a detached context, so an `@EnvironmentObject`
    /// injected above the table does not reach a nested view — `DeleteRowButton`
    /// traps on `lang` the moment scrolling materialises a new row. Re-inject it
    /// here; `List` rows inherit it, which is why this only bites in the table.
    private func archiveButton(_ product: Product) -> some View {
        DeleteRowButton(
            confirmTitle: L("products.archive.confirm", lang),
            message: L("products.archive.hint", lang),
            actionLabel: L("products.archive.action", lang),
            systemImage: "archivebox"
        ) { onArchive(product) }
            .environmentObject(lang)
    }

    @ViewBuilder
    private func labelled(_ title: String, _ value: String) -> some View {
        Text("\(title): \(value)")
            .font(.caption)
            .foregroundStyle(.secondary)
    }

    // MARK: - Rows

    private var rows: [StockRow] {
        products.map { product in
            StockRow(
                id: product.objectID,
                plu: trimmed(product.plu),
                warehouseNumber: trimmed(product.warehouseArticleNumber),
                locationLabel: locationLabel(product),
                designation: trimmed(product.designation),
                articleNumber: trimmed(product.articleNumber),
                manufacturerArticleNumber: trimmed(product.manufacturerArticleNumber),
                manufacturer: trimmed(product.manufacturer),
                salesPrice: product.salesPrice)
        }
        .sorted(using: sortOrder)
    }

    /// "Keller 12 kg · Laden 3,5 kg" — each place with what is counted
    /// there, in the product's own unit. A place counted by nobody yet shows
    /// its name alone rather than a zero. This doubles as the column's sort
    /// key, so the places stay in declaration order and rows still group by
    /// where they sit.
    private func locationLabel(_ product: Product) -> String {
        let amounts = product.storedAmounts
        let unit = trimmed(product.unit)
        return StorageLocation.ordered(product.storageLocations)
            .map { location in
                let name = L(location.localizationKey, lang)
                guard let amount = amounts[location] else { return name }
                let value = StorageLocation.text(amount, locale: lang.locale)
                return unit.isEmpty ? "\(name) \(value)" : "\(name) \(value) \(unit)"
            }
            .joined(separator: " \u{00B7} ")
    }

    private func product(for id: NSManagedObjectID) -> Product? {
        products.first { $0.objectID == id }
    }

    private func trimmed(_ value: String?) -> String {
        (value ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Already-trimmed value, or an en dash when empty.
    private func dashed(_ value: String) -> String {
        value.isEmpty ? "–" : value
    }

    private func formatPrice(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.locale = lang.locale
        return formatter.string(from: NSNumber(value: value)) ?? String(format: "%.2f", value)
    }
}

/// One row of the stock table. Flattened out of `Product` so every sortable
/// column is a non-optional `Comparable` — `KeyPathComparator` cannot sort a
/// Core Data `String?`.
struct StockRow: Identifiable {
    let id: NSManagedObjectID
    let plu: String
    let warehouseNumber: String
    let locationLabel: String
    let designation: String
    let articleNumber: String
    let manufacturerArticleNumber: String
    let manufacturer: String
    let salesPrice: Double
}

/// The sortable columns, for the compact-width sort menu. The table's own
/// header clicks write `sortOrder` directly; this maps a key path back to the
/// menu entry so both paths share one source of truth.
enum StockSort: String, CaseIterable, Identifiable {
    case plu, warehouseNumber, location, designation

    var id: String { rawValue }

    var titleKey: String {
        switch self {
        case .plu:             "product.plu"
        case .warehouseNumber: "product.warehouseArticleNumber"
        case .location:        "product.storageLocation"
        case .designation:     "product.designation"
        }
    }

    var keyPath: KeyPath<StockRow, String> {
        switch self {
        case .plu:             \StockRow.plu
        case .warehouseNumber: \StockRow.warehouseNumber
        case .location:        \StockRow.locationLabel
        case .designation:     \StockRow.designation
        }
    }

    init?(keyPath: PartialKeyPath<StockRow>?) {
        guard let match = Self.allCases.first(where: { $0.keyPath == keyPath }) else { return nil }
        self = match
    }

    func comparator(ascending: Bool) -> KeyPathComparator<StockRow> {
        KeyPathComparator(keyPath, order: ascending ? .forward : .reverse)
    }
}
